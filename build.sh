#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if ! command -v goose >/dev/null 2>&1; then
    echo 'Goose compiler not on PATH. Add the folder containing goose to PATH.' >&2
    exit 1
fi
exec goose build main.goose "$@"
