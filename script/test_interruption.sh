#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p build
exec python3 -u Tests/Interruption/run.py "$@"
