"""Run from a fresh checkout with Python 3 and the project Godot Double."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "artifacts/ties"
OBSERVED = OUT / "observed.json"
MARKER = "4.7.1.stable.double.custom_build.a13da4feb"
DONOR = "33b06f9658fe3373d18893ab2292471a13d61894"
PLAYTEST = "3b634cea35d5ed2ddf3a80952e9bcd0b1916d901"
MODULES = ("bake_contract_utils", "physics_r2_compiler", "physics_r2_material_law",
           "composition_r3_general_graph", "composition_r3_general_mechanics")


def check(condition, context):
    if not condition:
        raise ValueError(context)


def near(value, expected, tol=1e-6):
    check(math.isfinite(value) and abs(value - expected) <= tol, (value, expected, tol))


def verify(data):
    """Independent closed form for the uniaxial fixture in SI units."""
    check(data["rejected"] == {
        "area": "PHYSICS_R2_AREA_REQUIRED",
        "checksum": "PHYSICS_R2_CONSTRUCTION_INVALID",
        "unanchored": "R3_GENERAL_MECHANICAL_UNDERDETERMINED",
    }, data["rejected"])
    check(data["batch"]["composition"]["components"] ==
          [{"material_id": "material/steel", "mass_fraction": 1}], "material")
    check(data["batch"]["temperature_k"] == 293.15, "temperature")
    pending = {(areas, swap) for areas in [(100, 100), (100, 300), (300, 100)]
               for swap in [False, True]}
    for run in data["runs"]:
        a, b = run["areas_mm2"]
        swap = run["swapped"]
        pending.remove(((a, b), swap))
        fixture = run["input"]
        bonds = {e["bond_id"]: e for e in fixture["snapshot"]["bonds"]}
        parts = fixture["snapshot"]["parts"]
        check(len(parts) == 3 and len(bonds) == 2, "fixture size")
        for part in parts:
            fixed = part["part_id"] in fixture["supports"]
            check(part["metadata"]["physics_r2_anchor"] == fixed and part["mass_kg"] == 1
                  and part["local_position_m"] == [0, int(fixed), 0], "boundary conditions")
        order = [1, 0] if swap else [0, 1]
        check(fixture["ids"] == [f"bond/ties/{i}" for i in order], "bond order")
        check(fixture["supports"] == [f"part/ties/{i}" for i in order], "support order")
        for index, name in enumerate(fixture["ids"]):
            bond = bonds[name]
            near(bond["metadata"]["area_m2"], (a, b)[index] * 1e-6, 1e-15)
            check(bond["strength_n"] == (2000, 650)[index], "capacity")
            check(bond["part_a_id"] == fixture["supports"][index] and
                  bond["part_b_id"] == "part/ties/crosshead", "topology")
        samples = run["samples"]
        check(len(samples) == 3, "sample count")
        for row, external in zip(samples, [0, 1000, 990.19]):
            total = external + 9.81
            near(row["external_n"], external)
            near(row["gravity_m_s2"], 9.81)
            near(row["applied_n"], total)
            near(row["reaction_n"], total)
            check(row["construction_state"] == "STABLE", row)
            near(sum(row["fabric_n"]), total)
            expected = [total * ratio / (a + b) for ratio in (a, b)]
            for i in (0, 1):
                near(row["construction_n"][i], total / 2)
                near(row["fabric_n"][i], expected[i])
            displacement = total / (200e9 * (a + b) * 1e-6)
            near(row["displacement_m"], displacement, 1e-12)
            near(row["energy_j"], total * displacement / 2, 1e-10)
            decision = "FAILURE_PROPOSAL" if expected[1] > 650 else "SAFE"
            check(row["decisions"] == ["SAFE", decision], row)
        for i in (0, 1):
            near(samples[1]["construction_n"][i] - samples[0]["construction_n"][i], 500)
            near(samples[1]["fabric_n"][i] - samples[0]["fabric_n"][i],
                 1000 * (a, b)[i] / (a + b))
    check(not pending, pending)


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def run(binary, label, *args):
    log = OUT / (label + ".log")
    proc = subprocess.run([binary, "--headless", "--path", str(ROOT), "--log-file",
                           str(log), *args], cwd=ROOT, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, timeout=600)
    (OUT / (label + ".out")).write_bytes(proc.stdout)
    text = proc.stdout.decode("utf-8", "replace") + log.read_text(encoding="utf-8")
    check(proc.returncode == 0 and MARKER in text and
          not any(s in text for s in ("ERROR:", "FATAL:", "SCRIPT ERROR", "Parse Error")),
          f"{label} failed, see {log}")
    print(label, "OK", flush=True)
    return proc.stdout


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", default=os.environ.get("GODOT_BIN"))
    parser.add_argument("--verify", type=Path, help="Validate a previously captured observation only")
    args = parser.parse_args()
    if args.verify:
        verify(json.loads(args.verify.read_bytes()))
        print("TWO_TIES_ORACLE_PASS")
        return
    check(args.godot, "Set GODOT_BIN or --godot")
    OUT.mkdir(parents=True, exist_ok=True)
    check(not git("status", "--porcelain", "--untracked-files=no"), "tracked changes")
    sources = {}
    for module in MODULES:
        path = f"scripts/research/fabric_bake0/fabric_{module}_v1.gd"
        sources[path] = git("rev-parse", f"HEAD:{path}")
        check(sources[path] == git("rev-parse", f"{DONOR}:{path}"), path)
    check(not git("diff", "--name-only", PLAYTEST, "HEAD", "--",
                  "scripts/construction/structural", "scripts/construction/contracts",
                  "scripts/simulation/matter/contracts"), "Playtest contracts differ")
    manifest = {"head": git("rev-parse", "HEAD"), "tree": git("rev-parse", "HEAD^{tree}"),
                "donor": DONOR, "blobs": sources, "playtest": PLAYTEST, "engine": MARKER,
                "binary_sha256": hashlib.sha256(Path(args.godot).read_bytes()).hexdigest()}
    run(args.godot, "import", "--import")
    for suite in ("contracts", "integration"):
        output = run(args.godot, "c14_" + suite, "--script",
                     f"res://tests/construction/test_c14_structural_integrity_{suite}.gd")
        check(f"C14 structural integrity {suite}: PASS".encode() in output, suite)
    hashes = []
    for trial in (1, 2):
        OBSERVED.unlink(missing_ok=True)
        output = run(args.godot, f"measure{trial}", "--script",
                     "res://tests/research/fabric_two_ties/compare.gd")
        check(b"TWO_TIES_MEASURED" in output, "missing measurement marker")
        raw = OBSERVED.read_bytes()
        verify(json.loads(raw))
        hashes.append(hashlib.sha256(raw).hexdigest())
    check(hashes[0] == hashes[1], "replay mismatch")
    check(not git("status", "--porcelain", "--untracked-files=no"), "tracked changes after run")
    manifest.update({"replay_sha256": hashes, "c14": ["contracts", "integration"],
                     "measurements_per_run": 18, "rejections_per_run": 3})
    (OUT / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print("TWO_TIES_PASS", hashes[0])


if __name__ == "__main__":
    main()
