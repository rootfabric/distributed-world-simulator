"""Export irregular triangles from the saved Lyra skin with the B1 exporter.
Run on a disposable Blender session. Neither the source .blend nor the B1 mesh changes.
"""
import bmesh
import bpy
from pathlib import Path
import json
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from assembly import tag, compile_scene

for obj in list(bpy.context.scene.objects):
    key = obj.get("fabric_id", "")
    if obj.get("role") != "shell" or key.startswith("door"):
        continue
    data = obj.data
    bm = bmesh.new()
    bm.from_mesh(data)
    # Remove interior vertices while keeping all the shared boundaries.
    # Select an independent set to avoid creating intersecting n-gons.
    selected, occupied = [], set()
    for v in bm.verts:
        if v.is_boundary or v in occupied or (v.index*7919 % 17) > 8:
            continue
        selected.append(v)
        occupied.update(w for face in v.link_faces for w in face.verts)
    bmesh.ops.dissolve_verts(bm, verts=selected, use_face_split=False)
    bmesh.ops.triangulate(bm, faces=list(bm.faces), quad_method="BEAUTY", ngon_method="BEAUTY")
    bm.to_mesh(data)
    bm.free()
    data.update()
    obj.name = key
    tag(obj, "steel", .9 if key == "roof" else .8)

payload = compile_scene(bpy.context)
assert len(payload["parts"]) == 7
for part in payload["parts"]:
    print(part["id"], len(part["vertices"]), len(part["indices"])//3, "triangles")
target = HERE.parents[2]/"scripts/research/fabric_planet/blender_b2.json"
target.write_text(json.dumps(payload, separators=(",", ":"), allow_nan=False)+"\n", encoding="utf-8", newline="\n")
