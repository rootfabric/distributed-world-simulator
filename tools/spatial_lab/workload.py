"""Reproducible changes to simulation effort, independent of placement."""
from math import ceil


def configure(args, policy):
    if args.scenario is None:
        args.scenario = "wave" if args.mode == "auto" else "idle"
    if args.hold is None:
        args.hold = ceil((policy.high_s + 4) * args.hz) if args.mode == "auto" else 180
    hot = args.hold
    if args.scenario == "spike":
        hot = max(1, int(policy.high_s * args.hz / 5))
    # Time is simulated by the workload only. The policy uses the real clock.
    tail = ceil((max(policy.low_s, policy.cooldown_s) + 3) * args.hz)
    if args.scenario in ("idle", "spike"):
        tail = ceil((policy.high_s + 2) * args.hz)
    args.hot_ticks = hot
    args.period = args.pre + hot + tail
    if args.ticks is None:
        args.ticks = args.cycles * args.period if args.mode == "auto" else 300


def active(args, tick, live):
    if args.scenario == "live":
        return live
    offset = (tick - 1) % args.period
    return (args.scenario in ("wave", "spike") and tick <= args.cycles * args.period
            and args.pre <= offset < args.pre + args.hot_ticks)
