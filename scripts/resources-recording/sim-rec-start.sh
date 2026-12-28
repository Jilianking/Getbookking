#!/bin/bash
# usage: ./sim-rec-start.sh <name>   -> records the booted simulator to work/raw/<name>.mov until ./sim-rec-stop.sh
W="$(cd "$(dirname "$0")" && pwd)/work/raw"
mkdir -p "$W"
exec xcrun simctl io booted recordVideo --codec=h264 --force "$W/$1.mov"
