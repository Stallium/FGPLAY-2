#!/usr/bin/env python3
"""Prints pass/fail counts and failures from an xcresult summary.json."""
import json
import sys

summary = json.load(open(sys.argv[1]))
keys = ("result", "totalTestCount", "passedTests", "failedTests", "skippedTests", "expectedFailures")
print({key: summary.get(key) for key in keys})
for failure in summary.get("testFailures", [])[:80]:
    name = failure.get("testIdentifierString") or failure.get("testName")
    print("FAIL:", name, "-", (failure.get("failureText") or "")[:240])
