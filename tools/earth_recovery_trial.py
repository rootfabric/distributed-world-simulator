"""Two rendered Earth clients, fresh reconnect and restart from a private M6 checkpoint."""
import json
import math
import os
import time

from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def call(game, role, method, **params):
    reply = request(game.ports[role], game.token, method, params, 10)
    if not reply.get("ok"):
        raise RuntimeError((role, method, reply.get("error_code")))
    return reply["result"]


def command(game, role, line):
    result = call(game, role, "command.execute", line=line)["result"]
    if not result["success"]:
        raise RuntimeError((role, line, result.get("error_code")))
    return result


def state(game, role):
    return call(game, role, "state.get", kind="automation")["automation"]


def join(game, role, folder=None):
    game.start(role, data_name=folder)
    game.wait(lambda: state(game, role)["local_player"].get("connected"), role+" joined", 150)


def soil(game, role):
    return command(game, role, "earth.dig")["details"]["geometry"]


def shovel(game, role):
    return command(game, role, "character.grip")["details"]["items"]["item/grip/shovel/1"]["owner"]


def measure(game):
    import psutil
    procs = {r:psutil.Process(p.pid) for r,p in game.processes.items()}
    procs.update({r:psutil.Process(w.proc.pid) for r,w in game.earth.workers.items()})
    for proc in procs.values():
        proc.cpu_percent()

    def snapshot():
        return {r:call(game,r,"state.get",kind="jitter")["jitter"] for r in "ab"}

    first = snapshot()
    call(game,"a","movement.set",move_z=-1,look_yaw=0,ttl_ms=4600)
    time.sleep(6)
    last = snapshot()
    metrics = {"cpu_percent":{r:p.cpu_percent() for r,p in procs.items()},
               "rss_mib":{r:round(p.memory_info().rss/1048576,1) for r,p in procs.items()}}
    for r in "ab":
        seconds = (last[r]["elapsed_ms"]-first[r]["elapsed_ms"])/1000
        metrics[r] = {k:round((last[r][k]-first[r][k])/seconds,2) for k in
                      ("process_frames","messages_sent","messages_received")}
    print("metrics per second",metrics,flush=True)
    return metrics


def verify(game, geometry):
    game.wait(lambda: all(soil(game,r)==geometry and shovel(game,r)=="a" for r in "ab"),
              "same terrain and held shovel", 35)
    rows = {r:state(game,r) for r in "ab"}
    assert rows["a"]["region_id"]=="region/user1/b" and rows["b"]["region_id"]=="region/user1/a"
    assert rows["a"]["item_graph_checksum"] == rows["b"]["item_graph_checksum"]
    for r in "ab":
        assert rows[r]["player_entity_id"] == "player/"+r
    return {r:rows[r]["local_player"]["position"] for r in "ab"}


def run():
    preflight(GODOT)
    os.environ.pop("DWS_EARTH_TEST_START", None)
    os.environ["DWS_EARTH_MVP"]="1"
    first = Session(GODOT, True)
    result = {"head":first.head, "passed":False, "first":first.folder.name}
    report = first.folder/"recovery.json"
    try:
        first.boot()
        for role in "ab":
            join(first,role)
        call(first,"a","movement.set",look_yaw=0,look_pitch=-.8,ttl_ms=2500)
        time.sleep(.6)
        command(first,"a","character.grip pickup shovel")
        first.wait(lambda: all(shovel(first,r)=="a" for r in "ab"),"shovel in hand")
        result["metrics"] = measure(first)
        first.wait(lambda: state(first,"a")["region_id"]=="region/user1/b","A outside")
        call(first,"a","movement.set",look_yaw=0,look_pitch=-1.41,ttl_ms=2500)
        time.sleep(.6)
        for pressed in (True,False):
            call(first,"a","input.pointer_button",x=472,y=265,button="left",pressed=pressed)
        first.wait(lambda: bool(soil(first,"a")) and state(first,"a")["local_player"]["position"]["y"]<-.2,"hole")
        geometry = result["geometry"] = soil(first,"a")
        time.sleep(1)
        result["before"] = verify(first,geometry)
        old = first.processes["b"]
        log = first.folder/"server"/"runtime.log"
        offset = log.stat().st_size
        old.terminate()
        old.wait(10)
        del first.processes["b"]
        # Abrupt termination leaves ENet waiting for its heartbeat timeout.
        # Rejoining earlier must be rejected as a duplicate identity.
        def released():
            with log.open("rb") as source:
                source.seek(offset)
                return any(b'"event":"SERVER_HEALTH"' in line and b'"connected_peers":1' in line
                           for line in source)
        first.wait(released, "server released B", 90)
        join(first,"b","reconnected-b")
        result["reconnect"] = verify(first,geometry)
        result["b_pids"] = [old.pid, first.processes["b"].pid]
        checkpoint = first.folder/"server"/"world"/"authoritative-checkpoint.json"
        def saved():
            return json.loads(checkpoint.read_text(encoding="utf8"))["generation"]
        generation = saved()
        first.wait(lambda: saved()>generation,"new M6 checkpoint",35)
        result["generation"] = saved()
    finally:
        report.write_text(json.dumps(result,indent=2))
        first.close()

    second = Session(GODOT, True)
    second.slot = first.slot
    second.world_root = checkpoint.parent
    second.ground_root = first.folder/"excavation"
    result["restored"] = second.folder.name
    try:
        second.boot()
        for role in "ab":
            join(second,role)
        result["restart"] = verify(second,geometry)
        for stage in ["reconnect","restart"]:
            for role in "ab":
                assert math.dist([result["before"][role][k] for k in "xyz"],
                                 [result[stage][role][k] for k in "xyz"])<.1, result[stage]
        for session in (first, second):
            for log in [*session.folder.glob("*/runtime.log"), *session.folder.glob("spatial/*.log")]:
                assert "ERROR:" not in log.read_text(encoding="utf8",errors="replace"),log
        result["passed"] = True
        print("EARTH_RECOVERY PASS",flush=True)
    finally:
        report.write_text(json.dumps(result,indent=2))
        second.close()


if __name__ == "__main__":
    run()
