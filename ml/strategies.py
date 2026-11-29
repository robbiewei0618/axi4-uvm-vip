"""Strategies that choose the next test configuration (arm) to simulate.

Every strategy sees the same thing a verification engineer sees after each
run: which coverage bins that run hit. It then picks the next arm.

  DefaultRandom   keep running the default random test with new seeds
  RandomKnobs     pick a knob setting uniformly at random every run
  UCB             UCB1 bandit over the arms; reward = bins newly covered
  LearnedTS       per-bin hit model + Thompson sampling (the method studied here)

LearnedTS keeps, for every coverage bin, a Bayesian logistic regression
P(bin is hit in one run | knob levels). Before each run it draws one
plausible model per bin from the posterior and picks the arm with the most
expected *new* bins: sum over still-uncovered bins of P(hit | arm).
Because the inputs are knob levels (one-hot), what it learns from one arm
transfers to every arm that shares those levels.
"""
from __future__ import annotations

import math

import numpy as np


class Strategy:
    name = "base"

    def __init__(self, arm_features: np.ndarray, default_index: int, rng: np.random.Generator):
        self.X = arm_features                 # (arms, features) without bias
        self.default_index = default_index
        self.rng = rng

    def choose(self, covered: np.ndarray) -> int:
        raise NotImplementedError

    def update(self, arm: int, hit: np.ndarray, new: int) -> None:
        pass


class DefaultRandom(Strategy):
    name = "default random"

    def choose(self, covered):
        return self.default_index


class RandomKnobs(Strategy):
    name = "random knobs"

    def choose(self, covered):
        grid = [i for i in range(len(self.X)) if i != self.default_index]
        return int(self.rng.choice(grid))


class UCB(Strategy):
    """UCB1 with reward = newly covered bins / number of bins."""
    name = "UCB bandit"

    def __init__(self, *a, n_bins: int, c: float = 0.5, **k):
        super().__init__(*a, **k)
        self.n_bins = n_bins
        self.c = c
        self.count = np.zeros(len(self.X))
        self.total = np.zeros(len(self.X))
        self.t = 0

    def choose(self, covered):
        self.t += 1
        untried = np.flatnonzero(self.count == 0)
        if len(untried):
            return int(self.rng.choice(untried))
        mean = self.total / self.count
        bonus = self.c * np.sqrt(2 * math.log(self.t) / self.count)
        return int(np.argmax(mean + bonus))

    def update(self, arm, hit, new):
        self.count[arm] += 1
        self.total[arm] += new / self.n_bins


class LearnedTS(Strategy):
    """Per-bin Bayesian logistic regression on knob levels + Thompson sampling."""
    name = "learned model (ours)"

    def __init__(self, *a, n_bins: int, prior_var: float = 4.0, warmup: int = 3, **k):
        super().__init__(*a, **k)
        self.A = np.hstack([np.ones((len(self.X), 1)), self.X])   # add bias column
        self.n_bins = n_bins
        self.prior_var = prior_var
        self.warmup = warmup
        self.rows: list[int] = []                 # arms simulated so far
        self.hits: list[np.ndarray] = []          # (bins,) bool per run
        self.mu = np.zeros((n_bins, self.A.shape[1]))
        self.cov = np.tile(np.eye(self.A.shape[1]) * prior_var, (n_bins, 1, 1))

    # ---- model fit: Laplace approximation, batched over bins ----
    def _fit(self, bins: np.ndarray) -> None:
        Xn = self.A[self.rows]                                  # (n, d)
        Y = np.array(self.hits, dtype=float)[:, bins]           # (n, B)
        d = Xn.shape[1]
        W = self.mu[bins].copy()                                # warm start (B, d)
        prior_prec = np.eye(d) / self.prior_var
        for _ in range(15):
            P = 1.0 / (1.0 + np.exp(-(Xn @ W.T)))               # (n, B)
            grad = (Xn.T @ (Y - P)).T - W / self.prior_var      # (B, d)
            S = P * (1.0 - P)                                   # (n, B)
            H = np.einsum("ni,nb,nj->bij", Xn, S, Xn) + prior_prec
            step = np.linalg.solve(H, grad[..., None])[..., 0]
            W += step
            if np.max(np.abs(step)) < 1e-4:
                break
        P = 1.0 / (1.0 + np.exp(-(Xn @ W.T)))
        S = P * (1.0 - P)
        H = np.einsum("ni,nb,nj->bij", Xn, S, Xn) + prior_prec
        self.mu[bins] = W
        self.cov[bins] = np.linalg.inv(H)

    def choose(self, covered):
        if len(self.rows) < self.warmup:
            # start like a real project: the default test first, then a random setting
            return self.default_index if not self.rows else int(self.rng.integers(len(self.X)))
        open_bins = np.flatnonzero(~covered)
        if len(open_bins) == 0:
            return int(self.rng.integers(len(self.X)))
        self._fit(open_bins)
        L = np.linalg.cholesky(self.cov[open_bins] + 1e-9 * np.eye(self.A.shape[1]))
        z = self.rng.standard_normal((len(open_bins), self.A.shape[1], 1))
        W = self.mu[open_bins] + (L @ z)[..., 0]                # one posterior draw per bin
        P = 1.0 / (1.0 + np.exp(-(self.A @ W.T)))               # (arms, open bins)
        return int(np.argmax(P.sum(axis=1)))

    def update(self, arm, hit, new):
        self.rows.append(arm)
        self.hits.append(hit.copy())

    def explain(self, bin_index: int, feature_names: list[str], top: int = 3) -> list[tuple[str, float]]:
        """Knob levels with the largest learned weight for one bin."""
        self._fit(np.array([bin_index]))
        w = self.mu[bin_index][1:]
        order = np.argsort(-w)[:top]
        return [(feature_names[i], float(w[i])) for i in order]
