"""Run transport, SM1 and Planet Duo cases without a graphics session."""
import argparse
import datetime
import json
import os
import re
import subprocess
import sys
import time

from RUN_PLANET_DUO import ENGINE, ROOT

# Entries are paths relative to tests/, without test_ and .gd.
GROUPS = {
    "contracts": (
        "network/handoff_state_machine", "network/handoff_transition_matrix",
        "network/network_transport_boundary", "network/t1_multi_peer_transport_contracts",
        "network/nx1_deterministic_network_condition_simulator",
        "runtime/v0_sm1_owner_map_and_transfer", "network/v0_sm1_player_carry_and_gateway_pivot",
        "runtime/v0_sm1_historical_activation_replay", "runtime/v0_sm1_world_state_continuity",
        "runtime/v0_sm1_combined_carry_world_chain", "runtime/v0_sm1_world_mutations_around_handoff",
    ),
    "world": (
        "construction/c17_distributed_authority_contracts",
        "construction/c17_distributed_authority_integration",
        "matter/handoff/mw8_regional_authority_handoff",
        "matter/transactions/mw10_cross_region_transactions",
        "runtime/v0_mvp_6_native_item_handoff", "runtime/v0_p7_6_seam_multi_region_composition",
        "runtime/v0_p7_7_e_actor_handoff_no_false_mw10", "runtime/seamless_transfer_items_grids_stress",
    ),
    "process": (
        "network/t1_multi_peer_transport_processes", "network/nx1_network_condition_processes",
        "runtime/v0_sm1_fault_matrix_1_6", "runtime/seamless_transfer_process_metrics",
    ),
    "sm1": (
        "runtime/planet_zone_seam_processes", "runtime/v0_sm1_graphical_handoff_processes",
        "runtime/v0_sm1_concurrent_crossings", "runtime/v0_sm1_reconnect_after_handoff",
        "runtime/v0_sm1_gateway_failure_restart", "runtime/v0_sm1_authority_recovery",
        "runtime/v0_sm1_repeated_crossings_impaired_network",
    ),
    "industry": ("runtime/industry", "factory_tour", "factory_one", "factory_slow",
                 "factory_prepare", "factory_active", "factory_collect", "factory_load"),
    "visibility": ("runtime/visibility", "runtime/relay_visibility", "visibility_processes"),
    "duo": ("baseline", "boundary", "probe", "edges"),
    "simulation": ("runtime/duo_transport", "runtime/duo_world", "runtime/duo_simulation"),
    "cluster": ("bots10", "bots50", "bots100", "construction"),
    "builder": ("runtime/builder", "builder_walk"),
    "signal": (
        "runtime/relay_stock", "runtime/relay_workshop", "signal_sandbox", "signal_rounds",
        "signal_reconnect", "signal_load",
    ),
    "nested": (
        "runtime/nested_space", "runtime/nested_inventory", "nested_walk", "nested_elastic",
        "nested_retire", "nested_fault", "nested_10", "nested_50", "nested_100",
    ),
}
SUMMARY = re.compile(
    r"all (\d+) assertions passed|: PASS \((\d+) assertions|(\d+) assertions, 0 failures"
    r"|assertions=(\d+) failures=0 cases=\d+ passed=true"
)


def command(group, case):
    if case.startswith("factory_"):
        scenario = case.removeprefix("factory_")
        args = [sys.executable, "-u", "RUN_INDUSTRY.py"]
        if scenario in ("active", "prepare", "collect", "slow"):
            return args + ["--fault", scenario]
        return args if scenario == "tour" else args + ["--" + scenario]
    if case == "visibility_processes":
        return [sys.executable, "-u", "RUN_VISIBILITY.py"]
    if group == "builder" and case == "builder_walk":
        return [sys.executable, "-u", "RUN_SIGNAL.py", "--headless", "--builder"]
    if group == "signal" and case.startswith("signal_"):
        flags = {"signal_sandbox": ["--sandbox"], "signal_rounds": ["--rounds", "2"],
                 "signal_reconnect": ["--disconnect"], "signal_load": ["--bots", "100", "--items", "500"]}
        return [sys.executable, "-u", "RUN_SIGNAL.py", "--headless", *flags[case]]
    if group == "nested" and case.startswith("nested_"):
        args = [sys.executable, "-u", "RUN_PLANET_NESTED.py", "--headless", "--items", "500"]
        mode = case.removeprefix("nested_")
        if mode.isdigit():
            return args + ["--bots", mode]
        return args if mode == "walk" else args + ["--" + mode]
    if group == "cluster":
        args = [sys.executable, "-u", "RUN_PLANET_CLUSTER.py", "--headless"]
        return args + (["--construction"] if case == "construction" else ["--bots", case[4:]])
    if group == "duo":
        args = [sys.executable, "-u", "RUN_PLANET_DUO.py", "--headless", "--check"]
        return args if case == "baseline" else args + ["--scenario", case]
    folder, name = case.rsplit("/", 1)
    args = [str(ENGINE), "--headless", "--path", str(ROOT), "--script",
            f"res://tests/{folder}/test_{name}.gd"]
    if group == "sm1":
        args += ["--", "--console-clients=true"]
    return args


def run_case(group, case, out, env):
    log = out / (case.split("/")[-1] + ".log")
    started = time.monotonic()
    cmd = command(group, case)
    with log.open("wb") as stream:
        proc = subprocess.Popen(cmd, stdout=stream, stderr=subprocess.STDOUT, env=env, cwd=ROOT)
        try:
            proc.wait(timeout=360)
        except (KeyboardInterrupt, subprocess.TimeoutExpired) as exc:
            # Only the process tree started for this test.
            if proc.poll() is None:
                subprocess.run(["taskkill", "/T", "/F", "/PID", str(proc.pid)], stdout=stream,
                               stderr=subprocess.STDOUT, check=False)
                proc.wait(timeout=15)
            if isinstance(exc, KeyboardInterrupt):
                raise
    text = log.read_text(encoding="utf8", errors="replace")
    row = dict(group=group, case=case, seconds=round(time.monotonic()-started, 2),
               log=log.name, exit_code=proc.returncode)
    validate_output(row, text)
    return row


def validate_output(row, text):
    group, case = row["group"], row["case"]
    invalid = r"ERROR:|\[FAIL\]|DUO_FAIL|Traceback |\b[1-9]\d* failures\b(?![=])|failures=[1-9]|^FAIL:"
    ok = row["exit_code"] == 0 and not re.search(invalid, text, re.M)
    if case.startswith("factory_"):
        ok = ok and len(re.findall("^INDUSTRY_PASS ", text, re.M)) == 1
        row["details"] = text.splitlines()[0:1] + text.splitlines()[-1:]
    elif case == "visibility_processes":
        ok = ok and len(re.findall("^VISIBILITY_PASS ", text, re.M)) == 1
        row["details"] = text.splitlines()[:2]
    elif (group == "signal" and case.startswith("signal_")) or (group == "builder" and case == "builder_walk"):
        ok = ok and len(re.findall("^SIGNAL_PASS ", text, re.M)) == 1
        row["details"] = text.splitlines()[:2]
    elif group == "cluster" or (group == "nested" and case.startswith("nested_")):
        ok = ok and len(re.findall("^CLUSTER_PASS ", text, re.M)) == 1
        row["details"] = text.splitlines()[:2]
    elif group == "duo":
        ok = ok and text.splitlines().count("DUO_CHECK_PASS") == 1
        row["details"] = text.splitlines()[:6]
    else:
        matches = SUMMARY.findall(text)
        count = int("".join(matches[0])) if len(matches) == 1 else 0
        row["assertions"] = count
        ok = ok and count > 0
        if group == "sm1":
            marker = "PZ" if case == "runtime/planet_zone_seam_processes" else "SM1"
            markers = re.findall(r"^(?:SM1|PZ)_\w+_PASS$", text, re.M)
            ok = ok and markers == [marker + "_CONSOLE_PROCESS_PASS"]
    row["status"] = "PASS" if ok else "FAIL"


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--group", choices=GROUPS, action="append", help="repeat for multiple groups")
    cli.add_argument("--repeat", type=int, default=1)
    args = cli.parse_args()
    if args.repeat < 1:
        cli.error("--repeat must be positive")
    groups = list(dict.fromkeys(args.group or GROUPS))
    version = subprocess.check_output([ENGINE, "--version"], text=True).strip()
    if version != "4.7.1.stable.double.custom_build.a13da4feb":
        raise RuntimeError("Unexpected engine: " + version)
    root = ROOT / "artifacts" / datetime.datetime.now().strftime("console-%Y%m%d-%H%M%S-%f")
    root.mkdir(parents=True)
    print(root, flush=True)
    env = dict(os.environ, BREAKPOINT_RUNTIME_DISABLED="1", DWS_PZ_STEP_MS="0")
    results = []
    report = dict(engine=version, groups=groups, head=subprocess.check_output(
        ["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
        dirty=bool(subprocess.check_output(["git", "status", "--porcelain"], cwd=ROOT)),
        planned=sum(len(GROUPS[g]) for g in groups)*args.repeat, cases=results, status="RUNNING")
    summary = root / "summary.json"
    for index in range(1, args.repeat + 1):
        out = root / str(index)
        out.mkdir()
        for group in groups:
            for case in GROUPS[group]:
                print(f"[{len(results)+1}/{report['planned']}] {case}", end=" ", flush=True)
                row = run_case(group, case, out, env)
                row["iteration"] = index
                results.append(row)
                print(row["status"], row["seconds"], "s", flush=True)
                summary.write_text(json.dumps(report, indent=2), encoding="utf8")
    passed = sum(r["status"] == "PASS" for r in results)
    report["status"] = "PASS" if passed == report["planned"] else "FAIL"
    report["passed"] = passed
    summary.write_text(json.dumps(report, indent=2), encoding="utf8")
    print(f"{passed}/{report['planned']} {report['status']} | {summary}")
    return int(report["status"] != "PASS")


if __name__ == "__main__":
    sys.exit(main())
