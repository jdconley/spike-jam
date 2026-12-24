#!/bin/bash
# Says why tests failed, which `xcodebuild -quiet` leaves out: each failed test in an Xcode result bundle
# with its messages, then where the app crashed, if it left a report in the last two hours.
# Usage: scripts/test-failures.sh <path>.xcresult
set -euo pipefail
xcrun xcresulttool get test-results tests --path "$1" | python3 -c '
import json, sys

def show(node, path):
    if node.get("nodeType") == "Failure Message":
        print(" > ".join(path) + "\n    " + node["name"])
        return
    kinds = ("Test Suite", "Test Case", "Arguments")
    for child in node.get("children", []):
        show(child, path + [node["name"]] if node.get("nodeType") in kinds else path)

for node in json.load(sys.stdin)["testNodes"]:
    show(node, [])
'
reports=~/Library/Logs/DiagnosticReports
[ -d "$reports" ] || exit 0
find "$reports" -name 'SpikeJam*.ips' -mmin -120 -print0 | xargs -0 python3 -c '
import json, sys

for path in sys.argv[1:]:
    with open(path) as f:
        f.readline()
        report = json.load(f)
    print("\nCrash at", report.get("captureTime"), report.get("exception"), report.get("termination"))
    for library, messages in report.get("asi", {}).items():
        print("   ", library, messages)
    images = report.get("usedImages", [])
    crashed = [t["frames"] for t in report.get("threads", []) if t.get("triggered")]
    for frames in [report.get("lastExceptionBacktrace")] + crashed:
        for frame in frames or []:
            image = images[frame["imageIndex"]].get("name", "?")
            place = "{}:{}".format(frame["sourceFile"], frame.get("sourceLine", "?")) if "sourceFile" in frame else ""
            print("   ", image, frame.get("symbol", hex(frame["imageOffset"])), place)
'
