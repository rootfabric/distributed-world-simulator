"""Cross-check every handoff against both workers and both clients."""
import math
from pathlib import Path
import re
import sys

PLAYERS = ("P1", "P2")


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def audit(logs):
    events = [(p, dest, int(epoch), int(seq), int(ms))
              for p, dest, epoch, seq, ms in re.findall(
                  r"^PIVOT (P.) (.) (\d+) (\d+) (\d+)$", logs["gateway"], re.M)]
    require(events and all(p in PLAYERS for p,*_ in events), "missing or unknown actor")
    expected = {}
    for p, start in zip(PLAYERS, "AB"):
        owner, prev, n = start, 0, 1
        expected[p] = []
        for actor, dest, epoch, seq, ms in events:
            if actor != p:
                continue
            require(dest in "AB" and dest != owner and epoch == n+1 and seq > prev, (p, epoch))
            expected[p].append((dest, epoch, seq))
            owner, prev, n = dest, seq, epoch
    for server in "AB":
        for phase in ("FREEZE", "ACTIVE"):
            active = phase == "ACTIVE"
            actual = re.findall(rf"^{phase} (P.) (\d+) (\d+)$", logs[server], re.M)
            target = [(p, str(e if active else e-1), str(s)) for p, d, e, s, _ in events
                      if (d == server) == active]
            require(sorted(actual) == sorted(target), (server, phase))
    gaps = {}
    positions = {}
    for c in PLAYERS:
        for p, start in zip(PLAYERS, "AB"):
            seen = re.findall(rf"^SEEN {p} (.) (\d+) (\d+) \(([^,]+), ([^)]+)\)$", logs[c], re.M)
            require([(d, int(e), int(s)) for d, e, s, x, z in seen] ==
                    [(start, 1, 0)] + expected[p], (c, p, "route mismatch"))
            for d, e, s, x, z in seen:
                pos = float(x), float(z)
                require(all(map(math.isfinite, pos)) and (0 <= pos[0] <= 100) == (d == "B"),
                        (c, p, e, "zone"))
                require(positions.setdefault((p, int(e)), pos) == pos, (p, e, "divergence"))
            samples = re.findall(rf"^GAP {p} (\d+) (\d+)$", logs[c], re.M)
            require([int(e) for e, t in samples] == [e for d, e, s in expected[p]], (c, p, "gaps"))
            for e, t in samples:
                gaps.setdefault((p, int(e)), []).append(int(t))
    return events, gaps, positions


def stats(values):
    values = sorted(values)
    return {"p50": values[len(values)//2], "p99": values[math.ceil(len(values)*.99)-1],
            "max": max(values)}


def check_scenario(logs, scenario, graphical):
    require(not any("DUO_FAIL" in log or "ERROR:" in log for log in logs.values()), "runtime errors")
    events, gaps, positions = audit(logs)
    probe = scenario == "probe"
    final = 13 if probe else 17
    for server, injection in zip("AB", ("step 3", "warm 5")):
        require(re.findall(r"^DELAY (.*)$", logs[server], re.M) == ([injection] if probe else []),
                (server, "unexpected delay profile"))
    for c in PLAYERS:
        require(sum(p == c for p, *_ in events) == final-1, (c, "crossing count"))
        for marker in ("FINISH", "PRESENT"):
            require(len(re.findall(rf"^{marker} ", logs[c], re.M)) == 1, (c, marker, "count"))
        finish = re.search(rf"^FINISH {c} {final} (\d+) \(([^,]+), ([^)]+)\)$", logs[c], re.M)
        require(finish and int(finish[1]) >= max(s for p,d,e,s,t in events if p == c)+45,
                (c, "post-crossing progress"))
        end = float(finish[2]), float(finish[3])
        require(math.dist(positions[c, final], end) <= .45 and (0 <= end[0] <= 100) == (c == "P2"),
                (c, "invalid stopping position"))
        if graphical:
            for actor in PLAYERS:
                require(re.search(rf"^MODEL {actor} QUATERNIUS_(RETARGET|EMBEDDED)$", logs[c], re.M),
                        (c, actor, "model"))
            require("MISSED_VISUAL" not in logs[c], (c, "missed visual transition"))
            visual = re.findall(r"^VISUAL (P.) (\d+) (\d+)$", logs[c], re.M)
            require(sorted((p, int(e)) for p,e,t in visual) == sorted(gaps), (c, "model missed seam"))
            sample = re.search(r"^PRESENT (\d+) ([\d.]+) (\d+) ([\d.]+)$", logs[c], re.M)
            require(sample, (c, "missing presentation telemetry"))
            frame, jump, near_frame, near_jump = map(float, sample.groups())
            require(0 < near_frame <= frame and 0 < near_jump <= jump, (c, "invalid sample"))
            require(near_frame <= 150 and near_jump <= .675 and all(int(t) <= 150 for p,e,t in visual),
                    (c, "visual stall", sample[0]))
            print(c, sample[0],
                  "visual_lag_ms", stats(int(t) for p,e,t in visual))
        if probe:
            for e in (4, 6):
                peer = re.search(rf"^PEER_PROGRESS {e} (\d+)$", logs[c], re.M)
                require(peer and int(peer[1]) >= 4, (c, e, "other player blocked"))
    for p, d, e, s, t in events:
        x, z = positions[p, e]
        far = not probe and (e in ((15, 16) if p == "P1" else (14, 15)))
        require(abs(x - (100 if far else 0)) <= .151, (p, e, "wrong boundary"))
        if e <= 13:
            require((z - positions[p, e-1][1]) * (1 if p == "P1" else -1) > 0,
                    (p, e, "lost diagonal motion"))
        elif e == 14:
            dz = (z - positions[p, 13][1]) * (1 if p == "P1" else -1)
            require(0 <= dz <= .15, (p, e, "turn drift"))
        else:
            require(abs(z - positions[p, 14][1]) < 1e-6, (p, e, "transverse drift"))
        step = re.search(rf"^STEP_MS {p} {e} (\d+)$", logs["gateway"], re.M)
        require(step, (p, e, "missing step time"))
        delayed = probe and p == "P1" and e in (4, 6)
        if delayed:
            print(p, e, "step_ms", step[1], "pivot_ms", t, "client_gaps_ms", gaps[p,e])
            require((int(step[1]) >= 200) == (e == 4), (p, e, "delay at wrong stage"))
        require(min(gaps[p,e]) >= 200 if delayed else max(gaps[p,e]) <= 150, (p,e,gaps[p,e]))
        require(t >= 200 if delayed and e == 6 else t <= 100, (p,e,t))
    print("crossings", len(events), "pivot_ms", stats(e[-1] for e in events),
          "client_gap_ms", stats(max(v) for v in gaps.values()))


if __name__ == "__main__":
    logs = {f.stem: f.read_text(encoding="utf8") for f in Path(sys.argv[1]).glob("*.log")}
    events, gaps, _ = audit(logs)
    print("crossings", len(events), "pivot_ms", stats(e[-1] for e in events))
    print("client_gap_ms", stats(max(v) for v in gaps.values()),
          "over_150_ms", sum(max(v) > 150 for v in gaps.values()))
    errors = [line for log in logs.values() for line in log.splitlines()
              if "DUO_FAIL" in line or "ERROR:" in line]
    print("terminal errors", errors)
    if errors or any(max(v) > 150 for v in gaps.values()) or any(e[-1] > 100 for e in events):
        sys.exit("DUO_AUDIT_FAIL")
