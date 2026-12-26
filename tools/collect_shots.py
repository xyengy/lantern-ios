"""Turn `xcresulttool export attachments` output into a flat screenshot gallery.

Usage: python3 tools/collect_shots.py <raw_export_dir> <out_dir>

XCUITest exports each XCTAttachment as `<UUID>.<ext>` in `manifest.json`, with
`suggestedHumanReadableName` like `01-start_0_<UUID>.png` (test name 0 UUID.ext).
We keep only our named screenshot (`*.png`) and accessibility tree (`*__tree*.txt`)
attachments — dropping Xcode's automatic UI snapshots / synthesized events / recordings —
and copy them to `<out_dir>/<NN-name>.png` and `<out_dir>/trees/<NN-name>.txt`.
Also writes a browsable `index.html`.
"""
import html
import json
import re
import shutil
import sys
from pathlib import Path

UUID = r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"
NAME_RE = re.compile(rf"^(?P<name>.+?)(?:@\d+x)?(?:_\d+)?(?:_\d+_)?(?:{UUID})?(?P<ext>\.(?:png|txt))$")


def clean_name(suggested: str):
    s = suggested.strip()
    m = NAME_RE.match(s)
    if not m:
        return None
    name = re.sub(r"[^A-Za-z0-9._-]+", "-", m.group("name")).strip("-")
    ext = m.group("ext").lower()
    if not name:
        return None
    low = name.lower()
    if low.startswith(("ui-snapshot", "synthesized-event", "screen-recording", "attachment", "spindump")):
        return None
    if re.match(r"^\d{4}-\d{2}-\d{2}-", low):
        return None
    if "tree" in low and ext == ".txt":
        return name, "tree"
    if ext == ".png":
        return name, "shot"
    if ext == ".txt":
        return name, "tree"
    return None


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
    shots, seen = [], {}
    if manifest.exists():
        try:
            data = json.loads(manifest.read_text(encoding="utf-8"))
            for att in iter_attachments(data):
                fn = str(att.get("exportedFileName") or "")
                if not fn:
                    continue
                cleaned = clean_name(str(att.get("suggestedHumanReadableName") or ""))
                if not cleaned:
                    continue
                name, kind = cleaned
                if kind == "tree" and name.endswith("__tree"):
                    name = name[: -len("__tree")]
                base = name
                if (base, kind) in seen:
                    seen[(base, kind)] += 1
                    base = f"{name}-{seen[(base, kind)]}"
                else:
                    seen[(base, kind)] = 0
                src = raw / fn
                if not src.exists():
                    hits = list(raw.rglob(fn))
                    if not hits:
                        continue
                    src = hits[0]
                if kind == "shot":
                    dest = out / (base + ".png")
                    shutil.copyfile(src, dest)
                    shots.append({"name": base, "file": dest.name, "tree": None})
                else:
                    dest = trees / (base + ".txt")
                    shutil.copyfile(src, dest)
                    shots.append({"name": base, "file": None, "tree": "trees/" + dest.name})
        except Exception as e:  # pragma: no cover - best effort export
            print("manifest parse failed:", e)

    # Merge tree entries into their matching screenshot row.
    merged = {}
    for s in shots:
        row = merged.setdefault(s["name"], {"name": s["name"], "file": None, "tree": None})
        if s["file"]:
            row["file"] = s["file"]
        if s["tree"]:
            row["tree"] = s["tree"]
    rows_sorted = sorted(merged.values(), key=lambda s: s["name"])

    html_rows = []
    for s in rows_sorted:
        tree_link = f' <a href="{html.escape(s["tree"])}">tree</a>' if s.get("tree") else ""
        if s.get("file"):
            img = f'<a href="{html.escape(s["file"])}"><img src="{html.escape(s["file"])}" loading="lazy" alt="{html.escape(s["name"])}"></a>'
        else:
            img = "<em>(tree only)</em>"
        html_rows.append(
            f'<figure><figcaption><b>{html.escape(s["name"])}</b>{tree_link}</figcaption>{img}</figure>'
        )
    page = (
        "<!doctype html><meta charset='utf-8'><title>Lantern Lite screenshots</title>"
        "<style>body{background:#0e0d16;color:#eee;font-family:-apple-system,Segoe UI,sans-serif;margin:20px}"
        "figure{margin:0 0 26px}figcaption{margin-bottom:6px;font-size:14px}"
        "img{max-width:390px;width:100%;border-radius:12px;border:1px solid #333}"
        "a{color:#f0a75a}</style><h1>Lantern Lite — simulator screenshots</h1>"
        + "\n".join(html_rows)
        + "\n"
    )
    (out / "index.html").write_text(page, encoding="utf-8")
    pngs = [s for s in rows_sorted if s.get("file")]
    print(f"collected {len(pngs)} images and {len(rows_sorted) - len(pngs)} tree-only entries into {out}")
    for s in rows_sorted:
        print(" -", s["name"], s["file"] or "(tree)", s.get("tree") or "")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
