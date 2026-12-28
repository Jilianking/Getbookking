#!/bin/bash
# Stops ./sim-rec-start.sh and lists the recordings.
pkill -INT -f "simctl io booted recordVideo" ; sleep 2; ls -la "$(cd "$(dirname "$0")" && pwd)/work/raw"
