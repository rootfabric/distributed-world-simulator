"""Portable, machine-readable measurements and a replay of the load map."""
from dataclasses import asdict
from math import ceil
from pathlib import Path
from statistics import mean

from .directory import encode


def stats(samples):
    values = sorted(samples)
    return {**{f"p{q}": values[ceil(len(values) * q / 100) - 1] for q in (50, 95, 99)},
            "max": values[-1], "mean": round(mean(values), 3)}


def phase_stats(rows, hz):
    return dict(ticks=len(rows), over_budget=sum(r["frame_ms"] > 1000 / hz for r in rows),
                tick_ms=stats(r["frame_ms"] for r in rows),
                input_to_commit_ms=stats(r["ack_ms"] for r in rows),
                slowest_worker_us=stats(max(r["work_us"].values()) for r in rows),
                total_worker_us=stats(sum(r["work_us"].values()) for r in rows),
                area_us=stats(r["selected_us"] for r in rows),
                workers_us={k: stats(r["work_us"][k] for r in rows if k in r["work_us"])
                            for k in ("A", "B", "C") if any(k in r["work_us"] for r in rows)})


def report(lab, final_hash):
    summary = dict(mode=lab.args.mode, fault=lab.args.fault, build=lab.build, graphics=lab.args.graphics,
                   hz=lab.args.hz, selected=lab.keys, tick_count=lab.tick, initial=lab.initial_digest,
                   state_excluding_epochs=final_hash, receipts_sha256=lab.receipt_digest,
                   balance=lab.balance, transitions=lab.moves,
                   events=[e for e in lab.history if e["event"] != "commit"],
                   walks=dict(lab.transfers), receipt_count=lab.tick * 2,
                   peak_ghosts=max(sum(r["projections"].values()) for r in lab.frames),
                   phases={phase: phase_stats([r for r in lab.frames if r["phase"] == phase], lab.args.hz)
                           for phase in sorted({r["phase"] for r in lab.frames})})
    summary.update(scenario=lab.args.scenario, ore_cells=lab.hotspot, substeps=lab.args.substeps,
                   max_servers=lab.args.max_servers, final_phase=lab.phase,
                   policy=asdict(lab.args.policy) if lab.placement else None)
    if lab.args.scenario != "idle":
        summary["demand"] = {}
        for phase in ("AB", "ABC"):
            for active in (True, False):
                rows = [r for r in lab.frames if r["phase"] == phase and r["hot"] == active]
                if rows:
                    summary["demand"][phase + ("_hot" if active else "_cold")] = phase_stats(rows, lab.args.hz)
    (lab.folder / "result.json").write_text(encode(summary), encoding="utf-8")
    template = Path(__file__).with_name("report.html").read_text(encoding="utf-8")
    data = encode(dict(run=summary, frames=lab.frames)).replace("<", "\\u003c")
    (lab.folder / "report.html").write_text(template.replace("__DATA__", data), encoding="utf-8")
    return summary
