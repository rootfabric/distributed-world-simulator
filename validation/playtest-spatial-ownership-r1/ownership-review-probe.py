"""Review-only. Real Directory, Earth and Outpost with a controlled worker boundary."""
from tempfile import TemporaryDirectory
from pathlib import Path
from unittest.mock import Mock
from tools.spatial_lab.earth import Earth
from tools.spatial_lab.directory import Directory, Rejected
from tools.spatial_lab.world import owner
from tools.spatial_lab.outpost import OUTPOST as key, install, identity, load_cut, digest

def worker(number):
    p = Mock()
    p.build = "test"
    p.token = f"server-instance/{number}"
    p.proc.pid=number
    p.proc.poll.return_value=None
    p.proc.kill.side_effect=lambda: setattr(p.proc.poll,"return_value",1)
    p.install_failure = False
    p.proposals=[]
    def rpc(op, **kw):
        if p.proc.poll() is not None:
            raise OSError("dead")
        if op=="stage":
            return dict(cells=kw["cells"],digest=digest(kw["blob"]) if kw["blob"] else "",summary={})
        if op=="outpost_install":
            if p.install_failure:
                raise OSError("drop acknowledgement")
            return dict(digest=kw["digest"])
        if op=="outpost_execute":
            p.proposals.append(kw["command"])
            return dict(generation=kw["generation"],base=kw["base"],operation=kw["command"],kind="item",
                        actor="b",success=True,replay=False,proposal="state/"+kw["command"])
        return {}
    p.request.side_effect=rpc
    return p

with TemporaryDirectory(dir="artifacts") as tmp:
    w=Earth("",Path(tmp)/"sim",100,42,fast=True)
    w.listener.close()
    w.build="test"
    w.directory=Directory(w.folder/"spatial.sqlite",world_id="world/earth")
    w.view={"items":15,"building":1}
    w.workers={"A":worker(1),"C":worker(2)}
    w.directory.seed({key:dict(id=key,tick=0,players={"a":{"authority_epoch":1},"b":{"authority_epoch":1}},view=w.view),
        "1-1":dict(id="1-1",tick=0,players={},view=w.view)}, {key:"A","1-1":"A"}, {"A":w.workers["A"].token})
    graph=w.outpost
    original=graph.handle(w,dict(op="outpost_bind",base="",blob="state/initial"))["digest"]
    before=w.directory.routes()
    w.faults={"before","after"}
    assert not w.transfer([key],"C") and w.directory.routes()==before
    assert load_cut(w.directory,original)=="state/initial"
    print("PASS no mutation on pre-decision crash")
    w.workers["C"]=worker(3)
    w.spare=worker(4)
    assert w.transfer([key],"C")
    assert identity(w.directory.routes()[key])==("server-instance/4",3)
    assert w.directory.snapshot()[key]["players"]["a"]["authority_epoch"]==3
    assert load_cut(w.directory,original)=="state/initial" and graph.ref==original
    print("PASS post-decision crash, warm replacement, two ownership fences, cut retained")
    execute=lambda op:graph.handle(w,dict(op="outpost_execute",base=graph.ref,operation=op,command=op,kind="item",actor="b"))
    commit=lambda op:graph.handle(w,dict(op="outpost_commit",base=graph.ref,operation=op,digest=digest("state/"+op)))
    execute("op1")
    w.spare=worker(5)
    w.recover("C")
    assert graph.ref==original and w.workers["C"].proposals==["op1"]
    assert commit("op1")["digest"]==digest("state/op1")
    try:
        commit("op1")
    except Rejected as exc:
        assert str(exc)=="OUTPOST_OPERATION"
    else: raise AssertionError("duplicate confirmation")
    print("PASS revalidate proposal after death before M6 ack, deny duplicate confirm")
    execute("op2")
    w.spare=worker(6)
    w.workers["C"].install_failure=True
    assert commit("op2")["digest"]==digest("state/op2") and graph.pending is None
    assert w.workers["C"].proposals==[] and w.workers["C"].proc.pid==6
    print("PASS lost install ack, replacement reads committed state without re-executing")
    old=identity(w.directory.routes()[key])
    w.tick=1
    w.directory.advance(w.tick,{k:(w.directory.routes()[k],dict(v,tick=1)) for k,v in w.directory.snapshot().items()},[])
    assert w.transfer([key],"A") and owner(w.directory.routes()[key])=="A"
    try:
        install(w.directory,old,graph.ref,"state/obsolete")
    except Rejected as exc:
        assert str(exc)=="STALE_OUTPOST_WRITER"
    else: raise AssertionError("stale writer")
    assert load_cut(w.directory,graph.ref)=="state/op2"
    print("PASS reverse merge, no writes of former C, final state preserved")
    w.directory.close()
