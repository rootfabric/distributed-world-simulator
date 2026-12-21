"""One optional worker. Decisions use only measured frames and monotonic time."""
from dataclasses import dataclass
from math import ceil
from statistics import median

from .world import WEST


@dataclass(frozen=True)
class Policy:
    high_s: float = 5.0
    low_s: float = 60.0
    cooldown_s: float = 120.0
    sample_s: float = 1.0
    high: float = 0.80
    low: float = 0.55
    min_gain: float = 0.15

    @classmethod
    def fast(cls):
        return cls(high_s=1.5, low_s=2.5, cooldown_s=4.0, sample_s=0.25)


def p95(values):
    values = sorted(values)
    return values[ceil(0.95 * len(values)) - 1]


def neighbours(key):
    x, y = map(int, key.split("-"))
    return {f"{x+i}-{y+j}" for i, j in ((1, 0), (0, 1), (-1, 0), (0, -1))} & WEST


def choose(rows, budget):
    """Grow a connected patch from the busiest cell. Score paired samples."""
    costs = {k: median(row["cells_us"][k] for row in rows) for k in WEST}
    best = None
    patch = []
    frontier = set(WEST)
    moved = [0] * len(rows)
    while frontier and len(patch) < len(WEST) - 1:
        key = min(frontier, key=lambda k: (-costs[k], k))
        patch.append(key)
        # A small explicit allowance for an extra worker and cross-cut edges.
        boundary = sum(len(neighbours(k).difference(patch)) for k in patch)
        overhead = budget * (0.02 + 0.003 * boundary)
        predicted = []
        for i, row in enumerate(rows):
            moved[i] += row["cells_us"][key]
            work = row["work_us"]
            predicted.append(max(work["A"] - moved[i] + overhead, moved[i] + overhead, work["B"]))
        score = (p95(predicted), len(patch), sorted(patch))
        if best is None or score < best:
            best = score
        if median(moved) >= median(r["work_us"]["A"] for r in rows) / 2:
            break
        if len(patch) == 1:
            frontier.clear()
        frontier.update(neighbours(key))
        frontier.difference_update(patch)
    return best[2], best[0]


class Placement:
    def __init__(self, hz, policy):
        self.budget = 1_000_000 / hz
        self.policy = policy
        self.ready_at = 0.0
        self.reset()

    def reset(self):
        self.since = None
        self.last = None
        self.frames = []
        self.streak = 0.0
        self.history = []
        self.status = {"reason": "sampling"}

    def settled(self, now, committed):
        self.reset()
        self.ready_at = now + (self.policy.cooldown_s if committed else self.policy.high_s)

    def observe(self, now, row, available=True):
        """Return a decision once per complete sample window, only on stable topology."""
        if self.last is not None and now - self.last > max(self.policy.sample_s, 3 * self.budget / 1e6):
            # Missing telemetry cannot count as sustained overload or spare capacity.
            self.reset()
        self.last = now
        if self.since is None:
            self.since = now
        self.frames.append(row)
        policy = self.policy
        elapsed = now - self.since
        if elapsed < policy.sample_s or len(self.frames) < 3:
            return None
        rows, self.frames, self.since = self.frames, [], now
        split = row["phase"] == "AB"
        work = [r["work_us"]["A"] + r["work_us"].get("C", 0) for r in rows]
        other = [max(0, r["ack_ms"] * 1000 - max(r["work_us"].values())) for r in rows]
        load = p95(work) / self.budget
        gateway = p95(other) / self.budget
        # No pressure streak from a single outlier or a stalled process.
        if split:
            qualifying = load > policy.high and median(work) > self.budget * policy.high
        else:
            qualifying = load < policy.low and p95(
                max(us, r["work_us"]["B"]) + overhead
                for us, r, overhead in zip(work, rows, other)
            ) <= self.budget
        if not qualifying:
            self.streak = 0.0
            self.history.clear()
        else:
            self.streak += elapsed
            if split:
                self.history.extend(rows)
                self.history = self.history[-max(3, round(policy.high_s * 1_000_000 / self.budget)):]
        wait = max(0.0, self.ready_at - now)
        info = dict(load_pct=round(load * 100, 1), gateway_pct=round(gateway * 100, 1),
                    sustained_s=round(self.streak, 2), cooldown_s=round(wait, 2))
        action = ""
        if not qualifying:
            reason = "normal" if split else "keep_c"
        elif self.streak < (policy.high_s if split else policy.low_s):
            reason = "heating" if split else "cooling"
        elif wait:
            reason = "cooldown"
        elif not split:
            reason = action = "merge"
        elif not available:
            reason = "capacity"
        elif gateway >= policy.high:
            reason = "gateway"
        else:
            cells, predicted = choose(self.history, self.budget)
            before = p95(r["work_us"]["A"] for r in self.history)
            gain = 1.0 - predicted / before
            info.update(cells=cells, gain_pct=round(100 * gain, 1))
            if gain < policy.min_gain:
                reason = "no_gain"
            else:
                reason = action = "split"
        self.status = dict(info, reason=reason, action=action)
        return self.status

    def still_needed(self, split, keys, rows):
        """Re-check live cells before CAS. Shadow replay is excluded from cost."""
        recent = rows[-3:]
        work = [sum(r["cells_us"][k] for k in WEST) for r in recent]
        if split:
            share = [sum(r["cells_us"][k] for k in keys) / max(1, us)
                     for r, us in zip(recent, work)]
            return (median(work) >= self.budget * self.policy.high and
                    self.policy.min_gain <= median(share) <= 1 - self.policy.min_gain)
        return median(work) < self.budget * self.policy.low
