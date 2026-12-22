#!/bin/bash
#
# Pi Gateway - Common Utilities
# Paths, constants and helpers shared by setup.sh and the scripts beside this file
#

if [[ -n "${PI_GATEWAY_COMMON_LOADED:-}" ]]; then
    return 0
fi
readonly PI_GATEWAY_COMMON_LOADED=1

PI_GATEWAY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly PI_GATEWAY_ROOT
PI_GATEWAY_VERSION="$(cat "$PI_GATEWAY_ROOT/VERSION" 2>/dev/null || echo unknown)"
readonly PI_GATEWAY_VERSION

# Every path the scripts create, except those another package reads from a fixed place.
readonly PI_GATEWAY_LOG_DIR="/var/log/pi-gateway"
readonly PI_GATEWAY_LOG_FILE="$PI_GATEWAY_LOG_DIR/setup.log"
readonly PI_GATEWAY_CONFIG_DIR="/etc/pi-gateway"
readonly PI_GATEWAY_SETUP_CONF="$PI_GATEWAY_CONFIG_DIR/setup.conf"
readonly PI_GATEWAY_BACKUP_DIR="/var/backups/pi-gateway"
readonly SSH_DROPIN="/etc/ssh/sshd_config.d/10-pi-gateway.conf"
readonly WG_CONFIG="/etc/wireguard/wg0.conf"

readonly DEFAULT_SSH_PORT=2222
readonly DEFAULT_VPN_PORT=51820

DRY_RUN="${DRY_RUN:-false}"

is_dry_run() {
    [[ "$DRY_RUN" == "true" ]]
}

# --- output and log ---------------------------------------------------------------------------

LOGGING=false

# Root only: the log holds what apt and sshd print.
init_logging() {
    if is_dry_run || [[ $EUID -ne 0 ]]; then
        return 0
    fi
    mkdir -p "$PI_GATEWAY_LOG_DIR"
    chmod 700 "$PI_GATEWAY_LOG_DIR"
    LOGGING=true
    log INFO "Started $(basename "$0")"
}

log() { # level, message
    if [[ "$LOGGING" == "true" ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') $1: $2" >>"$PI_GATEWAY_LOG_FILE"
    fi
}

success() { echo "[OK] $1"; log OK "$1"; }
info() { echo "[INFO] $1"; log INFO "$1"; }
warning() { echo "[WARNING] $1"; log WARNING "$1"; }
error() { echo "[ERROR] $1" >&2; log ERROR "$1"; }
die() { error "$1"; exit 1; }
print_section() { echo; echo "--- $1 ---"; }

# --- changes to the system --------------------------------------------------------------------

# Every change goes through run or write_file, so that a dry run makes none.
run() {
    if is_dry_run; then
        echo "[DRY-RUN] $*"
    else
        "$@"
    fi
}

# Output to the log; on failure its end goes to the terminal too.
run_logged() {
    local output
    if is_dry_run; then
        echo "[DRY-RUN] $*"
        return 0
    fi
    output="$(mktemp)"
    if "$@" >"$output" 2>&1; then
        cat "$output" >>"$PI_GATEWAY_LOG_FILE"
        rm -f "$output"
    else
        cat "$output" >>"$PI_GATEWAY_LOG_FILE"
        tail -n 15 "$output" >&2
        rm -f "$output"
        return 1
    fi
}

# Replace a file with what is on stdin, in one step: a reader sees the old file or the new one.
write_file() { # path, mode
    local path="$1" mode="$2" temp
    if is_dry_run; then
        cat >/dev/null
        echo "[DRY-RUN] write $path"
        return 0
    fi
    temp="$(mktemp "$path.XXXXXX")" || return 1
    if ! { cat >"$temp" && chmod "$mode" "$temp" && sync "$temp" && mv "$temp" "$path" && sync "$(dirname "$path")"; }; then
        rm -f "$temp"
        return 1
    fi
}

# Keeps the first copy only: a rerun would replace the original with our own version.
backup_file() {
    local copy
    copy="$PI_GATEWAY_BACKUP_DIR/$(basename "$1").orig"
    if [[ -f "$1" && ! -e "$copy" ]]; then
        run mkdir -p "$PI_GATEWAY_BACKUP_DIR"
        run cp -p "$1" "$copy"
    fi
}

# Phase scripts take only --dry-run unless they parse more themselves.
parse_phase_arguments() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -d | --dry-run) DRY_RUN=true ;;
            *) die "Unknown option: $1" ;;
        esac
        shift
    done
}

check_root() {
    if [[ $EUID -ne 0 ]] && ! is_dry_run; then
        error "Run this with sudo"
        return 1
    fi
}

# --- facts about the machine ------------------------------------------------------------------

# The login account setup was started from. Root is not one: SSH refuses it after setup.
get_login_user() {
    if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != "root" ]]; then
        echo "$SUDO_USER"
    elif [[ $EUID -ne 0 ]]; then
        id -un
    else
        error "Run this with sudo from the account you log in with, not as root"
        return 1
    fi
}

get_default_interface() {
    local interface
    interface="$(ip -o route show default | awk '{ for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit } }')"
    if [[ -z "$interface" ]]; then
        error "No default route, so the network interface is unknown"
        return 1
    fi
    echo "$interface"
}

# --- VPN endpoint -----------------------------------------------------------------------------

# The name or address VPN clients connect to. Nothing here guesses it.
get_endpoint() {
    [[ -f "$PI_GATEWAY_SETUP_CONF" ]] && sed -n 's/^ENDPOINT=//p' "$PI_GATEWAY_SETUP_CONF"
}

readonly IPV6_PATTERN='^[0-9A-Fa-f:]*:[0-9A-Fa-f:.]*$'

check_endpoint() {
    local name='^[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?$'
    if [[ ! "$1" =~ $name && ! "$1" =~ $IPV6_PATTERN ]]; then
        error "The endpoint must be a host name or an IP address, without a port"
        return 1
    fi
}

set_endpoint() {
    local endpoint="$1"
    check_endpoint "$endpoint" || return 1
    if [[ "$endpoint" =~ $IPV6_PATTERN ]]; then
        endpoint="[$endpoint]"
    fi
    run mkdir -p "$PI_GATEWAY_CONFIG_DIR" || return 1
    { [[ ! -f "$PI_GATEWAY_SETUP_CONF" ]] || sed '/^ENDPOINT=/d' "$PI_GATEWAY_SETUP_CONF"; echo "ENDPOINT=$endpoint"; } |
        write_file "$PI_GATEWAY_SETUP_CONF" 600
}

# --- SSH keys ---------------------------------------------------------------------------------

# Reads public keys on stdin and prints them one per line, or fails. What it refuses is not
# printed: it may be a private key.
read_public_keys() {
    local LC_ALL=C line keys="" bits
    local pattern='^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com) [A-Za-z0-9+/]+=*( [[:print:]]*)?$'
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        if [[ -z "${line// /}" || "$line" == \#* ]]; then
            continue
        fi
        if [[ ! "$line" =~ $pattern ]] || ! bits="$(ssh-keygen -l -f - <<<"$line" 2>/dev/null)"; then
            error "Not an SSH public key. Pass the .pub file, without options before the key"
            return 1
        fi
        if [[ "$line" == ssh-rsa* && "${bits%% *}" -lt 2048 ]]; then
            error "RSA keys need 2048 bits or more"
            return 1
        fi
        keys+="$line"$'\n'
    done
    if [[ -z "$keys" ]]; then
        error "No SSH public key found"
        return 1
    fi
    printf '%s' "$keys"
}

