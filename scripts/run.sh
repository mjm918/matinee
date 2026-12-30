#!/bin/bash
# Builds and opens Matinee.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build-app.sh "${1:-debug}"
open build/Matinee.app
