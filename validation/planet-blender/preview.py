import bpy
from mathutils import Vector
from pathlib import Path
s = bpy.context.scene
s.render.engine = "BLENDER_WORKBENCH"
s.render.resolution_x = 1360
s.render.resolution_y = 760
s.render.resolution_percentage = 100
s.view_settings.view_transform = "AgX"
s.view_settings.exposure = 1.32
s.display.shading.light = "STUDIO"
s.display.shading.color_type = "MATERIAL"
s.display.shading.show_cavity = True
s.display.shading.show_shadows = True
s.display.shading.show_specular_highlight = True
s.display.shading.cavity_type = "BOTH"
s.display.shading.studio_light = "studio.sl"
s.display.shading.background_type = "WORLD"
if not s.world:
    s.world = bpy.data.worlds.new("Studio")
s.world.color = (0.016, 0.023, 0.045)
bpy.ops.object.camera_add(location=(7.3,-8.4,4.35))
c=bpy.context.object
s.camera = c
c.data.lens=55
c.rotation_euler=(Vector((0.3,0,1.0))-c.location).to_track_quat('-Z','Y').to_euler()
s.render.filepath = str(Path(__file__).resolve().parent/"blender.png")
bpy.ops.render.render(write_still=True)
