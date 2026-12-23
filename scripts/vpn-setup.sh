#!/bin/bash
#
# Wayhome - WireGuard Server Setup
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
        printf '%s\n' "# Written by Wayhome. Clients are added by scripts/vpn-client-manager.sh" "[Interface]" \
            "PrivateKey = $private_key" "Address = $VPN_ADDRESS" "ListenPort = $DEFAULT_VPN_PORT"
        print_nat_rules
    } | write_file "$WG_CONFIG" 600
    success "Created the WireGuard server"
    if compgen -G "/etc/wireguard/clients/*.conf" >/dev/null; then
        warning "The server has a new key, so existing clients no longer connect. Remove and add each with vpn-client-manager.sh"
    fi
}

# Deleting a client's file by hand leaves its access.
warn_about_unknown_peers() {
    if is_dry_run || ! grep -qi '^[[:space:]]*\[peer\]' "$WG_CONFIG"; then
        return 0
    fi
    "$SCRIPT_DIR/vpn-client-manager.sh" list 2>&1 | grep 'has access but no file' || true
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
        info "Kept the server and its clients in $WG_CONFIG"
        warn_about_unknown_peers
    else
        die "$WG_CONFIG has no usable PrivateKey line. Repair it or move it away, then run this again"
    fi

    # Without this Docker can start first, and a container published on 10.13.13.1 then stays down.
    run mkdir -p /etc/systemd/system/wg-quick@wg0.service.d
    write_file /etc/systemd/system/wg-quick@wg0.service.d/wayhome.conf 644 <<'CONF'
# Written by Wayhome
[Unit]
Before=docker.service
CONF
    run systemctl daemon-reload
    run systemctl enable --quiet wg-quick@wg0
    run systemctl reset-failed wg-quick@wg0
    # The unit stays active when wg0 was taken down by hand, and a start then does nothing.
    if is_dry_run || ! systemctl is-active --quiet wg-quick@wg0 || ! wg show wg0 >/dev/null 2>&1; then
        run systemctl restart wg-quick@wg0 || die "WireGuard does not start. See: journalctl -u wg-quick@wg0"
    fi
    if ! is_dry_run && ! wg show wg0 >/dev/null; then
        die "wg0 is not up"
    fi
    success "WireGuard listens on port $DEFAULT_VPN_PORT"
    if ! is_dry_run && [[ ! -e /etc/sysctl.d/99-wayhome-vpn.conf ]]; then
        info "The firewall does not let VPN clients in yet. Run: sudo ./scripts/firewall-setup.sh"
    fi
}

main "$@"
