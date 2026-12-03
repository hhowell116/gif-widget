# Prints test failures and metric attachments from TestResults.xcresult (CI only).
# Writes failures.txt and metrics.txt for the job summary and artifacts.
import json
import os
import subprocess

BUNDLE = "TestResults.xcresult"


def run(args):
    return subprocess.run(args, capture_output=True, text=True).stdout


summary_raw = run(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", BUNDLE, "--compact"])
lines = []
try:
    summary = json.loads(summary_raw)
    lines.append(
        f"passed {summary.get('passedTests')} failed {summary.get('failedTests')} skipped {summary.get('skippedTests')}"
    )
    for failure in summary.get("testFailures", []):
        text = (failure.get("failureText") or "").replace("\n", " ")[:500]
        lines.append(f"FAIL {failure.get('testName')} [{failure.get('targetName')}] {text}")
except Exception as error:  # noqa: BLE001
    lines.append(f"no summary: {error}")
open("failures.txt", "w").write("\n".join(lines) + "\n")
print("\n".join(lines))

os.makedirs("attachments", exist_ok=True)
run(["xcrun", "xcresulttool", "export", "attachments", "--path", BUNDLE, "--output-path", "attachments"])
metrics = []
manifest = os.path.join("attachments", "manifest.json")
if os.path.exists(manifest):
    for test in json.load(open(manifest)):
        for attachment in test.get("attachments", []):
            name = attachment.get("exportedFileName", "")
            if name.endswith(".txt"):
                text = open(os.path.join("attachments", name), errors="replace").read().strip()
                device = attachment.get("deviceName", "")
                metrics.append(f"{device} | {text}")
open("metrics.txt", "w").write("\n".join(metrics) + "\n")
print("\n".join(metrics[:300]))
