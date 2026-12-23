"""Run with Blender in background on Guard.blend. No changes saved to that file."""
import bpy
from pathlib import Path
import json
import math
import sys

sys.path.insert(0, str(Path(__file__).parent))
import assembly

assembly.register()
ctx = bpy.context
saved = json.loads(Path(bpy.data.filepath).with_suffix(".fabric.json").read_text(encoding="utf8"))
assert assembly.compile_scene(ctx) == saved
print("Guard round trip OK")

marker = next(o for o in ctx.scene.objects if "fabric_joint" in o)
marker.location.z += 4
try:
    assembly.compile_scene(ctx)
except ValueError as error:
    assert "gap" in str(error)
    print("Detached anchor rejected", error)
else:
    raise AssertionError("floating joint accepted")

# Use the actual Blender operators on a different scene, scaled in centimetres.
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = ctx.scene
scene.unit_settings.scale_length = .01
bpy.ops.mesh.primitive_cube_add(size=100, location=(0, 0, 50))
cube = ctx.object
scene.fabric_grade, scene.fabric_mm = "steel", 0
assert bpy.ops.fabric.part() == {"FINISHED"}
bpy.ops.mesh.primitive_plane_add(size=100, location=(0, 0, 100))
plane = ctx.object
plane.scale.x = 2
scene.fabric_grade, scene.fabric_mm = "glass", 4
assert bpy.ops.fabric.part() == {"FINISHED"}
cube.select_set(True)
scene.cursor.location = (0, 0, 100)
scene.fabric_joint, scene.fabric_mm2 = "bolt", 55
assert bpy.ops.fabric.joint() == {"FINISHED"}
cube.name, plane.name = "A", "B"
d = assembly.compile_scene(ctx)
assert len(d["joints"]) == 1 and d["joints"][0]["a"] == "A" and d["joints"][0]["b"] == "B"
assert math.isclose(d["parts"][0]["measure"], 1, rel_tol=1e-5)
assert math.isclose(d["parts"][1]["measure"], 2, rel_tol=1e-5)
assert d["parts"][1]["mm"] == 4
assert d["joints"][0]["mm2"] == 55
print("Operators, object references, volume, scale and gauge OK")
plane["fabric_mm"] = 0
try:
    assembly.compile_scene(ctx)
except ValueError as error:
    assert "closed" in str(error)
    print("Open solid rejected", error)
else:
    raise AssertionError("open solid accepted")
