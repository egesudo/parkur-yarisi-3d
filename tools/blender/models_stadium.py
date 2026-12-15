"""Stadium props: spectator (crowd instance), scoreboard frame, field-event equipment, hurdle.

The swept geometry (track, stands, roof) is generated in Godot from the same track maths
(scripts/world/stadium_builder.gd); these are the discrete props placed on / around it.
"""
import math

import bpy

from bhelpers import *  # noqa: F401,F403


def gen_spectator(outdir):
    """~60-triangle seated fan for MultiMesh crowds. One material; the crowd shader colours
    shirt / trousers / skin by height (feet at y=0, head top ~1.25 m)."""
    reset_scene()
    m = mat("Crowd", (0.8, 0.8, 0.8), 0.8)
    parts = []
    legs = box("Legs", (0.36, 0.42, 0.22), (0, -0.12, 0.42), m, bev=0)      # thighs on the seat
    shins = box("Shins", (0.32, 0.14, 0.40), (0, -0.30, 0.20), m, bev=0)
    torso = box("Torso", (0.40, 0.24, 0.50), (0, 0.02, 0.78), m, bev=0)
    for o in (torso,):
        # taper the shoulders a little
        for v in o.data.vertices:
            if v.co.z > 0.9:
                v.co.x *= 0.85
    arm_l = box("ArmL", (0.10, 0.12, 0.42), (0.25, 0.0, 0.80), m, bev=0)
    arm_r = box("ArmR", (0.10, 0.12, 0.42), (-0.25, 0.0, 0.80), m, bev=0)
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=0.13, location=(0, 0.0, 1.17))
    head = bpy.context.active_object
    head.data.materials.append(m)
    parts = [legs, shins, torso, arm_l, arm_r, head]
    o = join(parts, "Spectator")
    # the joined object's origin is the first part's: move it to the feet (y = 0) so the
    # crowd shader's height bands (trousers / shirt / skin) line up
    activate(o)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    smooth(o)
    export(outdir, "stadium_spectator.glb")


def gen_scoreboard(outdir):
    """16 x 7 m screen frame on two legs; the screen itself (a ViewportTexture quad) is added
    in Godot in front of the recess at local z = +0.36, centre height 14.5 m."""
    reset_scene()
    dark = mat("BoardFrame", (0.10, 0.11, 0.13), 0.5, 0.4)
    steel = mat("BoardSteel", (0.55, 0.57, 0.62), 0.35, 0.8)
    parts = [
        box("Back", (17.2, 0.6, 8.2), (0, 0, 14.5), dark, bev=0.15),
        box("Lip", (17.2, 0.3, 0.5), (0, -0.4, 18.35), steel, bev=0.05),
        box("LegL", (0.8, 0.8, 10.5), (-5.5, 0.4, 5.25), steel, bev=0.08),
        box("LegR", (0.8, 0.8, 10.5), (5.5, 0.4, 5.25), steel, bev=0.08),
        box("Beam", (12.0, 0.6, 0.6), (0, 0.4, 6.0), steel, bev=0.06),
    ]
    o = join(parts, "Scoreboard")
    # Blender -Y is glTF +Z: the screen side faces +Z in Godot
    export(outdir, "stadium_scoreboard.glb")


def gen_vault_mat(outdir):
    reset_scene()
    yellow = mat("MatYellow", (0.98, 0.76, 0.12), 0.7)
    blue = mat("MatBlue", (0.16, 0.36, 0.78), 0.7)
    parts = [
        box("Main", (5.0, 6.0, 0.8), (0, 0, 0.4), yellow, bev=0.12),
        box("Front", (5.0, 1.6, 0.5), (0, -3.7, 0.25), yellow, bev=0.1),
        box("Band", (5.04, 6.04, 0.12), (0, 0, 0.62), blue, bev=0.02),
        box("Box", (0.6, 1.0, 0.12), (0, -5.0, 0.03), mat("Steel", (0.6, 0.62, 0.66), 0.3, 0.8), bev=0.02),
    ]
    join(parts, "VaultMat")
    export(outdir, "stadium_vault_mat.glb")


def gen_highjump(outdir):
    reset_scene()
    blue = mat("HJBlue", (0.12, 0.30, 0.70), 0.7)
    grey = mat("HJGrey", (0.75, 0.77, 0.80), 0.4, 0.6)
    bar = mat("HJBar", (0.95, 0.95, 0.95), 0.5)
    parts = [box("Mat", (6.0, 4.0, 0.7), (0, 0, 0.35), blue, bev=0.12)]
    for sx in (-1, 1):
        parts.append(cylinder(f"Upright{sx}", 0.04, 2.6, (sx * 2.1, -2.2, 1.3), material=grey, verts=10, bev=0))
        parts.append(box(f"Foot{sx}", (0.5, 0.5, 0.06), (sx * 2.1, -2.2, 0.03), grey, bev=0.01))
    parts.append(cylinder("Bar", 0.02, 4.2, (0, -2.2, 1.95), rot=(0, math.radians(90), 0), material=bar, verts=8, bev=0))
    join(parts, "HighJump")
    export(outdir, "stadium_highjump.glb")


def gen_discus_cage(outdir):
    """C-shaped cage of 10 poles with a translucent net."""
    reset_scene()
    pole = mat("CagePole", (0.82, 0.84, 0.86), 0.35, 0.7)
    net = mat("CageNet", (0.15, 0.16, 0.18), 0.9)
    bsdf = net.node_tree.nodes.get("Principled BSDF") if net.node_tree else None
    if bsdf and "Alpha" in bsdf.inputs:
        bsdf.inputs["Alpha"].default_value = 0.35
    r = 3.5
    parts = []
    angs = [math.radians(a) for a in range(40, 330, 32)]
    for i, a in enumerate(angs):
        parts.append(cylinder(f"Pole{i}", 0.05, 6.0, (r * math.cos(a), r * math.sin(a), 3.0), material=pole, verts=8, bev=0))
    # net: an open cylinder segment
    bpy.ops.mesh.primitive_cylinder_add(vertices=40, radius=r - 0.05, depth=5.6, location=(0, 0, 2.9), end_fill_type="NOTHING")
    n = bpy.context.active_object
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="DESELECT")
    bpy.ops.object.mode_set(mode="OBJECT")
    for p in n.data.polygons:
        a = math.atan2(p.center.y, p.center.x) % (2 * math.pi)
        p.select = not (angs[0] <= a <= angs[-1])
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.delete(type="FACE")
    bpy.ops.object.mode_set(mode="OBJECT")
    n.data.materials.append(net)
    parts.append(n)
    parts.append(cylinder("Circle", 1.25, 0.04, (0, 0, 0.02), material=mat("CageCircle", (0.55, 0.56, 0.58), 0.8), verts=32, bev=0))
    join(parts, "DiscusCage")
    export(outdir, "stadium_discus_cage.glb")


def gen_hurdle(outdir):
    """Regulation-style hurdle: 1.18 m wide, top 0.84 m, L feet pointing back (+Y = away from
    the runner, i.e. -Z in Godot is the approach side)."""
    reset_scene()
    white = mat("HurdleWhite", (0.96, 0.96, 0.96), 0.5)
    black = mat("HurdleBlack", (0.08, 0.08, 0.09), 0.5)
    steel = mat("HurdleSteel", (0.62, 0.64, 0.68), 0.3, 0.8)
    parts = []
    for sx in (-1, 1):
        parts.append(box(f"Upright{sx}", (0.035, 0.035, 0.80), (sx * 0.58, 0, 0.42), steel, bev=0.006))
        parts.append(box(f"Foot{sx}", (0.04, 0.70, 0.04), (sx * 0.58, 0.33, 0.02), steel, bev=0.006))
    # top board: 5 alternating stripes
    w = 1.18 / 5
    for i in range(5):
        x = -0.59 + w * (i + 0.5)
        parts.append(box(f"Board{i}", (w, 0.02, 0.07), (x, -0.01, 0.805), white if i % 2 == 0 else black, bev=0.004))
    join(parts, "Hurdle")
    export(outdir, "stadium_hurdle.glb")


JOBS = [
    ("stadium_spectator", gen_spectator),
    ("stadium_scoreboard", gen_scoreboard),
    ("stadium_vault_mat", gen_vault_mat),
    ("stadium_highjump", gen_highjump),
    ("stadium_discus_cage", gen_discus_cage),
    ("stadium_hurdle", gen_hurdle),
]


# ---------------------------------------------------------------- race obstacles (phase 3)
# Blender -Y = Godot +Z = the running direction (runners approach from Blender +Y).

STEEPLE_WIDTH = 8 * 1.22 + 0.2      # spans all 8 lanes


def gen_steeple_barrier(outdir):
    """Water-jump barrier: 0.914 m high, 12.7 cm square beam with black/white bands, five
    heavy trestles on the lane lines (every second line), feet braced fore and aft."""
    reset_scene()
    white = mat("SteepleWhite", (0.95, 0.95, 0.93), 0.45)
    black = mat("SteepleBlack", (0.07, 0.07, 0.08), 0.5)
    steel = mat("SteelDark", (0.30, 0.32, 0.36), 0.35, 0.8)
    parts = []
    bands = 16
    bw = STEEPLE_WIDTH / bands
    for i in range(bands):
        x = -STEEPLE_WIDTH * 0.5 + bw * (i + 0.5)
        parts.append(box(f"Beam{i}", (bw, 0.127, 0.127), (x, 0, 0.914 - 0.0635), white if i % 2 == 0 else black, bev=0.008))
    for k in range(5):
        x = -2 * 2.44 + k * 2.44
        parts.append(box(f"Post{k}", (0.09, 0.09, 0.80), (x, 0.0, 0.40), steel, bev=0.008))
        parts.append(box(f"Foot{k}", (0.10, 1.10, 0.06), (x, 0.0, 0.03), steel, bev=0.01))
        for sy in (-1, 1):
            b = box(f"Brace{k}{sy}", (0.05, 0.05, 0.62), (x, sy * 0.24, 0.30), steel, bev=0.005)
            b.rotation_euler = (math.radians(-38 * sy), 0, 0)
            parts.append(b)
    join(parts, "SteepleBarrier")
    export(outdir, "stadium_steeple_barrier.glb")


def gen_medicine_ball(outdir):
    """4-5 kg training ball, r = 0.2 m: six leather panels in two colours with a darker grip band."""
    reset_scene()
    a = mat("BallYellow", (0.98, 0.78, 0.12), 0.75)
    b = mat("BallNavy", (0.08, 0.12, 0.30), 0.7)
    grip = mat("BallGrip", (0.05, 0.05, 0.06), 0.9)
    o = sphere("MedicineBall", 0.2, (0, 0, 0), material=a, seg=36, rings=18)
    o.data.materials.append(b)
    o.data.materials.append(grip)
    for p in o.data.polygons:
        c = p.center
        lon = math.atan2(c.y, c.x) % (2 * math.pi)
        if abs(c.z) < 0.022:
            p.material_index = 2
        else:
            p.material_index = int(lon / (math.pi / 3)) % 2
    smooth(o)
    export(outdir, "stadium_medicine_ball.glb")


def gen_ball_launcher(outdir):
    """Infield ball chute: plinth, hopper with spare balls, a U-trough sloping down to the
    track (exit at the origin's front, toward Blender -Y = Godot +Z)."""
    reset_scene()
    frame = mat("LauncherFrame", (0.10, 0.18, 0.42), 0.45, 0.4)
    steel = mat("SteelLight", (0.72, 0.74, 0.78), 0.3, 0.85)
    warn_y = mat("WarnYellow", (0.98, 0.80, 0.10), 0.5)
    warn_k = mat("WarnBlack", (0.06, 0.06, 0.07), 0.5)
    ball = mat("BallYellow", (0.98, 0.78, 0.12), 0.75)
    parts = [box("Plinth", (1.1, 1.0, 0.35), (0, 1.35, 0.175), frame, bev=0.03)]
    # hopper (open box) with three balls
    for nm, size, loc in [("HopL", (0.06, 0.9, 0.6), (-0.45, 1.35, 0.65)), ("HopR", (0.06, 0.9, 0.6), (0.45, 1.35, 0.65)),
                          ("HopB", (0.96, 0.06, 0.6), (0, 1.80, 0.65)), ("HopF", (0.96, 0.06, 0.3), (0, 0.90, 0.50))]:
        parts.append(box(nm, size, loc, frame, bev=0.015))
    for i, (x, y) in enumerate([(-0.2, 1.5), (0.2, 1.5), (0.0, 1.2)]):
        parts.append(sphere(f"Spare{i}", 0.2, (x, y, 0.58), material=ball, seg=20, rings=10))
    # trough: two rails + floor, sloping from the hopper mouth to the ground
    L = 1.5
    ang = math.atan2(0.42, L)
    mid = (0, 0.15, 0.24)
    for nm, size, off in [("Floor", (0.46, L + 0.1, 0.03), (0, 0, 0)), ("RailL", (0.03, L + 0.1, 0.16), (-0.24, 0, 0.07)),
                          ("RailR", (0.03, L + 0.1, 0.16), (0.24, 0, 0.07))]:
        o = box(nm, size, (mid[0] + off[0], mid[1], mid[2] + off[2]), steel, bev=0.008)
        o.rotation_euler = (ang, 0, 0)       # hopper end (+Y) up, exit end (-Y) down at the ground
        parts.append(o)
    # hazard stripes on the plinth front
    for i in range(6):
        parts.append(box(f"Stripe{i}", (0.18, 0.01, 0.12), (-0.45 + i * 0.18, 0.845, 0.2), warn_y if i % 2 == 0 else warn_k, bev=0))
    join(parts, "BallLauncher")
    export(outdir, "stadium_ball_launcher.glb")


def gen_banner_post(outdir):
    """Gantry post for the banner gates: weighted base, 2.6 m pole, cap."""
    reset_scene()
    dark = mat("PostDark", (0.14, 0.15, 0.18), 0.4, 0.6)
    base = mat("PostBase", (0.85, 0.20, 0.22), 0.5)
    parts = [cylinder("Base", 0.24, 0.08, (0, 0, 0.04), material=base, verts=24, bev=0.01),
             cylinder("Pole", 0.05, 2.62, (0, 0, 1.39), material=dark, verts=16, bev=0),
             sphere("Cap", 0.07, (0, 0, 2.72), material=base, seg=16, rings=8)]
    join(parts, "BannerPost")
    export(outdir, "stadium_banner_post.glb")


JOBS += [
    ("stadium_steeple_barrier", gen_steeple_barrier),
    ("stadium_medicine_ball", gen_medicine_ball),
    ("stadium_ball_launcher", gen_ball_launcher),
    ("stadium_banner_post", gen_banner_post),
]
