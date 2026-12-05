"""Does the installed Scribe's bundled Python load the speech engine, and did an upgrade leave
old package folders behind? Run with the app's own Python: python -I check.py <label>.
Prints one JSON line; exits 1 when the engine does not load."""
import json
import pathlib
import sys

label = sys.argv[1] if len(sys.argv) > 1 else "?"
site = next(pathlib.Path(p) for p in sys.path if p.replace("\\", "/").rstrip("/").endswith("site-packages"))
result = {"label": label, "python": sys.executable}
try:
    import transcribe_cpp  # noqa: F401  (loads the native library at import)
    import transcribe_cpp._library as library
    result["engine"] = f"loaded ({library._selected_provider or 'fallback'})"
except Exception as error:  # what the app would hit
    result["engine"] = f"FAILED {type(error).__name__}: {str(error)[:240]}"


def has_files(folder):
    return any(f.is_file() for f in folder.rglob("*"))


result["transcribe_dist_info"] = sorted(p.name for p in site.glob("transcribe_cpp*.dist-info"))
result["empty_dist_info"] = sorted(p.name for p in site.glob("*.dist-info") if not has_files(p))
result["empty_package_dirs"] = sum(1 for p in site.iterdir() if p.is_dir() and not has_files(p))
print(json.dumps(result))
sys.exit(0 if result["engine"].startswith("loaded") else 1)
