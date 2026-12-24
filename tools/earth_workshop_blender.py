"""Run from Blender's Text Editor with the parts selected, then use «Из Blender».

Blender X, Z, -Y correspond to the workshop's X, Y, Z. One Blender metre
is 100 cm. Mesh objects may specify earth_shape and earth_finish properties.
No scripts, external references, mesh resources or files are sent to the game.
"""
import json

import bpy
from mathutils import Vector

SHAPES = ("box", "beam", "panel", "cylinder", "wedge")
FINISHES = ("paint", "trim", "timber", "frame", "safety", "zinc", "oak",
            "deck", "lens", "rubber", "charge")


def earth(v):
    return Vector((v.x, v.z, -v.y))


def signed_axis(v):
    unit = earth(v.normalized())
    i = max(range(3), key=lambda j: abs(unit[j]))
    if abs(unit[i]) < .999999 or any(abs(unit[j]) > .00001 for j in range(3) if j != i):
        raise ValueError("Нужны повороты кратно 90°")
    return "xyz"[i] if unit[i] > 0 else "XYZ"[i]


def part(obj, factor):
    if obj.type != "MESH" or not obj.data.vertices:
        raise ValueError("Выберите только объекты Mesh с геометрией")
    if obj.modifiers:
        raise ValueError("Примените модификаторы перед экспортом")
    matrix = obj.matrix_world
    local = matrix.to_3x3()
    if local.determinant() <= 0:
        raise ValueError("Примените отражение или исправьте нулевой масштаб")
    axes = "".join(signed_axis(v) for v in (local.col[0], local.col[2], -local.col[1]))
    if len(set(axes.lower())) != 3:
        raise ValueError("Недопустимый сдвиг осей")
    bounds = [Vector(v) for v in obj.bound_box]
    corners = [earth(matrix @ v)*factor for v in bounds]
    lo = [min(v[k] for v in corners) for k in range(3)]
    dim = [max(v[k] for v in corners)-lo[k] for k in range(3)]
    shape = obj.get("earth_shape", "box")
    if shape not in SHAPES:
        raise ValueError("Допустимые earth_shape — " + ", ".join(SHAPES))
    # Never silently replace an arbitrary imported model by its bounding box.
    if "earth_shape" not in obj:
        actual = {tuple(round(c, 6) for c in v.co) for v in obj.data.vertices}
        expected = {tuple(round(c, 6) for c in v) for v in bounds}
        if actual != expected or len(obj.data.polygons) != 6:
            raise ValueError("Для сложного меша явно задайте форму-замену earth_shape")
    if any(abs(x-round(x)) > .002 or round(x) not in range(1, 601) for x in dim):
        raise ValueError("Размеры должны составлять от 1 до 600 целых сантиметров")
    if shape == "cylinder":
        i = "xyz".index(axes[1].lower())
        if round(dim[(i+1)%3]) != round(dim[(i+2)%3]):
            raise ValueError("У цилиндра должно быть круглое сечение")
    material = obj.active_material
    color = material.name.split(".")[0].lower() if material else "paint"
    finish = obj.get("earth_finish", color)
    if finish not in FINISHES:
        raise ValueError("Укажите earth_finish или имя материала из " + ", ".join(FINISHES))
    return shape, lo, list(map(round, dim)), finish, axes[:2]


def export_selection():
    objects = sorted(bpy.context.selected_objects, key=lambda x: x.name)
    if not 1 <= len(objects) <= 32:
        raise ValueError("Выберите от 1 до 32 деталей")
    rows = []
    bpy.context.view_layer.update()
    for obj in objects:
        try:
            rows.append(part(obj, 100*bpy.context.scene.unit_settings.scale_length))
        except ValueError as exc:
            raise ValueError(f"{obj.name} — {exc}") from exc
    base = [min(row[1][k] for row in rows) for k in range(3)]
    tokens = []
    for shape, lo, dim, finish, axes in rows:
        offset = [x-y for x, y in zip(lo, base)]
        if any(abs(x-round(x)) > .002 or round(x)+width > 600 for x, width in zip(offset, dim)):
            raise ValueError("Выровняйте грани по сетке в 1 см и проверьте общий размер до 6 м")
        fields = [shape, *map(round, offset), *dim, finish, "", axes]
        tokens.append(",".join(map(str, fields)))
    return json.dumps(dict(schema="earth.parts.v1", pieces=tokens), separators=(",", ":"))


if __name__ == "__main__":
    payload = export_selection()
    bpy.context.window_manager.clipboard = payload
    print("Earth Workshop — скопировано деталей", len(bpy.context.selected_objects))
