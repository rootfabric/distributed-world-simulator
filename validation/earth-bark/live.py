import os,time,math
from earth_mvp import Session,GODOT,preflight
from live2.live2_automation_client import request
os.environ.update(DWS_EARTH_MVP="1",DWS_DUEL="1",DWS_EARTH_KART="1")
preflight(GODOT)
g=Session(GODOT,True)
def call(role,method,**args):
 r=request(g.ports[role],g.token,method,args,60)
 if not r.get("ok"): raise RuntimeError(str(r)[:350])
 return r["result"]
def cmd(line,role="a"):return call(role,"command.execute",line=line)["result"]
def key(name):
 for pressed in [True,False]:call("a","input.key",key=name,pressed=pressed)
def look(p):
 call("a","movement.set",look_yaw=0.,look_pitch=p,ttl_ms=3500)
 time.sleep(.75)
def report(role="a"):
 d=cmd("earth.houses",role)["details"]
 print(role,d["axe"],d["pitch"],d["wood"],d["swing"],flush=True)
 return d
def click():
 for pressed in [True,False]:call("a","input.pointer_button",x=472,y=265,button="left",pressed=pressed)
 time.sleep(.95)
 report()
def snap(n):call("a","screenshot.capture",filename=n+".png")
try:
 g.boot()
 for role in "a":
  g.start(role)
  g.wait(lambda:call(role,"state.get",kind="automation")["automation"]["local_player"].get("connected",False),role,150)
 print(cmd("tp forest"))
 time.sleep(3)
 print(cmd("inventory.hotbar.select 8"))
 time.sleep(1)
 look(-.06)
 print(call("a","state.get",kind="automation")["automation"]["local_player"]["position"])
 assert report()["axe"]
 time.sleep(.6)
 report()
 snap("axe")
 click()
 snap("notch")
 click()
 time.sleep(8)
 report()
 g.start("b")
 g.wait(lambda:call("b","state.get",kind="automation")["automation"]["local_player"].get("connected",False),"late join",150)
 time.sleep(1)
 assert "1" in report("b")["wood"]
 snap("fallen")
 def pos():return call("a","state.get",kind="automation")["automation"]["local_player"]["position"]
 def aim(id,collect=False):
  x,y,z=report()["wood"][id]
  for _ in range(9):
   p=pos()
   dx,dz=x+2.35-p["x"],z-p["z"]
   dist=math.hypot(dx,dz)
   if dist<.22:break
   seconds=min(1,max(.28,dist/10))
   call("a","movement.set",move_x=dx/seconds/12,move_z=-dz/seconds/12,sprint=True,ttl_ms=round(seconds*1000),look_yaw=0,look_pitch=-.14)
   time.sleep(seconds+.45)
  p=pos()
  yaw=math.atan2(p["x"]-x,p["z"]-z)
  pitch=math.atan2(y-p["y"]-1.60,math.hypot(p["x"]-x,p["z"]-z))
  print("face",p,x,y,z,yaw,pitch)
  call("a","movement.set",look_yaw=yaw,look_pitch=pitch,ttl_ms=2800)
  time.sleep(.85)
  for delta in [-.08,-.04,-.12,0,-.16,.04,.08,.12,.16,-.2,.2]:
   call("a","movement.set",look_yaw=yaw,look_pitch=pitch+delta,ttl_ms=2600)
   time.sleep(.57)
   if collect:
    key("E")
    time.sleep(.9)
    if report()["litres"]>before:return
   elif id=="1":
    snap("target")
    click()
   else:
    key("N")
    time.sleep(.95)
   if id not in report()["wood"]:return
  raise RuntimeError("missed log "+id)
 aim("1")
 time.sleep(5)
 snap("logs")
 aim("2")
 time.sleep(5)
 report()
 report("b")
 snap("boards")
 assert len(report()["wood"])==10 and report()["wood"]==report("b")["wood"]
 before=0
 aim("4",True)
 before=report()["litres"]
 assert 0<before<40
 aim("3",True)
 time.sleep(.8)
 total=report()["litres"]
 assert total>40 and report("b")["litres"]==0
 print("volume",before,total,flush=True)
 key("TAB")
 time.sleep(.7)
 snap("pack")
 assert abs(cmd("inventory.pack")["details"]["wood_litres"]-total)<.001
 key("TAB")
 time.sleep(.6)
 for yaw in [0.,-1.57,3.14,1.57]:
  call("a","movement.set",look_yaw=yaw,look_pitch=-.72,ttl_ms=2500)
  time.sleep(.8)
  key("U")
  time.sleep(1)
  if report()["litres"]<total:break
 snap("wall")
 assert abs(report()["litres"]-total+40)<.001
 assert report()["wood"]==report("b")["wood"]
 print("LUMBER LIVE2 synchronized")
 g.check()
 for log in g.folder.glob("*/runtime.log"):assert "ERROR:" not in log.read_text(errors="replace"),log
 print("LOGGING LIVE2 PASS")
finally:g.close()
