#!/usr/bin/env python3
"""Extrait les erreurs et avertissements d'un log xcodebuild et les publie
sous forme d'annotations GitHub (visibles dans l'onglet « Checks » du commit)."""
import os
import re
import sys

log_path = sys.argv[1] if len(sys.argv) > 1 else "build.log"
root = os.environ.get("GITHUB_WORKSPACE", os.getcwd()).rstrip("/") + "/"

pattern = re.compile(r"^(?P<file>/[^:]+):(?P<line>\d+):(?P<col>\d+): (?P<kind>error|fatal error|warning): (?P<msg>.*)$")
errors, warnings, other = [], [], []
with open(log_path, encoding="utf-8", errors="replace") as fh:
    for raw in fh:
        line = raw.rstrip("\n")
        m = pattern.match(line)
        if m:
            path = m["file"].replace(root, "")
            if not path.startswith("Lumos/"):
                continue
            entry = (path, int(m["line"]), int(m["col"]), m["msg"])
            bucket = warnings if m["kind"] == "warning" else errors
            if entry not in bucket:
                bucket.append(entry)
        elif line.startswith("error:") and line not in other:
            other.append(line)


def esc(s: str) -> str:
    return s.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def fmt(items):
    return [f"{f}:{l}:{c}: {msg}" for f, l, c, msg in items]


if errors or other:
    summary = fmt(errors) + other[:40]
    print("::error title=Build errors (%d)::%s" % (len(summary), esc("\n".join(summary[:300]))))
    for f, l, c, msg in errors[:9]:
        print(f"::error file={f},line={l},col={c}::{esc(msg)}")
if warnings:
    print("::warning title=Build warnings (%d)::%s" % (len(warnings), esc("\n".join(fmt(warnings)[:200]))))
with open(log_path, encoding="utf-8", errors="replace") as fh:
    text = fh.read()
compiled = len(set(re.findall(r"(?:SwiftCompile|CompileSwift)\b[^\n]*?/(Lumos/[^\s]+\.swift)", text)))
print(f"::notice title=Build report::{len(errors)} error(s), {len(warnings)} warning(s), "
      f"{compiled} Swift file(s) compiled, {text.count(chr(10))} log lines")
print(f"{len(errors)} error(s), {len(warnings)} warning(s), {len(other)} other error line(s)", file=sys.stderr)
