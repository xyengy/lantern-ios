"""Turn `xcresulttool export attachments` output into a flat screenshot gallery.

Usage: python3 tools/collect_shots.py <raw_export_dir> <out_dir>

Reads manifest.json (list of test runs with `attachments`: `exportedFileName`,
`suggestedHumanReadableName`), copies each PNG to `<out_dir>/<name>.png`
(text attachments to `<out_dir>/trees/<name>.txt`) and writes a small
`index.html` gallery so the CI artifact is browsable without Xcode.
"""
import html
import json
import re
import shutil
import sys
from pathlib import Path


def sanitize(name: str) -> str:
    name = re.sub(r"[^A-Za-z0-9._-]+", "-", name.strip()).strip("-")
    return name or "attachment"


def iter_attachments(obj):
    if isinstance(obj, dict):
        if "exportedFileName" in obj:
            yield obj
        for v in obj.values():
            yield from iter_attachments(v)
    elif isinstance(obj, list):
        for v in obj:
            yield from iter_attachments(v)


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    raw = Path(sys.argv[1])
    out = Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    trees = out / "trees"
    trees.mkdir(exist_ok=True)

    manifest = raw / "manifest.json"
    entries = []
    if manifest.exists():
        try:
            data = json.loads(manifest.read_text(encoding="utf-8"))
            for att in iter_attachments(data):
                fn = str(att.get("exportedFileName") or "")
                if not fn:
                    continue
                src = raw / fn
                if not src.exists():
                    # exported files sometimes sit right next to the manifest under their own name
                    hits = list(raw.rglob(fn))
                    if not hits:
                        continue
                    src = hits[0]
                name = sanitize(str(att.get("suggestedHumanReadableName") or src.stem))
                entries.append((name, src, str(att.get("attachmentType") or "")))
        except Exception as e:  # pragma: no cover - best effort export
            print("manifest parse failed:", e)

    if not entries:
        # Fallback: no manifest, copy whatever was exported in name order.
        for src in sorted(raw.rglob("*")):
            if src.is_file() and src.suffix.lower() in (".png", ".jpg", ".jpeg"):
                entries.append((sanitize(src.stem), src, "image"))

    shots, seen = [], {}
    for name, src, _ in entries:
        base = name
        if name in seen:
            seen[name] += 1
            base = f"{name}-{seen[name]}"
        else:
            seen[name] = 0
        ext = src.suffix.lower()
        if ext in (".txt", ".log", ".json"):
            dest = trees / (base + ".txt")
            shutil.copyfile(src, dest)
            shots.append({"file": None, "name": base, "tree": "trees/" + dest.name})
        elif ext in (".png", ".jpg", ".jpeg"):
            dest = out / (base + ext)
            shutil.copyfile(src, dest)
            shots.append({"file": dest.name, "name": base, "tree": None})
        else:
            dest = out / (base + ext)
            shutil.copyfile(src, dest)
            shots.append({"file": dest.name, "name": base, "tree": None})

    shots.sort(key=lambda s: s["name"])
    rows = []
    for s in shots:
        tree_link = f' <a href="{html.escape(s["tree"])}">tree</a>' if s.get("tree") else ""
        img = f'<a href="{html.escape(s["file"])}"><img src="{html.escape(s["file"])}" loading="lazy" alt="{html.escape(s["name"])}"></a>' if s.get("file") else "<em>(no image)</em>"
        rows.append(
            f'<figure><figcaption><b>{html.escape(s["name"])}</b>{tree_link}</figcaption>{img}</figure>'
        )
    page = (
        "<!doctype html><meta charset='utf-8'><title>Lantern Lite screenshots</title>"
        "<style>body{background:#0e0d16;color:#eee;font-family:-apple-system,Segoe UI,sans-serif;margin:20px}"
        "figure{margin:0 0 26px}figcaption{margin-bottom:6px;font-size:14px}"
        "img{max-width:390px;width:100%;border-radius:12px;border:1px solid #333}"
        "a{color:#f0a75a}</style><h1>Lantern Lite — simulator screenshots</h1>"
        + "\n".join(rows)
        + "\n"
    )
    (out / "index.html").write_text(page, encoding="utf-8")
    pngs = [s for s in shots if s.get("file")]
    print(f"collected {len(pngs)} images and {len(shots) - len(pngs)} text dumps into {out}")
    for s in shots:
        print(" -", s["name"], s["file"] or s.get("tree"))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
