#!/usr/bin/env python3
"""Extrait les erreurs de compilation d'un log xcodebuild et les publie
sous forme d'annotations GitHub (lisibles depuis l'onglet « Checks »)."""
import os
import re
import sys

log_path = sys.argv[1] if len(sys.argv) > 1 else "build.log"
root = os.environ.get("GITHUB_WORKSPACE", os.getcwd()).rstrip("/") + "/"

pattern = re.compile(r"^(?P<file>/[^:]+):(?P<line>\d+):(?P<col>\d+): (?P<kind>error|fatal error): (?P<msg>.*)$")
seen = []
other = []
with open(log_path, encoding="utf-8", errors="replace") as fh:
    for raw in fh:
        line = raw.rstrip("\n")
        m = pattern.match(line)
        if m:
            entry = (m["file"].replace(root, ""), int(m["line"]), int(m["col"]), m["msg"])
            if entry not in seen:
                seen.append(entry)
        elif line.startswith("error:") or " error: " in line and not line.startswith("/"):
            if line not in other:
                other.append(line)


def esc(s: str) -> str:
    return s.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


summary = [f"{f}:{l}:{c}: {msg}" for f, l, c, msg in seen] + other[:40]
if summary:
    print("::error title=Build errors (%d)::%s" % (len(summary), esc("\n".join(summary[:300]))))
for f, l, c, msg in seen[:9]:
    print(f"::error file={f},line={l},col={c}::{esc(msg)}")
print(f"{len(seen)} compiler error(s), {len(other)} other error line(s)", file=sys.stderr)
