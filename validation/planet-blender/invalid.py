"""In-memory negative test using an isolated copy of the production exporter."""
import bpy
from pathlib import Path
import runpy
import sys
from tempfile import TemporaryDirectory

source = Path(bpy.data.filepath).parent/"lyra.py"
sys.argv.append("--export-only")
window = next(o for o in bpy.context.scene.objects if o.get("role") == "window")
window.data.vertices[3].co.z -= .25
with TemporaryDirectory() as tmp:
    script = Path(tmp)/"tools/research/fabric_blender/lyra.py"
    script.parent.mkdir(parents=True)
    script.write_bytes(source.read_bytes())
    try:
        runpy.run_path(str(script))
    except ValueError as exc:
        if "must be convex" not in str(exc):
            raise
        print("PASS: rejected concave glass", exc)
    else:
        raise RuntimeError("Invalid outline was accepted")
