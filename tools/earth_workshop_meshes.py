"""Bake static meshes into the shared Earth workshop asset catalogue.

Run with Blender --background --factory-startup --python-exit-code 1 --python
tools/earth_workshop_meshes.py. No runtime path or geometry comes from a peer.
"""
import json
import math
from pathlib import Path

import bpy
from mathutils import Vector

OUT = Path(__file__).resolve().parents[1] / "assets/workshop/shapes.json"


def digit(character):
    curve = bpy.data.curves.new("Number " + character, "FONT")
    curve.body = character
    curve.align_x = "CENTER"
    curve.align_y = "CENTER"
    curve.resolution_u = 5
    curve.extrude = .055
    curve.bevel_depth = .008
    curve.bevel_resolution = 1
    curve.fill_mode = "BOTH"
    obj = bpy.data.objects.new(character, curve)
    bpy.context.collection.objects.link(obj)
    return obj


def outline(name, radii, repeat, hole=0):
    """Extruded profile with optional inner loop."""
    curve = bpy.data.curves.new(name, "CURVE")
    curve.dimensions = "2D"
    curve.fill_mode = "BOTH"
    curve.extrude = .1
    curve.bevel_depth = .012
    curve.bevel_resolution = 1
    for ring, direction in [(radii * repeat, 1), ([hole] * 32 if hole else [], -1)]:
        if not ring:
            continue
        spline = curve.splines.new("POLY")
        spline.points.add(len(ring) - 1)
        for i, r in enumerate(ring):
            angle = direction * math.tau * i / len(ring)
            spline.points[i].co = (r*math.sin(angle), r*math.cos(angle), 0, 1)
        spline.use_cyclic_u = True
    obj = bpy.data.objects.new(name, curve)
    bpy.context.collection.objects.link(obj)
    return obj


def bake(obj, height_cm):
    # Bake evaluated triangle topology, including bevels and holes. In these
    # authoring objects local XY is the face and local +Z points at the viewer.
    deps = bpy.context.evaluated_depsgraph_get()
    evaluated = obj.evaluated_get(deps)
    mesh = evaluated.to_mesh()
    try:
        mesh.calc_loop_triangles()
        coords = [v.co.copy() for v in mesh.vertices]
        low = Vector(min(v[k] for v in coords) for k in range(3))
        high = Vector(max(v[k] for v in coords) for k in range(3))
        extent = high - low
        assert min(extent) > 0
        # Quantised, welded and indexed local coordinates. Godot uses clockwise front faces.
        points, indices = {}, []
        for tri in mesh.loop_triangles:
            ids = []
            for i in reversed(tri.vertices):
                pos = tuple(round(100000 * (coords[i][k]-low[k])/extent[k]) for k in range(3))
                ids.append(points.setdefault(pos, len(points)))
            if len(set(ids)) == 3:
                indices.extend(ids)
        assert 0 < len(indices) <= 3*4096
        dims = [max(1, round(v*height_cm/extent.y)) for v in extent]
        return {"cm": dims, "points": list(points), "indices": indices}
    finally:
        evaluated.to_mesh_clear()


if __name__ == "__main__":
    assert bpy.app.background and not bpy.data.filepath
    shapes = {"digit_" + c: bake(digit(c), 40) for c in "0123456789"}
    shapes["gear"] = bake(outline("Gear", [.45, .55, .55, .45], 12, .17), 48)
    shapes["star"] = bake(outline("Star", [.52, .25], 5), 40)
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text("{\n" + ",\n".join(
        json.dumps(k) + ":" + json.dumps(v, separators=(",", ":"))
        for k, v in shapes.items()) + "\n}\n", encoding="utf8", newline="\n")
    print("BAKED", {k: (v["cm"], len(v["indices"])//3) for k, v in shapes.items()})
