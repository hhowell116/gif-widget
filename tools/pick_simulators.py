# Picks an iPhone (Pro Max preferred) and an iPad (Pro preferred) simulator that this
# Xcode can actually run, from `xcodebuild -showdestinations` output (CI).
# Usage: python3 tools/pick_simulators.py destinations.txt   -> KEY=VALUE lines
import re
import sys

text = open(sys.argv[1]).read()
devices = []
for match in re.finditer(r"\{ platform:iOS Simulator,([^}]*)\}", text):
    fields = dict(
        (key.strip(), value.strip())
        for key, value in (part.split(":", 1) for part in match.group(1).split(",") if ":" in part)
    )
    if "id" in fields and "name" in fields and "placeholder" not in fields["id"]:
        devices.append(fields)


def os_version(device):
    return tuple(int(x) for x in re.findall(r"\d+", device.get("OS", "0")))


devices.sort(key=os_version, reverse=True)


def pick(words):
    for device in devices:
        if all(word in device["name"] for word in words):
            return device
    return None


phone = pick(["iPhone", "Pro Max"]) or pick(["iPhone"])
pad = pick(["iPad Pro"]) or pick(["iPad"])
if not phone or not pad:
    sys.exit("no usable simulators:\n" + text)
print(f"IPHONE={phone['id']}")
print(f"IPHONE_NAME={phone['name']} iOS {phone.get('OS', '?')}")
print(f"IPAD={pad['id']}")
print(f"IPAD_NAME={pad['name']} iOS {pad.get('OS', '?')}")
