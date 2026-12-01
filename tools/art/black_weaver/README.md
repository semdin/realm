# Black Weaver

The Black Weaver spider (`game/assets/models/monsters/black_weaver.glb`):
authored in Blender by script, then bound to the game's spider rig and clips.

1. **Model** (`build_black_weaver.py`): a static rest-pose model, one mesh per
   rig joint, every surface lofted along the rig's rest pose
   (`rig_rest.json`: the 48-joint armature's world rest positions, +Y up,
   faces +Z) and every texture synthesised with numpy. 8,580 triangles, two
   materials (chitin atlas 1024: albedo, normal, ORM 512; amber emissive
   eyes). Deterministic: the same script writes the same GLB.

   ```
   blender -b --factory-startup --python build_black_weaver.py -- --out build/black_weaver_blender.glb
   ```

   `--render <dir>` adds four Cycles previews (about 3.5 min on CPU).

2. **Bind** (`bind_black_weaver.py`): takes the armature and its eight clips
   (Bite_Anticipation, Bite_Attack, Death, Hit, Idle, Stun, Turn, Walk) from
   a GLB that carries them - the shipped black_weaver.glb itself - drops its
   meshes, weights each model part whole to the bone of its name (spider
   segments are rigid chitin) and joins them into one skinned mesh.

   ```
   blender -b --factory-startup --python bind_black_weaver.py -- \
       --rig game/assets/models/monsters/black_weaver.glb \
       --mesh build/black_weaver_blender.glb \
       --out game/assets/models/monsters/black_weaver.glb
   ```

The design follows a Seedream 5.5 turnaround sheet (glossy black chitin with
a cold blue sheen, amber chevrons down the abdomen, amber bands at every leg
joint, eight amber eyes). The rig and clips come from the old client's
`tools/blender/build_spider.py`.
