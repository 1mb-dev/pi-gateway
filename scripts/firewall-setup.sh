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

# Rules without a source that let TCP in on 22 or 2222. These files hold what ufw made of each
# rule: application names, lists and ranges are already ports there.
open_ssh_rules() {
    awk -v ssh="$DEFAULT_SSH_PORT" '
        !/^-A ufw6?-user-input .*-j (ACCEPT|ufw6?-user-limit-accept)( |$)/ { next }
        / -i wg0 / || / -p (udp|esp|ah|gre|igmp|ipv6) / { next }
        / -s / && !/ -s (0\.0\.0\.0|::)\/0 / { next }
        {
            covered = 1
            for (i = 1; i < NF; i++) if ($i ~ /^--dports?$/) {
                covered = 0
                n = split($(i + 1), parts, ",")
                for (j = 1; j <= n; j++) {
                    if (split(parts[j], ends, ":") == 1) ends[2] = ends[1]
                    if ((ends[1] <= 22 && 22 <= ends[2]) || (ends[1] <= ssh + 0 && ssh + 0 <= ends[2])) covered = 1
                }
            }
            if (covered) print
        }' /etc/ufw/user.rules /etc/ufw/user6.rules
}

# Someone else's rule is not ours to delete, and with passwords on it must not stay unseen.
check_no_open_ssh() {
    local rules
    rules="$(open_ssh_rules)" || return 1
    if [[ -n "$rules" ]]; then
        error "SSH still accepts passwords, and these rules open it to every address:"
        echo "$rules" >&2
        error "Find each in 'sudo ufw show added', delete it with 'sudo ufw delete <rule>', then run this again"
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

    remove_old_rules
    if [[ -f "$WG_CONFIG" ]] || is_dry_run; then
        run_logged ufw allow "$DEFAULT_VPN_PORT/udp" comment "Pi Gateway WireGuard" || die "Cannot set the WireGuard rule"
        # Out only: what comes back belongs to a connection a VPN client opened.
        run_logged ufw route allow in on wg0 out on "$interface" comment "Pi Gateway VPN clients" || die "Cannot set the forwarding rule"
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
        success "The firewall is on. SSH is open to the local network and the VPN only"
    fi
}

main "$@"
