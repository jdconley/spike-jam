#!/bin/bash
# Says why tests failed, which `xcodebuild -quiet` leaves out: each failed test in an Xcode result bundle
# with its messages, then where the app crashed, from the reports of the last two hours.
# Usage: scripts/test-failures.sh <path>.xcresult
set -uo pipefail
failures=$(xcrun xcresulttool get test-results tests --path "$1" | python3 -c '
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
') || echo "The test results could not be read."
echo "$failures"

reports() { find ~/Library/Logs/DiagnosticReports -name 'SpikeJam*.ips' -mmin -120 "$@" 2>/dev/null; }
# macOS writes a report some seconds after the tests have ended.
if [[ $failures == *crashed* || $failures == *"could not be read"* ]]; then
  for _ in {1..24}; do [ -n "$(reports)" ] && break; sleep 5; done
  sleep 10
  [ -n "$(reports)" ] || echo "No crash report was left. macOS skips them when too many processes are crashing."
fi
reports -print0 | xargs -0 python3 -c '
import json, os, sys

def show(path):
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

for path in sys.argv[1:]:
    try:
        show(path)
    except Exception as error:
        print("\nCould not read", os.path.basename(path), repr(error))
'
