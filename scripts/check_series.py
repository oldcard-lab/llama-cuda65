"""Check the patch series against patches/MANIFEST.json: python3 scripts/check_series.py [--verify-only]

Without options: verify every patch's sha256, clone llama.cpp at the manifest's base commit into a temporary
directory, apply the series with git am and require the resulting tree to equal the manifest's tree.
--verify-only: only the sha256 check (no network). Exit 0 when everything matches.
"""
import hashlib
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
m = json.loads((ROOT / "patches" / "MANIFEST.json").read_text(encoding="utf-8"))
bad = 0
listed = {p["file"] for p in m["patches"]}
for p in m["patches"]:
    f = ROOT / "patches" / p["file"]
    got = hashlib.sha256(f.read_bytes()).hexdigest() if f.exists() else "missing"
    if got != p["sha256"]:
        print(f"FAIL {p['file']}: sha256 {got}")
        bad += 1
for f in (ROOT / "patches").glob("*.patch"):
    if f.name not in listed:
        print(f"FAIL {f.name}: not in MANIFEST.json")
        bad += 1
if bad or "--verify-only" in sys.argv:
    print("series sha256: " + ("FAIL" if bad else "ok"))
    sys.exit(1 if bad else 0)

with tempfile.TemporaryDirectory() as t:
    src = Path(t) / "src"
    run = lambda *a: subprocess.run(["git", "-C", str(src), "-c", "core.autocrlf=false", *a], check=True)
    subprocess.run(["git", "clone", "--quiet", "--no-checkout", m["upstream"], str(src)], check=True)
    run("checkout", "--quiet", "--detach", m["base_commit"])
    run("-c", "user.name=check", "-c", "user.email=check@localhost", "am", "--quiet", "--no-3way",
        *[str(ROOT / "patches" / p["file"]) for p in m["patches"]])
    tree = subprocess.run(["git", "-C", str(src), "rev-parse", "HEAD^{tree}"], check=True, capture_output=True,
                          text=True).stdout.strip()
print(f"tree {tree}: " + ("ok" if tree == m["tree"] else f"FAIL (expected {m['tree']})"))
sys.exit(0 if tree == m["tree"] else 1)
