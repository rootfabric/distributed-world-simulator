"""Restore an isolated copy of both M6 roots and compare both players' M4 batches."""
import argparse
import json
import os
from pathlib import Path
import shutil

from earth_mvp import GODOT, Session, preflight
from earth_recovery_trial import command, join, state


def inventory(game, role):
    return command(game, role, "inventory.pack status")["details"]


def batches(view):
    return {row["item_id"]: [row["definition_id"], row["quantity"], row["location"]]
            for row in view["harvest"]}


def run(source):
    source = source.resolve(strict=True)
    report = json.loads((source / "harvest.json").read_text())
    expected = report["steps"][-1]["packs"]
    assert batches(expected["a"]) == batches(expected["b"]) and batches(expected["a"])
    os.environ.update(DWS_EARTH_MVP="1", DWS_DUEL="0", DWS_EARTH_KART="0",
                      DWS_EARTH_SURFACE="drain 20260726", DWS_EARTH_TEST_START="-33.25,0,-14.4",
                      BREAKPOINT_RUNTIME_DISABLED="1")
    preflight(GODOT)
    game = Session(GODOT, test=True, regional=True)
    game.slot = source.name
    result = dict(head=game.head, source=source.name, source_head=report["head"], passed=False)
    try:
        for root in source.glob("excavation*"):
            if root.is_dir():
                shutil.copytree(root, game.folder / root.name)
        game.world_root = shutil.copytree(source/"server"/"world", game.folder/"world-B")
        game.outside_world_root = shutil.copytree(source/"server-A"/"world", game.folder/"world-A")
        game.boot()
        for role in "ab":
            join(game, role)
        def same():
            return all(batches(inventory(game, r)) == batches(expected[r]) for r in "ab")
        game.wait(same, "two servers restored harvested items", 45)
        result["restored"] = {r: batches(inventory(game, r)) for r in "ab"}
        # Terminate only the new test client. The server must retire its identity.
        log = game.folder/"server"/"runtime.log"
        offset = log.stat().st_size
        old = game.processes.pop("b")
        old.terminate()
        old.wait(15)
        def released():
            with log.open("rb") as stream:
                stream.seek(offset)
                return any(b'"event":"SERVER_HEALTH"' in row and b'"connected_peers":1' in row for row in stream)
        game.wait(released, "disconnected identity retired", 90)
        join(game, "b", "reconnected-b")
        game.wait(same, "reconnect preserved identities and quantities", 45)
        game.wait(lambda: state(game, "a")["item_graph_checksum"] == state(game, "b")["item_graph_checksum"] != "",
                  "same graph after reconnect", 45)
        for log in game.folder.glob("*/runtime.log"):
            data = log.read_text(encoding="utf-8", errors="replace")
            assert "ERROR:" not in data and "PERSISTENCE_FATAL" not in data, log
        result["passed"] = True
        print("INV_RECOVERY_PASS", game.head, flush=True)
    finally:
        (game.folder/"recovery.json").write_text(json.dumps(result, indent=2))
        game.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path, help="completed earth_inv_physical_trial folder")
    run(parser.parse_args().source)
