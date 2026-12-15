"""
Parkur Yarisi - procedural model generator (entry point). Blender 4.2+ / 5.x.

Produces stylised, bevelled .glb models into assets/models/generated/.
These are the *fallback* models used until you drop real models
(Quaternius / Kenney / Mixamo / your own) into assets/models/<category>/.

Run (from the project root):
  blender -b --factory-startup -P tools/blender/generate_models.py -- assets/models/generated [only=<substring>]

Modules:
  bhelpers.py    shared helpers + palette (sRGB palette -> linear glTF colours)
  models_env.py  track pieces, obstacles, gates, podium, decor
  models_stadium.py stadium props (crowd, scoreboard, field events, hurdle)
  models_athlete.py rigged + animated human athlete (Idle/Run/Sprint/Jump/Fall/Slide/Stumble)

Conventions (match Godot after glTF conversion):
  * 1 Blender unit = 1 metre;  Blender -Y = Godot +Z (forward)
  * Characters: feet at origin, facing -Y
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import models_athlete  # noqa: E402
import models_env  # noqa: E402
import models_stadium  # noqa: E402



def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    outdir = os.path.abspath(argv[0] if argv else "assets/models/generated")
    only = next((a.split("=", 1)[1] for a in argv[1:] if a.startswith("only=")), "")
    os.makedirs(outdir, exist_ok=True)

    jobs = [
        ("ground_tile", models_env.gen_ground_tile),
        ("ramp", models_env.gen_ramp),
        ("block", models_env.gen_block),
        ("slide_bar", models_env.gen_slide_bar),
        ("crate", models_env.gen_crate),
        ("track", models_env.gen_track_pieces),
        ("platform", models_env.gen_platform),
        ("rail", models_env.gen_rail),
        ("speed_pad", models_env.gen_speed_pad),
        ("launch_ramp", models_env.gen_launch_ramp),
        ("spinner", models_env.gen_spinner),
        ("pendulum", models_env.gen_pendulum),
        ("barricade", models_env.gen_barricade),
        ("gates", models_env.gen_gates),
        ("podium", models_env.gen_podium),
        ("decor", models_env.gen_decor),
    ] + models_stadium.JOBS
    for name, variant in models_athlete.VARIANTS.items():
        jobs.append((f"runner_{name}", lambda o, n=name, v=variant: models_athlete.gen_athlete(o, n, v)))

    for key, fn in jobs:
        if only and only not in key:
            continue
        fn(outdir)
    print("[generate_models] done")


if __name__ == "__main__":
    main()
