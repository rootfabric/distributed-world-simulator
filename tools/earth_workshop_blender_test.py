"""Blender background test. Starts in a factory-empty process."""
import math
from pathlib import Path
import json
import runpy

import bpy

# Neither modify a user's file nor touch the OS clipboard during the test.
assert bpy.app.background and not bpy.data.filepath
api = runpy.run_path(str(Path(__file__).with_name("earth_workshop_blender.py")))
export = api["export_selection"]
bpy.ops.object.select_all(action='DESELECT')
bpy.ops.mesh.primitive_cube_add(size=1, location=(1, -1, .1))
base = bpy.context.object
base.name = "A base"
base.dimensions = (.8, .4, .2)
base.data.materials.append(bpy.data.materials.new("trim"))
bpy.ops.mesh.primitive_cylinder_add(radius=.1, depth=.6, location=(1, -1, .3))
body = bpy.context.object
body.name = "B tube"
body.rotation_euler.y = math.pi/2
body["earth_finish"] = "zinc"
base.select_set(True)
try:
    export()
    raise AssertionError("untagged custom mesh accepted")
except ValueError as exc:
    assert "earth_shape" in str(exc)
body["earth_shape"] = "cylinder"
payload = export()
assert json.loads(payload)["pieces"] == [
    "box,0,0,0,80,20,40,trim,,xy",
    "cylinder,10,20,10,60,20,20,zinc,,Yx",
], payload
body.rotation_euler.y = math.pi/4
try:
    export()
    raise AssertionError("oblique axis accepted")
except ValueError as exc:
    assert "90" in str(exc)
print("BLENDER_PASS", payload)
