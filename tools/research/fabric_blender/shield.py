"""Build a freestanding curved inspection screen, with physical metadata saved in the file."""
import bpy
from math import sin, pi
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))
from assembly import tag, bond, export

bpy.ops.wm.read_factory_settings(use_empty=True)


def finish(obj, name, color, grade="steel", mm=0):
    obj.name = name
    mat = bpy.data.materials.new(name)
    mat.diffuse_color = (*color, .38 if grade == "glass" else 1)
    obj.data.materials.append(mat)
    tag(obj, grade, mm)
    return obj


def block(name, position, size, color):
    bpy.ops.mesh.primitive_cube_add(size=1, location=position)
    obj = bpy.context.object
    obj.dimensions = size
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    bevel = obj.modifiers.new("Edges", "BEVEL")
    bevel.width = .006
    bevel.segments = 3
    return finish(obj, name, color)


navy = (.027, .073, .114)
gold = (.96, .33, .045)
blue = (.025, .32, .39)
rail = block("Bridge", (0, 0, .075), (2.42, .086, .05), blue)
for side in (-1, 1):
    x = 1.17*side
    foot = block("Shoe", (x, 0, .025), (.131, .61, .05), navy)
    post = block("Column", (x, 0, .813), (.08, .066, 1.426), navy)
    cap = block("Cap", (x, 0, 1.549), (.089, .076, .046), gold)
    bond(rail, foot, (x, 0, .05), "bolt", 150)
    bond(rail, post, (x, 0, .1), "weld", 550)
    bond(post, cap, (x, 0, 1.526), "bolt", 42)

    def panel(name, y0, y1, grade, gauge, color):
        verts = []
        for j in range(5):
            for i in range(21):
                u = i/20
                z = y0+(y1-y0)*j/4
                if grade == "glass":
                    z += .118*sin(u*pi)*j/4
                verts.append((side*(.037+1.088*u), -.112*sin(u*pi), z))
        quads = [(k, k+1, k+22, k+21) for k in range(84) if k%21 != 20]
        if side < 0:
            quads = [face[::-1] for face in quads]
        data = bpy.data.meshes.new(name)
        data.from_pydata(verts, [], quads)
        panel_obj = bpy.data.objects.new(name, data)
        bpy.context.scene.collection.objects.link(panel_obj)
        return finish(panel_obj, name, color, grade, gauge)

    pane = panel("Guard", .433, 1.466, "glass", 6, (.15, .6, .72))
    apron = panel("Apron", .14, .424, "iron", 1.3, gold)
    for z in (.49, 1.4):
        bond(post, pane, (1.13*side, 0, z), "seal", 180, (0, -1, 0))
    bond(post, apron, (1.13*side, 0, .29), "bolt", 98, (0, -1, 0))
    if side < 0:
        mullion = block("Mullion", (0, 0, .8), (.064, .05, 1.4), blue)
        bond(mullion, rail, (0, 0, .1), "weld", 410)
    for z in (.49, 1.4):
        bond(mullion, pane, (.032*side, 0, z), "seal", 180, (0, -1, 0))
    bond(mullion, apron, (.032*side, 0, .29), "bolt", 98, (0, -1, 0))

bpy.ops.object.select_all(action="DESELECT")
for area in bpy.context.screen.areas:
    if area.type == "VIEW_3D":
        area.spaces.active.shading.color_type = "MATERIAL"
        area.spaces.active.region_3d.view_distance = 4
        area.spaces.active.region_3d.view_location = (0, 0, .83)
        area.spaces.active.show_region_ui = True
bpy.context.preferences.filepaths.save_version = 0
bpy.ops.wm.save_as_mainfile(filepath=str(ROOT/"Guard.blend"), compress=True)
export(bpy.context)
