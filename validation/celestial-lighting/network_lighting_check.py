"""Network verification of CelestialEnvironment lighting on 2 regional servers and 2 clients.

Uses the repository Earth MVP M3 launcher (tools/earth_mvp.py Session) and LIVE2
automation command channel. Does not write directly to game state; only issues
normal runtime console commands and reads their returned state.

Default mode: regional=True (servers A and B, clients a and b on foot).
"""
import argparse
import json
import math
import os
from pathlib import Path
import shutil
import sys
import time

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import earth_mvp as mvp  # noqa: E402
from live2.live2_automation_client import request  # noqa: E402


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", default="C:/Godot/godot/bin/godot.windows.editor.double.x86_64.exe")
    parser.add_argument("--single-server", action="store_true")
    parser.add_argument("--day-cycle", action="store_true")
    args = parser.parse_args()

    os.environ.pop("DWS_EARTH_TEST_START", None)
    os.environ["DWS_DUEL"] = "0"
    os.environ["DWS_EARTH_KART"] = "0"
    os.environ["DWS_EARTH_MVP"] = "1"
    mvp.preflight(args.godot)

    regional = not args.single_server
    game = mvp.Session(args.godot, True, regional=regional)
    game.day_cycle = args.day_cycle
    scale = 600 if args.day_cycle else 1
    for attr, val in (
        ("moon", False), ("border", False), ("duel", False), ("kart", False),
        ("towers", False), ("hill", False), ("station", None), ("isolation", False),
        ("item_trial", False),
    ):
        setattr(game, attr, val)

    out_summary = ROOT / "artifacts" / "celestial-lighting" / "network"
    out_summary.mkdir(parents=True, exist_ok=True)
    report = {"regional": regional, "head": game.head, "checks": {}, "samples": {}}

    def record(name, ok, detail):
        report["checks"][name] = {"ok": bool(ok), "detail": detail}
        print(("PASS" if ok else "FAIL"), name, json.dumps(detail, ensure_ascii=False)[:300], flush=True)

    try:
        game.boot()
        for role in "ab":
            game.start(role)
            game.wait(
                lambda role=role: _local_connected(game, role),
                f"{role} joined", 180,
            )

            if role == "a":
                # The second client must receive an edit made before it joined.
                initial = command(game, "a", "lighting.status")
                record("startup clock before admin commands", initial["time_scale"] == scale, initial["time_scale"])
                _command_raw(game, "a", f"admin.speed {scale}")

        # Wait until lighting status command is live on both clients.
        deadline = time.monotonic() + 120
        while time.monotonic() < deadline:
            try:
                sa = command(game, "a", "lighting.status")
                sb = command(game, "b", "lighting.status")
                if sa.get("available") and sb.get("available"):
                    break
            except Exception as err:  # world may still be attaching
                report.setdefault("attach_retries", []).append(str(err)[:160])
            time.sleep(1.0)
        else:
            raise RuntimeError("lighting.status did not become available on both clients")

        # Allow server-tick clock anchor sync to settle in normal walk mode.
        time.sleep(4.0)
        a1 = command(game, "a", "lighting.status")
        b1 = command(game, "b", "lighting.status")
        time.sleep(2.5)
        a2 = command(game, "a", "lighting.status")
        b2 = command(game, "b", "lighting.status")

        record("late join receives clock revision",
               a1.get("sky_revision") == b1.get("sky_revision") == 1,
               [a1.get("sky_revision"), b1.get("sky_revision")])
        report["samples"]["initial_a1"] = a1
        report["samples"]["initial_b1"] = b1
        report["samples"]["initial_a2"] = a2
        report["samples"]["initial_b2"] = b2

        record(
            "both clients run CelestialEnvironment lighting on Earth",
            a2["body_id"] == "earth" and b2["body_id"] == "earth",
            {"a_body": a2["body_id"], "b_body": b2["body_id"]},
        )
        record(
            "clock advances on clients in default walking mode (not only free camera)",
            (a2["time_s"] - a1["time_s"]) > 0.5 and (b2["time_s"] - b1["time_s"]) > 0.5,
            {"a_dt": a2["time_s"] - a1["time_s"], "b_dt": b2["time_s"] - b1["time_s"]},
        )
        if args.day_cycle:
            for role, first, last in (("a", a1, a2), ("b", b1, b2)):
                ticks = last["environment_tick"] - first["environment_tick"]
                elapsed = last["time_s"] - first["time_s"]
                record("accelerated sky follows server ticks on " + role,
                       last["time_scale"] == scale and ticks > 0
                       and abs(elapsed / scale - ticks / 60) < 0.5
                       and all(math.dist(last[k], first[k]) > 0.01
                               for k in ("sun_direction_fixed", "moon_direction_fixed")),
                       {"ticks": ticks, "elapsed": elapsed})
        dt_sync = abs(a2["time_s"] - b2["time_s"])
        record(
            "server tick synchronizes clock between two clients",
            dt_sync < 0.5 * scale,
            {"abs_time_diff_s": dt_sync, "environment_ticks": [a2.get("environment_tick"), b2.get("environment_tick")]},
        )
        d_sin = abs(a2["sun_elevation_sine"] - b2["sun_elevation_sine"])
        record(
            "two clients see matching sun elevation",
            d_sin < 0.01,
            {"sin_a": a2["sun_elevation_sine"], "sin_b": b2["sun_elevation_sine"], "abs_diff": d_sin},
        )
        d_moon = abs(a2["moon_lit_fraction"] - b2["moon_lit_fraction"])
        record(
            "two clients see matching moon lit fraction",
            d_moon < 0.005,
            {"lit_a": a2["moon_lit_fraction"], "lit_b": b2["moon_lit_fraction"], "abs_diff": d_moon},
        )

        # Local preset on A must change A's sky, set manual override and leave B alone.
        if args.day_cycle:
            command(game, "a", "time.pause")
        preset_reply = _command_raw(game, "a", "lighting.sun.preset sunset")
        record("client A lighting.sun.preset sunset succeeds", preset_reply.get("success") is True, preset_reply.get("output", "")[:120])
        time.sleep(2.5)
        a_after = command(game, "a", "lighting.status")
        b_after = command(game, "b", "lighting.status")
        report["samples"]["after_local_preset_a"] = a_after
        report["samples"]["after_local_preset_b"] = b_after
        record(
            "local sunset preset holds on A without server snap-back",
            abs(a_after["sun_elevation_sine"] - 0.04) < 0.02 and a_after.get("manual_time_override") is True,
            {"a_sin": a_after["sun_elevation_sine"], "override": a_after.get("manual_time_override")},
        )
        record(
            "client A local sunset preset does not change client B sun",
            (not b_after["manual_time_override"]
             and abs((b_after["time_s"] - b2["time_s"]) / scale
                     - (b_after["environment_tick"] - b2["environment_tick"]) / 60) < 0.5
             and (args.day_cycle or abs(b_after["sun_elevation_sine"] - b2["sun_elevation_sine"]) < 0.02)),
            {"b_before": b2["sun_elevation_sine"], "b_after": b_after["sun_elevation_sine"]},
        )

        # Return A to authoritative server time.
        _command_raw(game, "a", "lighting.time.sync")
        time.sleep(3.0)
        a_sync = command(game, "a", "lighting.status")
        b_sync = command(game, "b", "lighting.status")
        report["samples"]["after_resync_a"] = a_sync
        report["samples"]["after_resync_b"] = b_sync
        record(
            "lighting.time.sync clears override and restores shared sun",
            a_sync.get("manual_time_override") is False and abs(a_sync["sun_elevation_sine"] - b_sync["sun_elevation_sine"]) < 0.015,
            {"a_sin": a_sync["sun_elevation_sine"], "b_sin": b_sync["sun_elevation_sine"], "override": a_sync.get("manual_time_override")},
        )

        # Moon phase command places Moon above horizon with matching phase.
        if args.day_cycle:
            command(game, "b", "time.pause")
        mres = _command_raw(game, "b", "lighting.moon.phase full")
        time.sleep(1.5)
        mb = command(game, "b", "lighting.status")
        report["samples"]["moon_phase_full_b"] = mb
        record(
            "lighting.moon.phase full puts lit Moon above horizon on B",
            mres.get("success") is True and mb["moon_lit_fraction"] > 0.93 and mb["moon_above_horizon"] is True,
            {"lit": mb["moon_lit_fraction"], "above": mb["moon_above_horizon"]},
        )
        # Restore B to server time so closing state is clean.
        _command_raw(game, "b", "lighting.time.sync")

        for role, line in [("b", "admin.time 12:00"), ("b", "admin.speed 0"),
                           ("a", "admin.time 24:00"), ("a", "admin.speed -1")]:
            response = request(game.ports[role], game.token, "command.execute", {"line": line}, 25)
            rejected = response["result"]["result"]
            record("reject " + role + " " + line, rejected.get("success") is False and (rejected.get("output", "").startswith("admin.") if role == "a" else "A" in rejected.get("output", "")), rejected.get("output"))
        for revision, line in enumerate(["admin.speed 0", "admin.time 12:00", "admin.time 00:00",
                                         "admin.speed 60", "admin.speed 1"], 1):
            reply = _command_raw(game, "a", line)
            deadline = time.monotonic() + 6
            while True:
                pair = [command(game, role, "lighting.status") for role in "ab"]
                if all(st.get("sky_revision") == revision + 1 for st in pair) or time.monotonic() > deadline:
                    break
                time.sleep(0.1)
            report["samples"][line] = pair
            expected = 0 if revision <= 3 else (60 if revision == 4 else 1)
            ok = reply.get("success") and all(
                st.get("sky_revision") == revision + 1 and st["time_scale"] == expected
                and not st["manual_time_override"] for st in pair)
            if revision <= 3:
                ok = ok and abs(pair[0]["time_s"] - pair[1]["time_s"]) < 0.001
            if revision == 2:
                ok = ok and all(st["sun_above_horizon"] for st in pair)
            if revision == 3:
                ok = ok and not any(st["sun_above_horizon"] for st in pair)
            if revision == 4:
                time.sleep(1)
                ok = ok and command(game, "b", "lighting.status")["time_s"] - pair[1]["time_s"] > 30
            record(line, ok, [(st.get("sky_revision"), st["time_scale"], st["sun_elevation_deg"]) for st in pair])

        # Strict log check across all spawned processes.
        bad_logs = []
        for log in game.folder.glob("*/runtime.log"):
            text = log.read_text(errors="replace")
            if "SCRIPT ERROR:" in text:
                bad_logs.append(str(log))
        record("zero SCRIPT ERROR in all server/client logs", not bad_logs, bad_logs)
    finally:
        game.close()

    passed = all(v["ok"] for v in report["checks"].values()) and report["checks"]
    report["status"] = "PASS" if passed else "FAIL"
    dest = game.folder / "network_lighting_result.json"
    dest.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
    suffix = "_cycle" if args.day_cycle else ""
    shutil.copyfile(dest, out_summary / f"network_lighting_result_{'regional' if regional else 'single'}{suffix}.json")
    print("NETWORK_LIGHTING_RESULT", report["status"], "folder=", game.folder, flush=True)
    sys.exit(0 if passed else 1)


def _local_connected(game, role):
    state = request(game.ports[role], game.token, "state.get", {"kind": "automation"}, 20)
    if not state.get("ok"):
        return False
    return bool(state["result"]["automation"]["local_player"].get("connected"))


def _command_raw(game, role, line):
    reply = request(game.ports[role], game.token, "command.execute", {"line": line}, 25)
    if not reply.get("ok"):
        raise RuntimeError((role, line, reply))
    return reply["result"]["result"]


def command(game, role, line):
    res = _command_raw(game, role, line)
    if not res.get("success"):
        raise RuntimeError((role, line, res))
    details = res.get("details")
    if isinstance(details, dict):
        return details
    if isinstance(res.get("lighting"), dict):
        return res["lighting"]
    return json.loads(res.get("output", "{}"))


if __name__ == "__main__":
    main()
