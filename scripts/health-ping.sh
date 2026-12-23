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

# Debian signs this list anew every day and lets it expire after a week. apt keeps the old one when
# it cannot fetch the next.
# Raspbian, the 32-bit Raspberry Pi OS, has no such list, and its own carries no expiry.
security_list_is_current() {
    local file expires
    ! grep -qx 'ID=raspbian' /etc/os-release || return 0
    for file in /var/lib/apt/lists/*-security_InRelease; do
        expires="$(sed -n 's/^Valid-Until: //p' "$file" 2>/dev/null)"
        [[ -z "$expires" || "$(date -d "$expires" +%s)" -le "$(date +%s)" ]] || return 0
    done
    return 1
}
security_list_is_current || unwell "no current list of security updates, see sudo apt-get update"

# Renewed when the nightly upgrade went through. Until then the file setup wrote for it tells the
# time since.
stamp=/var/lib/apt/periodic/upgrade-stamp
[[ -e "$stamp" ]] || stamp=/etc/apt/apt.conf.d/52pi-gateway
[[ -n "$(find "$stamp" -mtime -3 2>/dev/null)" ]] || unwell "automatic updates have not worked for three days, see journalctl -u apt-daily-upgrade"

# -g: brackets in the URL are no list of URLs. A redirect is not followed: the answer could send
# root's request to any machine at home.
code="$(curl -q -g -fsS -m 10 -o /dev/null -w '%{http_code}' -K "$CONF")" || unwell "the health URL did not answer"
[[ "$code" != 3* ]] || unwell "the health URL answers with a redirect. Store the address it leads to"
