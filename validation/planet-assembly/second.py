"""End-to-end Blender panel test, factory scene with a plate and a hexagonal boss."""
import bpy
from pathlib import Path
ctx = bpy.context
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.mesh.primitive_cylinder_add(vertices=6, radius=.115, depth=.1, location=(.5,0,.05))
boss = ctx.object
boss.name = "Ступица"
ctx.scene.fabric_grade = "steel"
ctx.scene.fabric_mm = 0
assert bpy.ops.fabric.part() == {"FINISHED"}
bpy.ops.mesh.primitive_plane_add(size=1, location=(.5,0,.10))
plate = ctx.object
plate.name = "Экран"
plate.scale.y = .5
ctx.scene.fabric_grade = "glass"
ctx.scene.fabric_mm = 8
assert bpy.ops.fabric.part() == {"FINISHED"}
boss.select_set(True)
ctx.scene.fabric_joint = "bolt"
ctx.scene.fabric_mm2 = 72
ctx.scene.cursor.location = (.5,0,.10)
assert bpy.ops.fabric.joint() == {"FINISHED"}
dest = Path.cwd()/"artifacts"/"assembly"/"Проба импорта.blend"
bpy.context.preferences.filepaths.save_version = 0
bpy.ops.wm.save_as_mainfile(filepath=str(dest))
assert bpy.ops.fabric.export_assembly() == {"FINISHED"}
