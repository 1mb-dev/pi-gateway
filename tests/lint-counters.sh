#!/bin/bash
#
# Refuses ((x++)) and ((x--)) as a command: it returns 1 when x was 0, which ends a script under
# set -e. macOS's bash 3.2 lets it pass, so running a script there does not show it.
#

if grep -nE '(^|[;&|{]|then|do|else)[[:space:]]*\(\([^;]*(\+\+|--)[^;]*\)\)' "$@"; then
    echo "Write x=\$((x + 1)) here: ((x++)) returns 1 when x is 0 and ends the script" >&2
    exit 1
fi
