#!/bin/bash
#
# Pi Gateway - Firewall Setup
# ufw: nothing comes in except SSH and WireGuard
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

# Someone else's rule is not ours to delete, and with passwords on it must not stay unseen.
check_no_open_ssh() {
    local rules
    rules="$(ufw show added | grep -E '^ufw (allow|limit) (in )?(22|2222|ssh|OpenSSH|22/tcp|2222/tcp)( comment .*)?$' || true)"
    if [[ -n "$rules" ]]; then
        error "SSH still accepts passwords, and these rules open it to every address:"
        echo "$rules" >&2
        error "Delete each with 'sudo ufw delete <rule>', then run this again"
        return 1
    fi
}

# Whoever runs setup over SSH from a routed network would be shut out by the LAN rules.
check_sessions_stay_allowed() {
    local peer address route
    if ufw show added | grep -v "$SSH_RULE" | grep -qE ' from .* port (22|2222)( |$)'; then
        return 0
    fi
    while read -r _ _ _ peer; do
        address="${peer%:*}"
        address="${address#\[}"
        address="${address%\]}"
        address="${address%%%*}"
        route="$(ip -o route get "$address" 2>/dev/null || true)"
        if [[ "$route" == *" via "* ]]; then
            error "An SSH session comes from $address, outside the local network, and could not come back"
            error "Allow its network first, then run this again: sudo ufw allow from <network> to any port $DEFAULT_SSH_PORT proto tcp"
            return 1
        fi
    done < <(ss -Htn state established "( sport = :22 or sport = :$DEFAULT_SSH_PORT )")
}

main() {
    local login_user interface state=open

    parse_phase_arguments "$@"
    check_root || exit 1
    init_logging
    login_user="$(get_login_user)" || exit 1
    interface="$(get_default_interface)" || exit 1

    print_section "Firewall"
    run_logged ufw default deny incoming || die "ufw refused a default"
    run_logged ufw default allow outgoing || die "ufw refused a default"
    run_logged ufw default deny routed || die "ufw refused a default"

    if ! is_dry_run && is_ssh_final "$login_user"; then
        state=final
    fi
    set_ssh_rules "$state" || die "Cannot set the SSH rules"
    if [[ "$state" == "open" ]] && ! is_dry_run; then
        check_no_open_ssh || exit 1
        check_sessions_stay_allowed || exit 1
    fi

    if [[ -f "$WG_CONFIG" ]] || is_dry_run; then
        run_logged ufw allow "$DEFAULT_VPN_PORT/udp" comment "Pi Gateway WireGuard" || die "Cannot set the WireGuard rule"
        # Out only: what comes back belongs to a connection a VPN client opened.
        run_logged ufw route allow in on wg0 out on "$interface" comment "Pi Gateway VPN clients" || die "Cannot set the forwarding rule"
    fi

    run_logged ufw logging on || die "Cannot turn on logging"
    run_logged ufw --force enable || die "ufw does not start"
    run systemctl enable --quiet ufw
    if ! is_dry_run && ! LC_ALL=C ufw status | grep '^Status: active' >/dev/null; then
        die "ufw is not active"
    fi

    if [[ "$state" == "final" ]]; then
        success "The firewall is on. SSH is open on $DEFAULT_SSH_PORT, keys only"
    else
        success "The firewall is on. SSH is open to the local network and the VPN only"
    fi
}

main "$@"
