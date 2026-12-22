"""Audit the Earth FABRIC import, preview or stage an upstream 3-way update."""
import argparse
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
LOCK = Path(__file__).with_name("earth_fabric_sources.json")
# Earth keeps CCD for shafts and confines part indices to their owner.
LOCAL = {"scripts/research/fabric_planet/" + name for name in ("house.gd", "falling_section.gd")}


def git(*args, data=None):
    return subprocess.run(["git", *args], cwd=ROOT, input=data, stdout=subprocess.PIPE, check=True).stdout


def entries(ref, paths):
    return {name: meta.split()[2] for line in git("ls-tree", "-r", ref, "--", *paths).decode().splitlines()
            for meta, name in [line.split("\t", 1)]}


def main():
    sources = json.loads(LOCK.read_text(encoding="utf-8-sig"))
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", choices=sources, default="unified")
    parser.add_argument("--to", help="locally available descendant ref or SHA")
    parser.add_argument("--apply", action="store_true", help="stage a reviewed update in a clean checkout")
    args = parser.parse_args()
    paths = [path for item in sources.values() for path in item["paths"]]
    expected = {}
    for item in sources.values():
        current = entries(item["commit"], item["paths"])
        conflicts = [k for k in current.keys() & expected.keys() if current[k] != expected[k]]
        if conflicts:
            raise SystemExit(f"Overlapping upstream versions: {conflicts}")
        expected.update(current)
    actual = entries("HEAD", paths)
    drift = sorted(k for k in expected.keys() | actual.keys() if expected.get(k) != actual.get(k))
    if set(drift) - LOCAL or not LOCAL <= actual.keys() or not LOCAL <= expected.keys():
        raise SystemExit(f"Unreviewed differences: {drift}")
    if git("status", "--porcelain", "-uno", "--", *paths, LOCK.relative_to(ROOT).as_posix()):
        raise SystemExit("Local changes to imported files or lock")
    print(f"{len(expected)} source files, Earth overrides: {drift}")
    if not args.to:
        if args.apply:
            parser.error("--apply requires --to")
        return
    item = sources[args.source]
    old = item["commit"]
    new = git("rev-parse", "--verify", "--end-of-options", args.to + "^{commit}").decode().strip()
    git("merge-base", "--is-ancestor", old, new)
    opts = (old, new, "--", *item["paths"])
    print(git("diff", "--stat", *opts).decode())
    if not args.apply or old == new:
        return
    if git("status", "--porcelain", "-uno"):
        raise SystemExit("Commit or isolate local changes first")
    patch = git("diff", "--binary", "--full-index", "--no-renames", *opts)
    if patch:
        git("apply", "--3way", "--check", "--index", data=patch)
        git("apply", "--3way", "--index", data=patch)
    item["commit"] = new
    LOCK.write_text(json.dumps(sources, indent=2) + "\n", encoding="utf8")
    git("add", "--", LOCK.relative_to(ROOT).as_posix())
    print("Staged. Inspect the diff, run FABRIC and Earth tests, then commit.")


if __name__ == "__main__":
    main()
