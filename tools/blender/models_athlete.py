"""Rigged + animated human athlete (replaces the old "bean" runner).

Look: stylised track athlete after the reference sheet - racerback singlet with side
panels and piping, half-tights, knee-high compression socks, armband, watch, hair bun,
race bib with a number, unbranded running shoes. No real-world logos.

Mesh: every body part is a loft (rings of an elliptic cross-section swept along a polyline)
with analytic skin weights per ring, so joints bend smoothly (profiles are
Catmull-Rom interpolated, so no subdivision pass is needed). ~10k triangles, one material per colour zone; colour borders follow grid lines.

Skeleton: names follow Godot's SkeletonProfileHumanoid, so animations retarget to any
humanoid (Mixamo etc.) model the user drops in later.
    Root > Hips > Spine > Chest > Neck > Head
                         Chest > {Left,Right}Shoulder (clavicle) > UpperArm > LowerArm > Hand
           Hips > {Left,Right}UpperLeg > LowerLeg > Foot > Toes

Axis convention (Blender: +Z up, character faces -Y, its left is +X):
every bone is rolled so its local X equals world +X (as close as the bone allows), so
rotation about local X is a forward/back pitch everywhere:
    rx > 0  tips the TOP of a bone forward and its BOTTOM backward
            spine/chest: lean forward     | upper leg: swing back   | lower leg: bend knee
            upper arm: swing back         | lower arm: (-) flex elbow| foot: toe down
    rz      for limbs hanging down: + moves toward -X (left limb inward, right limb outward)
    ry      twist about the bone (hips/chest: yaw)
    ly      pose location along the bone's Y (hips/root: up)
Shoulder (clavicle) bones run sideways, so they are rolled with local X = world +Z instead:
    rx      left: + retracts (shoulder back), right: + protracts (shoulder forward)
    rz      + depresses, - elevates (both sides)

Clips (60 fps, in place): Idle, Jog, Run, Sprint (generated gait cycles, see LOCO), Jump, Hurdle, Hurdle_R,
Fall, Slide, Stumble, Set (blocks), Tired (additive)
"""
import math

import bmesh
import bpy
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

from bhelpers import *  # noqa: F401,F403

FPS = 60
X = Vector((1, 0, 0))

# ---------------------------------------------------------------- skeleton

def _sym(name):
    return [("Left" + name, 1), ("Right" + name, -1)]


JOINTS = {
    "hip": (0.095, 0.0, 0.93), "knee": (0.10, -0.005, 0.50), "ankle": (0.105, 0.01, 0.095),
    "ball": (0.105, -0.085, 0.03), "toe": (0.105, -0.15, 0.03),
    "shoulder": (0.192, 0.0, 1.405), "elbow": (0.235, 0.01, 1.12), "wrist": (0.258, 0.0, 0.88),
    "hand_end": (0.266, -0.005, 0.76),
}


def _j(name, side):
    x, y, z = JOINTS[name]
    return Vector((x * side, y, z))


def _bone_specs():
    s = [
        ("Root", (0, 0, 0), (0, 0, 0.2), None),
        ("Hips", (0, 0, 0.94), (0, 0, 1.04), "Root"),
        ("Spine", (0, 0, 1.04), (0, 0, 1.18), "Hips"),
        ("Chest", (0, 0, 1.18), (0, 0, 1.44), "Spine"),
        ("Neck", (0, 0, 1.46), (0, 0, 1.58), "Chest"),
        ("Head", (0, 0, 1.58), (0, 0, 1.78), "Neck"),
    ]
    for side_name, sd in (("Left", 1), ("Right", -1)):
        s += [
            (side_name + "UpperLeg", _j("hip", sd), _j("knee", sd), "Hips"),
            (side_name + "LowerLeg", _j("knee", sd), _j("ankle", sd), side_name + "UpperLeg"),
            (side_name + "Foot", _j("ankle", sd), _j("ball", sd), side_name + "LowerLeg"),
            (side_name + "Toes", _j("ball", sd), _j("toe", sd), side_name + "Foot"),
            (side_name + "Shoulder", (sd * 0.03, -0.005, 1.415), _j("shoulder", sd), "Chest"),
            (side_name + "UpperArm", _j("shoulder", sd), _j("elbow", sd), side_name + "Shoulder"),
            (side_name + "LowerArm", _j("elbow", sd), _j("wrist", sd), side_name + "UpperArm"),
            (side_name + "Hand", _j("wrist", sd), _j("hand_end", sd), side_name + "LowerArm"),
        ]
    return s


def _build_rig():
    bpy.ops.object.armature_add(enter_editmode=True, location=(0, 0, 0))
    rig = bpy.context.active_object
    rig.name = "AthleteRig"
    rig.data.name = "AthleteRig"
    eb = rig.data.edit_bones
    for b in list(eb):
        eb.remove(b)
    for name, head, tail, parent in _bone_specs():
        b = eb.new(name)
        b.head = Vector(head)
        b.tail = Vector(tail)
        d = (b.tail - b.head).normalized()
        ref = Vector((0, 0, 1)) if name.endswith("Shoulder") else X   # clavicles: X = up
        x_axis = (ref - d * ref.dot(d)).normalized()
        b.align_roll(x_axis.cross(d))        # bone Z = X x Y  ->  bone X == x_axis
        if parent:
            b.parent = eb[parent]
            b.use_connect = False
    bpy.ops.object.mode_set(mode="OBJECT")
    for pb in rig.pose.bones:
        pb.rotation_mode = "XYZ"
    return rig


# ---------------------------------------------------------------- loft mesh

def _frame(t):
    """ring axes for a path tangent t: u ~ world X (side), v = toward the character's front."""
    u = X - t * X.dot(t)
    if u.length < 1e-4:
        u = Vector((0, 1, 0)) - t * t.y
    u.normalize()
    v = t.cross(u).normalized()
    if v.y > 0:                     # front is -Y
        v = -v
    return u, v


def _cr(p0, p1, p2, p3, t):
    t2, t3 = t * t, t * t * t
    return 0.5 * (2 * p1 + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (-p0 + 3 * p1 - 3 * p2 + p3) * t3)


def sample_profile(keys, xs):
    """keys: [(x, (values...))] sorted by x; Catmull-Rom through them at every x in xs."""
    out = []
    n = len(keys)
    for x in xs:
        i = 0
        while i < n - 2 and x > keys[i + 1][0]:
            i += 1
        x1, v1 = keys[i]
        x2, v2 = keys[i + 1]
        v0 = keys[max(i - 1, 0)][1]
        v3 = keys[min(i + 2, n - 1)][1]
        t = 0.0 if x2 == x1 else min(max((x - x1) / (x2 - x1), 0.0), 1.0)
        out.append(tuple(_cr(a, b, c, d, t) for a, b, c, d in zip(v0, v1, v2, v3)))
    return out


def stations(x0, x1, step, breaks=()):
    """evenly spaced coordinates from x0 to x1 plus exact colour-boundary breaks."""
    n = max(2, int(round(abs(x1 - x0) / step)) + 1)
    xs = {round(x0 + (x1 - x0) * i / (n - 1), 4) for i in range(n)}
    lo, hi = min(x0, x1), max(x0, x1)
    xs |= {round(b, 4) for b in breaks if lo < b < hi}
    xs = sorted(xs)
    # drop stations closer than 6 mm to a break (avoids sliver rings)
    keep = []
    for x in xs:
        if x in breaks or all(abs(x - b) > 0.006 for b in breaks):
            keep.append(x)
    return keep if x0 < x1 else keep[::-1]


def _g(x, x0, s):
    return math.exp(-((x - x0) / s) ** 2)


def _ga(a, a0, s):
    """gaussian in ring angle (degrees, wraps)."""
    d = (a - a0 + 180.0) % 360.0 - 180.0
    return math.exp(-(d / s) ** 2)


# per-athlete build (set by gen_athlete from the variant): MASS scales limb and shoulder girth,
# RELIEF scales every muscle belly / landmark (bump) - lean 400 m runner ~0.9, power sprinter ~1.25
BUILD = dict(mass=1.0, relief=1.0)
RELIEF_BASE = 1.7          # muscle relief over the original (too smooth, mannequin-like) forms


def _girth(k):
    """radius factor for a body part: k = how much the part grows with muscle mass"""
    return 1.0 + k * (BUILD["mass"] - 1.0)


def _set_cavity(me, values=None):
    """per-vertex float attribute "Cav" (muscle cavity), 1.0 where no values are given; turned
    into the exported corner colours by _merge_materials"""
    attr = me.attributes.get("Cav") or me.attributes.new("Cav", "FLOAT", "POINT")
    for i, d in enumerate(attr.data):
        d.value = values[i] if values is not None and i < len(values) else 1.0


# merged kit palette: material key -> cloth kind (athlete_cloth.gdshader: 0 lycra, 1 knit,
# 2 trim, 3 shoe mesh, 4 plain - bib, ink, sole, wristband, eyes)
CLOTH_KINDS = {"kit": 0, "kit_short": 0, "panel": 0, "piping": 2, "badge": 2, "sock": 1, "sock_band": 1,
               "band": 4, "shoe": 3, "shoe_accent": 3, "sole": 4, "bib": 4, "ink": 4,
               "eye": 4, "sclera": 4, "iris": 4}


def _mat_rough(m):
    bsdf = m.node_tree.nodes.get("Principled BSDF") if m.node_tree else None
    return bsdf.inputs["Roughness"].default_value if bsdf else 0.6


def _merge_materials(obj, mats, name):
    """20 material slots -> 4 (Skin, Cloth, Hair, Brow): one draw call each per athlete.
    Corner colour "Col":
      skin faces   rgb = tint (1, lips: lip / skin colour), a = muscle cavity
      cloth faces  rgb = colour x cavity, a = (kind + roughness) / 5
      hair / brow  white"""
    me = obj.data
    key_of = {m.name: k for k, m in mats.items()}
    slots = [key_of.get(m.name, "skin") if m else "skin" for m in me.materials]
    cav_attr = me.attributes.get("Cav")
    cav = [d.value for d in cav_attr.data] if cav_attr else [1.0] * len(me.vertices)
    skin_lin = mats["skin"].diffuse_color[:3]
    lip_tint = tuple(min(1.0, l / max(sk, 1e-4)) for l, sk in zip(mats["lip"].diffuse_color[:3], skin_lin))
    cloth = mat("Cloth_" + name, (1.0, 1.0, 1.0), 0.6)
    order = {"skin": 0, "cloth": 1, "hair": 2, "brow": 3}
    col = me.color_attributes.new("Col", "BYTE_COLOR", "CORNER")
    new_idx = []
    for poly in me.polygons:
        k = slots[poly.material_index]
        for li in poly.loop_indices:
            c = cav[me.loops[li].vertex_index]
            if k in ("skin", "lip"):
                rgb, a = (lip_tint if k == "lip" else (1.0, 1.0, 1.0)), c
            elif k in CLOTH_KINDS:
                base = mats[k].diffuse_color[:3]
                kc = 1.0 - 0.75 * (1.0 - c)
                rgb = tuple(x * kc for x in base)
                a = (CLOTH_KINDS[k] + min(max(_mat_rough(mats[k]), 0.05), 0.9)) / 5.0
            else:
                rgb, a = (1.0, 1.0, 1.0), 1.0
            col.data[li].color = (*rgb, a)
        new_idx.append(order["cloth" if k in CLOTH_KINDS else ("skin" if k == "lip" else k)])
    me.materials.clear()
    for m in (mats["skin"], cloth, mats["hair"], mats["brow"]):
        me.materials.append(m)
    for poly, i in zip(me.polygons, new_idx):
        poly.material_index = i
    if cav_attr:
        me.attributes.remove(me.attributes["Cav"])
    me.color_attributes.active_color = col
    me.color_attributes.render_color_index = me.color_attributes.active_color_index


def loft(name, rings, mats, rule, segs=16, bump=None, region=0):
    """rings: list of dict(c, rx, rf, rb, w={bone: w}, x=<coordinate for rule>[, rxi, side]).
    Faces are coloured per (ring band, column) by rule(x_mid, angle_deg) -> material key, so colour
    borders follow the grid lines exactly. Ends are capped.
    bump(x, angle_deg) -> metres pushed out along the ring's radial direction (muscle bellies,
    bony landmarks, tendons). UVs: UVMap = (around 0..1, metres along the part);
    Region = (part id, 0..1 along the part) for the skin / cloth shaders.
    Colour attribute "Col" (rgb = cavity 1..~0.6): the grooves between muscle bellies, from the
    curvature of the bump field, so the definition reads under flat light and without SSAO."""
    keys = list(mats.keys())
    bm = bmesh.new()
    deform = bm.verts.layers.deform.verify()
    groups = {}
    loops = []
    bvals = []                           # bump per (ring, column) for the cavity term
    n = len(rings)

    def put_w(vert, w):
        for bone, val in w.items():
            gi = groups.setdefault(bone, len(groups))
            vert[deform][gi] = val
    for i, r in enumerate(rings):
        c = Vector(r["c"])
        a = Vector(rings[max(i - 1, 0)]["c"])
        b = Vector(rings[min(i + 1, n - 1)]["c"])
        u, v = _frame((b - a).normalized())
        ring = []
        brow = []
        for k in range(segs):
            ang = 2 * math.pi * k / segs
            ca, sa = math.cos(ang), math.sin(ang)
            rx = r["rxi"] if ("rxi" in r and ca * r.get("side", 1) < 0) else r["rx"]
            ry = r["rf"] if sa > 0 else r["rb"]
            off = u * (rx * ca) + v * (ry * sa)
            bv = 0.0
            if bump is not None:
                bv = bump(r["x"], math.degrees(ang)) * RELIEF_BASE * BUILD["relief"]
                off += off.normalized() * bv
            brow.append(bv)
            vert = bm.verts.new(c + off)
            put_w(vert, r["w"])
            ring.append(vert)
        loops.append(ring)
        bvals.append(brow)
    arc = [0.0]
    for i in range(1, n):
        arc.append(arc[-1] + (Vector(rings[i]["c"]) - Vector(rings[i - 1]["c"])).length)
    total = max(arc[-1], 1e-6)
    uv = bm.loops.layers.uv.new("UVMap")
    reg = bm.loops.layers.uv.new("Region")
    for i in range(n - 1):
        xm = 0.5 * (rings[i]["x"] + rings[i + 1]["x"])
        for k in range(segs):
            k2 = (k + 1) % segs
            f = bm.faces.new((loops[i][k], loops[i][k2], loops[i + 1][k2], loops[i + 1][k]))
            f.material_index = keys.index(rule(xm, (k + 0.5) * 360.0 / segs))
            for lp, (uu, ii) in zip(f.loops, ((k, i), (k + 1, i), (k + 1, i + 1), (k, i + 1))):
                lp[uv].uv = (uu / segs, arc[ii])
                lp[reg].uv = (region, arc[ii] / total)
    for idx, nb in ((0, 1), (n - 1, n - 2)):
        r = rings[idx]
        c = Vector(r["c"])
        centre = bm.verts.new(c + (c - Vector(rings[nb]["c"])).normalized() * 0.3 * min(r["rx"], r["rf"]))
        put_w(centre, r["w"])
        for k in range(segs):
            f = bm.faces.new((loops[idx][k], loops[idx][(k + 1) % segs], centre))
            f.material_index = keys.index(rule(r["x"], (k + 0.5) * 360.0 / segs))
            for lp in f.loops:
                lp[uv].uv = (0.5, arc[idx])
                lp[reg].uv = (region, arc[idx] / total)
    bm.normal_update()
    # cavity: a vertex below the mean of its neighbours lies in a groove (positive Laplacian)
    cav = []
    for i in range(n):
        for k in range(segs):
            b0 = bvals[i][k]
            nb = (bvals[max(i - 1, 0)][k] + bvals[min(i + 1, n - 1)][k] +
                  bvals[i][(k - 1) % segs] + bvals[i][(k + 1) % segs]) * 0.25
            lap = nb - b0
            cav.append(max(0.62, 1.0 - min(max(lap, 0.0) * 120.0, 0.32) - min(max(-b0, 0.0) * 6.0, 0.08)))
    cav += [1.0, 1.0]                    # the two cap centres
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    _set_cavity(me, cav)
    for k in keys:
        me.materials.append(mats[k])
    obj = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(obj)
    for bone, gi in sorted(groups.items(), key=lambda kv: kv[1]):
        obj.vertex_groups.new(name=bone)
    activate(obj)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.normals_make_consistent(inside=False)
    bpy.ops.object.mode_set(mode="OBJECT")
    for p in me.polygons:
        p.use_smooth = True
    return obj


def weighted(obj, weights):
    """assign the whole object to bones {bone: w}."""
    for bone, w in weights.items():
        vg = obj.vertex_groups.get(bone) or obj.vertex_groups.new(name=bone)
        vg.add(list(range(len(obj.data.vertices))), w, "REPLACE")
    return obj


def ellipsoid(name, centre, radii, weights, seg=20, rings=12):
    o = sphere(name, 1.0, centre, radii, None, seg=seg, rings=rings)
    apply_scale(o)
    return weighted(o, weights)


def _blend(t, a, b, t0, t1):
    """weights a->b as t goes t0->t1 (smoothstep)."""
    s = min(max((t - t0) / (t1 - t0), 0.0), 1.0)
    s = s * s * (3 - 2 * s)
    if s <= 0.0:
        return {a: 1.0}
    if s >= 1.0:
        return {b: 1.0}
    return {a: 1.0 - s, b: s}


# colour boundaries (heights in metres)
Z_SHORTS = 0.99        # singlet hem / shorts waistband
Z_ARMHOLE = 1.37
Z_NECK = 1.405
Z_BADGE = (1.30, 1.35)
Z_TIGHTS = 0.585       # half-tights hem
Z_SOCK = (0.11, 0.38, 0.405)


def _torso_w(z):
    if z < 1.11:
        return _blend(z, "Hips", "Spine", 0.98, 1.10)
    if z < 1.44:
        return _blend(z, "Spine", "Chest", 1.12, 1.24)
    if z < 1.53:
        return _blend(z, "Chest", "Neck", 1.44, 1.52)
    return _blend(z, "Neck", "Head", 1.57, 1.62)


TORSO = [  # z, half-width, front, back  (athletic V shape) ... then the neck
    (0.84, (0.085, 0.050, 0.055)), (0.88, (0.150, 0.083, 0.086)), (0.95, (0.172, 0.092, 0.104)),
    (1.02, (0.158, 0.088, 0.100)), (1.09, (0.140, 0.082, 0.082)), (1.16, (0.146, 0.090, 0.084)),
    (1.24, (0.165, 0.108, 0.090)), (1.32, (0.182, 0.116, 0.096)), (1.385, (0.192, 0.104, 0.098)),
    (1.43, (0.170, 0.080, 0.094)), (1.465, (0.124, 0.066, 0.082)), (1.49, (0.084, 0.060, 0.068)),
    (1.53, (0.066, 0.056, 0.060)), (1.62, (0.061, 0.054, 0.056)),
]


KIT_STYLE = ["side"]     # side panels only / band / split / stripe (set per athlete)


def _torso_rule(z, ang):
    rad = math.radians(ang)
    side = abs(math.cos(rad))            # 1 at the flanks
    front = math.sin(rad) > 0
    from_side = math.degrees(math.acos(min(side, 1.0)))   # 0 at the flank, 90 at front/back centre
    if z > 1.49:
        return "skin"
    if z < Z_SHORTS:
        return "kit_short"
    if z > Z_ARMHOLE and from_side < 50:
        return "skin"                    # open shoulders (racerback)
    if z > Z_NECK and ((front and from_side > 70) or (not front and from_side < 74)):
        return "skin"                    # scoop neck at the front, racer cut at the back
    style = KIT_STYLE[0]
    if style == "band" and 1.225 < z < 1.305:
        return "panel"                   # chest band, all round
    if style == "split" and z > 1.27:
        return "panel"                   # two-tone: shoulders and upper chest
    if style == "stripe" and from_side > 76 and z < Z_ARMHOLE:
        return "panel"                   # broad centre stripe, front and back (follows the grid: crisp)
    if from_side < 36:
        return "panel"
    if from_side < 45:
        return "piping"
    if front and Z_BADGE[0] < z < Z_BADGE[1] and 50 < ang < 72:
        return "badge"                   # flag patch on the left chest
    return "kit"


def _torso_bump(z, a):
    """athletic torso: angle 90 = front, 270 = back, 0 = the athlete's left side."""
    b = 0.0
    for a0 in (62.0, 118.0):                                    # pectorals + their lower crease
        b += 0.011 * _g(z, 1.322, 0.04) * _ga(a, a0, 26) - 0.004 * _g(z, 1.268, 0.012) * _ga(a, a0, 30)
    b -= 0.003 * _g(z, 1.30, 0.06) * _ga(a, 90, 8)              # sternum
    b += 0.004 * _g(z, 1.15, 0.07) * (_ga(a, 78, 10) + _ga(a, 102, 10))   # rectus abdominis
    b -= 0.0025 * _g(z, 1.15, 0.08) * _ga(a, 90, 5)             # linea alba
    for zz in (1.105, 1.155, 1.205):                            # tendinous intersections
        b -= 0.0015 * _g(z, zz, 0.008) * _ga(a, 90, 22)
    b += 0.004 * _g(z, 1.06, 0.03) * (_ga(a, 8, 25) + _ga(a, 172, 25))   # obliques
    for zz in (1.22, 1.25, 1.28):                               # serratus
        b += 0.0015 * _g(z, zz, 0.008) * (_ga(a, 35, 12) + _ga(a, 145, 12))
    b += 0.008 * _g(z, 1.29, 0.06) * (_ga(a, 215, 30) + _ga(a, 325, 30))  # latissimus
    b -= 0.005 * _g(z, 1.2, 0.18) * _ga(a, 270, 7)              # spine groove
    b += 0.005 * _g(z, 1.36, 0.03) * (_ga(a, 240, 14) + _ga(a, 300, 14))  # scapulae
    b += 0.010 * _g(z, 1.45, 0.03) * (_ga(a, 250, 40) + _ga(a, 290, 40))   # trapezius
    b += 0.004 * _g(z, 1.47, 0.03) * (_ga(a, 20, 30) + _ga(a, 160, 30))    # its upper edge to the neck
    b += 0.004 * _g(z, 1.415, 0.008) * (_ga(a, 60, 18) + _ga(a, 120, 18))  # clavicles
    b -= 0.003 * _g(z, 1.44, 0.012) * (_ga(a, 65, 14) + _ga(a, 115, 14))  # hollow above them
    b += 0.0035 * _g(z, 1.51, 0.03) * (_ga(a, 58, 14) + _ga(a, 122, 14))  # sternocleidomastoid
    b += 0.004 * _g(z, 0.97, 0.03) * (_ga(a, 245, 30) + _ga(a, 295, 30))  # upper glutes
    b -= 0.004 * _g(z, 0.93, 0.05) * _ga(a, 270, 6)
    return b


def build_torso(mats):
    zs = stations(0.84, 1.62, 0.016, (Z_SHORTS, Z_ARMHOLE, Z_NECK, *Z_BADGE, 1.49))
    def gw(z):                         # shoulders, chest and neck grow with mass, waist barely
        return _girth(0.10 * _g(z, 1.38, 0.08) + 0.08 * _g(z, 1.55, 0.06) + 0.03)
    rings = [dict(c=(0, -0.016 * _sm(1.45, 1.60, z), z), rx=a * gw(z), rf=f * gw(z), rb=b * gw(z), w=_torso_w(z), x=z)
             for z, (a, f, b) in zip(zs, sample_profile(TORSO, zs))]
    return loft("Torso", rings, mats, _torso_rule, segs=56, bump=_torso_bump, region=1)


LEG = [  # z, (side r, inner r, front, back)
    (1.02, (0.040, 0.035, 0.045, 0.050)), (0.97, (0.078, 0.066, 0.078, 0.088)), (0.92, (0.092, 0.080, 0.088, 0.096)), (0.82, (0.088, 0.078, 0.086, 0.088)),
    (0.72, (0.080, 0.072, 0.080, 0.078)), (0.62, (0.068, 0.064, 0.070, 0.066)), (0.55, (0.058, 0.056, 0.060, 0.056)),
    (0.50, (0.052, 0.050, 0.056, 0.050)), (0.45, (0.054, 0.052, 0.052, 0.060)), (0.38, (0.060, 0.058, 0.050, 0.072)),
    (0.30, (0.054, 0.052, 0.046, 0.060)), (0.22, (0.044, 0.042, 0.040, 0.046)), (0.15, (0.036, 0.034, 0.036, 0.036)),
    (0.10, (0.034, 0.032, 0.036, 0.036)), (0.06, (0.036, 0.034, 0.040, 0.040)),
]


def build_leg(side, mats):
    s = "Left" if side > 0 else "Right"
    hip, knee, ankle = _j("hip", side), _j("knee", side), _j("ankle", side)

    def at(z):
        if z >= knee.z:
            return hip.lerp(knee, (hip.z - z) / (hip.z - knee.z))
        return knee.lerp(ankle, (knee.z - z) / (knee.z - ankle.z))

    def w(z):
        if z > 0.93:
            return {"Hips": 0.35, s + "UpperLeg": 0.65}
        if z < 0.13:
            return _blend(z, s + "Foot", s + "LowerLeg", 0.07, 0.13)
        return _blend(z, s + "LowerLeg", s + "UpperLeg", 0.46, 0.56)
    outer = 0.0 if side > 0 else 180.0   # ring angle of the outer thigh

    def rule(z, ang):
        if z > Z_TIGHTS:
            d = abs((ang - outer + 180) % 360 - 180)
            return "piping" if (d < 12 and z < 0.93) else "kit_short"
        if Z_SOCK[0] < z < Z_SOCK[2]:
            return "sock_band" if z > Z_SOCK[1] else "sock"
        return "skin"
    inner = (outer + 180.0) % 360.0
    lat_f, med_f = (45.0, 135.0) if side > 0 else (135.0, 45.0)
    lat_b, med_b = (315.0, 225.0) if side > 0 else (225.0, 315.0)

    def bump(z, a):
        glute = 255.0 if side > 0 else 285.0                           # back, toward the midline
        b = 0.024 * _g(z, 0.905, 0.055) * _ga(a, glute, 48) * _sm(1.0, 0.96, z)   # gluteus maximus
        b -= 0.003 * _g(z, 0.832, 0.010) * _ga(a, glute, 40)            # gluteal fold
        b += 0.006 * _g(z, 0.76, 0.11) * _ga(a, 90, 25)                 # rectus femoris
        b += 0.009 * _g(z, 0.72, 0.10) * _ga(a, lat_f, 30)             # vastus lateralis
        b += 0.011 * _g(z, 0.585, 0.04) * _ga(a, med_f, 25)            # vastus medialis (teardrop)
        b += 0.006 * _g(z, 0.85, 0.06) * _ga(a, inner, 30)             # adductors
        b += 0.006 * _g(z, 0.74, 0.10) * (_ga(a, lat_b, 20) + _ga(a, med_b, 20))   # hamstrings
        b -= 0.002 * _g(z, 0.66, 0.05) * _ga(a, 270, 8)
        b -= 0.002 * _g(z, 0.70, 0.12) * _ga(a, outer, 8)              # iliotibial band
        b += 0.007 * _g(z, 0.515, 0.018) * _ga(a, 90, 22)              # patella
        b -= 0.003 * _g(z, 0.52, 0.03) * (_ga(a, 60, 10) + _ga(a, 120, 10))
        b -= 0.004 * _g(z, 0.50, 0.025) * _ga(a, 270, 20)              # back of the knee
        b += 0.013 * _g(z, 0.375, 0.05) * _ga(a, med_b, 24)            # gastrocnemius, medial head
        b += 0.009 * _g(z, 0.40, 0.045) * _ga(a, lat_b, 22)            # lateral head
        b -= 0.006 * _g(z, 0.16, 0.04) * (_ga(a, 240, 12) + _ga(a, 300, 12))   # Achilles stands out
        b += 0.006 * _g(z, 0.105, 0.012) * _ga(a, inner, 20)           # malleoli
        b += 0.006 * _g(z, 0.092, 0.012) * _ga(a, outer, 20)
        return b
    keys = sorted(LEG)
    zs = stations(1.02, 0.06, 0.018, (Z_TIGHTS, *Z_SOCK))
    def gw(z):                         # thigh and calf muscle, not knee or ankle
        return _girth(0.10 * _g(z, 0.76, 0.14) + 0.10 * _g(z, 0.37, 0.08))
    rings = [dict(c=at(z), rx=a * gw(z), rxi=b * gw(z), side=side, rf=f * gw(z), rb=bk * gw(z), w=w(z), x=z)
             for z, (a, b, f, bk) in zip(zs, sample_profile(keys, zs))]
    return loft(s + "Leg", rings, mats, rule, segs=36, bump=bump, region=2 if side > 0 else 2.5)


ARM = [  # path coordinate s (0 shoulder, 1 elbow, 2 wrist, 3 hand end), (side r, front, back)
    (-0.185, (0.010, 0.010, 0.010)), (-0.155, (0.033, 0.034, 0.034)), (-0.105, (0.047, 0.049, 0.049)),
    (-0.05, (0.056, 0.056, 0.056)), (0.0, (0.060, 0.058, 0.058)), (0.22, (0.058, 0.056, 0.054)),
    (0.50, (0.047, 0.054, 0.048)), (0.80, (0.042, 0.044, 0.042)), (1.0, (0.039, 0.039, 0.042)),
    (1.22, (0.044, 0.045, 0.042)), (1.60, (0.036, 0.036, 0.034)), (2.0, (0.027, 0.030, 0.028)),
    (2.35, (0.020, 0.044, 0.040)), (2.60, (0.018, 0.041, 0.037)), (2.74, (0.011, 0.030, 0.026)),
]
S_KNUCKLE = 2.62           # path coordinate of the knuckle line (inside the palm's end)
S_BAND = (0.52, 0.66)      # armband (left upper arm)
S_WATCH = (1.84, 1.97)     # watch (right wrist)


def build_arm(side, mats):
    s = "Left" if side > 0 else "Right"
    pts = [_j("shoulder", side), _j("elbow", side), _j("wrist", side), _j("hand_end", side)]

    def at(x):
        if x < 0:                  # deltoid cap: straight on past the joint, closed as a dome
            return pts[0] + (pts[0] - pts[1]).normalized() * (-x * 0.29)
        i = min(int(x), 2)
        return pts[i].lerp(pts[i + 1], x - i)

    def w(x):
        if x < 0.1:
            return _blend(x, s + "Shoulder", s + "UpperArm", -0.18, 0.1)
        if x < 1.5:
            return _blend(x, s + "UpperArm", s + "LowerArm", 0.85, 1.12)
        return _blend(x, s + "LowerArm", s + "Hand", 1.95, 2.12)
    band = S_BAND if side > 0 else S_WATCH

    def rule(x, ang):
        return "band" if band[0] < x < band[1] else "skin"
    outer = 0.0 if side > 0 else 180.0
    inner = 180.0 - outer
    lat_f, med_f = (45.0, 135.0) if side > 0 else (135.0, 45.0)
    lat_b = 315.0 if side > 0 else 225.0

    def bump(x, a):
        b = 0.011 * _g(x, 0.12, 0.16) * _ga(a, outer, 55)              # deltoid
        b -= 0.003 * _g(x, 0.45, 0.05) * _ga(a, outer, 25)
        b += 0.009 * _g(x, 0.55, 0.18) * _ga(a, 90, 35)                # biceps
        b += 0.007 * _g(x, 0.42, 0.15) * _ga(a, lat_b, 25)             # triceps, lateral head
        b += 0.007 * _g(x, 0.50, 0.17) * _ga(a, 270, 22)               # long head
        b += 0.005 * _g(x, 1.0, 0.04) * _ga(a, 270, 25)                # olecranon
        b += 0.004 * _g(x, 0.98, 0.03) * _ga(a, inner, 18)             # epicondyle
        b += 0.008 * _g(x, 1.25, 0.15) * _ga(a, lat_f, 30)             # brachioradialis
        b += 0.006 * _g(x, 1.30, 0.18) * _ga(a, med_f, 35)             # flexors
        b += 0.004 * _g(x, 1.35, 0.20) * _ga(a, lat_b, 30)             # extensors
        b += 0.003 * _g(x, 1.97, 0.025) * _ga(a, outer, 20)            # styloid
        b += 0.004 * _g(x, 2.3, 0.08) * _ga(a, inner + (30 if side > 0 else -30), 30)   # thenar pad
        return b
    xs = stations(-0.185, 2.74, 0.05, band)
    def gw(x):                         # deltoid, upper arm and forearm belly; wrist and hand stay
        return _girth(0.16 * _sm(2.0, 1.7, x)) * (1.0 + 0.07 * _sm(2.0, 1.7, x))   # +7 %: athletes' arms
    rings = [dict(c=at(x), rx=a * gw(x), rf=f * gw(x), rb=b * gw(x), w=w(x), x=x)
             for x, (a, f, b) in zip(xs, sample_profile(ARM, xs))]
    return loft(s + "Arm", rings, mats, rule, segs=28, bump=bump, region=3 if side > 0 else 3.5)


FINGERS = [  # y at the knuckle (front -), segment lengths, radius at root / tip
    (-0.030, (0.042, 0.026, 0.020), 0.0095, 0.0075),
    (-0.010, (0.046, 0.029, 0.021), 0.0098, 0.0077),
    (0.010, (0.043, 0.027, 0.020), 0.0092, 0.0073),
    (0.028, (0.034, 0.020, 0.018), 0.0082, 0.0066),
]


def _finger(name, pts, r0, r1, w, mats):
    """tube through pts (rounded ends) tapering r0 -> r1."""
    rings = []
    total = sum((pts[i + 1] - pts[i]).length for i in range(len(pts) - 1))
    acc = 0.0
    for i in range(len(pts) - 1):
        a, b = pts[i], pts[i + 1]
        seg = (b - a).length
        for k in range(3):
            t = k / 3.0
            p = a.lerp(b, t)
            r = r0 + (r1 - r0) * (acc + seg * t) / total
            knuckle = 1.0 + 0.12 * math.exp(-((t) / 0.15) ** 2)       # joints a touch thicker
            rings.append(dict(c=p, rx=r * knuckle, rf=r * 0.95, rb=r * knuckle, w=w, x=acc + seg * t))
        acc += seg
    rings.append(dict(c=pts[-1], rx=r1 * 0.9, rf=r1 * 0.85, rb=r1 * 0.9, w=w, x=total))
    return loft(name, rings, {"skin": mats["skin"]}, lambda x, a: "skin", segs=10, region=4)


def build_hand(side, mats):
    """a sprinter's relaxed hand: fingers loosely curled toward the palm, thumb resting on the
    index finger. Palm faces the body (the athlete's medial side)."""
    s = "Left" if side > 0 else "Right"
    w = {s + "Hand": 1.0}
    wr, he = _j("wrist", side), _j("hand_end", side)
    base = wr.lerp(he, S_KNUCKLE - 2.0)
    down = (he - wr).normalized()
    palm = Vector((-side, 0, 0))
    parts = []
    for i, (y, lens, r0, r1) in enumerate(FINGERS):
        p = Vector((base.x, y, base.z))
        pts = [p.copy()]
        ang = 0.0
        for L, bend in zip(lens, (38.0, 56.0, 34.0)):
            ang += math.radians(bend)
            d = (down * math.cos(ang) + palm * math.sin(ang)).normalized()
            p = p + d * L
            pts.append(p.copy())
        parts.append(_finger(f"{s}Finger{i}", pts, r0, r1, w, mats))
    t0 = wr.lerp(he, 0.30) + palm * 0.010 + Vector((0, -0.030, 0))
    d1 = Vector((-0.30 * side, -0.42, -0.86)).normalized()
    t1 = t0 + d1 * 0.034
    d2 = (d1 + palm * 0.45).normalized()
    parts.append(_finger(f"{s}Thumb", [t0, t1, t1 + d2 * 0.027], 0.0115, 0.0088, w, mats))
    return parts


# ---------------------------------------------------------------- parts

HEAD_C = Vector((0.0, -0.012, 1.665))
HEAD_R = (0.078, 0.097, 0.110)
EYE_C = (0.031, -0.0705, 0.008)     # eyeball centre, head-local (x mirrored)
EYE_R = 0.0122


def _sm(a, b, x):
    t = min(max((x - a) / (b - a), 0.0), 1.0)
    return t * t * (3 - 2 * t)


def _warp(u, a, u0):
    """0..1 -> 0..1 with samples bunched (x 1/(1-a)) around u0: dense mesh on the face."""
    g = lambda q: q - a * math.sin(2 * math.pi * (q - u0)) / (2 * math.pi)
    return g(u) - g(0.0)


# per-athlete face (set by gen_athlete from the variant's "face"): 1.0 = the reference face
FACE = dict(jaw=1.0, chin=1.0, brow=1.0, cheek=1.0, nose_w=1.0, nose_p=1.0, lips=1.0)


def _sculpt(p):
    """face and skull shaping in head-local metres (front = -y, up = +z)."""
    F = FACE
    x, y, z = p.x, p.y, p.z
    t = _sm(-0.015, -0.10, z)                       # lower head: jaw and chin
    x *= 1.0 - 0.13 * t * (2.0 - F["jaw"]) + 0.07 * F["jaw"] * _g(z, -0.062, 0.022) * _sm(-0.06, -0.02, y)   # jaw angle
    if y > 0:
        y *= 1.0 - 0.30 * t
    else:
        y *= 1.0 + 0.36 * F["chin"] * _sm(-0.03, -0.10, z) * _g(x, 0.0, 0.05)   # chin comes forward
    zj = -0.100 + 0.034 * _sm(-0.045, 0.035, y)     # underside of the jaw: chin -> jaw angle
    if z < zj:
        z = zj + (z - zj) * 0.3
    if y < -0.055:                                  # flatter face plane, gently curved
        lim = -0.088 - 0.008 * _g(z, 0.0, 0.05) + 1.1 * x * x
        if y < lim:
            y = lim + (y - lim) * 0.35
    f = _sm(-0.05, -0.08, y)                        # 1 on the face
    ax = abs(x)
    y -= f * 0.006 * F["brow"] * _g(z, 0.027, 0.010) * _g(ax, 0.03, 0.03)     # brow ridge
    y -= f * 0.003 * _g(z, 0.050, 0.025) * _g(ax, 0.0, 0.05)                  # forehead
    for sx in (-1, 1):
        dx = (x - sx * EYE_C[0]) / 0.0165
        e = math.exp(-dx ** 4) * _g(z, EYE_C[2] + 0.0005, 0.0080)
        y += f * 0.0135 * e                                                    # almond eye socket
        y += f * 0.0016 * _g(x, sx * 0.031, 0.02) * _g(z, 0.0215, 0.0035)      # lid crease
        y -= f * 0.0012 * _g(x, sx * 0.030, 0.012) * _g(z, -0.0075, 0.0025)    # lower lid
        y -= f * 0.0045 * F["cheek"] * _g(x, sx * 0.050, 0.014) * _g(z, -0.016, 0.016)      # cheekbone
        x += sx * f * 0.003 * F["cheek"] * _g(x, sx * 0.052, 0.014) * _g(z, -0.016, 0.016)
        y += f * 0.002 * _g(x, sx * 0.040, 0.012) * _g(z, -0.045, 0.02)        # cheek hollow
        y -= f * 0.0055 * _g(x, sx * 0.0115 * F["nose_w"], 0.0055 * F["nose_w"]) * _g(z, -0.035, 0.006)   # nostril wing
        y += f * 0.0025 * _g(x, sx * 0.019, 0.004) * _g(z, -0.036, 0.008)     # alar crease
        y += f * 0.0012 * _g(x, sx * 0.026, 0.004) * _g(z, -0.059, 0.004)     # mouth corner
    nose_w = (0.0050 + 0.0080 * _sm(0.02, -0.03, z)) * F["nose_w"]
    prot = (0.0025 + 0.0175 * F["nose_p"] * _sm(0.020, -0.030, z)) * (1.0 - _sm(-0.029, -0.040, z)) * _sm(0.038, 0.022, z)
    y -= f * prot * _g(x, 0.0, nose_w)                                         # nose bridge -> tip
    y -= f * 0.0050 * F["lips"] * _g(x, 0.0, 0.019) * _g(z, -0.0525, 0.0050)   # upper lip
    y -= f * 0.0060 * F["lips"] * _g(x, 0.0, 0.017) * _g(z, -0.0655, 0.0050)   # lower lip
    y += f * 0.0028 * _g(x, 0.0, 0.021) * _g(z, -0.0590, 0.0020)              # mouth line
    y += f * 0.0016 * _g(x, 0.0, 0.0035) * _g(z, -0.046, 0.004)               # philtrum
    y += f * 0.0025 * _g(x, 0.0, 0.016) * _g(z, -0.076, 0.005)                # labiomental fold
    y -= f * 0.0050 * F["chin"] * _g(x, 0.0, 0.016) * _g(z, -0.090, 0.011)    # chin
    return Vector((x, y, z))


def _head_pt(d):
    """sculpted head-local point for a unit direction d."""
    return _sculpt(Vector((d.x * HEAD_R[0], d.y * HEAD_R[1], d.z * HEAD_R[2])))


def _dir(theta, phi):
    return Vector((math.sin(theta) * math.cos(phi), math.sin(theta) * math.sin(phi), math.cos(theta)))


def _face_dir(x, z):
    """unit direction whose sculpted point lands at (x, z) on the front of the face."""
    dx, dz = x / HEAD_R[0], z / HEAD_R[2]
    for _ in range(10):
        dy = -math.sqrt(max(1.0 - dx * dx - dz * dz, 1e-6))
        p = _head_pt(Vector((dx, dy, dz)))
        dx += (x - p.x) / HEAD_R[0]
        dz += (z - p.z) / HEAD_R[2]
    return Vector((dx, -math.sqrt(max(1.0 - dx * dx - dz * dz, 1e-6)), dz))


def _face_pt(x, z, off):
    """world point on the sculpted face at (x, z), lifted off along the surface normal."""
    p = _head_pt(_face_dir(x, z))
    e = 0.0004
    px = _head_pt(_face_dir(x + e, z))
    pz = _head_pt(_face_dir(x, z + e))
    n = (px - p).cross(pz - p).normalized()
    if n.y > 0:
        n = -n
    return HEAD_C + p + n * off


def _grid_bm(rows, top_pole, bottom_pole, wrap=True):
    """rows[i][j] -> quads. A pole row holds one point. Returns (bm, faces) with UVMap = (j/n, i/rows)."""
    bm = bmesh.new()
    uv = bm.loops.layers.uv.new("UVMap")
    vr = [[bm.verts.new(p) for p in row] for row in rows]
    nrow = len(rows)
    faces = []
    for i in range(nrow - 1):
        a, b = vr[i], vr[i + 1]
        n = max(len(a), len(b))
        cols = n if wrap else n - 1
        for j in range(cols):
            j2 = (j + 1) % n
            if len(a) == 1:
                quad = (a[0], b[j], b[j2])
                uvs = ((j + 0.5) / n, i), (j / n, i + 1), ((j + 1) / n, i + 1)
            elif len(b) == 1:
                quad = (a[j], a[j2], b[0])
                uvs = (j / n, i), ((j + 1) / n, i), ((j + 0.5) / n, i + 1)
            else:
                quad = (a[j], a[j2], b[j2], b[j])
                uvs = (j / n, i), ((j + 1) / n, i), ((j + 1) / n, i + 1), (j / n, i + 1)
            f = bm.faces.new(quad)
            for lp, (uu, vv) in zip(f.loops, uvs):
                lp[uv].uv = (uu, vv / (nrow - 1))
            faces.append(f)
    return bm


def _orient_out(bm, centre):
    """make every face point away from centre (winding is consistent, so flip all or none)."""
    bm.normal_update()
    s = sum(f.normal.dot(f.calc_center_median() - centre) * f.calc_area() for f in bm.faces)
    if s < 0:
        for f in bm.faces:
            f.normal_flip()
        bm.normal_update()


def _to_obj(bm, name, mats, weights, region):
    reg = bm.loops.layers.uv.get("Region") or bm.loops.layers.uv.new("Region")
    for f in bm.faces:
        for lp in f.loops:
            lp[reg].uv = (region, 0.0)
    bm.normal_update()
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for m in mats:
        me.materials.append(m)
    obj = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(obj)
    for p in me.polygons:
        p.use_smooth = True
    return weighted(obj, weights)


HAIRLINE = [  # head-local y (front -), (height of the hairline,)
    (-0.13, (0.078,)), (-0.075, (0.076,)), (-0.055, (0.062,)), (-0.040, (0.036,)), (-0.026, (0.006,)),
    (-0.012, (-0.012,)), (0.002, (0.022,)), (0.022, (0.034,)), (0.036, (0.022,)), (0.046, (-0.030,)),
    (0.062, (-0.074,)), (0.14, (-0.074,)),
]


def _hairline(p):
    """height above which the scalp carries hair: forehead arch, temple points, sideburn in
    front of the ear, the line over the ear, the nape."""
    h = sample_profile(HAIRLINE, [p.y])[0][0]
    ax = abs(p.x)
    return h + _sm(-0.05, -0.075, p.y) * (0.004 * min(ax / 0.04, 1.0) ** 2 - 0.20 * max(ax - 0.042, 0.0))


def _brow_z(ax):
    return 0.0305 + 0.0045 * _g(ax, 0.027, 0.013) - 0.06 * max(ax - 0.044, 0.0)


def _lip_edges(x):
    """(top of the upper lip, bottom of the lower lip) at x: cupid's bow, corners meet."""
    q = min(abs(x) / 0.0235, 1.0)
    top = -0.0505 - 0.0013 * _g(x, 0.0, 0.0035) + 0.0010 * (_g(x, 0.0058, 0.0035) + _g(x, -0.0058, 0.0035))
    top -= 0.0085 * q ** 2.2
    bot = -0.0700 + 0.0105 * q ** 1.8
    return top, bot


def _patch(name, nu, nv, pt, mat, w, region):
    """a thin surface-hugging patch: pt(u 0..1, v 0..1) -> world point."""
    rows = [[pt(i / nu, j / nv) for i in range(nu + 1)] for j in range(nv + 1)]
    bm = _grid_bm(rows, False, False, wrap=False)
    bm.normal_update()
    if sum(f.normal.y for f in bm.faces) > 0:        # face forward (-y)
        for f in bm.faces:
            f.normal_flip()
    return _to_obj(bm, name, [mat], w, region)


def _ear(sx, mats, w):
    """auricle: rim (helix) around a hollow bowl (concha), narrower lobe, set flush and tilted back."""
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=22, v_segments=16, radius=1.0)
    rot = Matrix.Rotation(math.radians(-14), 3, "X")
    for v in bm.verts:
        x, y, z = v.co
        if x > 0:
            x *= 1.0 - 0.82 * math.exp(-((y / 0.62) ** 2 + ((z + 0.08) / 0.62) ** 2))
        y *= 1.0 - 0.35 * _sm(-0.2, -0.9, z)                       # lobe
        p = Vector((x * 0.0095, y * 0.021, z * 0.031))
        p = rot @ p
        p = Matrix.Rotation(math.radians(-10), 3, "Z") @ p       # back edge stands off the head
        v.co = Vector((sx * (0.0765 + p.x), 0.008 + p.y, 1.657 + p.z))   # mirrored for the right ear
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return _to_obj(bm, f"Ear{sx}", [mats["skin"]], w, 7)


def build_head(hair_style, mats):
    parts = []
    w = {"Head": 1.0}
    # ---- sculpted head: one closed surface, mesh 3-4x denser over the face
    na, nr = 112, 76
    rows = []
    for i in range(nr + 1):
        th = math.pi * _warp(i / nr, 0.55, 0.53)
        if i in (0, nr):
            rows.append([HEAD_C + _head_pt(_dir(th, 0.0))])
            continue
        rows.append([HEAD_C + _head_pt(_dir(th, 2 * math.pi * _warp(j / na, 0.6, 0.75))) for j in range(na)])
    bm = _grid_bm(rows, True, True)
    _orient_out(bm, HEAD_C)
    parts.append(_to_obj(bm, "Head", [mats["skin"]], w, 7))
    # ---- brows and lips: thin patches on the skin (smooth outlines at any distance)
    for sx in (-1, 1):
        def brow(u, v, sx=sx):
            ax = 0.0105 + 0.047 * u
            h = (0.0030 + 0.0030 * (1 - u) ** 0.7) * (0.55 + 0.45 * _sm(0.0, 0.12, u))
            z = _brow_z(ax) + (v * 2 - 1) * h + 0.0012 * (1 - u)
            return _face_pt(sx * ax, z, 0.00035 + 0.0007 * (1 - (v * 2 - 1) ** 2))
        parts.append(_patch(f"Brow{sx}", 16, 4, brow, mats["brow"], w, 9))

    def lip(u, v):
        x = (u * 2 - 1) * 0.0235
        top, bot = _lip_edges(x)
        return _face_pt(x, top + (bot - top) * v, 0.00025)
    parts.append(_patch("Lips", 28, 10, lip, mats["lip"], w, 9))
    # ---- eyes: sclera, iris, pupil as rings around the gaze axis, set in the sockets
    for sx in (-1, 1):
        eb = bmesh.new()
        bmesh.ops.create_uvsphere(eb, u_segments=24, v_segments=28, radius=1.0)
        bmesh.ops.rotate(eb, verts=eb.verts, matrix=Matrix.Rotation(math.radians(90), 3, "X"))
        ec = Vector((sx * EYE_C[0], EYE_C[1], EYE_C[2])) + HEAD_C
        for v in eb.verts:
            v.co = v.co * EYE_R + ec
        for f in eb.faces:
            c = (f.calc_center_median() - ec).normalized()
            ang = math.degrees(math.acos(max(min(-c.y, 1.0), -1.0)))
            f.material_index = 2 if ang < 10 else (1 if ang < 30 else 0)
        parts.append(_to_obj(eb, f"Eye{sx}", [mats["sclera"], mats["iris"], mats["eye"]], w, 8))
        parts.append(_ear(sx, mats, w))
    # ---- hair: a shell over the scalp whose edge follows the hairline exactly and thins
    # to nothing there, so it grows out of the skin instead of sitting on it like a cap
    # styles: bun / ponytail (long hair tied back), short, buzz (clipped), curly (short afro)
    vol_k = {"short": 0.4, "buzz": 0.08, "curly": 1.7}.get(hair_style, 1.0)
    thick = {"short": 0.0045, "buzz": 0.0022, "curly": 0.0095}.get(hair_style, 0.0060)
    hna, hnr = 96, 30
    cols = []
    for j in range(hna):
        phi = 2 * math.pi * _warp(j / hna, 0.4, 0.75)
        inside = lambda th: _head_pt(_dir(th, phi)).z > _hairline(_head_pt(_dir(th, phi)))
        lo, hi = 0.0, 0.05
        while hi < math.pi and inside(hi):
            lo, hi = hi, hi + 0.05
        for _ in range(14):
            mid = 0.5 * (lo + hi)
            lo, hi = (mid, hi) if inside(mid) else (lo, mid)
        cols.append((phi, lo))
    hrows = []
    for i in range(hnr + 1):
        f = i / hnr
        if i == 0:
            p = _head_pt(_dir(0.0, 0.0))
            hrows.append([HEAD_C + p + p.normalized() * (thick + 0.008 * vol_k)])
            continue
        row = []
        for phi, th_h in cols:
            p = _head_pt(_dir(th_h * f, phi))
            off = thick + 0.008 * _sm(0.0, 0.1, p.z) * vol_k
            if hair_style == "curly":                  # tight curls: a lumpy surface
                off *= 1.0 + 0.22 * math.sin(phi * 37.0) * math.sin(th_h * f * 41.0)
            off = 0.0006 + (off - 0.0006) * _sm(1.0, 0.72, f)
            row.append(HEAD_C + p + p.normalized() * off)
        hrows.append(row)
    hb = _grid_bm(hrows, True, False)
    _orient_out(hb, HEAD_C)
    parts.append(_to_obj(hb, "Hair", [mats["hair"]], w, 6))
    if hair_style == "ponytail":
        # tied at the crown-back, hanging down to the shoulder blades (follows the head)
        tie = ellipsoid("HairTie", (0, 0.084, 1.745), (0.022, 0.014, 0.02), w, seg=14, rings=8)
        tie.data.materials.append(mats["band"])
        parts.append(tie)
        # one tapered tube along a gentle S-curve (no beads): thick under the tie, thin tip
        path = [(0.090, 1.748, 0.016), (0.104, 1.722, 0.024), (0.114, 1.684, 0.026), (0.119, 1.640, 0.022),
                (0.119, 1.598, 0.016), (0.114, 1.562, 0.010), (0.108, 1.540, 0.004)]
        rings = [dict(c=(0.0, y, z), rx=r, rf=r * 0.85, rb=r * 0.85, w=w, x=i) for i, (y, z, r) in enumerate(path)]
        parts.append(loft("Ponytail", rings, {"hair": mats["hair"]}, lambda x, a: "hair", segs=12, region=10))
    if hair_style == "bun":
        bun = ellipsoid("Bun", (0, 0.078, 1.768), (0.044, 0.04, 0.038), w, seg=20, rings=14)
        bun.data.materials.append(mats["hair"])
        _set_region(bun, 10, lambda co: 0.3)            # a bun only bobs a little, as one piece
        tie = ellipsoid("HairTie", (0, 0.06, 1.752), (0.03, 0.012, 0.028), w, seg=14, rings=8)
        tie.rotation_euler = (math.radians(-35), 0, 0)
        apply_scale(tie)
        tie.data.materials.append(mats["band"])
        parts += [bun, tie]
    return parts


SHOE = [  # y (heel +, toe -), (centre z, half width, top, bottom)
    (0.092, (0.050, 0.012, 0.012, 0.010)), (0.080, (0.052, 0.034, 0.040, 0.026)), (0.050, (0.054, 0.040, 0.052, 0.030)),
    (0.010, (0.052, 0.043, 0.060, 0.030)), (-0.040, (0.045, 0.048, 0.044, 0.024)), (-0.090, (0.036, 0.050, 0.030, 0.016)),
    (-0.130, (0.032, 0.045, 0.022, 0.013)), (-0.160, (0.034, 0.033, 0.016, 0.011)), (-0.176, (0.037, 0.012, 0.008, 0.006)),
]


def build_shoe(side, mats):
    """track spike: snug knit upper, low heel, toe spring, a stiff spike plate under the forefoot."""
    s = "Left" if side > 0 else "Right"
    x = JOINTS["ankle"][0] * side
    ys = stations(0.092, -0.176, 0.012)
    prof = sample_profile(sorted(SHOE), ys)

    def up_rule(y, ang):
        if 0.012 > y > -0.075 and abs(ang % 360 - 90) < 24:
            return "shoe_accent"                                   # tongue / lace panel
        if y > 0.062 and 200 < ang % 360 < 340:
            return "shoe_accent"                                   # heel counter
        return "shoe"
    rings = [dict(c=(x, y, cz), rx=hw, rf=top, rb=bot, w={}, x=y) for y, (cz, hw, top, bot) in zip(ys, prof)]
    up = loft(s + "ShoeUpper", rings, {"shoe": mats["shoe"], "shoe_accent": mats["shoe_accent"]}, up_rule, segs=24, region=5)
    srings = [dict(c=(x, y, 0.012 if y > -0.06 else 0.012 + (-0.06 - y) * 0.12), rx=hw * 1.06 + 0.002, rf=0.009, rb=0.008, w={}, x=y)
              for y, (cz, hw, top, bot) in zip(ys, prof)]
    sole = loft(s + "Sole", srings, {"sole": mats["sole"], "plate": mats["band"]},
                lambda y, ang: "plate" if (y < -0.02 and 200 < ang % 360 < 340) else "sole", segs=20, region=5)
    out = []
    for o in (up, sole):
        for vg in list(o.vertex_groups):
            o.vertex_groups.remove(vg)
        foot = o.vertex_groups.new(name=s + "Foot")
        toes = o.vertex_groups.new(name=s + "Toes")
        for v in o.data.vertices:
            w = _blend(-(o.matrix_world @ v.co).y, s + "Foot", s + "Toes", 0.06, 0.11)
            for bone, val in w.items():
                (foot if bone.endswith("Foot") else toes).add([v.index], val, "REPLACE")
        out.append(o)
    return out


def _project_onto(obj_points, tree, offset):
    """move points onto the surface in front of them (ray toward +Y from the front)."""
    out = []
    for p in obj_points:
        hit = tree.ray_cast(Vector((p.x, -0.5, p.z)), Vector((0, 1, 0)))
        if hit[0] is None:
            out.append(p)
        else:
            out.append(Vector((p.x, hit[0].y - offset, p.z)))
    return out


def build_bib(torso, number, mats):
    tree = BVHTree.FromObject(torso, bpy.context.evaluated_depsgraph_get())
    parts = []
    # curved plate: a grid projected onto the chest
    bpy.ops.mesh.primitive_grid_add(x_subdivisions=28, y_subdivisions=18, size=1.0)   # dense: follows the abs
    plate = bpy.context.active_object
    plate.name = "Bib"
    plate.rotation_euler = (math.radians(90), 0, 0)
    plate.scale = (0.17, 0.115, 1.0)
    plate.location = (0, 0, 1.205)
    apply_scale(plate)
    activate(plate)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    pts = _project_onto([v.co.copy() for v in plate.data.vertices], tree, 0.007)
    for v, p in zip(plate.data.vertices, pts):
        v.co = p
    sol = plate.modifiers.new("Solid", "SOLIDIFY")
    sol.thickness = 0.004
    bpy.ops.object.modifier_apply(modifier=sol.name)
    plate.data.materials.append(mats["bib"])
    for p in plate.data.polygons:
        p.use_smooth = True
    parts.append(plate)
    # red header strip
    bpy.ops.mesh.primitive_grid_add(x_subdivisions=28, y_subdivisions=3, size=1.0)
    strip = bpy.context.active_object
    strip.name = "BibStrip"
    strip.rotation_euler = (math.radians(90), 0, 0)
    strip.scale = (0.17, 0.022, 1.0)
    strip.location = (0, 0, 1.25)
    activate(strip)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    pts = _project_onto([v.co.copy() for v in strip.data.vertices], tree, 0.0118)
    for v, p in zip(strip.data.vertices, pts):
        v.co = p
    strip.data.materials.append(mats["panel"])
    parts.append(strip)
    # the number
    bpy.ops.object.text_add(location=(0, 0, 0))
    txt = bpy.context.active_object
    txt.data.body = number
    txt.data.align_x = "CENTER"
    txt.data.align_y = "CENTER"
    txt.data.size = 0.062
    txt.data.extrude = 0.0015
    txt.rotation_euler = (math.radians(90), 0, 0)
    txt.location = (0, 0, 1.192)
    bpy.ops.object.convert(target="MESH")
    txt = bpy.context.active_object
    txt.name = "BibNumber"
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    pts = _project_onto([v.co.copy() for v in txt.data.vertices], tree, 0.0105)
    # keep the extrusion depth: shift every vertex by the surface offset at its x/z
    for v, p in zip(txt.data.vertices, pts):
        v.co.y = p.y + (v.co.y - 0.0)
    txt.data.materials.append(mats["ink"])
    parts.append(txt)
    for o in parts:
        weighted(o, {"Chest": 0.55, "Spine": 0.45})
        _set_region(o, 11, _bib_flutter)
    return parts


def _bib_flutter(co):
    """how freely a point of the bib moves: pinned at the four corners and along the top,
    the lower middle lifts in the wind (shader region 11)."""
    u = min(max((co.x + 0.085) / 0.17, 0.0), 1.0)
    v = min(max((co.z - 1.1475) / 0.115, 0.0), 1.0)
    return math.sin(math.pi * u) ** 0.8 * (1.0 - v) ** 1.4


def _set_region(obj, region, along):
    """Region UV (shader part id, along(co)) for meshes not built by loft/_to_obj."""
    me = obj.data
    layer = me.uv_layers.get("Region") or me.uv_layers.new(name="Region")
    for poly in me.polygons:
        for li in poly.loop_indices:
            layer.data[li].uv = (region, along(me.vertices[me.loops[li].vertex_index].co))


# ---------------------------------------------------------------- materials / variants

def make_mats(name, v):
    return {
        "skin": mat("Skin_" + name, v["skin"], 0.52),
        "kit": mat("Kit_" + name, v["kit"], 0.62),
        "kit_short": mat("KitShort_" + name, v["kit_short"], 0.55),
        "panel": mat("Panel_" + name, v["panel"], 0.6),
        "piping": mat("Piping_" + name, v["piping"], 0.4, 0.3),
        "badge": mat("Badge_" + name, v["badge"], 0.5),
        "sock": mat("Sock_" + name, v["sock"], 0.75),
        "sock_band": mat("SockBand_" + name, v["piping"], 0.6),
        "band": mat("Band_" + name, (0.07, 0.07, 0.09), 0.7),
        "hair": mat("Hair_" + name, v["hair"], 0.65),
        "brow": mat("Brow_" + name, tuple(c * 0.85 for c in v["hair"]), 0.7),
        "eye": mat("Eye", (0.03, 0.025, 0.025), 0.1),
        "sclera": mat("Sclera", (0.86, 0.83, 0.79), 0.12),
        "iris": mat("Iris_" + name, v.get("iris", (0.30, 0.20, 0.12)), 0.15),
        "lip": mat("Lip_" + name, v["lip"], 0.5),
        "bib": mat("Bib", (0.97, 0.97, 0.95), 0.8),
        "ink": mat("Ink", (0.06, 0.06, 0.08), 0.7),
        "shoe": mat("Shoe_" + name, v["shoe"], 0.6),
        "shoe_accent": mat("ShoeAccent_" + name, v["shoe_accent"], 0.5),
        "sole": mat("ShoeSole", (0.92, 0.92, 0.9), 0.8),
    }


# ---------------------------------------------------------------- animation

HEAD_CARRIAGE = {"Neck": 6.0, "Head": 8.0}     # deg forward: the head mesh rests chin-up ~14 deg
NO_HEAD_FIX = ("Set", "Slide", "Tired")         # tuned by eye already / additive


def _clip(rig, name, keys, fps_in=30):
    """keys: list of (frame, {bone: dict(rx=, ry=, rz=, ly=)}) ; degrees, metres.
    Frames are given at fps_in and rescaled to the scene rate."""
    if name not in NO_HEAD_FIX:
        keys = [(f, _merge(pose, {b: dict(rx=pose.get(b, {}).get("rx", 0.0) + a) for b, a in HEAD_CARRIAGE.items()}))
                for f, pose in keys]
    act = bpy.data.actions.new(name)
    act.use_fake_user = True
    rig.animation_data_create()
    rig.animation_data.action = act
    k = FPS / fps_in
    for frame, pose in keys:
        for pb in rig.pose.bones:
            p = pose.get(pb.name, {})
            pb.rotation_euler = tuple(math.radians(p.get(c, 0.0)) for c in ("rx", "ry", "rz"))
            pb.location = (0.0, p.get("ly", 0.0), 0.0)
            pb.keyframe_insert("rotation_euler", frame=frame * k)
            pb.keyframe_insert("location", frame=frame * k)
    return act


def _merge(*poses):
    out = {}
    for p in poses:
        for bone, d in p.items():
            out.setdefault(bone, {}).update(d)
    return out


def _mirror(pose):
    """swap Left/Right, negate yaw/roll so the other side does the same thing."""
    out = {}
    for bone, d in pose.items():
        nb = bone.replace("Left", "#").replace("Right", "Left").replace("#", "Right")
        nd = dict(d)
        # clavicles are rolled X = up: their rx (pro/retraction) flips sign, rz (elevation) doesn't
        for c in (("rx", "ry") if bone.endswith("Shoulder") else ("ry", "rz")):
            if c in nd:
                nd[c] = -nd[c]
        out[nb] = nd
    return out


ARMS_REST = {"LeftUpperArm": dict(rz=2), "RightUpperArm": dict(rz=-2)}

# ---------------------------------------------------------------- running biomechanics
#
# Locomotion cycles are generated frame by frame, not from a few key poses:
#   stance  the ball of the foot is planted and moves back under the hip at exactly the clip's
#           design speed (2-bone IK hip -> ankle), heel lowering then rising to toe-off;
#   swing   joint-angle curves after sprint biomechanics: hip extension after toe-off, heel
#           recovery toward the buttock, knee drive, foot dorsiflexed, active "pawing" back
#           before touchdown on the forefoot;
#   trunk   pelvis yaw with the swing leg, shoulders counter-rotating, head kept level,
#           centre of mass lowest at mid-stance;
#   arms    driven by the opposite thigh, elbows ~90 deg (more closed in front).
# Every clip is LOCO_FRAMES long (phase-locked blending); the game sets the playback rate from
# the runner's speed with the same table (scripts/runner/runner_visual.gd), so feet don't slide.

LOCO_FRAMES = 40
LOCO = {  # v m/s, T s per 2 steps, contact length m, touchdown ahead of the hip m, hip offset, bob,
          # max hip flexion, max knee flexion (deg), arm gain, trunk lean, pelvis yaw, elbow,
# pelvic drop of the swing side (deg), clavicle protraction / retraction with the arm (deg)
    "Jog": dict(v=4.0, T=0.70, lc=0.60, td=0.26, hip=-0.05, bob=0.07, flex=44, knee=95,
                arm=0.55, lean=6, yaw=6, elbow=82, drop=4.5, clav=3.0),
    "Run": dict(v=7.5, T=0.567, lc=0.66, td=0.30, hip=-0.045, bob=0.06, flex=60, knee=115,
                arm=0.75, lean=8, yaw=8, elbow=88, drop=4.0, clav=4.0),
    "Sprint": dict(v=10.2, T=0.467, lc=0.72, td=0.32, hip=-0.045, bob=0.045, flex=76, knee=130,
                   arm=0.95, lean=10, yaw=10, elbow=92, drop=3.0, clav=5.0),
}
_L1 = (Vector(JOINTS["hip"]) - Vector(JOINTS["knee"])).length
_L2 = (Vector(JOINTS["knee"]) - Vector(JOINTS["ankle"])).length
_BALL_Z = JOINTS["ball"][2]
_BALL_TO_ANKLE = (JOINTS["ball"][1] - JOINTS["ankle"][1], JOINTS["ankle"][2] - JOINTS["ball"][2])  # (f, z) of the ankle from the ball


def _gangle(a, b):
    """sagittal angle of bone a->b: 0 = straight down, + = tip toward the back (the rig's rx sense)."""
    d = Vector(b) - Vector(a)
    return math.atan2(d.y, -d.z)          # forward is -Y: tip back (+y) -> positive


_A1_REST = _gangle(JOINTS["hip"], JOINTS["knee"])
_A2_REST = _gangle(JOINTS["knee"], JOINTS["ankle"])


def _ik(hf, hz, af, az):
    """global thigh / shank angles putting the ankle at (af, az) from a hip at (hf, hz); f = forward."""
    df, dz = af - hf, az - hz
    d = min(math.hypot(df, dz), (_L1 + _L2) * 0.999)
    g = math.atan2(-df, -dz)
    c1 = max(-1.0, min(1.0, (_L1 * _L1 + d * d - _L2 * _L2) / (2 * _L1 * d)))
    ck = max(-1.0, min(1.0, (_L1 * _L1 + _L2 * _L2 - d * d) / (2 * _L1 * _L2)))
    th = g - math.acos(c1)                # knee in front of the hip-ankle line
    return th, th + (math.pi - math.acos(ck))


def _ankle_from_ball(bf, bz, rho):
    """ankle position when the foot pivots on its ball by rho (toe-down / heel-up positive)."""
    uf, uz = _BALL_TO_ANKLE                # ankle relative to the ball: behind (-f) and above
    c, s = math.cos(rho), math.sin(rho)
    return bf + uf * c + uz * s, bz - uf * s + uz * c


def _curve(keys, x):
    return sample_profile([(k, (v,)) for k, v in keys], [x])[0][0]


STANCE_RHO = [(0.0, 16.0), (0.35, 7.0), (0.7, 20.0), (1.0, 52.0)]   # foot: forefoot strike -> toe-off


class _Gait:
    def __init__(self, p):
        self.p = p
        self.D = (p["lc"] / p["v"]) / p["T"]          # stance fraction of the cycle

    def hip(self, phi, side):
        """hip joint (f, z) at cycle phase phi for a leg on `side` (+1 left)."""
        p = self.p
        step = (phi * 2.0) % 1.0
        ly = p["hip"] - 0.5 * p["bob"] * math.cos(2 * math.pi * (step - self.D))
        yaw = math.radians(self.yaw(phi))
        return -side * 0.095 * math.sin(yaw), JOINTS["hip"][2] + ly, ly

    def yaw(self, phi):
        return self.p["yaw"] * math.cos(2 * math.pi * (phi - 0.26))

    def stance(self, s, hf, hz):
        p = self.p
        rho = math.radians(_curve(STANCE_RHO, s))
        af, az = _ankle_from_ball(p["td"] - p["lc"] * s, _BALL_Z, rho)
        th, sh = _ik(hf, hz, af, az)
        return th, sh, rho

    def leg(self, phi, side):
        """(thigh global, shank global, foot rho, toes) in radians at cycle phase phi; leg touches
        down at phase 0 (left) / 0.5 (right)."""
        p, D = self.p, self.D
        ph = (phi - (0.0 if side > 0 else 0.5)) % 1.0
        hf, hz, _ = self.hip(phi, side)
        if ph < D:
            th, sh, rho = self.stance(ph / D, hf, hz)
            return th, sh, rho, -rho
        s = (ph - D) / (1.0 - D)
        to = self.stance(1.0, *self.hip((phi - ph + D) % 1.0, side)[:2])
        td = self.stance(0.0, *self.hip((phi - ph + 1.0) % 1.0, side)[:2])
        flex = math.radians(p["flex"])
        th = _curve([(0.0, to[0]), (0.16, to[0] + 0.05), (0.45, -0.3 * flex), (0.72, -flex),
                     (0.87, -0.9 * flex), (1.0, td[0])], s)
        kmax = math.radians(p["knee"])
        k_to, k_td = to[1] - to[0], td[1] - td[0]
        knee = _curve([(0.0, k_to), (0.15, 0.45 * kmax), (0.40, kmax), (0.62, 0.78 * kmax),
                       (0.80, 0.45 * kmax), (0.93, max(k_td, 0.3)), (1.0, k_td)], s)
        rho = _curve([(0.0, to[2]), (0.2, math.radians(30)), (0.45, math.radians(-6)),
                      (0.82, math.radians(-12)), (1.0, td[2])], s)
        toes = _curve([(0.0, -to[2] * 0.7), (0.25, 0.0), (1.0, 0.0)], s)
        return th, th + knee, rho, toes

    def pose(self, phi):
        p = self.p
        out = {}
        legs = {}
        for side, s in ((1, "Left"), (-1, "Right")):
            th, sh, rho, toes = self.leg(phi, side)
            legs[side] = th
            rx_th = math.degrees(th - _A1_REST)
            rx_sh = math.degrees(sh - _A2_REST) - rx_th
            rx_ft = math.degrees(rho) - rx_th - rx_sh
            out[s + "UpperLeg"] = dict(rx=rx_th)
            out[s + "LowerLeg"] = dict(rx=rx_sh)
            out[s + "Foot"] = dict(rx=rx_ft)
            out[s + "Toes"] = dict(rx=math.degrees(toes))
        mean = self.mean_thigh
        for side, s in ((1, "Left"), (-1, "Right")):
            sh_rx = p["arm"] * (math.degrees(legs[-side]) - mean) + 6.0   # driven by the opposite thigh
            front = max(-1.0, min(1.0, -sh_rx / 45.0))
            out[s + "UpperArm"] = dict(rx=sh_rx, rz=side * (4.0 + 5.0 * front))
            out[s + "LowerArm"] = dict(rx=-(p["elbow"] + 22.0 * front))
            out[s + "Hand"] = dict(rx=-6.0)
            # the shoulder girdle travels with the arm: forward swing protracts, back swing
            # retracts (left +rx = back, right +rx = forward), and lifts a little at the front
            out[s + "Shoulder"] = dict(rx=-side * p["clav"] * front, rz=-0.8 * max(front, 0.0))
        _, _, ly = self.hip(phi, 1)
        yaw = self.yaw(phi)
        lean = p["lean"]
        # pelvic drop: in each stance the swing-side hip sinks (left stance -> +rz), peaking
        # mid-stance; the spine bends the other way so shoulders and head stay level
        step = (phi * 2.0) % 1.0
        roll = p["drop"] * math.sin(math.pi * min(step / self.D, 1.0)) * (1.0 if phi < 0.5 else -1.0)
        out["Hips"] = dict(ry=yaw, ly=ly, rz=roll)
        for s in ("Left", "Right"):                      # legs keep their line under the tilt
            out[s + "UpperLeg"]["rz"] = roll
        out["Spine"] = dict(rx=lean * 0.5, rz=-0.7 * roll)
        out["Chest"] = dict(rx=lean * 0.5 + 1.5 * math.cos(4 * math.pi * phi), ry=-1.6 * yaw, rz=-0.25 * roll)
        out["Neck"] = dict(rx=-lean * 0.55)
        out["Head"] = dict(rx=-lean * 0.35, ry=0.6 * yaw, rz=-0.05 * roll)
        return out


def _gait_clip(rig, name, p):
    g = _Gait(p)
    g.mean_thigh = 0.0
    g.mean_thigh = sum(math.degrees(g.leg(i / 64.0, 1)[0]) for i in range(64)) / 64.0
    keys = [(f, g.pose(f / LOCO_FRAMES)) for f in range(LOCO_FRAMES + 1)]
    _clip(rig, name, keys, fps_in=FPS)


def _hip_ik_leg(s, hip_f, hip_z, ball_f, rho_deg, pelvis):
    """rx for a leg whose ball of the foot rests at ball_f (on the ground) with the pelvis pitched."""
    rho = math.radians(rho_deg)
    af, az = _ankle_from_ball(ball_f, _BALL_Z, rho)
    th, sh = _ik(hip_f, hip_z, af, az)
    rx_th = math.degrees(th - _A1_REST) - pelvis
    rx_sh = math.degrees(sh - _A2_REST) - rx_th - pelvis
    rx_ft = rho_deg - rx_th - rx_sh - pelvis
    return {s + "UpperLeg": dict(rx=rx_th), s + "LowerLeg": dict(rx=rx_sh), s + "Foot": dict(rx=rx_ft),
            s + "Toes": dict(rx=-rho_deg)}


def build_clips(rig):
    idle_a = _merge(ARMS_REST, {"Chest": dict(rx=1.0), "LeftLowerArm": dict(rx=-8), "RightLowerArm": dict(rx=-8),
                                "LeftLowerLeg": dict(rx=3), "RightLowerLeg": dict(rx=3), "LeftUpperLeg": dict(rx=-1.5), "RightUpperLeg": dict(rx=-1.5)})
    idle_b = _merge(idle_a, {"Chest": dict(rx=-1.0), "Hips": dict(ly=-0.006), "Head": dict(rx=-2, ry=4),
                             "LeftUpperArm": dict(rz=4, rx=-2), "RightUpperArm": dict(rz=-4, rx=-2)})
    _clip(rig, "Idle", [(0, idle_a), (45, idle_b), (90, idle_a)])
    for name, p in LOCO.items():
        _gait_clip(rig, name, p)

    # ---- running jump (sky course): stride position in the air, arms opposite the legs, no
    # arms-over-the-head; ends tucked for the landing
    takeoff = {"Spine": dict(rx=8), "Chest": dict(rx=4), "Neck": dict(rx=-8),
               "LeftUpperLeg": dict(rx=-62), "LeftLowerLeg": dict(rx=95), "LeftFoot": dict(rx=-10),
               "RightUpperLeg": dict(rx=24), "RightLowerLeg": dict(rx=14), "RightFoot": dict(rx=38), "RightToes": dict(rx=-25),
               "RightUpperArm": dict(rx=-62, rz=-6), "RightLowerArm": dict(rx=-95),
               "LeftUpperArm": dict(rx=42, rz=4), "LeftLowerArm": dict(rx=-70)}
    stride = {"Spine": dict(rx=4), "Chest": dict(rx=2), "Neck": dict(rx=-4),
              "LeftUpperLeg": dict(rx=-70), "LeftLowerLeg": dict(rx=88), "LeftFoot": dict(rx=-8),
              "RightUpperLeg": dict(rx=16), "RightLowerLeg": dict(rx=70), "RightFoot": dict(rx=20),
              "RightUpperArm": dict(rx=-55, rz=-10), "RightLowerArm": dict(rx=-85),
              "LeftUpperArm": dict(rx=30, rz=12), "LeftLowerArm": dict(rx=-60)}
    land = {"Hips": dict(ly=-0.04), "Spine": dict(rx=12), "Chest": dict(rx=6), "Neck": dict(rx=-14),
            "LeftUpperLeg": dict(rx=-42), "LeftLowerLeg": dict(rx=52), "LeftFoot": dict(rx=8),
            "RightUpperLeg": dict(rx=-20), "RightLowerLeg": dict(rx=70), "RightFoot": dict(rx=10),
            "RightUpperArm": dict(rx=-38, rz=-14), "RightLowerArm": dict(rx=-70),
            "LeftUpperArm": dict(rx=-20, rz=18), "LeftLowerArm": dict(rx=-65)}
    _clip(rig, "Jump", [(0, takeoff), (8, stride), (16, stride), (24, land)])

    # ---- hurdle clearance (stadium), lead leg = left (Hurdle_R is its mirror). Flight ~0.47 s
    # (frames at 30 fps): take-off from the trail leg 2 m before the barrier with the lead knee
    # driven up; the lead shank extends at the bar (heel leading, foot dorsiflexed) while the
    # trunk dips toward it and the opposite arm reaches long; the trail leg comes round abducted,
    # knee out, foot turned up; the lead leg snaps down to land on the forefoot under the hips
    # and the trail knee is pulled through high into the first getaway stride.
    h0 = {"Spine": dict(rx=8), "Chest": dict(rx=6), "Neck": dict(rx=-6),
          "LeftUpperLeg": dict(rx=-68), "LeftLowerLeg": dict(rx=108), "LeftFoot": dict(rx=-14),
          "RightUpperLeg": dict(rx=28), "RightLowerLeg": dict(rx=8), "RightFoot": dict(rx=38), "RightToes": dict(rx=-28),
          "RightShoulder": dict(rx=5), "LeftShoulder": dict(rx=4),
          "RightUpperArm": dict(rx=-58, rz=-6), "RightLowerArm": dict(rx=-78),
          "LeftUpperArm": dict(rx=40, rz=-6), "LeftLowerArm": dict(rx=-76)}
    h1 = {"Spine": dict(rx=14), "Chest": dict(rx=10), "Neck": dict(rx=-10), "Head": dict(rx=-4),
          "LeftUpperLeg": dict(rx=-86), "LeftLowerLeg": dict(rx=62), "LeftFoot": dict(rx=-16),
          "RightUpperLeg": dict(rx=20, rz=12), "RightLowerLeg": dict(rx=38), "RightFoot": dict(rx=30), "RightToes": dict(rx=-10),
          "RightShoulder": dict(rx=8), "LeftShoulder": dict(rx=6),
          "RightUpperArm": dict(rx=-74, rz=-10), "RightLowerArm": dict(rx=-46),
          "LeftUpperArm": dict(rx=30, rz=-18), "LeftLowerArm": dict(rx=-82)}
    h2 = {"Hips": dict(ry=-6), "Spine": dict(rx=19), "Chest": dict(rx=14, ry=8), "Neck": dict(rx=-14), "Head": dict(rx=-8),
          "LeftUpperLeg": dict(rx=-92), "LeftLowerLeg": dict(rx=12), "LeftFoot": dict(rx=-14),
          "RightUpperLeg": dict(rx=-6, rz=58), "RightLowerLeg": dict(rx=102), "RightFoot": dict(rx=-14),
          "RightShoulder": dict(rx=10, rz=-3), "LeftShoulder": dict(rx=8),
          "RightUpperArm": dict(rx=-86, rz=-12), "RightLowerArm": dict(rx=-26),
          "LeftUpperArm": dict(rx=22, rz=-26), "LeftLowerArm": dict(rx=-88)}
    h3 = {"Hips": dict(ry=-2), "Spine": dict(rx=15), "Chest": dict(rx=10, ry=4), "Neck": dict(rx=-11), "Head": dict(rx=-6),
          "LeftUpperLeg": dict(rx=-44), "LeftLowerLeg": dict(rx=8), "LeftFoot": dict(rx=4),
          "RightUpperLeg": dict(rx=-36, rz=44), "RightLowerLeg": dict(rx=112), "RightFoot": dict(rx=-12),
          "RightShoulder": dict(rx=4), "LeftShoulder": dict(rx=2),
          "RightUpperArm": dict(rx=-34, rz=-6), "RightLowerArm": dict(rx=-62),
          "LeftUpperArm": dict(rx=4, rz=-16), "LeftLowerArm": dict(rx=-86)}
    h4 = {"Hips": dict(ry=4, ly=-0.015), "Spine": dict(rx=11), "Chest": dict(rx=7, ry=-3), "Neck": dict(rx=-8),
          "LeftUpperLeg": dict(rx=-6), "LeftLowerLeg": dict(rx=8), "LeftFoot": dict(rx=16),
          "RightUpperLeg": dict(rx=-62, rz=14), "RightLowerLeg": dict(rx=116), "RightFoot": dict(rx=-12),
          "RightShoulder": dict(rx=-4), "LeftShoulder": dict(rx=-5),
          "RightUpperArm": dict(rx=28, rz=-4), "RightLowerArm": dict(rx=-84),
          "LeftUpperArm": dict(rx=-46, rz=4), "LeftLowerArm": dict(rx=-102)}
    h5 = {"Hips": dict(ry=6, ly=-0.03), "Spine": dict(rx=10), "Chest": dict(rx=6, ry=-6), "Neck": dict(rx=-7),
          "LeftUpperLeg": dict(rx=16), "LeftLowerLeg": dict(rx=20), "LeftFoot": dict(rx=24), "LeftToes": dict(rx=-20),
          "RightUpperLeg": dict(rx=-68, rz=4), "RightLowerLeg": dict(rx=104), "RightFoot": dict(rx=-10),
          "RightShoulder": dict(rx=-5), "LeftShoulder": dict(rx=-6),
          "RightUpperArm": dict(rx=40, rz=-4), "RightLowerArm": dict(rx=-80),
          "LeftUpperArm": dict(rx=-56, rz=4), "LeftLowerArm": dict(rx=-104)}
    hk = [(0, h0), (3, h1), (7, h2), (10, h3), (14, h4), (18, h5), (22, h5)]
    _clip(rig, "Hurdle", hk)
    _clip(rig, "Hurdle_R", [(f, _mirror(p)) for f, p in hk])

    # ---- falling: arms out to the sides for balance, legs staggered, looking down
    fa = {"Spine": dict(rx=6), "Neck": dict(rx=-6), "Head": dict(rx=8),
          "LeftUpperLeg": dict(rx=-28), "LeftLowerLeg": dict(rx=48), "RightUpperLeg": dict(rx=8), "RightLowerLeg": dict(rx=62),
          "LeftUpperArm": dict(rx=-28, rz=-52), "LeftLowerArm": dict(rx=-30),
          "RightUpperArm": dict(rx=-18, rz=58), "RightLowerArm": dict(rx=-36)}
    fb = _merge(fa, {"LeftUpperArm": dict(rx=-20, rz=-60), "RightUpperArm": dict(rx=-26, rz=50),
                     "LeftUpperLeg": dict(rx=-20), "RightUpperLeg": dict(rx=0)})
    _clip(rig, "Fall", [(0, fa), (12, fb), (24, fa)])

    slide = {"Hips": dict(ly=-0.58), "Spine": dict(rx=-42), "Chest": dict(rx=-16), "Neck": dict(rx=34), "Head": dict(rx=14),
             "LeftUpperLeg": dict(rx=-72), "LeftLowerLeg": dict(rx=4), "LeftFoot": dict(rx=18),
             "RightUpperLeg": dict(rx=-78, rz=12), "RightLowerLeg": dict(rx=26), "RightFoot": dict(rx=10),
             "LeftUpperArm": dict(rx=-10, rz=-55), "LeftLowerArm": dict(rx=-20),
             "RightUpperArm": dict(rx=28, rz=40), "RightLowerArm": dict(rx=-14)}
    slide2 = _merge(slide, {"Spine": dict(rx=-38), "LeftUpperArm": dict(rx=-14, rz=-60)})
    _clip(rig, "Slide", [(0, slide), (8, slide2), (16, slide)])

    # ---- stumble: tripped, the trunk pitches forward, a long catching step, arms thrown
    # forward and out to brace; then the other leg catches and the trunk comes back up
    st = {"Hips": dict(ly=-0.08), "Spine": dict(rx=26), "Chest": dict(rx=14), "Neck": dict(rx=-26), "Head": dict(rx=-6),
          "LeftUpperLeg": dict(rx=-58), "LeftLowerLeg": dict(rx=64), "LeftFoot": dict(rx=-6),
          "RightUpperLeg": dict(rx=32), "RightLowerLeg": dict(rx=58), "RightFoot": dict(rx=30),
          "LeftUpperArm": dict(rx=-62, rz=-34), "LeftLowerArm": dict(rx=-24),
          "RightUpperArm": dict(rx=-46, rz=40), "RightLowerArm": dict(rx=-30)}
    st2 = {"Hips": dict(ly=-0.05), "Spine": dict(rx=18), "Chest": dict(rx=10), "Neck": dict(rx=-18),
           "LeftUpperLeg": dict(rx=20), "LeftLowerLeg": dict(rx=40), "LeftFoot": dict(rx=26),
           "RightUpperLeg": dict(rx=-50), "RightLowerLeg": dict(rx=58),
           "LeftUpperArm": dict(rx=-24, rz=-54), "LeftLowerArm": dict(rx=-40),
           "RightUpperArm": dict(rx=-76, rz=24), "RightLowerArm": dict(rx=-28)}
    _clip(rig, "Stumble", [(0, st), (11, st2), (22, st)])

    # ---- "set" position (blocks): pelvis pitched forward, hips above the shoulders, hands on
    # the track under the shoulders, front knee ~90 deg, rear knee ~120 deg, looking down
    pelvis = 72.0
    hip_z = JOINTS["hip"][2] - 0.21
    set_pose = {"Hips": dict(rx=pelvis, ly=-0.21), "Spine": dict(rx=18), "Chest": dict(rx=10),
                "Neck": dict(rx=-40), "Head": dict(rx=-20),
                "LeftUpperArm": dict(rx=-100, rz=4), "LeftLowerArm": dict(rx=-4), "LeftHand": dict(rx=-30),
                "RightUpperArm": dict(rx=-100, rz=-4), "RightLowerArm": dict(rx=-4), "RightHand": dict(rx=-30)}
    set_pose.update(_hip_ik_leg("Left", 0.0, hip_z, 0.10, 38.0, pelvis))
    set_pose.update(_hip_ik_leg("Right", 0.0, hip_z, -0.30, 42.0, pelvis))
    set_b = _merge(set_pose, {"Chest": dict(rx=11), "Head": dict(rx=-18)})
    _clip(rig, "Set", [(0, set_pose), (30, set_b), (60, set_pose)])

    # ---- fatigue (additive): shoulders up and tense, trunk more upright, chin up, elbows closed
    tired = {"Spine": dict(rx=-3), "Chest": dict(rx=-4), "Neck": dict(rx=5), "Head": dict(rx=-7),
             "LeftUpperArm": dict(rz=-4), "RightUpperArm": dict(rz=4),
             "LeftLowerArm": dict(rx=-10), "RightLowerArm": dict(rx=-10)}
    _clip(rig, "Tired", [(0, tired), (10, tired)])

    rig.animation_data.action = None
    for pb in rig.pose.bones:
        pb.rotation_euler = (0, 0, 0)
        pb.location = (0, 0, 0)


# ---------------------------------------------------------------- entry

def gen_athlete(outdir, name, variant):
    reset_scene()
    bpy.context.scene.render.fps = FPS
    BUILD.update(variant.get("build", {}))
    FACE.update(dict(jaw=1.0, chin=1.0, brow=1.0, cheek=1.0, nose_w=1.0, nose_p=1.0, lips=1.0))
    FACE.update(variant.get("face", {}))
    KIT_STYLE[0] = variant.get("kit_style", "side")
    rig = _build_rig()
    mats = make_mats(name, variant)
    torso = build_torso(mats)
    parts = [torso]
    for side in (1, -1):
        parts += [build_leg(side, mats), build_arm(side, mats)] + build_hand(side, mats) + build_shoe(side, mats)
    parts += build_head(variant["hair_style"], mats)
    parts += build_bib(torso, variant["number"], mats)
    for p in parts:
        for poly in p.data.polygons:
            poly.use_smooth = True
        if p.data.attributes.get("Cav") is None:
            _set_cavity(p.data)          # head, hands, bib...: no cavity
    body = join(parts, "Athlete_" + name)
    _merge_materials(body, mats, name)
    body.parent = rig
    mod = body.modifiers.new("Armature", "ARMATURE")
    mod.object = rig
    build_clips(rig)
    export(outdir, f"char_runner_{name}.glb",
           export_animation_mode="ACTIONS",
           export_skins=True,
           export_def_bones=False,
           export_force_sampling=True,
           export_frame_step=1,
           export_vertex_color="ACTIVE")


VARIANTS = {
    # reference look: navy kit, red side panels, gold piping
    "player": dict(face=dict(jaw=0.95, chin=0.95, brow=0.9, cheek=1.1, nose_w=0.95, nose_p=0.95, lips=1.05), kit_style="side", build=dict(mass=0.95, relief=0.9), number="084", kit=(0.14, 0.20, 0.38), kit_short=(0.12, 0.17, 0.32), panel=(0.80, 0.16, 0.20),
                   piping=(0.93, 0.72, 0.30), badge=(0.95, 0.95, 0.95), sock=(0.13, 0.18, 0.34), skin=(0.86, 0.66, 0.52),
                   hair=(0.24, 0.15, 0.10), lip=(0.70, 0.42, 0.38), hair_style="bun", iris=(0.33, 0.36, 0.22),
                   shoe=(0.32, 0.36, 0.44), shoe_accent=(0.92, 0.92, 0.94)),
    "ai1": dict(face=dict(jaw=1.15, chin=1.1, brow=1.15, cheek=1.0, nose_w=1.1, nose_p=1.0, lips=1.1), kit_style="band", build=dict(mass=1.14, relief=1.2), number="112", kit=(0.88, 0.36, 0.12), kit_short=(0.18, 0.18, 0.22), panel=(0.97, 0.95, 0.92),
                piping=(0.12, 0.12, 0.14), badge=(0.97, 0.95, 0.92), sock=(0.18, 0.18, 0.22), skin=(0.55, 0.36, 0.25),
                hair=(0.06, 0.05, 0.05), lip=(0.42, 0.24, 0.20), hair_style="short",
                shoe=(0.95, 0.52, 0.14), shoe_accent=(0.12, 0.12, 0.14)),
    "ai2": dict(face=dict(jaw=0.9, chin=1.05, brow=0.85, cheek=1.2, nose_w=0.88, nose_p=1.1, lips=0.9), kit_style="split", build=dict(mass=0.94, relief=0.95), number="207", kit=(0.06, 0.52, 0.50), kit_short=(0.05, 0.30, 0.32), panel=(0.98, 0.82, 0.20),
                piping=(0.97, 0.97, 0.97), badge=(0.98, 0.82, 0.20), sock=(0.05, 0.30, 0.32), skin=(0.95, 0.78, 0.66),
                hair=(0.82, 0.64, 0.34), lip=(0.80, 0.50, 0.46), hair_style="ponytail", iris=(0.28, 0.44, 0.62),
                shoe=(0.20, 0.55, 0.52), shoe_accent=(0.98, 0.82, 0.20)),
    "ai3": dict(face=dict(jaw=1.25, chin=1.15, brow=1.25, cheek=1.15, nose_w=1.3, nose_p=0.85, lips=1.35), kit_style="stripe", build=dict(mass=1.2, relief=1.25), number="365", kit=(0.44, 0.22, 0.66), kit_short=(0.20, 0.12, 0.32), panel=(0.62, 0.86, 0.22),
                piping=(0.97, 0.97, 0.97), badge=(0.62, 0.86, 0.22), sock=(0.20, 0.12, 0.32), skin=(0.36, 0.22, 0.15),
                hair=(0.05, 0.04, 0.04), lip=(0.30, 0.16, 0.13), hair_style="buzz",
                shoe=(0.22, 0.20, 0.26), shoe_accent=(0.62, 0.86, 0.22)),
    # 8-lane field: four more kits, skin tones and hair
    "ai4": dict(face=dict(jaw=1.1, chin=0.9, brow=1.1, cheek=0.95, nose_w=1.05, nose_p=1.2, lips=0.95), kit_style="side", build=dict(mass=1.06, relief=1.1), number="148", kit=(0.08, 0.42, 0.20), kit_short=(0.06, 0.24, 0.12), panel=(0.96, 0.80, 0.18),
                piping=(0.96, 0.80, 0.18), badge=(0.97, 0.97, 0.97), sock=(0.06, 0.24, 0.12), skin=(0.62, 0.43, 0.30),
                hair=(0.07, 0.05, 0.04), lip=(0.48, 0.28, 0.23), hair_style="short",
                shoe=(0.96, 0.80, 0.18), shoe_accent=(0.06, 0.24, 0.12)),
    "ai5": dict(face=dict(jaw=0.88, chin=0.9, brow=0.8, cheek=1.05, nose_w=0.9, nose_p=0.9, lips=1.0), kit_style="band", build=dict(mass=0.9, relief=0.9), number="251", kit=(0.92, 0.92, 0.94), kit_short=(0.16, 0.26, 0.62), panel=(0.20, 0.38, 0.85),
                piping=(0.16, 0.26, 0.62), badge=(0.20, 0.38, 0.85), sock=(0.92, 0.92, 0.94), skin=(0.92, 0.74, 0.62),
                hair=(0.45, 0.20, 0.10), lip=(0.78, 0.46, 0.42), hair_style="bun", iris=(0.30, 0.48, 0.30),
                shoe=(0.20, 0.38, 0.85), shoe_accent=(0.97, 0.97, 0.97)),
    "ai6": dict(face=dict(jaw=1.2, chin=1.2, brow=1.2, cheek=1.2, nose_w=1.35, nose_p=0.9, lips=1.3), kit_style="stripe", build=dict(mass=1.12, relief=1.15), number="319", kit=(0.10, 0.10, 0.12), kit_short=(0.10, 0.10, 0.12), panel=(0.86, 0.20, 0.55),
                piping=(0.97, 0.97, 0.97), badge=(0.86, 0.20, 0.55), sock=(0.10, 0.10, 0.12), skin=(0.30, 0.19, 0.13),
                hair=(0.04, 0.03, 0.03), lip=(0.27, 0.14, 0.11), hair_style="curly",
                shoe=(0.86, 0.20, 0.55), shoe_accent=(0.97, 0.97, 0.97)),
    "ai7": dict(face=dict(jaw=0.92, chin=1.0, brow=0.9, cheek=1.1, nose_w=1.0, nose_p=1.05, lips=1.15), kit_style="split", build=dict(mass=0.96, relief=0.92), number="476", kit=(0.95, 0.78, 0.14), kit_short=(0.10, 0.16, 0.36), panel=(0.10, 0.16, 0.36),
                piping=(0.97, 0.97, 0.97), badge=(0.10, 0.16, 0.36), sock=(0.10, 0.16, 0.36), skin=(0.78, 0.58, 0.42),
                hair=(0.20, 0.12, 0.07), lip=(0.62, 0.36, 0.30), hair_style="ponytail", iris=(0.25, 0.17, 0.10),
                shoe=(0.10, 0.16, 0.36), shoe_accent=(0.95, 0.78, 0.14)),
}
