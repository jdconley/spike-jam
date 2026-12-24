#!/bin/bash
# Prints each failed test in an Xcode result bundle with its messages, which `xcodebuild -quiet` leaves out.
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
