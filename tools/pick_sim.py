"""Pick an available iPhone simulator UDID (prefers a non-Max Pro) for the CI screenshot job."""
import json
import subprocess
import sys


def main() -> int:
    raw = subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "--json"], text=True)
    data = json.loads(raw)["devices"]
    cands = []
    for runtime, devices in data.items():
        if "iOS" not in runtime:
            continue
        for dev in devices:
            name = dev.get("name", "")
            if dev.get("isAvailable") and name.startswith("iPhone"):
                score = 3 if ("Pro" in name and "Max" not in name) else (2 if "Pro" in name else 1)
                cands.append((score, name, dev["udid"]))
    cands.sort(reverse=True)
    if not cands:
        print("no iPhone simulator available", file=sys.stderr)
        return 1
    print(cands[0][2])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
