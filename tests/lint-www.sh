#!/bin/bash
#
# Refuses a web page that has drifted from the docs or from its own files: a command the docs do
# not have, a docs page or heading that is gone, a missing file or id, anything loaded from elsewhere.
#

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
page=www/index.html
failed=0

refuse() {
    echo "$page: $1" >&2
    failed=1
}

text() { # stdin without its tags
    sed -E 's/<[^>]*>//g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g'
}

values() { # every value of attribute $1, over all pages
    grep -ohE "[[:space:]]$1=\"[^\"]*\"" www/*.html | sed -E 's/^[^"]*"(.*)"$/\1/' | LC_ALL=C sort -u
}

# Commands, one <code> a line, against whole lines of the docs and their inline code.
known="$(cat docs/*.md README.md)"
# shellcheck disable=SC2016
known+=$'\n'"$(grep -ohE '`[^`]+`' docs/*.md README.md | tr -d '`')"
commands="$(awk '/<pre/ { inside = 1; sub(/.*<pre[^>]*>/, "") } inside { print } /<\/pre>/ { inside = 0 }' "$page" | text | sed '/^$/d')"
[[ -n "$commands" ]] || refuse "no commands found"
while IFS= read -r command; do
    grep -Fx -- "$command" >/dev/null <<<"$known" || refuse "not a command in docs/ or README.md: $command"
done <<<"$commands"

# Commands and names inside a sentence, anywhere in the docs' text.
while IFS= read -r code; do
    grep -F -- "$code" >/dev/null <<<"$known" || refuse "not in docs/ or README.md: $code"
done <<<"$(awk '/<pre/ { inside = 1 } !inside { print } /<\/pre>/ { inside = 0 }' "$page" | grep -oE '<code[^>]*>[^<]*</code>' | text | LC_ALL=C sort -u)"

# Links and files.
while IFS= read -r link; do
    case "$link" in
        https://1mb-dev.github.io/wayhome/*)
            target="${link#https://1mb-dev.github.io/wayhome/}"
            name="${target%%[/#]*}"
            file="docs/${name:-index}.md"
            if [[ ! -f "$file" ]]; then
                refuse "no such docs page: $link"
            elif [[ "$target" == *'#'* ]]; then
                # kramdown's ids, for the plain headings the docs use
                grep -E '^#+ ' "$file" | sed -E 's/^#+ +//' | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9 \n-' |
                    tr ' ' '-' | grep -Fx -- "${target#*#}" >/dev/null || refuse "no such docs heading: $link"
            fi
            ;;
        https://github.com/1mb-dev/wayhome/blob/main/*)
            [[ -e "${link#https://github.com/1mb-dev/wayhome/blob/main/}" ]] || refuse "no such file in the repo: $link"
            ;;
        https://* | /) ;;
        '#'* | '/#'*) grep -F "id=\"${link#*\#}\"" "$page" >/dev/null || refuse "no such id: $link" ;;
        *) [[ -f "www/${link#/}" ]] || refuse "no such file: $link" ;;
    esac
done <<<"$(values href; values src; grep -ohE 'https://[^) ]+' www/llms.txt; sed -nE 's/.*url\(([^)]*)\).*/\1/p' www/style.css)"

while IFS= read -r file; do
    [[ -f "www/${file#https://wayhome.1mb.dev/}" ]] || refuse "no such file: $file"
done <<<"$(grep -oE 'https://wayhome\.1mb\.dev/[a-z0-9-]+\.[a-z]+' "$page" | LC_ALL=C sort -u)"

# The page loads its own files only, and runs no script. _headers refuses both in the browser too.
if grep -nE '<[^>]* src="https?:| on[a-z]+="| srcset="|style="' www/*.html ||
    grep -nE '<script' www/*.html | grep -v '<script type="application/ld+json">' ||
    grep -E '<link [^>]*href="https?:' www/*.html | grep -v 'rel="canonical"' ||
    grep -nE '@import|url\([^)]*//' www/style.css; then
    refuse "loads something from elsewhere, or has a script or an inline style"
fi

exit "$failed"
