#!/bin/bash
#
# Pi Gateway - Service Status
# Changes nothing. Exits 0 when all is well, 1 when something failed, 2 when something needs a look
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

FAILED=0
WARNINGS=0

failed() {
    error "$1"
    FAILED=$((FAILED + 1))
}

needs_a_look() {
    warning "$1"
    WARNINGS=$((WARNINGS + 1))
}

check_unit() { # unit, name
    if ! systemctl is-active --quiet "$1"; then
        failed "$2 is not running. See: journalctl -u $1"
    elif ! systemctl is-enabled --quiet "$1"; then
        needs_a_look "$2 runs, but does not start after a restart. Run: sudo systemctl enable $1"
    else
        success "$2 is running"
    fi
}

check_ssh() {
    local user
    print_section "SSH"
    check_unit ssh "SSH"

    # From a timer or a root shell there is no login account to ask for.
    user="$(sed -n 's/^AllowUsers \([^ ]*\).*/\1/p' "$SSH_DROPIN" 2>/dev/null || true)"
    if [[ -n "$user" ]] && is_ssh_final "$user"; then
        success "SSH is finalized: port $DEFAULT_SSH_PORT, keys only"
    else
        needs_a_look "SSH is not finalized: password login can be on. Run: sudo ./scripts/ssh-setup.sh --finalize"
    fi

    check_unit fail2ban "fail2ban"
    info "Banned now: $(fail2ban-client status sshd 2>/dev/null | sed -n 's/.*Currently banned:[[:space:]]*//p' | grep . || echo unknown)"
}

check_firewall() {
    print_section "Firewall"
    if ! LC_ALL=C ufw status 2>/dev/null | grep '^Status: active' >/dev/null; then
        failed "The firewall is off. Run: sudo ./scripts/firewall-setup.sh"
    elif ! systemctl is-enabled --quiet ufw; then
        needs_a_look "The firewall is on, but does not start after a restart. Run: sudo systemctl enable ufw"
    else
        success "The firewall is on"
    fi
}

age() { # seconds since 1970
    local seconds=$(($(date +%s) - $1))
    if ((seconds < 120)); then
        echo "$seconds seconds ago"
    elif ((seconds < 7200)); then
        echo "$((seconds / 60)) minutes ago"
    elif ((seconds < 172800)); then
        echo "$((seconds / 3600)) hours ago"
    else
        echo "$((seconds / 86400)) days ago"
    fi
}

# A client in use shakes hands about every two minutes, so the age tells who is connected.
print_clients() {
    local key last name
    while read -r key last; do
        [[ -n "$key" ]] || continue
        name="$(awk -v key="$key" '/^# Client: / { name = $3 } /^\[/ && !/^\[Peer\]/ { name = "" }
            $1 == "PublicKey" && $3 == key { print name; exit } $1 == "PublicKey" { name = "" }' "$WG_CONFIG")"
        if [[ "$last" == 0 ]]; then
            info "${name:-Peer $key}: no handshake since the VPN started"
        else
            info "${name:-Peer $key}: last handshake $(age "$last")"
        fi
    done <<<"$(wg show wg0 latest-handshakes)"
}

check_vpn() {
    local unit=wg-quick@wg0
    print_section "VPN"

    # The package brings the unit, setup brings the file: without it the VPN was not chosen.
    if [[ ! -e "$WG_CONFIG" ]]; then
        if systemctl is-enabled --quiet "$unit" 2>/dev/null || systemctl is-active --quiet "$unit"; then
            failed "WireGuard: $WG_CONFIG is missing, so it cannot start again"
        else
            info "WireGuard is not set up"
        fi
        return 0
    fi
    check_unit "$unit" "WireGuard"
    # The unit stays active when wg0 is taken down by hand.
    if ! wg show wg0 >/dev/null 2>&1; then
        failed "wg0 is not up. Run: sudo systemctl restart $unit"
        return 0
    fi
    if [[ "$(</proc/sys/net/ipv4/ip_forward)" != 1 ]]; then
        failed "Forwarding is off, so VPN clients reach only this machine. Run: sudo ./scripts/firewall-setup.sh"
    fi
    print_clients
}

check_timer() { # name, description, configuration
    local unit="pi-gateway-$1"
    if [[ ! -s "$3" ]]; then
        info "$2: not configured"
    elif ! systemctl is-active --quiet "$unit.timer"; then
        failed "$2: configured, but its timer is off. Run: sudo ./scripts/timers-setup.sh"
    elif systemctl is-failed --quiet "$unit.service"; then
        failed "$2: the last run failed. See: journalctl -u $unit"
    elif ! systemctl is-enabled --quiet "$unit.timer"; then
        needs_a_look "$2: on, but its timer does not start after a restart. Run: sudo ./scripts/timers-setup.sh"
    else
        success "$2: on"
    fi
}

# Debian signs this list anew every day and lets it expire after a week. apt keeps the old one when
# it cannot fetch the next.
# Raspbian, the 32-bit Raspberry Pi OS, has no such list, and its own carries no expiry.
security_list_is_current() {
    local file expires
    ! grep -qx 'ID=raspbian' /etc/os-release || return 0
    for file in /var/lib/apt/lists/*-security_InRelease; do
        expires="$(sed -n 's/^Valid-Until: //p' "$file" 2>/dev/null || true)"
        [[ -z "$expires" || "$(date -d "$expires" +%s)" -le "$(date +%s)" ]] || return 0
    done
    return 1
}

check_updates() {
    local stamp=/var/lib/apt/periodic/upgrade-stamp
    if ! security_list_is_current; then
        needs_a_look "The list of security updates is out of date or missing. The reason: sudo apt-get update"
    fi
    # Until the first run the file setup wrote for it tells the time since.
    [[ -e "$stamp" ]] || stamp=/etc/apt/apt.conf.d/52pi-gateway
    if [[ -z "$(find "$stamp" -mtime -3 2>/dev/null)" ]]; then
        needs_a_look "Last automatic update: none in three days. See: journalctl -u apt-daily-upgrade"
    elif [[ "$stamp" == /etc/* ]]; then
        info "Last automatic update: none yet"
    else
        success "Last automatic update: $(age "$(stat -c %Y "$stamp")")"
    fi
}

check_upkeep() {
    local used
    print_section "Upkeep"

    check_updates

    used="$(df -P / | awk 'NR == 2 { sub("%", "", $5); print $5 }')"
    if ((used >= 90)); then
        needs_a_look "The disk is $used% full"
    else
        success "The disk is $used% full"
    fi

    check_timer duckdns "DuckDNS" "$DUCKDNS_CONF"
    check_timer health "Health ping" "$HEALTH_CONF"
}

main() {
    case "${1:-}" in
        "") ;;
        -h | --help)
            sed -n '3,4s/^# //p' "$0"
            exit 0
            ;;
        *) die "Unknown option: $1" ;;
    esac
    check_root || exit 1

    check_ssh
    check_firewall
    check_vpn
    check_upkeep

    echo
    if [[ $FAILED -gt 0 ]]; then
        error "$FAILED failed, $WARNINGS to look at"
        exit 1
    elif [[ $WARNINGS -gt 0 ]]; then
        warning "Nothing failed, $WARNINGS to look at"
        exit 2
    fi
    success "All is well"
}

main "$@"
