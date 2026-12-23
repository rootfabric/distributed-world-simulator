"""Build Lyra GT in Blender, or export edited mesh objects from a saved .blend."""
from math import cos, sin, pi, exp, sqrt, isfinite
from pathlib import Path
import struct
import sys
import bpy
from mathutils import Vector

HERE = Path(__file__).resolve().parent
DEST = HERE.parents[2] / "scripts/research/fabric_planet/blender_lyra.bin"
COLORS = dict(lagoon="117782", glass="183045", seal="101923", alloy="acc4d1",
              led="c5ffff", stop="ff3032", rubber="181f26", rotor="384555", brass="eca344")
materials = {}


def mix(a, b, t):
    return a + (b-a)*t


def mesh(key, kind, paint, points, faces, outward=None):
    name = key + " • " + paint
    data = bpy.data.meshes.new(name)
    data.from_pydata([(x, -z, y) for x, y, z in points], [], faces)
    data.update()
    if outward:
        x, y, z = outward
        if sum(p.normal.dot(Vector((x, -z, y))) for p in data.polygons) < 0:
            data.flip_normals()
    for poly in data.polygons:
        poly.use_smooth = True
    if paint not in materials:
        mat = bpy.data.materials.new(paint)
        mat.diffuse_color = (*[pow(n/255, 2.2) for n in bytes.fromhex(COLORS[paint])], 1)
        mat.metallic = .64 if paint in ("lagoon", "alloy") else .15
        mat.roughness = .19 if paint != "rubber" else .74
        materials[paint] = mat
    data.materials.append(materials[paint])
    obj = bpy.data.objects.new(name, data)
    obj["fabric_id"], obj["role"] = key, kind
    collection = bpy.data.collections.get(key)
    if collection is None:
        collection = bpy.data.collections.new(key)
        bpy.context.scene.collection.children.link(collection)
    collection.objects.link(obj)
    if kind == "shell":
        attr = data.attributes.new("fabric_index", "INT", "POINT")
        for i, d in enumerate(attr.data):
            d.value = i


def grid(key, paint, nx, ny, sample, outward=None, kind="solid"):
    pts = [sample(i/nx, j/ny) for j in range(ny+1) for i in range(nx+1)]
    w = nx+1
    quads = [(k, k+1, k+1+w, k+w) for k in range(w*ny) if k % w < nx]
    mesh(key, kind, paint, pts, quads, outward)


def sheet(key, sample, outward):
    grid(key, "lagoon", 64, 24, sample, outward, "shell")


# Body stations are shared by neighbouring parts. +X is the nose, Y is up in FABRIC.
def belt(x):
    return 1.298 - .017*x - .013*(x/1.64)**2


def width(y, top):
    v = (y-.39)/(top-.39)

    def section(v):
        return (1.184 + .036*sin(pi*v) - .047*exp(-v*13)
                - .009*exp(-((v-.20)*23)**2) + .021*exp(-((v-.82)*11)**2)
                - .129*v**16)

    return section(v)+(1.055-section(1))*v**5


def door(s, e):
    key = "door%d_%d" % (s, e)

    def panel(u, v):
        x = .82*e + s*(u-.5)*1.628
        h = belt(x)
        y = mix(.39, h, v)
        return x, y, s*width(y, h)

    sheet(key, panel, (0, 0, s))
    # Flat tempered side glass with a rounded upper outline, in hinge order.
    edge = [(1.57, belt(e*1.57)+.009)]
    edge.extend((pillar(e, i/14)[0]*e-.042, pillar(e, i/14)[1]-.019) for i in range(1, 15))
    edge += [(.81, 1.858), (.66, 1.868), (.39, 1.873), (.13, 1.874), (.072, 1.865), (.044, 1.839),
             (.041, belt(.041*e)+.002)]
    pts = [(e*x, y, s*1.04) for x, y in edge]
    if e*s > 0:
        pts.reverse()
    mesh(key, "window", "glass", pts, [list(range(len(pts)))], (0, 0, s))


    if e > 0:
        # One bonded mirror assembly per front door, travelling with the frame.
        def mirror(u, v):
            r = sin(pi*(.006+.988*v))
            return (1.358+.109*r*cos(2*pi*u)-.036*v,
                    1.394+.066*r*sin(2*pi*u)+.025*v, s*(1.224+.301*v))
        grid(key, "seal", 18, 10, mirror)
        grid(key, "lagoon", 10, 10, lambda u, v: (1.373+.052*cos(2*pi*u),
             1.331+.104*v+.026*sin(2*pi*u), s*(1.06+.262*v+.024*sin(2*pi*u))))


def roof(x, t):
    return 1.955 - .093*(x/1.18)**4 - .058*t**8


def pillar(e, v):
    run = 1.04 if e > 0 else .99
    x = mix(1.64, run, v)
    y = mix(belt(1.64*e), roof(run, 1), v) + .085*sin(pi*v)
    return e*x, y


def cabin():
    sheet("roof", lambda u, v: (mix(-.99, 1.04, u), roof(mix(-.99, 1.04, u), v*2-1),
                                1.055*(2*v-1)), (0, 1, 0))
    for e, end in [(-1, "rear"), (1, "front")]:
        def windshield(u, v):
            t = 2*u-1
            x, y = pillar(e, v)
            return (x + e*.059*sin(pi*v)*(1-t*t),
                    y + (.058*v+.04*(1-v))*(1-t**8), 1.055*t)

        grid(end+"_glass", "glass", 40, 14, windshield, (e, 1, 0))
        for s in [-1, 1]:
            # Wrap a painted tubular A/C pillar along the raked screen.
            key = "post%d_%d" % (s, e)

            def frame(u, v):
                x, y = pillar(e, v)
                return x+.048*cos(2*pi*u), y, s*(1.041+.045*sin(2*pi*u))

            grid(key, "lagoon", 12, 18, frame)
            door(s, e)


def cap(e, u, t):
    # Hood and deck have a transverse crown and curved leading edge.
    x = mix(1.64, 2.988-.152*t**4, u)
    z = (1.055+.065*sin(pi*u)-.026*u**6)*t
    h = belt(1.64*e) - (.198 if e > 0 else .075)*(.55*u**2.1+.45*u**6) + .019*sin(pi*u)
    y = h + (.04+.029*sin(pi*u))*(1-t**8) + .019*sin(pi*u)*exp(-((abs(t)-.69)*17)**2)
    return e*x, y, z


def wing(e, s, u, v):
    x, top, z = cap(e, u, s)
    if v == 1:
        return x, top, z
    # Redistribute the lower vertices around the tyre, retaining all 65 samples.
    if u < .125:
        bx, low = mix(1.64, 1.75, u*8), .39+.045*(u*8)**3
    elif u > .875:
        bx, low = mix(2.77, 2.861, (u-.875)*8), .39+.045*((1-u)*8)**3
    else:
        a = pi*(u-.125)/.75
        bx, low = 2.26-.51*cos(a), .435+.51*sin(a)
    y = mix(low, top, v)
    flare = .09*sin(pi*u)**2 * exp(-v*3.7)*(1-v*v)
    w = width(y, top) + flare + (abs(z)-1.055)*v**5 - .062*u**8*(1-v**5)
    return mix(e*bx, x, v), y, s*w


def nose(e, t, v, depth=0):
    bx, by, bz = wing(e, 1, 1, v)
    hx, hy, hz = cap(e, 1, t)
    x = abs(bx)+(.152+.046*sin(pi*v))*(1-t**4)+depth
    return e*x, by+v*(hy-cap(e, 1, 1)[1]), bz*t


def fascia(e, end):
    sheet(end+"_cover", lambda u, v: cap(e, u, v*2-1), (0, 1, 0))
    for s in [-1, 1]:
        key = end+("_l" if s < 0 else "_r")
        sheet("wing_"+key, lambda u, v: wing(e, s, u, v), (0, 0, s))
        grid("light_"+key, "led" if e > 0 else "stop", 22, 4,
             lambda u, v: nose(e, s*(.48+.49*u), .809+.058*u+.058*v*(1-.55*u), .023), (e, 0, 0))
        for i in range(3):
            grid("light_"+key, "led" if e > 0 else "stop", 3, 2,
                 lambda u, v: nose(e, s*(.73+.065*i+.035*u+.022*v), .765+.06*v+.01*i, .021), (e, 0, 0))
    key = end+"_face"
    grid(key, "lagoon", 48, 20, lambda u, v: nose(e, u*2-1, mix(.282, 1, v)), (e, 0, 0))
    grid(key, "seal", 50, 8, lambda u, v: nose(e, (u*2-1)*.987,
         .697+.19*v+(.083-.036*v)*(u*2-1)**4, .012), (e, 0, 0))
    grid(key, "alloy", 30, 2, lambda u, v: nose(e, u-.5, .823+.012*v, .019), (e, 0, 0))
    for s in [-1, 1]:
        grid(key, "alloy", 12, 2, lambda u, v: nose(e, s*(u-.5)*.092,
             .83-.067*sin(pi*u)+.025*v, .029), (e, 0, 0))
        grid(key, "seal", 9, 8, lambda u, v: nose(e, s*(.705+.177*u+.044*v),
             .27+.32*v-.065*(1-u)**3, .01), (e, 0, 0))
    key = end+"_bar"
    grid(key, "seal", 48, 8, lambda u, v: nose(e, 2*u-1, v*.296, .022), (e, 0, 0))
    grid(key, "seal", 36, 6, lambda u, v: nose(e, (2*u-1)*(.65-.11*v),
         .21+.28*v-.049*(2*u-1)**6, .023), (e, 0, 0))
    for i in range(4):
        grid(key, "rotor", 28, 1, lambda u, v: nose(e, (2*u-1)*(.57-i*.018),
             .24+i*.059+v*.012, .029), (e, 0, 0))
    grid(key, "alloy", 36, 2, lambda u, v: nose(e, (2*u-1)*.965,
         .061+.027*v+.062*(2*u-1)**6, .031), (e, 0, 0))


    # Undertray and wraparound corners finish the lower lip.
    grid(key, "seal", 36, 4, lambda u, v: (nose(e, 2*u-1, 0, .022)[0]-e*.19*v,
         .39+.02*v, nose(e, 2*u-1, 0)[2]), (0, -1, 0))


def wheel(e, end, s):
    # Inner wheel housings are carried by the axle frame, independent of the skins.
    def inner(u, v):
        angle = pi*u
        r = .509+.029*(1-v)
        return (e*(2.26-r*cos(angle)), .435+r*sin(angle), s*(.617+.571*v))

    grid(end, "seal", 48, 4, inner)
    grid(end, "seal", 48, 3, lambda u, v: (e*(2.26-.535*cos(pi*u)),
         .435+.535*sin(pi*u)*v, s*.618), (0, 0, s))

    key = "wheel_"+end+("_l" if s < 0 else "_r")

    def circle(r, angle, d):
        return e*2.26+r*cos(angle), .435+r*sin(angle), s*(1.075+d)

    def lathe(paint, profile):
        grid(key, paint, 64, len(profile)-1,
             lambda u, v: circle(profile[round(v*(len(profile)-1))][0], 2*pi*u,
                                 profile[round(v*(len(profile)-1))][1]))

    lathe("rubber", [(.31,-.168),(.37,-.177),(.408,-.16),(.429,-.12),(.435,0),
                     (.429,.12),(.408,.16),(.37,.177),(.339,.172),(.32,.18),(.309,.168)])
    lathe("alloy", [(.319,.165),(.318,.182),(.304,.183),(.30,.162)])
    lathe("rotor", [(.30,.165),(.297,.128),(.001,.128)])
    lathe("seal", [(.09,.156),(.078,.191),(.001,.191)])
    lathe("brass", [(.052,.192),(.046,.195),(.001,.195)])
    for i in range(10):
        grid(key, "alloy", 4, 9, lambda u, v: circle(.073+.235*v, i*pi/5+.33*v+(.31-.21*v)*u,
             .176-.014*sin(v*pi)+.009*sin(u*pi)), (0, 0, s))


def build():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    cabin()
    for e, end in [(-1, "rear"), (1, "front")]:
        fascia(e, end)
        for s in [-1, 1]:
            wheel(e, end, s)
    for area in bpy.context.screen.areas:
        if area.type == "VIEW_3D":
            view = area.spaces.active
            view.shading.color_type = "MATERIAL"
            view.shading.show_cavity = True
            view.region_3d.view_location = (0, 0, .86)
            view.region_3d.view_distance = 8.3
            view.region_3d.view_rotation = Vector((-5, 7, -2.35)).to_track_quat("-Z", "Y")
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=str(HERE/"Lyra_GT.blend"), compress=True)


def export():
    # Only the actual mesh datablocks in this scene feed FABRIC. Combine trim by
    # part and material, so a wheel with ten spokes needs one alloy draw surface.
    groups = {}
    bpy.context.view_layer.update()
    for obj in sorted(bpy.context.scene.objects, key=lambda ob: ob.name):
        if "fabric_id" not in obj:
            continue
        role = obj["role"]
        if obj.type != "MESH" or obj.modifiers or role not in ("shell", "window", "solid"):
            raise ValueError(obj.name + ": expected an applied mesh")
        data = obj.data
        group = (obj["fabric_id"], role, obj.active_material.name)
        verts, indices = groups.setdefault(group, ([], []))
        start = len(verts)
        if role != "solid" and start:
            raise ValueError("Duplicate panel " + str(group))
        if role == "shell":
            ids = data.attributes["fabric_index"].data
            if [d.value for d in ids] != list(range(65*25)) or len(data.polygons) != 64*24:
                raise ValueError(obj.name + ": preserve the 65 × 25 grid")
            for i, poly in enumerate(data.polygons):
                k = i+i//64
                if set(poly.vertices) != {k, k+1, k+65, k+66} or poly.area < 1e-7:
                    raise ValueError(obj.name + ": invalid shell topology")
        for vertex in data.vertices:
            x, y, z = obj.matrix_world @ vertex.co
            if not all(map(isfinite, (x, y, z))):
                raise ValueError(obj.name + ": invalid vertex")
            verts.append((x, z, -y))
        if role == "solid":
            data.calc_loop_triangles()
            for tri in data.loop_triangles:
                indices.extend(start+i for i in reversed(tri.vertices))
    expected = {"roof", "front", "rear"}
    for end in ["front", "rear"]:
        expected.update(end+"_"+p for p in ("cover", "glass", "face", "bar"))
        expected.update(p+"_"+end+"_"+s for p in ("light", "wing", "wheel") for s in "lr")
    for s in (-1, 1):
        for e in (-1, 1):
            expected.update(["door%d_%d" % (s, e), "post%d_%d" % (s, e)])
    for key in expected:
        if key.startswith(("door", "wing")) or key.endswith("_cover") or key == "roof":
            if (key, "shell", "lagoon") not in groups:
                raise ValueError("Missing sheet " + key)
        if key.startswith("door"):
            outline = groups[(key, "window", "glass")][0]
            if len(outline) < 3 or any(abs(abs(p[2])-1.04) > .0001 for p in outline):
                raise ValueError("Side glass must stay in the door plane")
            # The door uses a triangle fan for both rays and broken glass.
            # Every other point must lie on the same side of each directed edge.
            turns = [(b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0])
                     for a, b in zip(outline, outline[1:]+outline[:1])
                     for c in outline if c != a and c != b]
            if not turns or not (min(turns) > 1e-9 or max(turns) < -1e-9):
                raise ValueError(key + ": side glass outline must be convex")
    if set(g[0] for g in groups) != expected or len(groups) != 63:
        raise ValueError("Unexpected parts or material groups: %s" % len(groups))
    body = bytearray(b"LYR1"+struct.pack("<I", len(groups)))
    for (key, role, paint), (pts, indices) in sorted(groups.items()):
        name = (key+" "+role+" "+paint+" "+COLORS[paint]).encode("ascii")
        body += struct.pack("<III", len(name), len(pts), len(indices)) + name
        body += b"".join(struct.pack("<fff", *p) for p in pts)
        body += struct.pack("<%dI" % len(indices), *indices)
    DEST.write_bytes(body)
    print("LYRA", len(expected), "parts", len(groups), "groups", len(body), "bytes")


if "--build" in sys.argv:
    build()
elif "--export-only" not in sys.argv:
    raise ValueError("Use --export-only with the saved scene, or --build to recreate it")
export()
