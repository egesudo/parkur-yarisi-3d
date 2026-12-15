"""Environment / course / obstacle / decor models."""
import math
import bmesh
import bpy
from bhelpers import *  # noqa: F401,F403
from bhelpers import _MATS  # noqa: F401

# ---------------------------------------------------------------- environment

def gen_ground_tile(outdir):
    """10 x 10 m floor tile, top surface at z=0 (Godot y=0), 1 m thick."""
    reset_scene()
    t = box("GroundTile", (10, 10, 1), (0, 0, -0.5), mat("Earth", EARTH, 0.9), bev=0.12)
    paint_top_faces(t, mat("Grass", GRASS, 0.85))
    # a few decorative grass tufts / pebbles on the edges so the tile reads as a model
    deco = [t]
    for i, (x, y) in enumerate([(-4.3, -4.1), (3.9, -4.4), (4.2, 3.8), (-3.7, 4.3)]):
        deco.append(sphere(f"Pebble{i}", 0.18, (x, y, 0.02), (1.3, 1.0, 0.55), mat("Stone", STONE, 0.8), seg=12, rings=6))
    join(deco, "GroundTile")
    export(outdir, "env_ground_tile.glb")


def gen_ramp(outdir):
    """Wedge ramp: 4 m wide (x), 6 m long (y, rising toward -y = Godot +z), 1.5 m high. Origin: bottom centre."""
    reset_scene()
    w, l, h = 4.0, 6.0, 1.5
    me = bpy.data.meshes.new("Ramp")
    bm = bmesh.new()
    v = [bm.verts.new(p) for p in [
        (-w / 2, l / 2, 0), (w / 2, l / 2, 0),       # low edge (+y)
        (-w / 2, -l / 2, 0), (w / 2, -l / 2, 0),     # high edge bottom (-y)
        (-w / 2, -l / 2, h), (w / 2, -l / 2, h),     # high edge top
    ]]
    bm.faces.new((v[0], v[1], v[5], v[4]))  # slope
    bm.faces.new((v[0], v[2], v[3], v[1]))  # bottom
    bm.faces.new((v[2], v[4], v[5], v[3]))  # back
    bm.faces.new((v[0], v[4], v[2]))        # side
    bm.faces.new((v[1], v[3], v[5]))        # side
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    o = bpy.data.objects.new("Ramp", me)
    bpy.context.collection.objects.link(o)
    bevel(o, 0.06)
    o.data.materials.append(mat("RampBlue", RAMP_BLUE, 0.5))
    paint_top_faces(o, mat("RampTop", RAMP_TOP, 0.6), threshold=0.2)
    # chevron arrows on the slope
    parts = [o]
    slope = math.atan2(h, l)
    for i in range(3):
        y = l / 2 - 1.2 - i * 1.6
        z = h * (l / 2 - y) / l + 0.02
        for side in (-1, 1):
            a = box(f"Chevron{i}{side}", (0.9, 0.22, 0.04), (side * 0.38, y, z), mat("HazardY", HAZARD_Y, 0.4), bev=0.02)
            a.rotation_euler = (slope, 0, side * math.radians(35))
            apply_scale(a)
            parts.append(a)
    join(parts, "Ramp")
    export(outdir, "env_ramp.glb")


def gen_block(outdir):
    """2 x 2 x 1 m stone step block. Origin: bottom centre."""
    reset_scene()
    b = box("Block", (2, 2, 1), (0, 0, 0.5), mat("Stone", STONE, 0.8), bev=0.1)
    paint_top_faces(b, mat("StoneTop", STONE_TOP, 0.7))
    export(outdir, "env_block.glb")


def gen_slide_bar(outdir):
    """Low gate you must slide under: 4 m wide, bar underside at 1.2 m. Origin: bottom centre."""
    reset_scene()
    parts = []
    for side in (-1, 1):
        parts.append(box(f"Post{side}", (0.35, 0.35, 1.9), (side * 2.0, 0, 0.95), mat("WoodDark", WOOD_DARK, 0.8), bev=0.05))
        parts.append(box(f"Foot{side}", (0.6, 0.8, 0.15), (side * 2.0, 0, 0.075), mat("Stone", STONE, 0.8), bev=0.04))
    # striped bar 1.2 .. 1.6 m
    n = 8
    seg = 4.0 / n
    for i in range(n):
        col = mat("HazardY", HAZARD_Y, 0.4) if i % 2 == 0 else mat("HazardK", HAZARD_K, 0.5)
        parts.append(box(f"Bar{i}", (seg, 0.3, 0.4), (-2.0 + seg * (i + 0.5), 0, 1.4), col, bev=0.0))
    join(parts, "SlideBar")
    export(outdir, "env_slide_bar.glb")


def gen_crate(outdir):
    """1 m wooden crate (dynamic prop). Origin: centre."""
    reset_scene()
    parts = [box("Crate", (0.92, 0.92, 0.92), (0, 0, 0), mat("Wood", WOOD, 0.85), bev=0.03)]
    wd = mat("WoodDark", WOOD_DARK, 0.8)
    t = 0.08
    for sx in (-1, 1):
        for sy in (-1, 1):
            parts.append(box(f"EdgeZ{sx}{sy}", (t, t, 1.0), (sx * 0.47, sy * 0.47, 0), wd, bev=0.015))
            parts.append(box(f"EdgeX{sx}{sy}", (1.0, t, t), (0, sx * 0.47, sy * 0.47), wd, bev=0.015))
            parts.append(box(f"EdgeY{sx}{sy}", (t, 1.0, t), (sx * 0.47, 0, sy * 0.47), wd, bev=0.015))
    join(parts, "Crate")
    export(outdir, "env_crate.glb")



# ================================================================ course pieces
# Track pieces: origin = centre of the TOP surface (Godot y=0 is the running surface),
# length runs along Blender Y (Godot Z), width along X.

ICE = (0.70, 0.90, 1.00)
ICE_LINE = (0.92, 0.98, 1.00)
CURB_R = (0.92, 0.22, 0.22)
CURB_W = (0.97, 0.97, 0.97)
PURPLE = (0.55, 0.30, 0.95)
ORANGE = (1.00, 0.55, 0.10)
MOSS = (0.30, 0.62, 0.28)
ROCK = (0.55, 0.50, 0.46)
ROCK_DARK = (0.40, 0.36, 0.33)
STEEL = (0.62, 0.66, 0.72)
TEAL = (0.12, 0.70, 0.66)
PINK = (0.98, 0.40, 0.62)


def _track(name, width, length, top_mat, side_mat, curbs=True, thick=1.4):
    t = box(name, (width, length, thick), (0, 0, -thick / 2), side_mat, bev=0.12)
    paint_top_faces(t, top_mat)
    parts = [t]
    if curbs:
        n = int(length / 1.0)
        for side in (-1, 1):
            for i in range(n):
                m = mat("CurbR", CURB_R, 0.5) if i % 2 == 0 else mat("CurbW", CURB_W, 0.5)
                parts.append(box(f"Curb{side}_{i}", (0.35, 1.0, 0.06), (side * (width / 2 - 0.2), -length / 2 + 0.5 + i, 0.0), m, bev=0.0))
    # underside rock (the course floats in the sky)
    parts.append(sphere("Under", 1.0, (0, 0, -thick - 0.2), (width * 0.42, length * 0.45, 1.1), mat("RockDark", ROCK_DARK, 0.95), seg=14, rings=7))
    return join(parts, name)


def gen_track_pieces(outdir):
    reset_scene()
    _track("TrackWide", 14, 10, mat("Grass", GRASS, 0.85), mat("Earth", EARTH, 0.9))
    export(outdir, "env_track_wide.glb")

    reset_scene()
    _track("TrackNarrow", 8, 10, mat("Grass", GRASS, 0.85), mat("Earth", EARTH, 0.9))
    export(outdir, "env_track_narrow.glb")

    reset_scene()
    t = _track("TrackIce", 14, 10, mat("Ice", ICE, 0.06, 0.0), mat("IceSide", (0.45, 0.65, 0.85), 0.3), curbs=False)
    lines = [t]
    for i, (x, y, r) in enumerate([(-3, -2, 25), (2.5, 1.5, -40), (-0.5, 3.5, 70), (4.5, -3.0, 10), (-5, 2.5, -15)]):
        ln = box(f"Crack{i}", (2.2, 0.06, 0.01), (x, y, 0.005), mat("IceLine", ICE_LINE, 0.1), bev=0.0)
        ln.rotation_euler = (0, 0, math.radians(r))
        apply_scale(ln)
        lines.append(ln)
    join(lines, "TrackIce")
    export(outdir, "env_track_ice.glb")


def gen_platform(outdir):
    """6 x 6 moving platform, origin top centre, 0.8 thick, hazard-striped rim."""
    reset_scene()
    p = box("Platform", (6, 6, 0.8), (0, 0, -0.4), mat("Steel", STEEL, 0.45, 0.6), bev=0.08)
    paint_top_faces(p, mat("PlatTop", TEAL, 0.6))
    parts = [p]
    for i in range(12):
        m = mat("HazardY", HAZARD_Y, 0.4) if i % 2 == 0 else mat("HazardK", HAZARD_K, 0.5)
        for side in (-1, 1):
            parts.append(box(f"RimX{side}{i}", (0.5, 0.25, 0.05), (-2.75 + i * 0.5, side * 2.88, 0.0), m, bev=0.0))
            parts.append(box(f"RimY{side}{i}", (0.25, 0.5, 0.05), (side * 2.88, -2.75 + i * 0.5, 0.0), m, bev=0.0))
    parts.append(cylinder("Thruster", 0.7, 0.6, (0, 0, -1.1), material=mat("Glow", ORANGE, 0.3, emission=ORANGE)))
    join(parts, "Platform")
    export(outdir, "env_platform.glb")


def gen_rail(outdir):
    """10 m side bumper along Y. Origin: bottom centre."""
    reset_scene()
    parts = []
    for i in range(6):
        y = -5 + i * 2.0
        parts.append(cylinder(f"Post{i}", 0.1, 0.9, (0, y, 0.45), material=mat("Steel", STEEL, 0.4, 0.6), verts=12))
    for i in range(10):
        m = mat("CurbR", CURB_R, 0.45) if i % 2 == 0 else mat("CurbW", CURB_W, 0.45)
        parts.append(cylinder(f"Bar{i}", 0.17, 1.0, (0, -4.5 + i, 0.9), rot=(math.radians(90), 0, 0), material=m, verts=16, bev=0.0))
    join(parts, "Rail")
    export(outdir, "env_rail.glb")


def gen_speed_pad(outdir):
    """4 x 4 boost pad, 0.12 high, glowing chevrons pointing -Y (Godot +Z)."""
    reset_scene()
    parts = [box("Pad", (4, 4, 0.12), (0, 0, 0.06), mat("PadBase", (0.15, 0.15, 0.2), 0.5), bev=0.04)]
    glow = mat("PadGlow", ORANGE, 0.3, emission=ORANGE)
    for i in range(3):
        y = 1.2 - i * 1.2
        for side in (-1, 1):
            c = box(f"Chev{i}{side}", (1.5, 0.3, 0.04), (side * 0.55, y, 0.13), glow, bev=0.0)
            c.rotation_euler = (0, 0, side * math.radians(-35))
            apply_scale(c)
            parts.append(c)
    join(parts, "SpeedPad")
    export(outdir, "env_speed_pad.glb")


def _wedge(name, w, l, h, material):
    me = bpy.data.meshes.new(name)
    bm = bmesh.new()
    v = [bm.verts.new(p) for p in [
        (-w / 2, l / 2, 0), (w / 2, l / 2, 0), (-w / 2, -l / 2, 0), (w / 2, -l / 2, 0),
        (-w / 2, -l / 2, h), (w / 2, -l / 2, h)]]
    bm.faces.new((v[0], v[1], v[5], v[4]))
    bm.faces.new((v[0], v[2], v[3], v[1]))
    bm.faces.new((v[2], v[4], v[5], v[3]))
    bm.faces.new((v[0], v[4], v[2]))
    bm.faces.new((v[1], v[3], v[5]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    o = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(o)
    bevel(o, 0.06)
    o.data.materials.append(material)
    return o


def gen_launch_ramp(outdir):
    """8 wide, 8 long, 2.5 high booster ramp rising toward Godot +Z. Origin: bottom centre."""
    reset_scene()
    w, l, h = 8.0, 8.0, 2.5
    r = _wedge("LaunchRamp", w, l, h, mat("Purple", PURPLE, 0.45))
    paint_top_faces(r, mat("RampTop", (0.25, 0.22, 0.35), 0.5), threshold=0.2)
    parts = [r]
    slope = math.atan2(h, l)
    glow = mat("PadGlow", ORANGE, 0.3, emission=ORANGE)
    for i in range(4):
        y = l / 2 - 1.2 - i * 1.8
        z = h * (l / 2 - y) / l + 0.03
        for side in (-1, 1):
            c = box(f"Chev{i}{side}", (1.6, 0.3, 0.04), (side * 0.6, y, z), glow, bev=0.0)
            c.rotation_euler = (slope, 0, side * math.radians(-35))
            apply_scale(c)
            parts.append(c)
    join(parts, "LaunchRamp")
    export(outdir, "env_launch_ramp.glb")


# ================================================================ obstacles

def gen_spinner(outdir):
    """Spinner base (static) and two rotating arms. Origin: bottom centre of the hub."""
    reset_scene()
    parts = [cylinder("Base", 1.1, 0.3, (0, 0, 0.15), material=mat("Steel", STEEL, 0.4, 0.6))]
    parts.append(cylinder("BaseRing", 1.15, 0.08, (0, 0, 0.3), material=mat("HazardY", HAZARD_Y, 0.4)))
    join(parts, "SpinnerBase")
    export(outdir, "obs_spinner_base.glb")

    for kind, arm_z, hub_h in (("low", 0.5, 1.0), ("high", 1.45, 1.9)):
        reset_scene()
        parts = [cylinder("Hub", 0.45, hub_h, (0, 0, 0.3 + hub_h / 2), material=mat("Red", CURB_R, 0.4))]
        parts.append(sphere("HubCap", 0.46, (0, 0, 0.3 + hub_h), (1, 1, 0.5), mat("HazardY", HAZARD_Y, 0.4)))
        n = 12
        for i in range(n):
            m = mat("CurbR", CURB_R, 0.4) if i % 2 == 0 else mat("CurbW", CURB_W, 0.4)
            x = -6.0 + (i + 0.5) * 1.0
            if abs(x) < 0.4:
                continue
            parts.append(cylinder(f"Arm{i}", 0.28, 1.0, (x, 0, arm_z), rot=(0, math.radians(90), 0), material=m, verts=20, bev=0.0))
        for side in (-1, 1):
            parts.append(sphere(f"End{side}", 0.32, (side * 6.0, 0, arm_z), material=mat("HazardY", HAZARD_Y, 0.4), seg=16, rings=8))
        join(parts, f"SpinnerArm_{kind}")
        export(outdir, f"obs_spinner_arm_{kind}.glb")


def gen_pendulum(outdir):
    reset_scene()
    steel = mat("Steel", STEEL, 0.4, 0.6)
    parts = []
    for side in (-1, 1):
        parts.append(box(f"Post{side}", (0.5, 0.5, 9.0), (side * 5.0, 0, 2.5), steel, bev=0.06))
        parts.append(box(f"Foot{side}", (1.2, 1.2, 0.4), (side * 5.0, 0, -2.0), mat("RockDark", ROCK_DARK, 0.9), bev=0.08))
    parts.append(box("Beam", (10.5, 0.6, 0.6), (0, 0, 7.2), steel, bev=0.06))
    parts.append(box("BeamStripe", (10.6, 0.62, 0.15), (0, 0, 7.2), mat("HazardY", HAZARD_Y, 0.4), bev=0.0))
    join(parts, "PendulumFrame")
    export(outdir, "obs_pendulum_frame.glb")

    # hammer: origin = pivot; hangs down 5.9 m; head is a drum whose axis is along X (swing dir)
    reset_scene()
    steel = mat("Steel", STEEL, 0.4, 0.6)
    parts = [cylinder("Rod", 0.09, 5.3, (0, 0, -2.65), material=steel, verts=12)]
    parts.append(sphere("Pivot", 0.22, (0, 0, 0), material=steel, seg=16, rings=8))
    parts.append(cylinder("Head", 0.65, 1.7, (0, 0, -5.9), rot=(0, math.radians(90), 0), material=mat("Pink", PINK, 0.4), verts=32, bev=0.08))
    for side in (-1, 1):
        parts.append(cylinder(f"Cap{side}", 0.5, 0.18, (side * 0.92, 0, -5.9), rot=(0, math.radians(90), 0), material=mat("HazardY", HAZARD_Y, 0.4), verts=24))
    join(parts, "PendulumHammer")
    export(outdir, "obs_pendulum_hammer.glb")


def gen_barricade(outdir):
    """Tippable barricade panel 2.4 x 1.5 x 0.22. Origin: bottom centre."""
    reset_scene()
    parts = []
    n = 6
    for i in range(n):
        m = mat("CurbR", CURB_R, 0.5) if i % 2 == 0 else mat("CurbW", CURB_W, 0.5)
        parts.append(box(f"Slat{i}", (2.4 / n, 0.22, 1.1), (-1.2 + (i + 0.5) * 2.4 / n, 0, 0.85), m, bev=0.0))
    parts.append(box("Frame", (2.5, 0.26, 0.12), (0, 0, 1.44), mat("Steel", STEEL, 0.4, 0.6), bev=0.03))
    for side in (-1, 1):
        parts.append(box(f"Leg{side}", (0.12, 0.2, 0.3), (side * 1.0, 0, 0.15), mat("Steel", STEEL, 0.4, 0.6), bev=0.02))
        parts.append(box(f"Foot{side}", (0.25, 0.5, 0.06), (side * 1.0, 0, 0.03), mat("RockDark", ROCK_DARK, 0.9), bev=0.02))
    join(parts, "Barricade")
    export(outdir, "obs_barricade.glb")


# ================================================================ gates / podium / decor

def _arch(name, inner_w, h, banner_mats):
    parts = []
    for side in (-1, 1):
        parts.append(box(f"Pillar{side}", (0.9, 0.9, h), (side * (inner_w / 2 + 0.45), 0, h / 2), mat("Steel", STEEL, 0.4, 0.5), bev=0.08))
        parts.append(sphere(f"Ball{side}", 0.6, (side * (inner_w / 2 + 0.45), 0, h + 0.4), material=banner_mats[0]))
    n = 16
    for i in range(n):
        for row in range(2):
            m = banner_mats[(i + row) % len(banner_mats)]
            parts.append(box(f"Ban{i}_{row}", ((inner_w + 1.8) / n, 0.4, 0.6), (-(inner_w + 1.8) / 2 + (i + 0.5) * (inner_w + 1.8) / n, 0, h - 0.3 - row * 0.6), m, bev=0.0))
    return join(parts, name)


def gen_gates(outdir):
    reset_scene()
    _arch("StartGate", 15.0, 6.0, [mat("Teal", TEAL, 0.4), mat("CurbW", CURB_W, 0.5)])
    export(outdir, "env_gate_start.glb")
    reset_scene()
    _arch("FinishGate", 15.0, 6.5, [mat("Black", (0.08, 0.08, 0.09), 0.5), mat("CurbW", CURB_W, 0.5)])
    export(outdir, "env_gate_finish.glb")


def gen_podium(outdir):
    """Podium: 1st centre (1.5 m), 2nd at -X... origin bottom centre. Godot places runners on top."""
    reset_scene()
    parts = []
    for x, h, c in ((0.0, 1.5, (1.0, 0.82, 0.2)), (-2.3, 1.0, (0.78, 0.8, 0.86)), (2.3, 0.7, (0.85, 0.52, 0.3))):
        parts.append(box(f"Step{x}", (2.2, 2.2, h), (x, 0, h / 2), mat(f"Podium{x}", c, 0.35, 0.3), bev=0.08))
    parts.append(box("Base", (8.0, 3.2, 0.3), (0, 0, -0.15), mat("Steel", STEEL, 0.4, 0.5), bev=0.06))
    join(parts, "Podium")
    export(outdir, "env_podium.glb")


def gen_decor(outdir):
    # floating island: grassy top, rocky tapered underside
    reset_scene()
    top = sphere("IslandTop", 1.0, (0, 0, 0), (6, 5, 0.8), mat("Grass", GRASS, 0.85), seg=24, rings=12)
    under = sphere("IslandUnder", 1.0, (0, 0, -2.2), (5.2, 4.4, 3.2), mat("Rock", ROCK, 0.95), seg=10, rings=6)
    rocks = [sphere(f"R{i}", 0.6, (x, y, -1.0), (1.2, 1.0, 0.9), mat("RockDark", ROCK_DARK, 0.95), seg=8, rings=5)
             for i, (x, y) in enumerate([(4.5, 1.5), (-4.0, -2.0), (1.5, -3.8)])]
    join([top, under] + rocks, "Island")
    export(outdir, "deco_island.glb")

    reset_scene()
    parts = [cylinder("Trunk", 0.22, 2.2, (0, 0, 1.1), material=mat("Wood", WOOD, 0.85), verts=10)]
    for i, (z, r) in enumerate([(2.4, 1.3), (3.3, 1.0), (4.0, 0.65)]):
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=r, location=(0, 0, z))
        o = bpy.context.active_object
        o.name = f"Leaves{i}"
        o.data.materials.append(mat("Leaves", (0.22, 0.62, 0.30), 0.8))
        parts.append(o)
    join(parts, "Tree")
    export(outdir, "deco_tree.glb")

    reset_scene()
    puffs = [sphere(f"Puff{i}", r, (x, y, z), material=mat("Cloud", (1.0, 1.0, 1.0), 0.95), seg=16, rings=8)
             for i, (x, y, z, r) in enumerate([(0, 0, 0, 2.2), (2.2, 0.3, -0.3, 1.7), (-2.1, -0.2, -0.4, 1.6), (0.8, 0.8, 0.9, 1.4), (-0.9, -0.6, 0.6, 1.3)])]
    join(puffs, "Cloud")
    export(outdir, "deco_cloud.glb")

    reset_scene()
    parts = [cylinder("Pole", 0.06, 4.0, (0, 0, 2.0), material=mat("Steel", STEEL, 0.4, 0.6), verts=10)]
    parts.append(box("Banner", (1.4, 0.04, 0.9), (0.72, 0, 3.4), mat("Pink", PINK, 0.6), bev=0.0))
    parts.append(sphere("Tip", 0.1, (0, 0, 4.05), material=mat("HazardY", HAZARD_Y, 0.4), seg=10, rings=5))
    join(parts, "Flag")
    export(outdir, "deco_flag.glb")
