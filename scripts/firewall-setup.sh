#!/bin/bash
#
# Wayhome - Firewall Setup
# ufw: nothing comes in except SSH and WireGuard
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

# After a move from Wi-Fi to a cable, or back, the rule for the other interface is ours to drop.
remove_old_route_rules() { # default interface
    local rule
    local -a words
    is_dry_run && return 0
    while read -r rule; do
        rule="${rule#ufw route }"
        read -ra words <<<"${rule% comment *}"
        [[ "${words[*]}" == "allow in on wg0 out on $1" ]] || run_logged ufw --force route delete "${words[@]}" ||
            die "Cannot delete the old rule: ${words[*]}"
    done < <(ufw show added | grep "comment 'Wayhome VPN clients'")
}

main() {
    local login_user interface state=open vpn=false

    # From setup.sh, which runs this before the VPN phase writes wg0.conf.
    if [[ "${1:-}" == "--vpn" ]]; then
        vpn=true
        shift
    fi
    parse_phase_arguments "$@"
    check_root || exit 1
    init_logging
    login_user="$(get_login_user)" || exit 1
    interface="$(get_default_interface)" || exit 1
    if [[ -f "$WG_CONFIG" ]]; then
        vpn=true
    fi

    print_section "Firewall"
    if [[ "$vpn" == "false" && -d "${WG_CONFIG%/*}" && ! -x "${WG_CONFIG%/*}" ]]; then
        warning "Only a run with sudo can tell whether the VPN is installed. If it is, its rules are missing below"
    fi
    # Without sudo, sshd does not say what it runs with.
    if is_ssh_final "$login_user" || { [[ $EUID -ne 0 ]] && has_final_dropin; }; then
        state=final
    fi
    # Before the first change: a check that fails must leave the owner's rules as they were.
    if [[ "$state" == "open" ]] && ! is_dry_run; then
        check_no_open_ssh || exit 1
        check_sessions_stay_allowed || exit 1
    fi

    run_logged ufw default deny incoming || die "ufw refused a default"
    run_logged ufw default deny routed || die "ufw refused a default"

    set_ssh_rules "$state" || die "Cannot set the SSH rules"

    if [[ "$vpn" == "true" ]]; then
        run_logged ufw allow "$DEFAULT_VPN_PORT/udp" comment "Wayhome WireGuard" || die "Cannot set the WireGuard rule"
        # Out only: what comes back belongs to a connection a VPN client opened.
        run_logged ufw route allow in on wg0 out on "$interface" comment "Wayhome VPN clients" || die "Cannot set the forwarding rule"
        remove_old_route_rules "$interface"
    fi

    run_logged ufw logging on || die "Cannot turn on logging"
    run_logged ufw --force enable || die "ufw does not start"
    run systemctl enable --quiet --now ufw
    if ! is_dry_run && ! LC_ALL=C ufw status | grep '^Status: active' >/dev/null; then
        die "ufw is not active"
    fi

    # Only now: without ufw, forwarding would let every neighbour through to the VPN clients. The
    # file sorts after the hardening file, so its value is the one left after a boot.
    if [[ "$vpn" == "true" ]]; then
        write_file /etc/sysctl.d/99-wayhome-vpn.conf 644 <<'CONF'
# Written by Wayhome: VPN clients reach other networks through this machine
net.ipv4.ip_forward = 1
CONF
        run_logged sysctl -p /etc/sysctl.d/99-wayhome-vpn.conf || die "Cannot turn on forwarding"
    fi

    if [[ "$state" == "final" ]]; then
        success "The firewall is on. SSH is open on $DEFAULT_SSH_PORT, keys only"
    else
        success "The firewall is on. SSH is open to the local network and the VPN"
    fi
}

main "$@"
