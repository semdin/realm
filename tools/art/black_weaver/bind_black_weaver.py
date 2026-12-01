"""Bind the Black Weaver model to the game's spider rig and its clips.

    blender -b --factory-startup --python bind_black_weaver.py -- \
        --rig  game/assets/models/monsters/black_weaver.glb \
        --mesh build/black_weaver_blender.glb \
        --out  game/assets/models/monsters/black_weaver.glb

--rig is any GLB that carries the 48-joint spider armature (Root, Body,
Abdomen, Head, Chelicera_L/R, Pedipalp_L/R, Leg{L,R}{1..4}_{Coxa..Tarsus})
and its clips (Bite_Anticipation, Bite_Attack, Death, Hit, Idle, Stun, Turn,
Walk): the shipped black_weaver.glb itself, so the bind can run again on its
own output. Its meshes are dropped; only the armature and the actions stay.

--mesh is build_black_weaver.py's static model: one mesh object per joint,
named after it, its origin on the joint's rest head (rig_rest.json is that
armature's rest pose, so the two line up without any fitting).

Every part is weighted whole to its own bone. A spider's segments are rigid
chitin hinged at the joints, so rigid skinning is the anatomy, not a
shortcut; the parts overlap a little at each joint so no gap opens when a
joint bends. The parts are joined into one mesh (one skinned draw per
material) and exported with every clip, +Y up, faces +Z, metres.
"""
import bpy
import os
import sys

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None):
    return argv[argv.index(name) + 1] if name in argv else default


RIG = os.path.abspath(arg("--rig"))
MESH = os.path.abspath(arg("--mesh"))
OUT = os.path.abspath(arg("--out"))
CLIPS = ["Bite_Anticipation", "Bite_Attack", "Death", "Hit", "Idle", "Stun", "Turn", "Walk"]


def fail(why):
    print("[bind] FAILED: " + why)
    sys.exit(1)


bpy.ops.wm.read_factory_settings(use_empty=True)

# The rig and its clips (the importer keeps each glTF animation as an action).
bpy.ops.import_scene.gltf(filepath=RIG)
arms = [o for o in bpy.context.scene.objects if o.type == "ARMATURE"]
if len(arms) != 1:
    fail("expected one armature in %s, found %d" % (RIG, len(arms)))
arm = arms[0]
bones = {b.name for b in arm.data.bones}
for o in list(bpy.context.scene.objects):
    if o.type == "MESH":
        bpy.data.objects.remove(o, do_unlink=True)
actions = {a.name for a in bpy.data.actions}
missing = [c for c in CLIPS if not any(a == c or a.startswith(c + "_") or a.startswith(c + ".") for a in actions)]
if missing:
    fail("clips missing from the rig: %s (actions: %s)" % (missing, sorted(actions)))

# The model: one object per joint.
before = set(bpy.context.scene.objects)
bpy.ops.import_scene.gltf(filepath=MESH)
parts = [o for o in bpy.context.scene.objects if o not in before and o.type == "MESH"]
others = [o for o in bpy.context.scene.objects if o not in before and o.type != "MESH"]
if not parts:
    fail("no mesh objects in %s" % MESH)
# Bake every part's world transform into its vertices, so the joined mesh sits
# where the parts stood, whatever node tree the GLB used.
for o in parts:
    mw = o.matrix_world.copy()
    o.parent = None
    o.matrix_world = mw
bpy.ops.object.select_all(action="DESELECT")
for o in parts:
    o.select_set(True)
bpy.context.view_layer.objects.active = parts[0]
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
for o in others:
    bpy.data.objects.remove(o, do_unlink=True)

unbound = []
for o in parts:
    name = o.name.split(".")[0]
    if name not in bones:
        unbound.append(o.name)
        continue
    group = o.vertex_groups.new(name=name)
    group.add(list(range(len(o.data.vertices))), 1.0, "REPLACE")
if unbound:
    fail("parts with no bone of their name: %s" % unbound)

bpy.ops.object.select_all(action="DESELECT")
for o in parts:
    o.select_set(True)
bpy.context.view_layer.objects.active = parts[0]
bpy.ops.object.join()
body = bpy.context.view_layer.objects.active
body.name = "BlackWeaver"
body.data.name = "BlackWeaver"

# Parent to the armature in its rest pose, keeping the mesh where it is.
arm.data.pose_position = "REST"
mw = body.matrix_world.copy()
body.parent = arm
body.matrix_parent_inverse = arm.matrix_world.inverted()
body.matrix_world = mw
mod = body.modifiers.new("Armature", "ARMATURE")
mod.object = arm
arm.data.pose_position = "POSE"

tris = sum(len(p.vertices) - 2 for p in body.data.polygons)
print("[bind] %d parts joined into one mesh, %d triangles, %d materials, %d bones, actions %s" % (
    len(parts), tris, len(body.data.materials), len(bones), sorted(actions)))

os.makedirs(os.path.dirname(OUT), exist_ok=True)
bpy.ops.export_scene.gltf(
    filepath=OUT,
    export_format="GLB",
    export_yup=True,
    export_apply=False,
    export_animations=True,
    export_animation_mode="ACTIONS",
    export_skins=True,
    export_morph=False,
    export_tangents=False,
    export_cameras=False,
    export_lights=False,
)
print("[bind] wrote %s (%.2f MB)" % (OUT, os.path.getsize(OUT) / 1e6))
