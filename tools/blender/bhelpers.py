"""Shared helpers + palette for the Blender model generators (Blender 4.2+ / 5.x)."""
import math
import os
import sys

import bmesh
import bpy
from mathutils import Vector

# ---------------------------------------------------------------- helpers

def reset_scene():
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete()
    _MATS.clear()
    for act in list(bpy.data.actions):
        bpy.data.actions.remove(act)
    for block in (bpy.data.meshes, bpy.data.materials, bpy.data.armatures):
        for item in list(block):
            if item.users == 0:
                block.remove(item)


_MATS = {}


def srgb_to_linear(rgb):
    """Palette colours below are authored in sRGB (as seen on screen); glTF wants linear."""
    return tuple(c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in rgb)


def mat(name, rgb, rough=0.7, metal=0.0, emission=None):
    rgb = srgb_to_linear(rgb)
    if emission is not None:
        emission = srgb_to_linear(emission)
    key = name
    if key in _MATS:
        return _MATS[key]
    m = bpy.data.materials.new(name)
    if bpy.app.version < (5, 0, 0) and hasattr(m, "use_nodes"):
        try:
            m.use_nodes = True
        except Exception:
            pass
    m.diffuse_color = (*rgb, 1.0)
    bsdf = m.node_tree.nodes.get("Principled BSDF") if m.node_tree else None
    if bsdf:
        bsdf.inputs["Base Color"].default_value = (*rgb, 1.0)
        bsdf.inputs["Roughness"].default_value = rough
        bsdf.inputs["Metallic"].default_value = metal
        if emission is not None:
            for key_name in ("Emission Color", "Emission"):
                if key_name in bsdf.inputs:
                    bsdf.inputs[key_name].default_value = (*emission, 1.0)
                    break
            if "Emission Strength" in bsdf.inputs:
                bsdf.inputs["Emission Strength"].default_value = 1.5
    _MATS[key] = m
    return m


def activate(obj):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj


def apply_scale(obj):
    activate(obj)
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)


def bevel(obj, width=0.05, segments=3):
    mod = obj.modifiers.new("Bevel", "BEVEL")
    mod.width = width
    mod.segments = segments
    mod.limit_method = "ANGLE"
    activate(obj)
    bpy.ops.object.modifier_apply(modifier=mod.name)


def smooth(obj):
    activate(obj)
    try:
        bpy.ops.object.shade_auto_smooth(angle=math.radians(40))
    except Exception:
        bpy.ops.object.shade_smooth()


def box(name, size, loc=(0, 0, 0), material=None, bev=0.04):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc)
    o = bpy.context.active_object
    o.name = name
    o.scale = size
    apply_scale(o)
    if bev:
        bevel(o, bev)
    if material:
        o.data.materials.append(material)
    return o


def cylinder(name, radius, depth, loc=(0, 0, 0), rot=(0, 0, 0), material=None, verts=32, bev=0.03):
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=radius, depth=depth, location=loc, rotation=rot)
    o = bpy.context.active_object
    o.name = name
    if bev:
        bevel(o, bev)
    smooth(o)
    if material:
        o.data.materials.append(material)
    return o


def sphere(name, radius, loc=(0, 0, 0), scale=(1, 1, 1), material=None, seg=32, rings=16):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=seg, ring_count=rings, radius=radius, location=loc)
    o = bpy.context.active_object
    o.name = name
    o.scale = scale
    apply_scale(o)
    smooth(o)
    if material:
        o.data.materials.append(material)
    return o


def paint_top_faces(obj, top_material, threshold=0.6):
    """Second material slot on faces whose normal points up (grass tops, stripes ...)."""
    obj.data.materials.append(top_material)
    idx = len(obj.data.materials) - 1
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    for f in bm.faces:
        if f.normal.z > threshold:
            f.material_index = idx
    bm.to_mesh(obj.data)
    bm.free()


def join(objs, name):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.join()
    o = bpy.context.active_object
    o.name = name
    return o


def export(outdir, filename, **extra):
    path = os.path.join(outdir, filename)
    bpy.ops.object.select_all(action="SELECT")
    opts = dict(
        filepath=path,
        export_format="GLB",
        use_selection=True,
        export_apply=True,   # applies modifiers except Armature
        export_yup=True,
    )
    opts.update(extra)
    bpy.ops.export_scene.gltf(**opts)
    print(f"[generate_models] wrote {path}")


# ---------------------------------------------------------------- palette

GRASS = (0.33, 0.72, 0.30)
EARTH = (0.47, 0.32, 0.20)
STONE = (0.62, 0.64, 0.70)
STONE_TOP = (0.78, 0.80, 0.86)
WOOD = (0.66, 0.44, 0.24)
WOOD_DARK = (0.42, 0.26, 0.13)
HAZARD_Y = (0.98, 0.78, 0.10)
HAZARD_K = (0.10, 0.10, 0.12)
RAMP_BLUE = (0.18, 0.47, 0.92)
RAMP_TOP = (0.95, 0.95, 0.98)
WHITE = (0.96, 0.96, 0.96)
BLACK = (0.04, 0.04, 0.05)
