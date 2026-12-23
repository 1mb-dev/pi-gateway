#!/bin/bash
#
# Pi Gateway - DuckDNS Update
# Points the DuckDNS name at the address this network has on the internet.
# timers-setup.sh installs a copy that root's timer runs, so it reads no other file of the project.
#

set -uo pipefail

readonly CONF="/etc/pi-gateway/duckdns.curl"

[[ -s "$CONF" ]] || exit 0

# -4: DuckDNS finds out an IPv4 address only, and that is the one a router forwards from.
# head: a reply without an end would fill the memory.
reply="$(curl -q -4 -fsS -m 30 -K "$CONF" | head -c 16)" || exit 1
# A wrong name or token is answered with 200 and KO.
if [[ "$reply" != "OK" ]]; then
    echo "DuckDNS refused the update. Check the name and the token" >&2
    exit 1
fi
