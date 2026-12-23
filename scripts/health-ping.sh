#!/bin/bash
#
# Pi Gateway - Health Ping
# Requests a URL while the gateway is well. Whoever expects the request raises the alarm when it
# stays away, so this also covers power, network and card failures.
# timers-setup.sh installs a copy that root's timer runs, so it reads no other file of the project.
#

set -uo pipefail

readonly CONF="/etc/pi-gateway/health.curl"

unwell() {
    echo "No ping: $1" >&2
    exit 1
}

[[ -s "$CONF" ]] || exit 0

for unit in ssh fail2ban; do
    systemctl is-active --quiet "$unit" || unwell "$unit is not running"
done
LC_ALL=C ufw status | grep '^Status: active' >/dev/null || unwell "the firewall is off"

# Without either the VPN was not chosen.
if [[ -e /etc/wireguard/wg0.conf ]] || systemctl is-enabled --quiet wg-quick@wg0 2>/dev/null; then
    # The unit stays active when wg0 is taken down by hand.
    systemctl is-active --quiet wg-quick@wg0 && [[ -d /sys/class/net/wg0 ]] || unwell "WireGuard is not running"
    [[ "$(</proc/sys/net/ipv4/ip_forward)" == 1 ]] || unwell "forwarding is off, so VPN clients reach only the gateway"
fi

# The first is renewed when the package lists arrive, the second when the upgrade went through.
# Until the first run there is no stamp, and the file setup wrote for it tells the time since.
for stamp in /var/lib/apt/periodic/{pi-gateway-lists,upgrade}-stamp; do
    [[ -e "$stamp" ]] || stamp=/etc/apt/apt.conf.d/52pi-gateway
    [[ -n "$(find "$stamp" -mtime -3 2>/dev/null)" ]] || unwell "automatic updates have not worked for three days"
done

# -g: brackets in the URL are no list of URLs. -L: a redirect is not an answer yet.
curl -q -g -L -fsS -m 10 -o /dev/null -K "$CONF" || unwell "the health URL did not answer"
