"""Stadium spectators: one rigged human (anatomical joints), baked to vertex animation textures.

Run: blender -b --factory-startup -P tools/blender/crowd_vat.py -- assets/crowd

Writes for LOD 0/1/2 (full / ~13 % / ~3.5 % of the vertices, same skeleton and clips):
  crowd_lod<n>.json  index buffer + per-vertex data: rest position, face uv, part, crowd attributes
  crowd_lod<n>.vat   raw little-endian RGBA half floats, width = vertex count,
                     rows 0..F-1 = posed positions, rows F..2F-1 = normals (Godot axes)
  crowd_clips.json   fps and per clip [first frame, frame count, loop]

Variety is NOT baked: the crowd shader picks body build, female/male shape, hair style or hat,
scarf, clothes and colours per instance. Mesh parts: 0 body, 1 short hair, 2 long hair,
3 ponytail, 4 curly, 5 cap, 6 beanie, 7 scarf. Crowd attribute = (segment, along, belly, female)
with segment 0 head, 1 neck, 2 torso, 3 arm, 4 hand, 5 leg (incl. hips), 6 foot; along runs
0 -> 1 from shoulder to wrist / hip to ankle (sleeve and trouser lengths).
"""
import bpy, bmesh, math, json, os, sys, time
T0 = time.time()
def log(*a):
    print("[%.1fs]" % (time.time() - T0), *a, flush=True)
import numpy as np
from mathutils import Vector

ARGV = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = ARGV[0] if ARGV else "assets/crowd"
FPS = 15
LOD_RATIO = [1.0, 0.13, 0.035]
HEAD_C = Vector((0.0, -0.01, 1.625))
HEAD_R = Vector((0.076, 0.096, 0.112))

# ---------------------------------------------------------------- skeleton (standing, facing -Y)
J = {"pelvis": (0, 0, 0.93), "waist": (0, 0, 1.06), "chest": (0, 0, 1.27), "neck0": (0, 0.005, 1.43),
     "neck1": (0, 0, 1.53), "crown": (0, 0, 1.75)}
RAD = {"pelvis": (0.15, 0.10), "waist": (0.13, 0.09), "chest": (0.16, 0.10), "neck0": (0.055, 0.05), "neck1": (0.05, 0.05)}
EDGES = [("pelvis", "waist"), ("waist", "chest"), ("chest", "neck0"), ("neck0", "neck1")]
for s, g in (("L", 1), ("R", -1)):
    for k, p, r in (("sho", (0.19, 0.005, 1.40), (0.055, 0.055)), ("elb", (0.225, 0.02, 1.13), (0.042, 0.042)),
                    ("wri", (0.24, 0.0, 0.89), (0.032, 0.024)), ("fin", (0.245, -0.01, 0.79), (0.035, 0.014)),
                    ("hip", (0.09, 0.0, 0.90), (0.085, 0.085)), ("kne", (0.10, -0.005, 0.50), (0.055, 0.055)),
                    ("ank", (0.10, 0.02, 0.08), (0.035, 0.035)), ("toe", (0.11, -0.14, 0.03), (0.04, 0.025))):
        J[k + s] = (g * p[0], p[1], p[2])
        RAD[k + s] = r
    # muscle bellies between the joints: biceps, forearm, thigh, calf
    for k, a, b, t, r in (("bic", "sho", "elb", 0.45, (0.05, 0.052)), ("for", "elb", "wri", 0.3, (0.042, 0.04)),
                          ("thi", "hip", "kne", 0.4, (0.082, 0.085)), ("cal", "kne", "ank", 0.3, (0.05, 0.056))):
        J[k + s] = tuple(J[a + s][i] + (J[b + s][i] - J[a + s][i]) * t for i in range(3))
        RAD[k + s] = r
    EDGES += [("chest", "sho" + s), ("sho" + s, "bic" + s), ("bic" + s, "elb" + s), ("elb" + s, "for" + s),
              ("for" + s, "wri" + s), ("wri" + s, "fin" + s), ("pelvis", "hip" + s), ("hip" + s, "thi" + s),
              ("thi" + s, "kne" + s), ("kne" + s, "cal" + s), ("cal" + s, "ank" + s), ("ank" + s, "toe" + s)]
BONES = [("Hips", "pelvis", "waist", None), ("Spine", "waist", "chest", "Hips"), ("Chest", "chest", "neck0", "Spine"),
         ("Neck", "neck0", "neck1", "Chest"), ("Head", "neck1", "crown", "Neck")]
for s in "LR":
    BONES += [("UpperArm." + s, "sho" + s, "elb" + s, "Chest"), ("LowerArm." + s, "elb" + s, "wri" + s, "UpperArm." + s),
              ("Hand." + s, "wri" + s, "fin" + s, "LowerArm." + s), ("UpperLeg." + s, "hip" + s, "kne" + s, "Hips"),
              ("LowerLeg." + s, "kne" + s, "ank" + s, "UpperLeg." + s), ("Foot." + s, "ank" + s, "toe" + s, "LowerLeg." + s)]


def link(o):
    bpy.context.scene.collection.objects.link(o)
    return o


def mesh_obj(name, bm, group, part):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    o = link(bpy.data.objects.new(name, me))
    vg = o.vertex_groups.new(name=group)
    vg.add(list(range(len(me.vertices))), 1.0, "REPLACE")
    me.attributes.new("part", "FLOAT", "POINT").data.foreach_set("value", [float(part)] * len(me.vertices))
    for p in me.polygons:
        p.use_smooth = True
    return o


def ellipsoid(c, r, u=24, v=14, keep=None, warp=None):
    """sphere scaled by r around c; keep(n) with n the unit-sphere point drops vertices"""
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=u, v_segments=v, radius=1.0)
    drop = []
    for vert in bm.verts:
        n = vert.co.copy()
        if keep and not keep(n):
            drop.append(vert)
            continue
        if warp:
            n = warp(n)
        vert.co = Vector((c[0] + n.x * r[0], c[1] + n.y * r[1], c[2] + n.z * r[2]))
    bmesh.ops.delete(bm, geom=drop, context="VERTS")
    return bm


def build_body():
    me = bpy.data.meshes.new("Skel")
    names = [n for n in J if n != "crown"]      # (crown: head bone tip only)
    me.from_pydata([J[n] for n in names], [(names.index(a), names.index(b)) for a, b in EDGES], [])
    sk = link(bpy.data.objects.new("Skel", me))
    sk.modifiers.new("skin", "SKIN")
    for i, n in enumerate(names):
        sv = me.skin_vertices[0].data[i]
        sv.radius = RAD.get(n, (0.04, 0.04))
        sv.use_root = n == "pelvis"
    sk.modifiers.new("sub", "SUBSURF").levels = 1
    dg = bpy.context.evaluated_depsgraph_get()
    body_me = bpy.data.meshes.new_from_object(sk.evaluated_get(dg))
    bpy.data.objects.remove(sk)
    body = link(bpy.data.objects.new("Body", body_me))
    body_me.attributes.new("part", "FLOAT", "POINT")
    for p in body_me.polygons:
        p.use_smooth = True
    return body


def build_armature():
    ad = bpy.data.armatures.new("Rig")
    arm = link(bpy.data.objects.new("Rig", ad))
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.mode_set(mode="EDIT")
    for name, a, b, parent in BONES:
        eb = ad.edit_bones.new(name)
        eb.head, eb.tail = Vector(J[a]), Vector(J[b])
        if a == "neck1":
            eb.head = Vector(J["neck1"])
        # local X = world +X for every bone: +rx bends a limb toward X x direction
        eb.align_roll(Vector((1, 0, 0)).cross((eb.tail - eb.head).normalized()))
        if parent:
            eb.parent = ad.edit_bones[parent]
    bpy.ops.object.mode_set(mode="OBJECT")
    return arm


def build_head_and_hair():
    parts = []
    def jaw(n):        # narrower jaw, chin a little forward
        if n.z < 0:
            n = Vector((n.x * (1.0 + 0.28 * n.z), n.y - 0.08 * n.z * max(-n.y, 0.0), n.z))
        return n
    parts.append(mesh_obj("HeadM", ellipsoid(HEAD_C, HEAD_R, 24, 16, warp=jaw), "Head", 0))
    parts.append(mesh_obj("Nose", ellipsoid((0, -0.104, 1.605), (0.011, 0.018, 0.022), 8, 6), "Head", 0))
    for g in (1, -1):
        parts.append(mesh_obj("Ear", ellipsoid((g * 0.076, 0.004, 1.615), (0.011, 0.02, 0.03), 8, 6), "Head", 0))
    hc, hr = HEAD_C, HEAD_R
    face = lambda n: n.y < -0.35 and n.z < 0.45      # forehead hairline
    ears = lambda n: abs(n.x) > 0.8 and n.z < 0.15 and n.y < 0.3
    short = lambda n: (n.z > 0.05 or (n.y > 0.15 and n.z > -0.55)) and not face(n) and not ears(n)
    def long_warp(n):
        if n.y > -0.2 and n.z < 0.2:
            return Vector((n.x * 1.04, n.y + 0.05, n.z + (n.z - 0.2) * 1.4))
        return n
    hair = {
        1: ellipsoid(hc, hr * 1.05, 20, 12, short),
        2: ellipsoid(hc, hr * 1.07, 20, 14, lambda n: (n.z > 0.05 or n.y > -0.2) and not face(n) and not (ears(n) and n.y < -0.2), long_warp),
        3: ellipsoid(hc, hr * 1.05, 20, 12, short),
        4: ellipsoid(hc, hr * 1.22, 20, 12, lambda n: (n.z > -0.05 or n.y > 0.25) and not (n.y < -0.3 and n.z < 0.5)),
        5: ellipsoid(hc + Vector((0, 0, 0.005)), hr * 1.08, 20, 10, lambda n: n.z > 0.2),
        6: ellipsoid(hc + Vector((0, 0, 0.004)), hr * 1.10, 20, 10, lambda n: n.z > -0.05 and not (n.y < -0.5 and n.z < 0.35)),
    }
    for k, bm in hair.items():
        parts.append(mesh_obj("Hair%d" % k, bm, "Head", k))
    parts.append(mesh_obj("Tail", ellipsoid((0, 0.115, 1.585), (0.028, 0.03, 0.085), 8, 6), "Head", 3))
    parts.append(mesh_obj("Brim", ellipsoid((0, -0.10, 1.69), (0.085, 0.075, 0.008), 12, 4, lambda n: n.y < 0.2), "Head", 5))
    parts.append(mesh_obj("Pompom", ellipsoid((0, -0.005, 1.755), (0.028, 0.028, 0.026), 8, 6), "Head", 6))
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=False, segments=16, radius1=0.085, radius2=0.075, depth=0.09)
    for v in bm.verts:
        v.co = Vector((v.co.x * 1.15, v.co.y * 1.0 + 0.005, v.co.z + 1.445))
    parts.append(mesh_obj("Scarf", bm, "Chest", 7))
    return parts


# ---------------------------------------------------------------- per-vertex attributes
CHAINS = {"arm": [("sho", "elb"), ("elb", "wri")], "leg": [("hip", "kne"), ("kne", "ank")]}


def _seg_dist(p, a, b):
    a, b = Vector(a), Vector(b)
    ab = b - a
    t = max(0.0, min(1.0, (p - a).dot(ab) / ab.length_squared))
    return (p - (a + ab * t)).length, t


def attributes(o):
    me = o.data
    part = [0.0] * len(me.vertices)
    me.attributes["part"].data.foreach_get("value", part)
    crowd = me.attributes.new("crowd", "FLOAT_COLOR", "POINT")
    fuv = me.attributes.new("fuv", "FLOAT2", "POINT")
    for i, v in enumerate(me.vertices):
        p = v.co
        seg, along = 0, 0.0
        if part[i] == 0 and not (p.z > 1.52 and abs(p.x) < 0.13):
            best = (1e9, 2, 0.0)
            d, t = _seg_dist(p, (0, 0, 0.90), (0, 0, 1.43))
            best = min(best, (d / 0.16, 2, t))
            d, t = _seg_dist(p, J["neck0"], J["neck1"])
            best = min(best, (d / 0.055, 1, t))
            for s in "LR":
                for kind, segc, rad in (("arm", 3, 0.05), ("leg", 5, 0.075)):
                    (a0, a1), (b0, b1) = CHAINS[kind]
                    L1 = (Vector(J[a1 + s]) - Vector(J[a0 + s])).length
                    L2 = (Vector(J[b1 + s]) - Vector(J[b0 + s])).length
                    d, t = _seg_dist(p, J[a0 + s], J[a1 + s])
                    best = min(best, (d / rad, segc, t * L1 / (L1 + L2)))
                    d, t = _seg_dist(p, J[b0 + s], J[b1 + s])
                    best = min(best, (d / rad, segc, (L1 + t * L2) / (L1 + L2)))
                d, t = _seg_dist(p, J["wri" + s], J["fin" + s])
                best = min(best, (d / 0.035, 4, t))
                d, t = _seg_dist(p, J["ank" + s], J["toe" + s])
                best = min(best, (d / 0.04, 6, t))
            _, seg, along = best
            if seg == 5 and p.z >= 0.99:
                seg, along = 2, (p.z - 0.90) / 0.53     # flank above the waistband: torso (top)
            if seg == 2 and p.z < 0.99:
                seg, along = 5, 0.0                 # hips: trousers
            if seg == 5 and along < 0.02 and p.z > 0.80:
                # hips (above the hip joint the leg's along is stuck at 0): store 1.5 + the standing
                # height below the waistband (torso units; colour attributes clamp at 0), so the
                # shader cuts the top/trousers seam on a level plane, not along the triangle edges
                along = 1.5 + min((p.z - 0.99) / 0.53, -0.001)
        belly = 0.0
        fem = 0.0
        if seg == 2:
            belly = math.exp(-((p.z - 1.10) / 0.12) ** 2) * (1.0 if p.y < 0 else 0.35)
            fem = math.exp(-((p.z - 1.28) / 0.06) ** 2 - ((abs(p.x) - 0.08) / 0.06) ** 2) * (1.0 if p.y < -0.02 else 0.0)
        if seg == 5 and (along < 0.25 or along > 1.05):        # thigh top or hips
            fem = max(fem, math.exp(-((p.z - 0.90) / 0.08) ** 2) * min(abs(p.x) / 0.15, 1.0) * 0.8)
        crowd.data[i].color = (float(seg), along, belly, fem)
        q = p - HEAD_C
        fuv.data[i].vector = (0.5 + math.atan2(q.x, -q.y) / (2 * math.pi), (p.z - 1.50) / 0.25)


# ---------------------------------------------------------------- clips
def armp(p, s, flex, abd, elbow, twist=0.0):
    g = 1 if s == "L" else -1
    # the Z (abduction) axis is the rest one: with the arm raised past horizontal it swaps sides
    g2 = g if flex <= 90 else -g
    p["UpperArm." + s] = (-flex, twist * g, -g2 * abd)
    p["LowerArm." + s] = (-elbow, 0, 0)


def sit(**kw):
    p = {"loc": (0, -0.49, 0.0)}
    for s, g in (("L", 1), ("R", -1)):
        p["UpperLeg." + s] = (-90, 0, -g * 6)
        p["LowerLeg." + s] = (92, 0, 0)
        armp(p, s, 25, 6, 55)
    p.update(kw)
    return p


def stand(**kw):
    p = {"loc": (0, 0, 0.40)}
    for s in "LR":
        armp(p, s, 6, 6, 12)
    p.update(kw)
    return p


def arms(p, flex, abd, elbow, twist=0.0):
    for s in "LR":
        armp(p, s, flex, abd, elbow, twist)
    return p


def clap(base, flex, closed):
    return arms(base, flex, -(24 if closed else 8), 95)


def cheer(base, abd, up=0.0):
    p = arms(base, 165, abd, 15)
    p["loc"] = (p["loc"][0], p["loc"][1] + up, p["loc"][2])
    return p


def wave(base, abd):
    armp(base, "R", 150, abd, 30)
    armp(base, "L", 10, 8, 20)
    return base


ohh = lambda b: arms(b, 150, 40, 135)
CLIPS = [   # name, loop, [(time s, pose)]
    ("sit_idle", True, [(0, sit()), (2.0, sit(Head=(4, 14, 0), Spine=(3, 0, 0))), (4.0, sit())]),
    ("sit_lean", True, [(0, arms(sit(Spine=(22, 0, 0), Chest=(8, 0, 0)), 40, 4, 105)),
                        (1.5, arms(sit(Spine=(24, 0, 0), Chest=(8, 0, 0), Head=(-8, -10, 0)), 40, 4, 105)),
                        (3.0, arms(sit(Spine=(22, 0, 0), Chest=(8, 0, 0)), 40, 4, 105))]),
    ("sit_clap", True, [(0, clap(sit(), 40, False)), (0.2, clap(sit(), 40, True)), (0.4, clap(sit(), 40, False)),
                        (0.6, clap(sit(), 40, True)), (0.8, clap(sit(), 40, False))]),
    ("sit_ohh", False, [(0, sit()), (0.45, ohh(sit(Spine=(-8, 0, 0), Head=(-10, 0, 0)))),
                        (2.5, ohh(sit(Spine=(-6, 0, 0), Head=(-6, 0, 0))))]),
    ("stand_up", False, [(0, sit()), (0.45, arms(sit(loc=(0, -0.30, 0.22), Spine=(35, 0, 0), Chest=(10, 0, 0),
                                                     **{"UpperLeg.L": (-60, 0, -5), "UpperLeg.R": (-60, 0, 5),
                                                        "LowerLeg.L": (95, 0, 0), "LowerLeg.R": (95, 0, 0)}), 30, 8, 40)),
                         (1.0, stand())]),
    ("stand_cheer", True, [(0, cheer(stand(), 22)), (0.3, cheer(stand(), 34, 0.04)), (0.6, cheer(stand(), 22)),
                           (0.9, cheer(stand(), 34, 0.04)), (1.2, cheer(stand(), 22))]),
    ("stand_clap", True, [(0, clap(stand(), 55, False)), (0.2, clap(stand(), 55, True)), (0.4, clap(stand(), 55, False)),
                          (0.6, clap(stand(), 55, True)), (0.8, clap(stand(), 55, False))]),
    ("stand_wave", True, [(0, wave(stand(), 15)), (0.3, wave(stand(), 45)), (0.6, wave(stand(), 15)),
                          (0.9, wave(stand(), 45)), (1.2, wave(stand(), 15))]),
    ("sit_down", False, [(0, stand()), (0.55, arms(sit(loc=(0, -0.30, 0.22), Spine=(35, 0, 0), Chest=(10, 0, 0),
                                                       **{"UpperLeg.L": (-60, 0, -5), "UpperLeg.R": (-60, 0, 5),
                                                          "LowerLeg.L": (95, 0, 0), "LowerLeg.R": (95, 0, 0)}), 30, 8, 40)),
                         (1.0, sit())]),
]


def key_pose(arm, pose, frame):
    for pb in arm.pose.bones:
        r = pose.get(pb.name, (0, 0, 0))
        pb.rotation_mode = "XYZ"
        pb.rotation_euler = [math.radians(x) for x in r]
        pb.keyframe_insert("rotation_euler", frame=frame)
    hips = arm.pose.bones["Hips"]
    hips.location = pose["loc"]
    hips.keyframe_insert("location", frame=frame)


def build_clips(arm):
    table, f0 = {}, 0
    for name, loop, keys in CLIPS:
        length = keys[-1][0]
        n = round(length * FPS) + (0 if loop else 1)
        for t, pose in keys:
            key_pose(arm, pose, f0 + round(t * FPS))
        table[name] = [f0, n, loop]
        f0 += round(length * FPS) + 1
    return table, f0


# ---------------------------------------------------------------- main
def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    body = build_body()
    log("body", len(body.data.vertices))
    arm = build_armature()
    bpy.ops.object.select_all(action="DESELECT")
    body.select_set(True)
    arm.select_set(True)
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.parent_set(type="ARMATURE_AUTO")
    log("weights")
    parts = build_head_and_hair()
    bpy.ops.object.select_all(action="DESELECT")
    for o in parts:
        o.select_set(True)
    body.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.join()
    attributes(body)
    log("attributes", len(body.data.vertices))
    clips, frames = build_clips(arm)
    log("clips", frames)
    lods = []
    for ratio in LOD_RATIO:
        o = link(bpy.data.objects.new("LOD", body.data))
        # (vertex group names live on the shared mesh: nothing to copy)
        if ratio < 1.0:
            o.modifiers.new("dec", "DECIMATE").ratio = ratio
        o.modifiers.new("arm", "ARMATURE").object = arm
        lods.append(o)
    os.makedirs(OUT, exist_ok=True)
    scene = bpy.context.scene
    vat = [None] * len(lods)
    for f in range(frames):
        if f == 0:
            log("frame_set")
        scene.frame_set(f)
        dg = bpy.context.evaluated_depsgraph_get()
        if f == 0:
            log("depsgraph")
        for li, o in enumerate(lods):
            if f == 0:
                log("eval lod", li)
            oe = o.evaluated_get(dg)
            me = oe.to_mesh()
            n = len(me.vertices)
            if f == 0:
                log("mesh", n)
            co = np.empty(n * 3, np.float32)
            nr = np.empty(n * 3, np.float32)
            me.vertices.foreach_get("co", co)
            me.vertex_normals.foreach_get("vector", nr)
            if vat[li] is None:
                vat[li] = np.zeros((2 * frames, n, 4), np.float16)
                me.calc_loop_triangles()
                tris = np.empty(len(me.loop_triangles) * 3, np.int32)
                me.loop_triangles.foreach_get("vertices", tris)
                tris = tris.reshape(-1, 3)[:, ::-1].reshape(-1)       # Godot winding (clockwise front)
                def attr(name, size):
                    a = np.empty(n * size, np.float32)
                    me.attributes[name].data.foreach_get("color" if size == 4 else ("vector" if size == 2 else "value"), a)
                    return a
                c = co.reshape(-1, 3)
                rest = np.stack([c[:, 0], c[:, 2], -c[:, 1]], 1)
                data = {"n": n, "frames": frames, "tris": tris.tolist(),
                        "pos": np.round(rest, 4).reshape(-1).tolist(),
                        "fuv": np.round(attr("fuv", 2), 4).tolist(), "part": attr("part", 1).round().tolist(),
                        "crowd": np.round(attr("crowd", 4), 4).tolist()}
                with open(os.path.join(OUT, "crowd_lod%d.json" % li), "w") as fh:
                    json.dump(data, fh, separators=(",", ":"))
                print("LOD%d: %d vertices, %d triangles" % (li, n, len(tris) // 3))
            c = co.reshape(-1, 3)
            m = nr.reshape(-1, 3)
            vat[li][f, :, :3] = np.stack([c[:, 0], c[:, 2], -c[:, 1]], 1)
            vat[li][f, :, 3] = 1.0
            vat[li][frames + f, :, :3] = np.stack([m[:, 0], m[:, 2], -m[:, 1]], 1)
            oe.to_mesh_clear()
        if f % 20 == 0:
            log("frame", f)
    for li, a in enumerate(vat):
        a.astype("<f2").tofile(os.path.join(OUT, "crowd_lod%d.vat" % li))
    with open(os.path.join(OUT, "crowd_clips.json"), "w") as fh:
        json.dump({"fps": FPS, "frames": frames, "clips": clips, "order": [c[0] for c in CLIPS]}, fh)
    print("clips", clips, "frames", frames)


main()
