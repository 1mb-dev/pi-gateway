#!/bin/bash
#
# Pi Gateway - Backup
# Writes what a new card needs to become this gateway into one file in your home directory
#

set -euo pipefail
shopt -s nullglob

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

WORK_DIR=""
FILES=() # relative to /
KEYS=() # relative to WORK_DIR

# Setup makes the rest again: packages, firewall rules, kernel settings.
collect() { # login account
    local path user home

    for path in etc/wireguard etc/pi-gateway etc/ssh/sshd_config.d etc/ssh/ssh_host_*; do
        [[ ! -e "$path" ]] || FILES+=("$path")
    done
    for user in $({ echo "$1"; sed -n 's/^AllowUsers //p' "$SSH_DROPIN" 2>/dev/null || true; } | tr ' ' '\n' | sort -u); do
        home="$(getent passwd "$user" | cut -d: -f6 || true)"
        [[ -n "$home" ]] || continue
        for path in "${home#/}"/.ssh/authorized_keys "${home#/}"/.ssh/authorized_keys2; do
            if is_dry_run; then
                [[ ! -e "$path" ]] || KEYS+=("$path")
            else
                copy_keys "$user" "$path"
            fi
        done
    done
}

# Read by the account itself: root would follow a link the account put there to any file.
copy_keys() { # account, path
    local copy="$WORK_DIR/$2" directory limit=1000000
    directory="$(dirname "$copy")"
    runuser -u "$1" -- test -f "$2" || return 0
    mkdir -p "$directory"
    if ! runuser -u "$1" -- timeout 10 head -c $((limit + 1)) -- "$2" >"$copy" || [[ "$(stat -c %s "$copy")" -gt $limit ]]; then
        rm -f "$copy"
        warning "Cannot read /$2, or it is larger than 1 MB, so its keys are not in the backup"
        return 0
    fi
    chmod 600 "$copy"
    chmod 700 "$directory"
    chown "$1:" "$directory" "$copy"
    KEYS+=("$(dirname "$2")" "$2")
}

main() {
    local user home file

    parse_phase_arguments "$@"
    check_root || exit 1
    user="$(get_login_user)" || exit 1
    home="$(getent passwd "$user" | cut -d: -f6)"
    file="$home/pi-gateway-backup-$(date +%Y%m%d-%H%M%S).tgz"
    init_logging

    print_section "Backup"
    cd /
    if ! is_dry_run; then
        WORK_DIR="$(mktemp -d /run/pi-gateway-backup.XXXXXX)"
        trap 'rm -rf "$WORK_DIR"' EXIT
    fi
    collect "$user"
    if is_dry_run; then
        echo "[DRY-RUN] write $file with: ${FILES[*]} ${KEYS[*]-}"
        return 0
    fi
    if [[ -d /etc/wireguard ]]; then
        # The client manager takes the same lock.
        exec 9</etc/wireguard
        flock -w 30 9 || die "A VPN client change or a backup is still running"
    fi
    [[ ! -e "$file" ]] || die "$file is there already"

    # Written by the account itself: root would follow a link the account put there.
    # shellcheck disable=SC2016  # expanded by the inner shell
    if ! tar -cz --anchored --exclude=etc/pi-gateway/backups --exclude=etc/wireguard/clients/archived \
        --exclude=etc/wireguard/keys \
        --recursion "${FILES[@]}" ${KEYS[@]+--no-recursion -C "$WORK_DIR" "${KEYS[@]}"} |
        runuser -u "$user" -- bash -c 'umask 077; set -C; cat >"$1" && sync "$1"' _ "$file"; then
        runuser -u "$user" -- rm -f "$file"
        die "The backup was not written"
    fi

    success "Backup: $file"
    warning "It holds the private keys of this gateway and of its VPN clients, not encrypted. Whoever has it can join your VPN and pose as the gateway"
    echo "Copy it, on your computer: scp -P $DEFAULT_SSH_PORT $user@$(hostname -I | awk '{ print $1 }'):$file ."
    echo "Then delete it here: rm $file"
}

main "$@"
