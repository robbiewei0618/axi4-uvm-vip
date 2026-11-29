"""Plot coverage vs. number of simulations for every strategy (replay results).

  python3 ml/plot.py               -> results/coverage_vs_sims.png (+ _zh.png)
"""
from __future__ import annotations

import json
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

HERE = Path(__file__).resolve().parent

# fixed series order and hues (validated categorical slots 1-4, light mode)
SERIES = [
    ("learned model (ours)", "#257de0"),
    ("default random",       "#f47230"),
    ("random knobs",         "#00b894"),
    ("UCB bandit",           "#f2a600"),
]
TEXT, TEXT2, GRID = "#191919", "#666666", "#e7e7e7"

LABELS = {
    "en": {"learned model (ours)": "Learned model (ours)", "default random": "Default random test",
           "random knobs": "Random knob settings", "UCB bandit": "UCB bandit",
           "x": "Simulations run", "y_left": "Coverage of reachable bins",
           "y_right": "Simulations needed (median, 25-75%)",
           "targets": ["95% of bins", "99% of bins", "100% of bins"], "not_reached": "not reached\nin 60",
           "title": "AXI4 VIP coverage closure: {n} reachable bins, median and 25-75% range over {r} campaigns",
           "font": "DejaVu Sans"},
    "zh": {"learned model (ours)": "學習模型（本方法）", "default random": "預設隨機測試",
           "random knobs": "隨機挑參數", "UCB bandit": "UCB bandit",
           "x": "模擬次數", "y_left": "可達 bin 的覆蓋率", "y_right": "需要的模擬次數（中位數，25–75%）",
           "targets": ["達到 95%", "達到 99%", "達到 100%"], "not_reached": "60 次內\n未達成",
           "title": "AXI4 VIP 覆蓋率收斂：{n} 個可達 bin，{r} 次實驗的中位數與 25–75% 範圍",
           "font": "Noto Sans CJK TC"},
}


def style_axis(ax):
    ax.set_facecolor("white")
    for side in ("top", "right"):
        ax.spines[side].set_visible(False)
    for side in ("left", "bottom"):
        ax.spines[side].set_color(GRID)
        ax.spines[side].set_linewidth(1)
    ax.grid(axis="y", color=GRID, linewidth=1, linestyle="-")
    ax.set_axisbelow(True)
    ax.tick_params(colors=TEXT2, labelsize=9, length=0)


def main(lang: str = "en") -> Path:
    data = json.loads((HERE / "results" / "replay.json").read_text())
    meta, results = data["meta"], data["results"]
    L = LABELS[lang]
    plt.rcParams["font.family"] = L["font"]

    fig, (left, right) = plt.subplots(1, 2, figsize=(11, 4.4), dpi=160,
                                      gridspec_kw={"width_ratios": [1.15, 1]})
    fig.patch.set_facecolor("white")
    budget = meta["budget"]
    x = np.arange(1, budget + 1)
    for name, color in SERIES:
        curves = np.array(results[name]["curves"]) * 100
        med = np.median(curves, axis=0)
        lo, hi = np.percentile(curves, 25, axis=0), np.percentile(curves, 75, axis=0)
        left.fill_between(x, lo, hi, color=color, alpha=0.14, linewidth=0)
        left.plot(x, med, color=color, linewidth=2, solid_capstyle="round", label=L[name])

    style_axis(left)
    left.set_xlabel(L["x"], color=TEXT2, fontsize=9.5)
    left.set_ylabel(L["y_left"] + " (%)", color=TEXT2, fontsize=9.5)
    left.set_xlim(1, budget)
    left.set_ylim(50, 100.5)

    # right: simulations needed to reach each coverage target (censored at the budget)
    style_axis(right)
    targets = (0.95, 0.99, 1.0)
    offsets = np.linspace(-0.33, 0.27, len(SERIES))
    for (name, color), off in zip(SERIES, offsets):
        curves = np.array(results[name]["curves"])
        for g, t in enumerate(targets):
            reach = []
            for c in curves:
                idx = np.flatnonzero(c >= t - 1e-12)
                reach.append(idx[0] + 1 if len(idx) else budget + 1)
            reach = np.array(reach)
            med = np.median(reach)
            lo, hi = np.percentile(reach, 25), np.percentile(reach, 75)
            xpos = g + off
            if med > budget:
                right.plot(xpos, budget, marker="o", markersize=8, markerfacecolor="white",
                           markeredgecolor=color, markeredgewidth=2, zorder=3)
                right.annotate(L["not_reached"], xy=(xpos, budget), xytext=(0, 9), textcoords="offset points",
                               ha="center", va="bottom", fontsize=7.5, color=TEXT2)
                continue
            right.plot([xpos, xpos], [lo, min(hi, budget)], color=color, linewidth=2, solid_capstyle="round")
            right.plot(xpos, med, marker="o", markersize=8, color=color, markeredgecolor="white",
                       markeredgewidth=2, zorder=3)
            right.annotate(f"{med:g}", xy=(xpos, med), xytext=(7, 0), textcoords="offset points",
                           ha="left", va="center", fontsize=7.5, color=TEXT)
    right.set_xticks(range(len(targets)))
    right.set_xticklabels(L["targets"], fontsize=9.5, color=TEXT)
    right.set_xlim(-0.55, len(targets) - 0.45)
    right.set_ylim(0, budget + 12)
    right.set_yticks(range(0, budget + 1, 10))
    right.set_ylabel(L["y_right"], color=TEXT2, fontsize=9.5)

    handles, labels = left.get_legend_handles_labels()
    fig.legend(handles, labels, loc="upper center", ncol=4, frameon=False, fontsize=9.5,
               labelcolor=TEXT, bbox_to_anchor=(0.5, 0.93), handlelength=1.6)
    fig.suptitle(L["title"].format(n=meta["n_bins_reachable"], r=meta["reps"]),
                 x=0.012, y=0.995, ha="left", fontsize=11, color=TEXT)
    fig.tight_layout(rect=(0, 0, 0.985, 0.86))
    out = HERE / "results" / ("coverage_vs_sims.png" if lang == "en" else "coverage_vs_sims_zh.png")
    fig.savefig(out, facecolor="white")
    plt.close(fig)
    return out


if __name__ == "__main__":
    for lang in ("en", "zh"):
        print(main(lang))
