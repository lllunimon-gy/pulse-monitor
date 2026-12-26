"""Independently recompute the prior-session summary and verify its export whitelist."""
import json
import math
from pathlib import Path
import sys
import time

root = Path(sys.argv[1])
path = root / "smoke-summary.json"
deadline = time.monotonic() + 60
while not path.exists() and time.monotonic() < deadline:
    time.sleep(0.25)
actual = json.loads(path.read_text())
rows = json.loads((root / "events.json").read_text())
current = json.loads((root / "session.json").read_text())["id"]
trigger = next(e for e in rows if e["phase"] == "recovered" and e.get("endedAtUptime") is not None
               and any(b["message"] == "main-sleep" for b in e["breadcrumbs"]))
prior = trigger["evidence"]["context"]["sessionID"]
assert prior != current
selected = [e for e in rows if e["phase"] == "recovered"
            and e.get("evidence", {}).get("context", {}).get("sessionID") == prior and e["duration"] >= 0.25]
measured = sorted((e["endedAtUptime"] - e["startedAtUptime"]) * 1000 for e in selected
                  if e.get("endedAtUptime") is not None and e["startedAtUptime"] <= e["endedAtUptime"] <= e["observedAtUptime"]
                  and e.get("durationBasis") in (None, "observed-runloop-boundary"))
assert measured
expected = {
    "schemaVersion": 1, "totalCount": len(selected), "detectedCount": 0, "cancelledCount": 0,
    "recoveredCount": len(selected), "measuredCount": len(measured),
    "unmeasuredRecoveryCount": len(selected) - len(measured),
    "p95Milliseconds": measured[math.ceil(len(measured) * 0.95) - 1], "maximumMilliseconds": max(measured)
}
assert set(actual) == set(expected), actual
for key, value in expected.items():
    assert type(actual[key]) in (int, float) and math.isclose(actual[key], value, abs_tol=1e-6), (key, actual)
print("Pulse prior-session summary: PASS")
