#!/usr/bin/env python3
"""P10 regression check: Swift StoryLogic.systemTemplate must match server.py SYSTEM_TEMPLATE (prompt v12).

Run from the repo root or the lantern project root:
    python ios/tools/check_prompt_parity.py
Exits 0 when the rendered prompts are byte-identical.
"""
import difflib
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve()
IOS = HERE.parent.parent
ROOT = IOS.parent


def swift_template() -> str:
    src = (IOS / "LanternLite" / "StoryLogic.swift").read_text(encoding="utf-8")
    m = re.search(r'private static let systemTemplate = """\n(.*?)\n    """', src, re.S)
    if not m:
        raise SystemExit("systemTemplate not found in StoryLogic.swift")
    lines = []
    for line in m.group(1).split("\n"):
        lines.append(line[4:] if line.startswith("    ") else line)
    return "\n".join(lines)


def main() -> int:
    sys.path.insert(0, str(ROOT))
    import server  # noqa: E402

    sentinels = {
        "title": "@@TITLE@@", "premise": "@@PREMISE@@", "tone_line": "@@TONE@@",
        "char_name": "@@CHAR@@", "char_role": "@@ROLE@@", "player_line": "@@PLAYER@@",
        "art_style": "@@STYLE@@", "feature_rules": "@@FEATURES@@", "char_look_line": "@@LOOK@@",
    }
    py_rendered = server.SYSTEM_TEMPLATE.format(**sentinels)
    sw = swift_template()
    for k, v in sentinels.items():
        sw = sw.replace("{" + k + "}", v)
    if sw == py_rendered:
        print(f"PASS system template matches server.py (prompt v{server.PROMPT_VERSION}, {len(sw)} chars)")
    else:
        print("FAIL system template differs from server.py:")
        for line in list(difflib.unified_diff(py_rendered.splitlines(), sw.splitlines(),
                                               "server.py", "StoryLogic.swift", lineterm=""))[:60]:
            print(line)
        return 1
    # Feature rules: every fixed sentence of server._feature_rules must be present in StoryLogic.swift.
    swift_src = (IOS / "LanternLite" / "StoryLogic.swift").read_text(encoding="utf-8")
    for combo in range(8):
        feats = {"dice": bool(combo & 1), "phone": bool(combo & 2), "status": bool(combo & 4)}
        rules = server._feature_rules(feats, "NAME")
        for line in rules.split("\n"):
            if len(line) < 25:
                continue
            probe = line.replace("NAME", "\\(cname)").replace('"', '\\"')
            probe = re.sub(r"\\+\(cname\)", "\\\\(cname)", probe)
            if probe not in swift_src and line.replace('"', '\\"') not in swift_src:
                print(f"FAIL feature rule missing in Swift ({feats}): {line[:90]}...")
                return 1
    print("PASS feature rules found in StoryLogic.swift (all 8 dice/phone/status combinations)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
