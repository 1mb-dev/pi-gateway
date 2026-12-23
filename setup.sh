#!/bin/bash
#
# Pi Gateway - Setup Script
# Runs the phases in order and stops at the first that fails. Safe to run again.
#

# Associative arrays and safe empty arrays under set -u
if [[ ${BASH_VERSINFO[0]} -lt 5 ]]; then
    echo "[ERROR] Bash 5 or later is needed. This is $BASH_VERSION" >&2
    exit 1
fi

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/scripts/common.sh"

readonly PHASES=(requirements dependencies hardening ssh vpn firewall)

declare -A PHASE_SCRIPTS=(
    [requirements]="check-requirements.sh"
    [dependencies]="install-dependencies.sh"
    [hardening]="system-hardening.sh"
    [ssh]="ssh-setup.sh"
    [vpn]="vpn-setup.sh"
    [firewall]="firewall-setup.sh"
    [timers]="timers-setup.sh"
)

declare -A PHASE_NAMES=(
    [requirements]="System Requirements"
    [dependencies]="Dependencies"
    [hardening]="System Hardening"
    [ssh]="SSH Setup"
    [vpn]="VPN Setup"
    [firewall]="Firewall"
    [timers]="Timers"
)

INTERACTIVE=true
SELECTED=("${PHASES[@]}")
SSH_KEYS=""
ENDPOINT=""
DNS=""
DUCKDNS_NAME=""
export -n DUCKDNS_TOKEN="" # a variable of that name can come with the environment
HEALTH_URL=""

show_help() {
    cat <<HELP
Pi Gateway Setup - SSH, WireGuard and firewall for a gateway at home

Usage: sudo $(basename "$0") [options]

  --ssh-key-file FILE        Let the public keys in FILE log in
  --ssh-key 'KEY'            The same, for one key given as text
  --endpoint HOST            Name or address VPN clients connect to
  --dns SERVER               DNS server for VPN clients: cloudflare, google or
                             IPv4 addresses with commas between them
  --duckdns NAME             Keep NAME.duckdns.org pointed at this network
  --duckdns-token-file FILE  The DuckDNS token
  --health-url URL           Request URL every 15 minutes while the gateway is well
  -n, --non-interactive      Install everything, ask nothing
  -d, --dry-run              Print the changes, make none
  -h, --help                 Show this help
HELP
}

parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --ssh-key-file)
                [[ -r "${2:-}" ]] || die "Cannot read the key file '${2:-}'"
                SSH_KEYS="$(read_public_keys <"$2")" || exit 1
                shift
                ;;
            --ssh-key)
                SSH_KEYS="$(read_public_keys <<<"${2:-}")" || exit 1
                shift
                ;;
            --endpoint)
                ENDPOINT="${2:-}"
                check_endpoint "$ENDPOINT" || exit 1
                shift
                ;;
            --dns)
                DNS="$(read_dns "${2:-}")" || exit 1
                shift
                ;;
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
            -n | --non-interactive) INTERACTIVE=false ;;
            -d | --dry-run) DRY_RUN=true ;;
            -h | --help) show_help; exit 0 ;;
            *)
                error "Unknown option: $1"
                show_help
                exit 1
                ;;
        esac
        shift
    done
    if [[ -n "$DUCKDNS_NAME" && -z "$DUCKDNS_TOKEN" ]] || [[ -z "$DUCKDNS_NAME" && -n "$DUCKDNS_TOKEN" ]]; then
        die "--duckdns and --duckdns-token-file go together"
    fi
}

no_answer() { die "There is nobody to answer. Run setup in a terminal, or with --non-interactive"; }

ask() { # question; true unless the answer is no
    local answer
    read -r -p "$1 [Y/n]: " answer || no_answer
    [[ ! "$answer" =~ ^[Nn] ]]
}

ask_everything() {
    local answer

    SELECTED=(requirements dependencies hardening ssh)
    if ask "Install the WireGuard VPN and the firewall it needs?"; then
        SELECTED+=(vpn firewall)
        if [[ -z "$ENDPOINT$DUCKDNS_NAME" ]] && ! get_endpoint >/dev/null; then
            read -r -p "Name or address VPN clients connect to (empty to set it later): " ENDPOINT || no_answer
            [[ -z "$ENDPOINT" ]] || check_endpoint "$ENDPOINT" || exit 1
        fi
        if [[ -z "$DNS" ]] && ! get_dns >/dev/null; then
            echo "The DNS server sees the name of every site a VPN client looks up."
            read -r -p "DNS server for VPN clients: cloudflare, google or an IPv4 address [cloudflare]: " answer || no_answer
            DNS="$(read_dns "${answer:-cloudflare}")" || exit 1
        fi
    elif ask "Install the firewall?"; then
        SELECTED+=(firewall)
    fi
    if [[ -z "$SSH_KEYS" ]]; then
        read -r -p "SSH public key of the computer you log in from (empty to skip): " answer || no_answer
        if [[ -n "$answer" ]]; then
            SSH_KEYS="$(read_public_keys <<<"$answer")" || exit 1
        fi
    fi
    if ! ask "Install now?"; then
        info "Nothing was changed"
        exit 0
    fi
}

is_selected() { [[ " ${SELECTED[*]} " == *" $1 "* ]]; }

run_phases() {
    local phase number=0
    local -a arguments

    # Only for who asked for it, now or in an earlier run.
    if [[ -n "$DUCKDNS_NAME$HEALTH_URL" || -e "$DUCKDNS_CONF" || -e "$HEALTH_CONF" ]]; then
        SELECTED+=(timers)
    fi

    for phase in "${SELECTED[@]}"; do
        number=$((number + 1))
        echo
        echo "[$number/${#SELECTED[@]}] ${PHASE_NAMES[$phase]}"

        arguments=()
        if [[ "$phase" == "ssh" && -n "$SSH_KEYS" ]]; then
            arguments=(--ssh-key "$SSH_KEYS")
        elif [[ "$phase" == "vpn" ]]; then
            [[ -z "$ENDPOINT" ]] || arguments+=(--endpoint "$ENDPOINT")
            [[ -z "$DNS" ]] || arguments+=(--dns "$DNS")
        elif [[ "$phase" == "timers" ]]; then
            [[ -z "$HEALTH_URL" ]] || arguments+=(--health-url "$HEALTH_URL")
            # The token goes in on stdin: arguments are in the process list.
            [[ -z "$DUCKDNS_NAME" ]] || arguments+=(--duckdns "$DUCKDNS_NAME" --duckdns-token-file /dev/stdin)
        fi
        # Later phases rely on this one, so there is no way to go on without it.
        # The token goes to the timers phase only: package scripts run in others. Their output is in
        # the log, so nobody would see one ask.
        if [[ "$phase" == "timers" ]]; then
            "$SCRIPT_DIR/scripts/${PHASE_SCRIPTS[$phase]}" ${arguments[@]+"${arguments[@]}"} <<<"$DUCKDNS_TOKEN"
        else
            "$SCRIPT_DIR/scripts/${PHASE_SCRIPTS[$phase]}" ${arguments[@]+"${arguments[@]}"} </dev/null
        fi ||
            die "Setup stopped: ${PHASE_NAMES[$phase]} failed. Fix the error above and run setup again"
    done
}

show_next_steps() {
    local user address number=1
    user="$(get_login_user)"
    address="$(hostname -I | awk '{ print $1 }')"

    print_section "Next steps"
    if ! is_ssh_final "$user"; then
        echo "$number. From your computer, log in with your key and stay logged in:"
        echo "     ssh -p $DEFAULT_SSH_PORT $user@$address"
        echo "   Then, on this machine: sudo ./scripts/ssh-setup.sh --finalize"
        number=$((number + 1))
    fi
    echo "$number. In the router, reserve the Pi's current address (DHCP reservation) before forwarding ports. A changed address breaks the forward."
    number=$((number + 1))
    if is_selected vpn; then
        echo "$number. In the router, forward UDP port $DEFAULT_VPN_PORT to $address"
        number=$((number + 1))
        if ! get_endpoint >/dev/null; then
            echo "$number. Set the name or address VPN clients connect to: sudo ./scripts/vpn-client-manager.sh endpoint <host>"
            number=$((number + 1))
        fi
        echo "$number. Add a VPN client: sudo ./scripts/vpn-client-manager.sh add <name>"
        number=$((number + 1))
    fi
    echo "$number. Restart once, so that updated software runs: sudo reboot"

    if ! is_ssh_final "$user"; then
        echo
        warning "SSH is not finalized: password login stays on for the local network until you run ssh-setup.sh --finalize"
        if ! is_selected firewall && ! LC_ALL=C ufw status 2>/dev/null | grep '^Status: active' >/dev/null; then
            warning "The firewall was not installed, so SSH is open to every address that reaches this machine"
        fi
    fi
}

main() {
    parse_arguments "$@"
    export DRY_RUN
    check_root || exit 1
    get_login_user >/dev/null || exit 1

    echo "Pi Gateway $PI_GATEWAY_VERSION"
    if is_dry_run; then
        warning "Dry run: nothing will be changed"
    fi
    if [[ "$INTERACTIVE" == "true" ]]; then
        ask_everything
    fi
    # The packages phase can restart sshd, so the SSH phase would find out too late, and add a key
    # given as an option too late.
    if ! is_dry_run; then
        check_restored_ssh_settings "$(get_login_user)" || exit 1
    fi

    run_phases
    echo
    if is_dry_run; then
        success "Dry run finished"
    else
        success "Setup finished"
        show_next_steps
    fi
}

main "$@"
