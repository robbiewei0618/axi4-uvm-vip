"""Knob space for the coverage-closure study.

Each knob has a few named levels; one combination of levels is an "arm"
(a test configuration a regression could run). The default arm reproduces
the weights of the VIP's PROF_RANDOM profile and the driver's defaults.
"""
from __future__ import annotations

import itertools

# knob -> {level name: plusargs}
KNOBS: dict[str, dict[str, list[str]]] = {
    "burst":  {"incr":    ["+K_BURST=1,8,1"],
               "mix":     ["+K_BURST=1,1,1"],
               "wrapfix": ["+K_BURST=3,1,3"]},
    "length": {"short":   ["+K_LEN=5,4,1,0,0"],
               "mixed":   ["+K_LEN=3,3,3,1,1"],
               "long":    ["+K_LEN=0,1,2,3,3"]},
    "size":   {"word":    ["+K_SIZE=1,1,8"],
               "narrow":  ["+K_SIZE=4,4,2"]},
    "region": {"ram":     ["+K_REGION=100,0,0"],
               "mixed":   ["+K_REGION=60,20,20"]},
    "ready":  {"light":   ["+K_BREADY=90", "+K_RREADY=90", "+K_STALL=1"],
               "heavy":   ["+K_BREADY=25", "+K_RREADY=25", "+K_STALL=8"]},
    "ids":    {"few":     ["+K_IDMAX=1"],
               "many":    ["+K_IDMAX=15"]},
    "window": {"off":     ["+K_WINDOW=0"],
               "on":      ["+K_WINDOW=40"]},
    "edge4k": {"rare":    ["+K_EDGE4K=5"],
               "often":   ["+K_EDGE4K=40"]},
}

DEFAULT_ARM = "default"
DEFAULT_PLUSARGS: list[str] = []          # axi4_knobs defaults = PROF_RANDOM weights


def grid_arms() -> list[dict[str, str]]:
    """Every combination of knob levels, as {knob: level}."""
    names = list(KNOBS)
    return [dict(zip(names, combo)) for combo in itertools.product(*(KNOBS[k] for k in names))]


def arm_id(levels: dict[str, str]) -> str:
    return "|".join(f"{k}={levels[k]}" for k in KNOBS)


def plusargs(levels: dict[str, str]) -> list[str]:
    return [arg for knob, level in levels.items() for arg in KNOBS[knob][level]]


def features(levels: dict[str, str]) -> list[float]:
    """One-hot encoding of the knob levels (the bias term is added by the model)."""
    vec: list[float] = []
    for knob, options in KNOBS.items():
        vec += [1.0 if levels[knob] == opt else 0.0 for opt in options]
    return vec
