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


def parse():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default=os.getenv("GODOT_BIN") or shutil.which("godot") or
                        r"C:\Godot\godot\bin\godot.windows.editor.double.x86_64.exe")
    parser.add_argument("--mode", choices=["dynamic", "baseline", "static", "manual"], default="dynamic")
    parser.add_argument("--graphics", action="store_true", help="Two visible Godot clients")
    parser.add_argument("--compare", action="store_true", help="Replay identical inputs on A+B and static A+B+C")
    parser.add_argument("--items", type=int, default=10000, help="Total moving ore particles")
    parser.add_argument("--cells", default="2-1,2-2,3-1,3-2", help="Connected western cells x-y,x-y,...")
    parser.add_argument("--fault", choices=["before", "after"], default="")
    parser.add_argument("--cycles", type=int, default=1)
    parser.add_argument("--batch", type=int, default=1, help="Max cells to stage per tick")
    parser.add_argument("--radius", type=int, default=600, help="Player observation radius")
    parser.add_argument("--hz", type=int, default=30)
    parser.add_argument("--pre", type=int, default=45, help="A+B ticks before each launch and after last return")
    parser.add_argument("--hold", type=int, default=180, help="A+B+C ticks before return")
    parser.add_argument("--ticks", type=int, default=300, help="Fixed topology duration")
    args = parser.parse_args()
    if args.mode != "dynamic" and (args.fault or args.compare):
        parser.error("--fault and --compare require --mode dynamic")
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
            records[mode] = run(other, root)
            for field in ("initial", "state_excluding_epochs", "balance", "receipt_count"):
                require(records[mode][field] == result[field], f"COMPARISON_MISMATCH {mode} {field}")
    (root / "summary.json").write_text(json.dumps(records, indent=2), encoding="utf-8")
    print("SPATIAL_LAB_OK", root, flush=True)


if __name__ == "__main__":
    main()
