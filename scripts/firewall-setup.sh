#!/bin/bash
#
# Pi Gateway - Firewall Setup
# ufw: nothing comes in except SSH and WireGuard
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

# The comment on the WireGuard rule tells a v1.4.0 firewall. This version replaces it, so the
# same rules added by hand later are kept.
remove_old_rules() {
    local rule
    local -a words
    if is_dry_run || ! ufw show added | grep "comment 'WireGuard VPN'" >/dev/null; then
        return 0
    fi
    while read -r rule; do
        rule="${rule#ufw }"
        rule="${rule% comment *}"
        if [[ "$rule" == "route "* ]]; then
            read -ra words <<<"route delete ${rule#route }"
        else
            read -ra words <<<"delete $rule"
        fi
        run_logged ufw --force "${words[@]}" || die "Cannot delete the old rule: $rule"
    done < <(ufw show added | grep -E "^ufw route allow in on eth0 out on wg0$|comment '(HTTP for VPN clients|HTTP for local network|DNS for VPN clients)'")
    success "Removed the rules of an earlier version that let the network into the VPN"
}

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
    done < <(ufw show added | grep "comment 'Pi Gateway VPN clients'")
}

# Every interface with a default route, not only the one in use: a Pi can be on a cable and Wi-Fi.
get_uplinks() {
    { ip -o -4 route show default && { [[ ! -e /proc/net/if_inet6 ]] || ip -o -6 route show default; }; } |
        awk '{ for (i = 1; i < NF; i++) if ($i == "dev") print $(i + 1) }' | sort -u | xargs
}

# With passwords on, a rule that opens SSH to the internet must not stay unseen. A rule for
# another interface, such as that of a second VPN, is the choice of whoever added it.
check_no_open_ssh() {
    local rules uplinks name source rule open="" limited=""
    rules="$(other_ssh_rules)" || { error "Cannot tell which firewall rules open SSH"; return 1; }
    uplinks="$(get_uplinks)" || { error "Cannot read the default routes"; return 1; }
    while read -r name source rule; do
        [[ -n "$name" ]] || continue
        if ! rule_covers "$name" "$uplinks"; then
            limited+="$name "
        elif [[ "$source" == "any" ]] || { [[ "$source" == *:*/* ]] && ((${source##*/} < 32)); } ||
            { [[ "$source" != *:* && "$source" == */* ]] && ((${source##*/} < 8)); }; then
            open+="$rule"$'\n'
        fi
    done <<<"$rules"
    if [[ -n "$open" ]]; then
        error "SSH still accepts passwords, and these rules open it to every address:"
        printf '%s' "$open" >&2
        error "Find each in 'sudo ufw show added', delete it with 'sudo ufw delete <rule>', then run this again"
        return 1
    fi
    if [[ -n "$limited" ]]; then
        warning "Rules of your own also open SSH, passwords included, on: $(tr ' ' '\n' <<<"$limited" | sort -u | xargs)"
    fi
}

main() {
    local login_user interface state=open

    parse_phase_arguments "$@"
    check_root || exit 1
    init_logging
    login_user="$(get_login_user)" || exit 1
    interface="$(get_default_interface)" || exit 1

    print_section "Firewall"
    if is_ssh_final "$login_user"; then
        state=final
    fi
    # Before the first change: a check that fails must leave the owner's rules as they were.
    if [[ "$state" == "open" ]] && ! is_dry_run; then
        check_no_open_ssh || exit 1
        check_sessions_stay_allowed || exit 1
    fi

    run_logged ufw default deny incoming || die "ufw refused a default"
    run_logged ufw default allow outgoing || die "ufw refused a default"
    run_logged ufw default deny routed || die "ufw refused a default"

    set_ssh_rules "$state" || die "Cannot set the SSH rules"

    remove_old_rules
    if [[ -f "$WG_CONFIG" ]] || is_dry_run; then
        run_logged ufw allow "$DEFAULT_VPN_PORT/udp" comment "Pi Gateway WireGuard" || die "Cannot set the WireGuard rule"
        # Out only: what comes back belongs to a connection a VPN client opened.
        run_logged ufw route allow in on wg0 out on "$interface" comment "Pi Gateway VPN clients" || die "Cannot set the forwarding rule"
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
    if [[ -f "$WG_CONFIG" ]] || is_dry_run; then
        write_file /etc/sysctl.d/99-pi-gateway-vpn.conf 644 <<'CONF'
# Written by Pi Gateway: VPN clients reach other networks through this machine
net.ipv4.ip_forward = 1
CONF
        run_logged sysctl -p /etc/sysctl.d/99-pi-gateway-vpn.conf || die "Cannot turn on forwarding"
    fi

    if [[ "$state" == "final" ]]; then
        success "The firewall is on. SSH is open on $DEFAULT_SSH_PORT, keys only"
    else
        success "The firewall is on. SSH is open to the local network and the VPN"
    fi
}

main "$@"
