"""Launch an isolated local Playtest R1 spatial transfer experiment."""
import argparse
import json
import os
from pathlib import Path
import shutil
import time

from tools.spatial_lab.directory import require
from tools.spatial_lab.lab import Lab
from tools.spatial_lab.report import report
from tools.spatial_lab.placement import Policy
from tools.spatial_lab.workload import configure


def engine_path(binary):
    """Launch the real Windows engine so the authenticated PID is the child we own."""
    path = Path(binary)
    wrapper = ".console.exe"
    if path.name.lower().startswith("godot") and path.name.lower().endswith(wrapper):
        engine = path.with_name(path.name[:-len(wrapper)] + ".exe")
        if not engine.is_file():
            raise FileNotFoundError(f"Godot console wrapper requires its engine at {engine}")
        return str(engine)
    return binary


def parse(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default=os.getenv("GODOT_BIN") or shutil.which("godot") or
                        r"C:\Godot\godot\bin\godot.windows.editor.double.x86_64.exe")
    parser.add_argument("--mode", choices=["dynamic", "baseline", "static", "manual", "auto"], default="baseline",
                        help="Keep A+B by default. Select dynamic for timed C or auto for load-based C")
    parser.add_argument("--graphics", action="store_true", help="Two visible Godot clients")
    parser.add_argument("--compare", action="store_true", help="Replay identical inputs on A+B and static A+B+C")
    parser.add_argument("--scenario", choices=["wave", "spike", "idle", "live"],
                        help="Ore processing demand. Auto defaults to a sustained wave")
    parser.add_argument("--substeps", type=int, default=60, help="Steps per hot ore particle during demand")
    parser.add_argument("--fast", action="store_true", help="Short experimental pressure and cooldown windows")
    parser.add_argument("--max-servers", type=int, choices=[2, 3])
    parser.add_argument("--items", type=int, default=10000, help="Total moving ore particles")
    parser.add_argument("--cells", default="2-1,2-2,3-1,3-2", help="Connected western cells x-y,x-y,...")
    parser.add_argument("--fault", choices=["before", "after"], default="")
    parser.add_argument("--cycles", type=int, default=1)
    parser.add_argument("--batch", type=int, default=1, help="Max cells to stage per tick")
    parser.add_argument("--radius", type=int, default=600, help="Player observation radius")
    parser.add_argument("--hz", type=int, default=30)
    parser.add_argument("--pre", type=int, default=45, help="A+B ticks before each launch and after last return")
    parser.add_argument("--hold", type=int, help="High-demand ticks in auto, otherwise ABC duration")
    parser.add_argument("--ticks", type=int, help="Run length for auto and fixed topologies")
    args = parser.parse_args(argv)
    if args.max_servers is None:
        args.max_servers = 2 if args.mode == "baseline" else 3
    args.policy = Policy.fast() if args.fast else Policy()
    configure(args, args.policy)
    if args.mode not in ("auto", "dynamic") and (args.fault or args.compare):
        parser.error("--fault and --compare require --mode dynamic or auto")
    if args.scenario == "live" and not (args.mode == "auto" and args.graphics):
        parser.error("Live load control requires --mode auto --graphics")
    if not 1 <= args.substeps <= 256:
        parser.error("--substeps must be in the range 1..256")
    if args.mode == "baseline" and args.max_servers != 2:
        parser.error("Baseline runs A+B only. Select an explicit --mode to enable C")
    if args.mode not in ("auto", "baseline") and args.max_servers != 3:
        parser.error("This mode requires capacity for C")
    if args.compare and args.max_servers == 2:
        parser.error("Comparison against static ABC requires capacity for C")
    if args.mode == "manual" and not args.graphics:
        parser.error("Manual mode requires --graphics")
    if args.compare and args.graphics:
        parser.error("Comparison uses the deterministic console clients")
    if not 1 <= args.items <= 100000 or not 1 <= args.hz <= 120 or args.radius < 0:
        parser.error("Invalid item count, frequency or radius")
    if min(args.pre, args.hold, args.cycles, args.ticks, args.batch) <= 0:
        parser.error("Durations, cycle count and batch must be positive")
    if not Path(args.godot).is_file():
        parser.error("Set GODOT_BIN to the project's double-precision Godot executable")
    try:
        args.godot = engine_path(args.godot)
    except FileNotFoundError as exc:
        parser.error(str(exc))
    return args


def run(args, root):
    folder = root / args.mode
    folder.mkdir(parents=True)
    print(folder, flush=True)
    lab = Lab(args, folder)
    try:
        digest = lab.run()
    finally:
        lab.close()
    for log in folder.glob("*.log"):
        text = log.read_text(encoding="utf-8", errors="replace")
        require("ERROR:" not in text and "SCRIPT ERROR" not in text, f"ENGINE_ERROR {log}")
    summary = report(lab, digest)
    if args.mode == "auto":
        print("AUTO_RESULT", summary["final_phase"], "completed_cycles", lab.cycles,
              "transfers", len(lab.moves), "applied_commands", summary["receipt_count"])
    print("SPATIAL_RUN_OK", args.mode, summary["tick_count"], summary["balance"], flush=True)
    return summary


def main():
    args = parse()
    root = Path(__file__).resolve().parent / "artifacts" / "dynamic" / str(time.time_ns())
    result = run(args, root)
    records = {args.mode: result}
    if args.compare:
        for mode in ("baseline", "static"):
            other = argparse.Namespace(**vars(args))
            other.mode, other.ticks, other.fault = mode, result["tick_count"], ""
            if mode == "static" and result["transitions"]:
                other.static_cells = result["transitions"][0]["cells"]
            records[mode] = run(other, root)
            for field in ("initial", "state_excluding_epochs", "balance", "receipt_count", "receipts_sha256"):
                require(records[mode][field] == result[field], f"COMPARISON_MISMATCH {mode} {field}")
    (root / "summary.json").write_text(json.dumps(records, indent=2), encoding="utf-8")
    print("SPATIAL_LAB_OK", root, flush=True)


if __name__ == "__main__":
    main()
