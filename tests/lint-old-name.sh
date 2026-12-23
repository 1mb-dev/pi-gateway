#!/bin/bash
#
# Refuses the project's earlier name anywhere but on the lines listed in old-name-allowed.txt, as
# "file:line of text". A listed line that is gone is refused too, so the list stays true.
#

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
list=tests/old-name-allowed.txt

if [[ ! -s "$list" ]]; then
    echo "$list is missing or empty" >&2
    exit 1
fi
# Files not added to git yet count too.
if ! difference="$(diff <(LC_ALL=C sort "$list") \
    <(git grep --untracked -IiE 'pi[-_ ]?gateway|pgw' -- . ":!$list" ':!tests/lint-old-name.sh' | LC_ALL=C sort))"; then
    echo "The project's earlier name: '>' is not in $list, '<' is listed but gone" >&2
    echo "$difference" >&2
    exit 1
fi
