#==============================================================================
# sim/Makefile  -  AXI4 UVM VIP + out-of-order memory slave
#
#   make deps                      fetch UVM 2020.3.1 (pinned)
#   make build                     compile with Verilator (default simulator)
#   make run TEST=axi4_random_test SEED=7 [NUM_TXNS=500]
#   make run TRACE=1 WAVES=1 ...    dump waves.fst (needs liblz4-dev)
#   make build BUG=BUG_WRAP_MASK   compile with an injected design bug
#   make build NO_SVA=1            ... without the bound SVA checker (ablation)
#   make lint                      Verilator -Wall lint of the RTL only
#   make build COV=1               + line/branch/toggle code coverage on rtl/ only
#   make cov_report COV_DIRS=...   merge .dat files -> coverage.info + summary
#   make questa|vcs|xrun TEST=...  commercial simulators (not CI-tested)
#
# Regression and the bug-injection campaign are driven by scripts/*.py.
#==============================================================================
ROOT      := $(abspath ..)
THIRD     := $(ROOT)/third_party
UVM_HOME  ?= $(THIRD)/uvm-core/src

UVM_REPO  := https://github.com/accellera-official/uvm-core.git
UVM_TAG   := 2020.3.1

TEST      ?= axi4_smoke_test
SEED      ?= 1
NUM_TXNS  ?=
VERBOSITY ?= LOW
BUG       ?=
WAVES     ?= 0
TRACE     ?= 0
COV       ?= 0
NO_SVA    ?= 0
JOBS      ?= $(shell nproc 2>/dev/null || echo 2)

BUILD     := build$(if $(BUG),_$(BUG),)$(if $(filter 1,$(NO_SVA)),_nosva,)$(if $(filter 1,$(TRACE)),_trace,)$(if $(filter 1,$(COV)),_cov,)
SIMV      := $(BUILD)/Vtb_top
LOGDIR    := logs

RTL_SRCS  := $(ROOT)/rtl/axi4_pkg.sv $(ROOT)/rtl/axi4_mem_slave.sv
TB_SRCS   := $(ROOT)/tb/if/axi4_if.sv \
             $(ROOT)/tb/if/axi4_slave_probe_if.sv \
             $(ROOT)/tb/sva/axi4_protocol_checker.sv \
             $(ROOT)/tb/vip/axi4_vip_pkg.sv \
             $(ROOT)/tb/env/axi4_env_pkg.sv \
             $(ROOT)/tb/seq/axi4_seq_pkg.sv \
             $(ROOT)/tb/tests/axi4_test_pkg.sv \
             $(ROOT)/tb/tb_top.sv
INCDIRS   := +incdir+$(UVM_HOME) \
             +incdir+$(ROOT)/tb/vip \
             +incdir+$(ROOT)/tb/env \
             +incdir+$(ROOT)/tb/seq \
             +incdir+$(ROOT)/tb/tests
DEFINES   := +define+UVM_NO_DPI $(if $(BUG),+define+$(BUG),) $(if $(filter 1,$(NO_SVA)),+define+NO_SVA,)

VERILATOR ?= verilator
# Verilator >= 5.054 needs --coverage-branch for if/else and ?: branch points
CODE_COV  := $(if $(filter 1,$(COV)),--coverage-line --coverage-branch --coverage-toggle $(ROOT)/sim/coverage.vlt,)
VFLAGS    := --binary --timing --assert --coverage-user $(CODE_COV) $(if $(filter 1,$(TRACE)),--trace-fst,) \
             -j $(JOBS) --top-module tb_top -Mdir $(BUILD) -o Vtb_top \
             -Wno-fatal -Wno-lint -Wno-style -Wno-CONSTRAINTIGN -Wno-COVERIGN \
             -Wno-MISINDENT -Wno-ZERODLY -Wno-SYMRSVDWORD -Wno-IGNOREDRETURN \
             --timescale 1ns/1ps \
             -CFLAGS "-O1"

RUN_ARGS  := +UVM_TESTNAME=$(TEST) +verilator+seed+$(SEED) +VERBOSITY=$(VERBOSITY) \
             +UVM_NO_RELNOTES $(if $(NUM_TXNS),+NUM_TXNS=$(NUM_TXNS),) \
             $(if $(filter 1,$(WAVES)),+WAVES,)

.PHONY: all deps build run lint cov_report clean distclean questa vcs xrun

all: run

#------------------------------------------------------------------------------
# third-party dependencies (pinned)
#------------------------------------------------------------------------------
deps: $(UVM_HOME)/uvm_pkg.sv

$(UVM_HOME)/uvm_pkg.sv:
	git clone --depth 1 --branch $(UVM_TAG) $(UVM_REPO) $(THIRD)/uvm-core


#------------------------------------------------------------------------------
# Verilator
#------------------------------------------------------------------------------
build: $(SIMV)

$(SIMV): deps $(RTL_SRCS) $(TB_SRCS) $(wildcard $(ROOT)/tb/*/*.sv)
	$(VERILATOR) $(VFLAGS) $(DEFINES) $(INCDIRS) \
	  $(UVM_HOME)/uvm_pkg.sv $(RTL_SRCS) $(TB_SRCS) > $(BUILD).compile.log 2>&1 \
	  || (tail -40 $(BUILD).compile.log; exit 1)
	@echo "Built $(SIMV)"

run: $(SIMV)
	@mkdir -p $(LOGDIR)
	cd $(BUILD) && ./Vtb_top $(RUN_ARGS) +verilator+coverage+file+coverage_$(TEST)_$(SEED).dat \
	  2>&1 | tee ../$(LOGDIR)/$(TEST)_$(SEED)$(if $(BUG),_$(BUG),).log
	@grep -q "TEST PASSED" $(LOGDIR)/$(TEST)_$(SEED)$(if $(BUG),_$(BUG),).log

# merge every coverage .dat under COV_DIRS into an lcov .info + text summary
COV_DIRS  ?= regression/golden
cov_report:
	verilator_coverage --write-info coverage.info $(foreach d,$(COV_DIRS),$(wildcard $(d)/*.dat))
	verilator_coverage --annotate cov_annotated --annotate-min 1 $(foreach d,$(COV_DIRS),$(wildcard $(d)/*.dat)) > /dev/null
	python3 $(ROOT)/scripts/cov_summary.py coverage.info

lint:
	$(VERILATOR) --lint-only -Wall --top-module axi4_mem_slave $(RTL_SRCS)

#------------------------------------------------------------------------------
# Commercial simulators (same sources; full UVM DPI available there)
#------------------------------------------------------------------------------
# These targets compile the Accellera UVM 2020.3.1 sources with full DPI.
# They are provided for convenience and are not exercised by CI.
COMMON_SV := $(UVM_HOME)/uvm_pkg.sv $(RTL_SRCS) $(TB_SRCS)
CDEFS     := $(if $(BUG),+define+$(BUG),)

questa: deps
	vlib work
	vlog -sv -timescale 1ns/1ps +acc $(INCDIRS) $(CDEFS) $(COMMON_SV)
	vsim -c tb_top +UVM_TESTNAME=$(TEST) -sv_seed $(SEED) \
	  -do "coverage save -onexit cov_$(TEST).ucdb; run -all; quit"

vcs: deps
	vcs -full64 -sverilog -timescale=1ns/1ps $(INCDIRS) $(CDEFS) $(COMMON_SV) \
	  $(UVM_HOME)/dpi/uvm_dpi.cc -cm line+cond+fsm+tgl+assert -o simv
	./simv +UVM_TESTNAME=$(TEST) +ntb_random_seed=$(SEED) -cm line+cond+fsm+tgl+assert

xrun: deps
	xrun -sv -timescale 1ns/1ps $(INCDIRS) $(CDEFS) $(COMMON_SV) \
	  +UVM_TESTNAME=$(TEST) -svseed $(SEED) -coverage all

clean:
	rm -rf build build_* *.compile.log $(LOGDIR) work *.ucdb simv* csrc coverage.info cov_annotated

distclean: clean
	rm -rf $(THIRD)/uvm-core
