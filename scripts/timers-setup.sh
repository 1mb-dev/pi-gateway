#!/bin/bash
#
# Pi Gateway - Timers
# DuckDNS updates and the health ping. Each runs only once it is configured
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

DUCKDNS_NAME=""
export -n DUCKDNS_TOKEN=""
HEALTH_URL=""

show_help() {
    cat <<HELP
Usage: sudo $(basename "$0") [options]

  --duckdns NAME              Keep NAME.duckdns.org pointed at this network. Asks for the token
  --duckdns-token-file FILE   Read the token from FILE
  --health-url URL            Request URL every 15 minutes while the gateway is well
  -d, --dry-run               Print the changes, make none

To end one, delete $DUCKDNS_CONF or $HEALTH_CONF and run this again.
HELP
}

parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --duckdns)
                DUCKDNS_NAME="$(read_duckdns_name "${2:-}")" || exit 1
                shift
                ;;
            --duckdns-token-file)
                [[ -r "${2:-}" ]] || die "Cannot read the token file '${2:-}'"
                DUCKDNS_TOKEN="$(read_duckdns_token <"$2")" || exit 1
                shift
                ;;
            --health-url)
                HEALTH_URL="${2:-}"
                check_health_url "$HEALTH_URL" || exit 1
                shift
                ;;
            -d | --dry-run) DRY_RUN=true ;;
            -h | --help) show_help; exit 0 ;;
            *) die "Unknown option: $1" ;;
        esac
        shift
    done
    if [[ -n "$DUCKDNS_TOKEN" && -z "$DUCKDNS_NAME" ]]; then
        die "--duckdns-token-file needs --duckdns"
    fi
    if [[ -n "$DUCKDNS_NAME" && -z "$DUCKDNS_TOKEN" ]]; then
        [[ -t 0 ]] || die "--duckdns needs --duckdns-token-file, or a terminal to ask for the token"
        read -r -s -p "DuckDNS token (not shown): " DUCKDNS_TOKEN
        echo
        DUCKDNS_TOKEN="$(read_duckdns_token <<<"$DUCKDNS_TOKEN")" || exit 1
    fi
}

install_timer() { # name, script, minutes, description
    local unit="pi-gateway-$1"

    # Root's timer must not run a file that the login account can change.
    write_file "/usr/local/sbin/$unit" 755 <"$SCRIPT_DIR/$2"
    write_file "/etc/systemd/system/$unit.service" 644 <<CONF
# Written by Pi Gateway
[Unit]
Description=$4
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/$unit
CONF
    write_file "/etc/systemd/system/$unit.timer" 644 <<CONF
# Written by Pi Gateway
[Unit]
Description=$4

[Timer]
OnBootSec=1min
OnCalendar=*:0/$3
RandomizedDelaySec=30

[Install]
WantedBy=timers.target
CONF
    run systemctl daemon-reload
    run systemctl enable --quiet --now "$unit.timer"
}

remove_timer() { # name
    local unit="pi-gateway-$1"
    [[ -e "/etc/systemd/system/$unit.timer" ]] || return 0
    run systemctl disable --quiet --now "$unit.timer"
    run rm -f "/etc/systemd/system/$unit.timer" "/etc/systemd/system/$unit.service" "/usr/local/sbin/$unit"
    run systemctl daemon-reload
    run systemctl reset-failed "$unit.service" 2>/dev/null || true
}

setup_duckdns() {
    local previous endpoint
    if [[ -n "$DUCKDNS_NAME" ]]; then
        previous="$(sed -n 's/.*domains=\([^&]*\)&.*/\1/p' "$DUCKDNS_CONF" 2>/dev/null || true)"
        endpoint="$(get_endpoint || true)"
        # The previous name is not updated any more.
        if [[ -z "$endpoint" || "$endpoint" == "$previous.duckdns.org" ]]; then
            set_endpoint "$DUCKDNS_NAME.duckdns.org" || exit 1
            success "New VPN clients will connect to $DUCKDNS_NAME.duckdns.org"
        elif [[ "$endpoint" != "$DUCKDNS_NAME.duckdns.org" ]]; then
            info "New VPN clients still connect to $endpoint. To change that: sudo ./scripts/vpn-client-manager.sh endpoint $DUCKDNS_NAME.duckdns.org"
        fi
        # After the endpoint: it holds the previous name, which a run that was cut off needs again.
        write_file "$DUCKDNS_CONF" 600 <<<"url = \"https://www.duckdns.org/update?domains=$DUCKDNS_NAME&token=$DUCKDNS_TOKEN&ip=\""
    elif [[ ! -s "$DUCKDNS_CONF" ]]; then
        remove_timer duckdns
        info "DuckDNS: not configured"
        return 0
    fi
    install_timer duckdns duckdns-update.sh 5 "Pi Gateway DuckDNS update"
    if run /usr/local/sbin/pi-gateway-duckdns; then
        run systemctl reset-failed pi-gateway-duckdns.service 2>/dev/null || true
        success "DuckDNS is updated every 5 minutes"
    else
        warning "DuckDNS did not take the update. It is tried again every 5 minutes. A wrong name or token stays wrong: run this again with --duckdns before you add VPN clients"
    fi
}

setup_health() {
    if [[ -n "$HEALTH_URL" ]]; then
        write_file "$HEALTH_CONF" 600 <<<"url = \"$HEALTH_URL\""
    elif [[ ! -s "$HEALTH_CONF" ]]; then
        remove_timer health
        info "Health ping: not configured"
        return 0
    fi
    install_timer health health-ping.sh 15 "Pi Gateway health ping"
    if run /usr/local/sbin/pi-gateway-health; then
        run systemctl reset-failed pi-gateway-health.service 2>/dev/null || true
        success "The health URL is requested every 15 minutes while the gateway is well"
    else
        warning "The health ping was not sent, for the reason above. It is tried again every 15 minutes"
    fi
}

main() {
    parse_arguments "$@"
    check_root || exit 1
    init_logging

    print_section "Timers"
    run mkdir -p "$PI_GATEWAY_CONFIG_DIR"
    setup_duckdns
    setup_health
}

main "$@"
