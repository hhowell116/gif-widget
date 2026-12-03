# Picks the newest iPhone Pro Max and iPad Pro simulators (CI). Prints KEY=VALUE lines.
import json
import re
import sys

data = json.load(open(sys.argv[1]))["devices"]


def version(key):
    match = re.search(r"iOS-(\d+)-(\d+)", key)
    return (int(match.group(1)), int(match.group(2))) if match else (0, 0)


runtimes = sorted((k for k in data if "iOS" in k and data[k]), key=version, reverse=True)


def pick(words):
    for runtime in runtimes:
        for device in data[runtime]:
            if all(word in device["name"] for word in words):
                return device["udid"], device["name"], runtime.split(".")[-1]
    return None


phone = pick(["iPhone", "Pro Max"]) or pick(["iPhone"])
pad = pick(["iPad Pro"]) or pick(["iPad"])
print(f"IPHONE={phone[0]}")
print(f"IPHONE_NAME={phone[1]} {phone[2]}")
print(f"IPAD={pad[0]}")
print(f"IPAD_NAME={pad[1]} {pad[2]}")
