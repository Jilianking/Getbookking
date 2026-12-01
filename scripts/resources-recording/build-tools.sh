#!/bin/bash
# Compiles vidtool (cut/zoom/export) and sheet (contact sheets) into work/bin.
set -e
cd "$(dirname "$0")"
mkdir -p work/bin work/raw work/rawweb work/out work/frames
swiftc -O -o work/bin/vidtool vidtool.swift 2>&1 | grep -E "error" || true
swiftc -O -o work/bin/sheet sheet.swift 2>&1 | grep -E "error" || true
ls -la work/bin
