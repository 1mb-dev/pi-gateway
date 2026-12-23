#!/bin/bash
#
# Pi Gateway - WireGuard Server Setup
# Creates wg0 once and keeps it: the server key and the clients survive every rerun
#

set -euo pipefail
umask 077

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

readonly VPN_NETWORK="10.13.13.0/24"
readonly VPN_ADDRESS="10.13.13.1/24"

ENDPOINT=""
DNS=""

parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --endpoint)
                ENDPOINT="${2:-}"
                check_endpoint "$ENDPOINT" || exit 1
                shift
                ;;
            --dns)
                DNS="$(read_dns "${2:-}")" || exit 1
                shift
                ;;
            -d | --dry-run) DRY_RUN=true ;;
            *) die "Unknown option: $1" ;;
        esac
        shift
    done
}

# ufw decides what is forwarded; wg0 adds only the address translation. No interface is named, so
# it holds after a move from Wi-Fi to a cable.
print_nat_rules() {
    local rule="POSTROUTING -s $VPN_NETWORK ! -o wg0 -j MASQUERADE"
    echo "PostUp = iptables -t nat -A $rule"
    echo "PostDown = iptables -t nat -D $rule"
}

create_server() {
    local private_key="made-at-install"
    is_dry_run || private_key="$(wg genkey)"

    run mkdir -p /etc/wireguard
    {
        printf '%s\n' "# Written by Pi Gateway. Clients are added by scripts/vpn-client-manager.sh" "[Interface]" \
            "PrivateKey = $private_key" "Address = $VPN_ADDRESS" "ListenPort = $DEFAULT_VPN_PORT"
        print_nat_rules
    } | write_file "$WG_CONFIG" 600
    success "Created the WireGuard server"
    if compgen -G "/etc/wireguard/clients/*.conf" >/dev/null; then
        warning "The server has a new key, so existing clients no longer connect. Remove and add each with vpn-client-manager.sh"
    fi
}

# v1.4.0 deleted a removed client's file and left its access.
warn_about_unknown_peers() {
    if is_dry_run || ! grep -qi '^[[:space:]]*\[peer\]' "$WG_CONFIG"; then
        return 0
    fi
    "$SCRIPT_DIR/vpn-client-manager.sh" list 2>&1 | grep 'has access but no file' || true
}

# v1.4.0 let any machine on the LAN into the VPN clients and set a DNS server on the gateway
# itself. Only the lines it wrote are replaced.
update_old_server() {
    grep -q '^PostUp = iptables -A FORWARD -i %i -j ACCEPT; iptables -A FORWARD -o %i -j ACCEPT;' "$WG_CONFIG" || return 0

    # Down first, so that the old rules leave with the lines that remove them.
    run systemctl stop wg-quick@wg0
    # shellcheck disable=SC2094  # write_file replaces the file after the last read
    while IFS= read -r line; do
        case "$line" in
            "PostUp = iptables -A FORWARD -i %i"*) print_nat_rules ;;
            "PostUp = ip6tables -A FORWARD -i %i"* | "PostDown = iptables -D FORWARD -i %i"* | \
                "PostDown = ip6tables -D FORWARD -i %i"* | "DNS = 1.1.1.1,1.0.0.1") ;;
            *) printf '%s\n' "$line" ;;
        esac
    done <"$WG_CONFIG" | write_file "$WG_CONFIG" 600
    success "Replaced the forwarding rules of an earlier version"
}

main() {
    parse_arguments "$@"
    check_root || exit 1
    init_logging

    print_section "WireGuard"
    if [[ -n "$ENDPOINT" ]]; then
        set_endpoint "$ENDPOINT" || exit 1
        success "Clients will connect to $ENDPOINT"
    fi
    if [[ -n "$DNS" ]]; then
        set_dns "$DNS" || exit 1
        success "Clients added from now on use the DNS server $DNS"
    fi

    if is_dry_run && [[ ! -r "$WG_CONFIG" ]]; then
        create_server
    elif [[ ! -s "$WG_CONFIG" ]]; then
        create_server
    elif grep -qE '^PrivateKey = [A-Za-z0-9+/]{43}=$' "$WG_CONFIG"; then
        update_old_server
        info "Kept the server and its clients in $WG_CONFIG"
        warn_about_unknown_peers
    else
        die "$WG_CONFIG has no usable PrivateKey line. Repair it or move it away, then run this again"
    fi

    run systemctl enable --quiet wg-quick@wg0
    run systemctl reset-failed wg-quick@wg0
    run systemctl start wg-quick@wg0 || die "WireGuard does not start. See: journalctl -u wg-quick@wg0"
    if ! is_dry_run && ! wg show wg0 >/dev/null; then
        die "wg0 is not up"
    fi
    success "WireGuard listens on port $DEFAULT_VPN_PORT"
    info "Clients reach other networks once the firewall phase has run: it turns on forwarding"
}

main "$@"
