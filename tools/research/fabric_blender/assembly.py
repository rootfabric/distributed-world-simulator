"""FABRIC assembly authoring panel. Run in Blender or export a marked file headlessly."""
from pathlib import Path
import json
import math
import sys
from tempfile import NamedTemporaryFile

import bpy
import bmesh
from mathutils import Vector
from mathutils.bvhtree import BVHTree

GRADES = ("steel", "iron", "glass", "card", "stone")
JOINTS = ("weld", "bolt", "seal")
TOLERANCE = 0.012  # metres, independent of Blender unit scale


def tag(obj, grade, thickness):
    obj["fabric_grade"] = grade
    obj["fabric_mm"] = float(thickness)
    obj.id_properties_ui("fabric_mm").update(min=0, description="Sheet gauge (mm), zero for closed volumes")


def bond(a, b, point, kind, area, normal=(0, 0, 1)):
    marker = bpy.data.objects.new("FABRIC " + kind, None)
    bpy.context.scene.collection.objects.link(marker)
    marker.location = point
    marker.empty_display_type = "ARROWS"
    marker.empty_display_size = .08 / bpy.context.scene.unit_settings.scale_length
    marker.show_in_front = True
    marker.rotation_euler = Vector(normal).to_track_quat("Z", "Y").to_euler()
    marker["fabric_a"], marker["fabric_b"] = a, b
    marker["fabric_joint"] = kind
    marker["fabric_mm2"] = float(area)
    return marker


def require(condition, message):
    if not condition:
        raise ValueError(message)


def xyz(v):
    return [v.x, v.z, -v.y]


def extract(obj, depsgraph, unit):
    grade = obj["fabric_grade"]
    mm = float(obj["fabric_mm"])
    require(grade in GRADES and math.isfinite(mm) and mm >= 0, obj.name + " — material or gauge")
    ev = obj.evaluated_get(depsgraph)
    data = ev.to_mesh()
    bm = bmesh.new()
    try:
        bm.from_mesh(data)
        require(bm.faces and all(v.link_faces for v in bm.verts), obj.name + " — empty or loose vertices")
        require(all(len(e.link_faces) in (1, 2) for e in bm.edges), obj.name + " — non-manifold edge")
        if mm == 0:
            require(all(e.is_manifold and e.is_contiguous for e in bm.edges),
                    obj.name + " — solid must be closed with consistent winding")
        else:
            require(any(e.is_boundary for e in bm.edges),
                    obj.name + " — use a single open surface for gauge, or zero for a solid")
        require(all(e.is_boundary or e.is_contiguous for e in bm.edges),
                obj.name + " — recalculate normals")
        data.calc_loop_triangles()
        vertices = [(ev.matrix_world @ v.co)*unit for v in data.vertices]
        triangles = [tuple(t.vertices) for t in data.loop_triangles]
        seen, stack = set(), [next(iter(bm.faces))]
        while stack:
            face = stack.pop()
            if face in seen:
                continue
            seen.add(face)
            stack.extend(other for e in face.edges for other in e.link_faces if other not in seen)
        require(len(seen) == len(bm.faces), obj.name + " — separate loose parts first")
    finally:
        ev.to_mesh_clear()
        bm.free()

    measure = 0.0
    moment = Vector((0, 0, 0))
    origin = vertices[0]
    for i, j, k in triangles:
        a, b, c = vertices[i]-origin, vertices[j]-origin, vertices[k]-origin
        cross = (b-a).cross(c-a)
        require(cross.length > 1.e-12, obj.name + " — degenerate triangle")
        amount = cross.length*.5 if mm else a.dot(b.cross(c))/6
        measure += amount
        moment += (a+b+c)*(amount/(3 if mm else 4))
    require(abs(measure) > 1.e-10, obj.name + " — zero volume/area")
    center = origin+moment/measure
    tint = None
    if obj.active_material:
        tint = [max(0, min(1, x)) for x in obj.active_material.diffuse_color[:3]]
    return dict(id=obj.name, grade=grade, mm=mm, measure=abs(measure), center=xyz(center),
                color=tint, vertices=[xyz(v-center) for v in vertices],
                indices=[i for tri in triangles for i in reversed(tri)]), BVHTree.FromPolygons(
                    vertices, triangles, all_triangles=True)


def compile_scene(context):
    context.view_layer.update()
    scale = context.scene.unit_settings.scale_length
    depsgraph = context.evaluated_depsgraph_get()
    objects = sorted(context.scene.objects, key=lambda obj: obj.name)
    parts, trees, edges = [], {}, []
    for obj in objects:
        if "fabric_grade" in obj:
            require(obj.type == "MESH", obj.name + " — expected mesh")
            part, trees[obj.name] = extract(obj, depsgraph, scale)
            parts.append(part)
    require(parts, "No marked meshes")
    for obj in objects:
        if "fabric_joint" not in obj:
            continue
        kind, area = obj["fabric_joint"], float(obj["fabric_mm2"])
        require(kind in JOINTS and math.isfinite(area) and area > 0, obj.name + " — invalid joint")
        ends = [obj.get("fabric_"+k) for k in ("a", "b")]
        require(all(end and end.name in trees for end in ends) and ends[0] != ends[1],
                obj.name + " — missing or identical parts")
        position = obj.matrix_world.translation*scale
        normal = obj.matrix_world.to_3x3().col[2].normalized()
        require(normal.length > .99, obj.name + " — invalid axis")
        for end in ends:
            gap = trees[end.name].find_nearest(position)[3]
            require(gap <= TOLERANCE, f"{obj.name} → {end.name}: gap {1000*gap:.1f} mm > 12 mm")
        a, b = sorted(end.name for end in ends)
        require(not any(e["a"] == a and e["b"] == b and
                        math.dist(e["at"], xyz(position)) < .0001 for e in edges),
                obj.name + " — duplicate joint")
        edges.append(dict(a=a, b=b, at=xyz(position), axis=xyz(normal), kind=kind, mm2=area))
    return dict(format="FABRIC_ASSEMBLY_1", parts=parts, joints=edges)


def export(context):
    require(bpy.data.filepath, "Save the .blend file first")
    path = Path(bpy.data.filepath).with_suffix(".fabric.json")
    payload = compile_scene(context)
    text = json.dumps(payload, ensure_ascii=False, allow_nan=False, separators=(",", ":"))
    with NamedTemporaryFile(mode="w", dir=path.parent, encoding="utf8", delete=False) as temp:
        temp.write(text)
    Path(temp.name).replace(path)
    print("FABRIC", len(payload["parts"]), "parts", len(payload["joints"]), "joints", path)
    return path


class FABRIC_OT_part(bpy.types.Operator):
    bl_idname = "fabric.part"
    bl_label = "Назначить выбранным деталям"
    bl_options = {"REGISTER", "UNDO"}

    def execute(self, context):
        objects = [o for o in context.selected_objects if o.type == "MESH"]
        if not objects:
            self.report({"ERROR"}, "Выберите хотя бы один Mesh")
            return {"CANCELLED"}
        for obj in objects:
            tag(obj, context.scene.fabric_grade, context.scene.fabric_mm)
        return {"FINISHED"}


class FABRIC_OT_joint(bpy.types.Operator):
    bl_idname = "fabric.joint"
    bl_label = "Соединить у 3D-курсора"
    bl_options = {"REGISTER", "UNDO"}

    def execute(self, context):
        objects = [o for o in context.selected_objects if "fabric_grade" in o]
        if len(objects) != 2:
            self.report({"ERROR"}, "Выберите две размеченные детали")
            return {"CANCELLED"}
        scene = context.scene
        p = scene.cursor.location
        obj = objects[0]
        ok, _, n, _ = obj.closest_point_on_mesh(obj.matrix_world.inverted_safe() @ p)
        normal = obj.matrix_world.to_3x3().inverted_safe().transposed() @ n if ok else Vector((0, 0, 1))
        marker = bond(*objects, p, scene.fabric_joint, scene.fabric_mm2, normal)
        self.report({"INFO"}, marker.name)
        return {"FINISHED"}


class FABRIC_OT_export(bpy.types.Operator):
    bl_idname = "fabric.export_assembly"
    bl_label = "Проверить и экспортировать"

    def execute(self, context):
        try:
            path = export(context)
        except (OSError, ValueError, KeyError, TypeError) as exc:
            self.report({"ERROR"}, str(exc))
            return {"CANCELLED"}
        self.report({"INFO"}, str(path))
        return {"FINISHED"}


class FABRIC_PT_panel(bpy.types.Panel):
    bl_label = "Физика сборки"
    bl_idname = "FABRIC_PT_panel"
    bl_space_type = "VIEW_3D"
    bl_region_type = "UI"
    bl_category = "FABRIC"

    def draw(self, context):
        scene, obj = context.scene, context.object
        part = self.layout.box()
        part.label(text="Деталь • Mesh", icon="MESH_DATA")
        part.prop(scene, "fabric_grade")
        part.prop(scene, "fabric_mm")
        part.label(text="0 мм для замкнутого объёма")
        part.operator("fabric.part")
        link = self.layout.box()
        link.label(text="Связь • Empty", icon="EMPTY_AXIS")
        link.prop(scene, "fabric_joint")
        link.prop(scene, "fabric_mm2")
        link.operator("fabric.joint")
        if obj and "fabric_grade" in obj:
            self.layout.label(text=obj.name+" · "+str(obj["fabric_grade"]))
            self.layout.prop(obj, '["fabric_mm"]', text="Толщина, мм")
        if obj and "fabric_joint" in obj:
            self.layout.label(text=obj.name+" · "+str(obj["fabric_joint"]))
            for k in ("fabric_a", "fabric_b"):
                self.layout.label(text=getattr(obj.get(k), "name", "Нет детали"))
            self.layout.prop(obj, '["fabric_mm2"]', text="Площадь, мм²")
        self.layout.operator("fabric.export_assembly", icon="EXPORT")


def register():
    for cls in (FABRIC_OT_part, FABRIC_OT_joint, FABRIC_OT_export, FABRIC_PT_panel):
        bpy.utils.register_class(cls)
    scene = bpy.types.Scene
    scene.fabric_grade = bpy.props.EnumProperty(name="Материал", items=list(zip(
        GRADES, ("Сталь", "Железо", "Стекло", "Картон", "Камень"), [""]*5)))
    scene.fabric_mm = bpy.props.FloatProperty(name="Толщина, мм", min=0, default=0)
    scene.fabric_joint = bpy.props.EnumProperty(name="Связь", items=list(zip(
        JOINTS, ("Сварка", "Болт", "Герметик"), [""]*3)))
    scene.fabric_mm2 = bpy.props.FloatProperty(name="Площадь, мм²", min=.01, default=100)


if __name__ == "__main__":
    if "--export" in sys.argv:
        export(bpy.context)
    else:
        register()
