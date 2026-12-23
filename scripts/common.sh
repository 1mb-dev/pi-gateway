#!/bin/bash
#
# Wayhome - Common Utilities
# Paths, constants and helpers shared by setup.sh and the scripts beside this file
#

if [[ -n "${WAYHOME_COMMON_LOADED:-}" ]]; then
    return 0
fi
readonly WAYHOME_COMMON_LOADED=1

WAYHOME_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly WAYHOME_ROOT
WAYHOME_VERSION="$(cat "$WAYHOME_ROOT/VERSION" 2>/dev/null || echo unknown)"
readonly WAYHOME_VERSION

# Every path the scripts create, except those another package reads from a fixed place.
readonly WAYHOME_LOG_DIR="/var/log/wayhome"
readonly WAYHOME_LOG_FILE="$WAYHOME_LOG_DIR/setup.log"
readonly WAYHOME_CONFIG_DIR="/etc/wayhome"
readonly WAYHOME_SETUP_CONF="$WAYHOME_CONFIG_DIR/setup.conf"
readonly WAYHOME_BACKUP_DIR="/var/backups/wayhome"
readonly SSH_DROPIN="/etc/ssh/sshd_config.d/10-wayhome.conf"
readonly WG_CONFIG="/etc/wireguard/wg0.conf"
# Both hold a secret in a URL, as curl configuration: with -K the timers' curl has it in no
# process list.
readonly DUCKDNS_CONF="$WAYHOME_CONFIG_DIR/duckdns.curl"
readonly HEALTH_CONF="$WAYHOME_CONFIG_DIR/health.curl"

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
    mkdir -p "$WAYHOME_LOG_DIR"
    chown root:root "$WAYHOME_LOG_DIR"
    chmod 700 "$WAYHOME_LOG_DIR"
    LOGGING=true
    log INFO "Started $(basename "$0")"
}

log() { # level, message
    if [[ "$LOGGING" == "true" ]]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') $1: $2" >>"$WAYHOME_LOG_FILE"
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
        cat "$output" >>"$WAYHOME_LOG_FILE"
        rm -f "$output"
    else
        cat "$output" >>"$WAYHOME_LOG_FILE"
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
    copy="$WAYHOME_BACKUP_DIR/$(basename "$1").orig"
    if [[ -f "$1" && ! -e "$copy" ]]; then
        run mkdir -p "$WAYHOME_BACKUP_DIR"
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

# This project was called Pi Gateway. What it wrote under that name is not read here, so a run beside
# it would add a second set of settings, and leave SSH open to everyone by a rule it does not know.
check_no_old_install() {
    local found="" path
    for path in /etc/ssh/sshd_config.d/10-pi-gateway.conf /etc/pi-gateway /etc/sysctl.d/99-pi-gateway-hardening.conf; do
        if [[ -e "$path" ]]; then
            found="$path"
            break
        fi
    done
    # ufw keeps comments in hexadecimal. This is the earlier name, which starts each of its comments.
    if [[ -z "$found" ]] && grep -qs 'comment=50692047617465776179' /etc/ufw/user.rules /etc/ufw/user6.rules; then
        found="A rule in the firewall"
    fi
    if [[ -n "$found" ]]; then
        error "$found is from Pi Gateway, the earlier name of Wayhome. Its installs and backups are not taken over: start from a fresh system"
        return 1
    fi
}

# Every script that changes or reads a gateway calls this first, before it writes even a log.
check_start() { check_root && check_no_old_install; }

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
    [[ -f "$WAYHOME_SETUP_CONF" ]] && sed -n 's/^ENDPOINT=//p' "$WAYHOME_SETUP_CONF" | grep .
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
    store_setting ENDPOINT "$endpoint"
}

store_setting() { # name, value
    run mkdir -p "$WAYHOME_CONFIG_DIR" || return 1
    { [[ ! -f "$WAYHOME_SETUP_CONF" ]] || sed "/^$1=/d" "$WAYHOME_SETUP_CONF"; echo "$1=$2"; } |
        write_file "$WAYHOME_SETUP_CONF" 600
}

# --- DNS servers of the VPN clients -----------------------------------------------------------

# Prints the addresses for cloudflare, google or a list with commas. IPv4 only: the tunnel carries
# nothing else, so a client would get no answer from an IPv6 server.
read_dns() {
    local octet='(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])' address list=""
    local -a addresses
    case "$1" in
        cloudflare) echo "1.1.1.1, 1.0.0.1"; return 0 ;;
        google) echo "8.8.8.8, 8.8.4.4"; return 0 ;;
    esac
    if [[ "$1" =~ ^[0-9.]+(,\ ?[0-9.]+)*$ ]]; then
        IFS=', ' read -ra addresses <<<"$1"
        for address in "${addresses[@]}"; do
            # 0 and 127 are the client itself.
            [[ "$address" =~ ^$octet(\.$octet){3}$ && ! "$address" =~ ^(0|127)\. ]] || { list=""; break; }
            # A client in the same network would send the tunnel's own packets into the tunnel.
            if [[ "$address" != "10.13.13.1" && "$(ip -4 route get "$address" 2>/dev/null)" == "local "* ]]; then
                error "$address is this gateway. VPN clients reach it at 10.13.13.1: give that address"
                return 1
            fi
            list+="${list:+, }$address"
        done
    fi
    if [[ -z "$list" ]]; then
        error "The DNS server must be cloudflare, google or IPv4 addresses with commas between them"
        return 1
    fi
    echo "$list"
}

get_dns() {
    [[ -f "$WAYHOME_SETUP_CONF" ]] && sed -n 's/^DNS=//p' "$WAYHOME_SETUP_CONF" | grep .
}

set_dns() {
    local servers
    servers="$(read_dns "$1")" || return 1
    store_setting DNS "$servers" || return 1
    if [[ ", $servers," == *", 10.13.13.1,"* ]]; then
        info "Open the DNS port of this gateway to VPN clients: sudo ufw allow in on wg0 to any port 53"
    fi
}

# --- DuckDNS and the health ping --------------------------------------------------------------

# Accepts home and home.duckdns.org, prints home.
read_duckdns_name() {
    local name="${1%.duckdns.org}"
    if [[ ! "$name" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]]; then
        error "The DuckDNS name is the part before .duckdns.org: letters, digits and '-'"
        return 1
    fi
    echo "$name"
}

# On stdin. What it refuses is not printed.
read_duckdns_token() {
    local token=""
    read -r token || true
    token="${token%$'\r'}"
    if [[ ! "$token" =~ ^[A-Za-z0-9-]{8,64}$ ]]; then
        error "Not a DuckDNS token. It is on the DuckDNS page once you are logged in: letters, digits and '-'"
        return 1
    fi
    echo "$token"
}

# It goes between quotes in a curl configuration file.
check_health_url() {
    local LC_ALL=C pattern='^https?://[][A-Za-z0-9._~:/?#@!$&()*+,;=%-]+$'
    if [[ ! "$1" =~ $pattern ]]; then
        error "The health URL starts with https:// or http:// and holds no spaces or quotes"
        return 1
    fi
}

# --- SSH keys ---------------------------------------------------------------------------------

# Reads public keys on stdin and prints them one per line, or fails. What it refuses is not
# printed: it may be a private key.
read_public_keys() {
    local LC_ALL=C line keys="" bits
    local pattern='^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com) [A-Za-z0-9+/]+=*( [^[:cntrl:]]*)?$'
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

# --- SSH state and its firewall rules ---------------------------------------------------------

# sshd -T needs a whole connection to answer for. The account is the only part that matters
# where there are no Match blocks.
sshd_settings() { # user
    sshd -T -C "user=$1,host=gateway.invalid,addr=192.0.2.1,laddr=192.0.2.2,lport=$DEFAULT_SSH_PORT"
}

# Reads what sshd -T -ddd prints. A Match block can turn passwords back on for some connections,
# and sshd -T answers for one connection at a time.
count_match_blocks() {
    grep -c 'checking match for' || true
}

has_final_dropin() {
    [[ -f "$SSH_DROPIN" ]] && grep -qx 'PasswordAuthentication no' "$SSH_DROPIN" && ! grep -qx 'Port 22' "$SSH_DROPIN"
}

# A restored backup can bring finalized settings to a machine whose account has no key yet. The next
# start of sshd would shut that account out.
check_final_has_key() { # user
    local home
    if ! has_final_dropin || is_ssh_final "$1"; then
        return 0
    fi
    home="$(getent passwd "$1" | cut -d: -f6)"
    if ! grep -qsE '^[[:space:]]*(ssh-|ecdsa-|sk-)' "$home/.ssh/authorized_keys" "$home/.ssh/authorized_keys2"; then
        error "The SSH settings here take keys only, and $1 has none. Put a public key into $home/.ssh/authorized_keys first"
        return 1
    fi
}

# The same for settings that name other accounts. While sshd does not listen on their port it has
# not read them yet. Once it has, a new administrator can be added.
check_restored_ssh_settings() { # user
    local users
    users="$(sed -n 's/^AllowUsers //p' "$SSH_DROPIN" 2>/dev/null | xargs || true)"
    if [[ -n "$users" && " $users " != *" $1 "* ]] &&
        ! ss -Hltnp "( sport = :$DEFAULT_SSH_PORT )" | grep '"sshd"' >/dev/null; then
        error "The SSH settings here let in only: $users. Run setup from such an account, or delete $SSH_DROPIN first"
        return 1
    fi
    check_final_has_key "$1"
}

# True when the running daemon has the finalized settings. The file alone does not show that:
# sshd may not have read it yet.
is_ssh_final() { # user
    local settings listening
    has_final_dropin || return 1
    settings="$(sshd_settings "$1" 2>/dev/null)" || return 1
    grep -qx 'passwordauthentication no' <<<"$settings" || return 1
    grep -qx 'kbdinteractiveauthentication no' <<<"$settings" || return 1
    [[ "$(sshd -T -ddd -C "user=$1,host=gateway.invalid,addr=192.0.2.1,laddr=192.0.2.2,lport=$DEFAULT_SSH_PORT" 2>&1 | count_match_blocks)" -eq 0 ]] || return 1
    listening="$(ss -Hltnp | awk '/"sshd"/ { sub(/.*:/, "", $4); print $4 }' | sort -u)"
    [[ "$listening" == "$DEFAULT_SSH_PORT" ]]
}

readonly SSH_RULE="Wayhome SSH"

# Networks the default interface is directly on. Any neighbour can announce an IPv6 network, so
# one wider than a LAN has is not taken.
get_lan_networks() {
    local interface
    interface="$(get_default_interface)" || return 1
    ip -o -4 route show dev "$interface" scope link | awk '{ split($1, part, "/") } part[2] >= 8 { print $1 }'
    if grep -qix 'IPV6=yes' /etc/default/ufw 2>/dev/null; then
        ip -o -6 route show dev "$interface" | awk '{ split($1, part, "/") } part[2] >= 64 && $0 !~ / via / { print $1 }'
    fi
}

# Before finalize 22 and 2222 are open to the LAN, afterwards 2222 to everyone. New rules go in
# before old ones leave, so an interruption leaves too many of ours, never none.
set_ssh_rules() { # open|final
    local -a rules=("allow in on wg0 to any port $DEFAULT_SSH_PORT proto tcp") words
    local networks network port rule wanted present

    if [[ "$1" == "final" ]]; then
        rules+=("limit $DEFAULT_SSH_PORT/tcp")
    else
        networks="$(get_lan_networks)" || return 1
        if [[ -z "$networks" ]]; then
            error "No local network found on the default interface"
            return 1
        fi
        for network in $networks; do
            for port in 22 "$DEFAULT_SSH_PORT"; do
                rules+=("allow from $network to any port $port proto tcp")
            done
        done
    fi
    for rule in "${rules[@]}"; do
        read -ra words <<<"$rule"
        run_logged ufw "${words[@]}" comment "$SSH_RULE" || return 1
    done
    if is_dry_run; then
        return 0
    fi

    # The other comments are those of v1.4.0, which opened 2222 to everyone.
    present="$(ufw show added | grep -E "comment '($SSH_RULE|SSH access on custom port|SSH rate limiting)'")" || {
        error "Cannot read the firewall rules back"
        return 1
    }
    wanted="$(printf '%s\n' "${rules[@]}")"
    while read -r rule; do
        rule="${rule#ufw }"
        rule="${rule% comment *}"
        if ! grep -qxF -- "$rule" <<<"$wanted"; then
            read -ra words <<<"$rule"
            run_logged ufw --force delete "${words[@]}" || return 1
        fi
    done <<<"$present"
}

# Every port SSH can be on. sshd names one given in a ListenAddress only there.
get_ssh_ports() {
    # Gone when ssh was stopped, and sshd answers nothing without it.
    install -d -m 755 /run/sshd
    { echo 22; echo "$DEFAULT_SSH_PORT"; sshd_settings root | awk '/^port / { print $2 } /^listenaddress / { sub(/.*:/, ""); print }'; } |
        sort -u | xargs
}

# Someone else's rules that let TCP in on a port sshd has: interface, source, rule. ufw's own files
# hold what it made of each: application names, lists and ranges are already ports there.
other_ssh_rules() {
    local ports ours
    ports="$(get_ssh_ports)" || return 1
    # Comments are in hexadecimal there. The last two are those of v1.4.0.
    ours="$(for rule in "$SSH_RULE" "SSH access on custom port" "SSH rate limiting"; do
        printf '%s' "$rule" | od -An -v -tx1 | tr -d ' \n'
        echo
    done | xargs)"
    awk -v ports="$ports" -v ours="$ours" '
        BEGIN { count = split(ports, ssh, " "); split(ours, list, " "); for (i in list) own[list[i]] = 1 }
        /^### tuple ###/ { comment = ""; if (match($0, /comment=[0-9a-f]+/)) comment = substr($0, RSTART + 8, RLENGTH - 8); next }
        comment in own { next }
        !/^-A ufw6?-user-input .*-j (ACCEPT|ufw6?-user-limit-accept)( |$)/ { next }
        / -p (udp|esp|ah|gre|igmp|ipv6) / { next }
        {
            covered = 1; interface = "any"; source = "any"
            for (i = 1; i < NF; i++) {
                if ($i == "-i") interface = $(i + 1)
                if ($i == "-s") source = $(i + 1)
                if ($i ~ /^--dports?$/) {
                    covered = 0
                    n = split($(i + 1), parts, ",")
                    for (j = 1; j <= n; j++) {
                        if (split(parts[j], ends, ":") == 1) ends[2] = ends[1]
                        for (k = 1; k <= count; k++) if (ends[1] <= ssh[k] + 0 && ssh[k] + 0 <= ends[2]) covered = 1
                    }
                }
            }
            if (covered) print interface, source, $0
        }' /etc/ufw/user.rules /etc/ufw/user6.rules
}

# In a rule, eth+ stands for every interface that starts with eth.
rule_covers() { # interface of a rule, interfaces
    local interface
    [[ "$1" != "any" ]] || return 0
    for interface in $2; do
        if [[ "$interface" == "$1" ]] || [[ "$1" == *+ && "$interface" == "${1%+}"* ]]; then
            return 0
        fi
    done
    return 1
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

# Addresses with a login open over SSH, the process that holds each and the interface it comes in
# on. Before the login only root and the sshd account hold the connection.
logged_in_peers() {
    local connections ports own peer process pid uid address
    connections="$(ss -Htnp state established)" || return 1
    ports="$(get_ssh_ports)" || return 1
    while read -r _ _ own peer process; do
        # What a tunnel opens to elsewhere belongs to a process named sshd too.
        [[ " $ports " == *" ${own##*:} "* ]] || continue
        address="${peer%:*}"
        address="${address#\[}"
        address="${address%\]}"
        # shellcheck disable=SC2013  # words are what this wants
        for pid in $(grep -oE 'pid=[0-9]+' <<<"$process" | cut -d= -f2); do
            uid="$(ps -o uid= -p "$pid" | tr -d ' ')"
            if [[ -n "$uid" && "$uid" != 0 && "$uid" != "$(id -u sshd)" ]]; then
                echo "${address%%%*} $pid $(ip -o route get "${address%%%*}" 2>/dev/null | sed -n 's/.* dev \([^ ]*\).*/\1/p')"
                break
            fi
        done
    done < <(awk '/"sshd/' <<<"$connections")
}

# Whoever runs setup from a network the new rules leave out would be shut out by them.
check_sessions_stay_allowed() {
    local address pid interface name source rest allowed networks peers rules
    networks="$(get_lan_networks)" || return 1
    peers="$(logged_in_peers)" || { error "Cannot tell who is logged in over SSH"; return 1; }
    rules="$(other_ssh_rules)" || { error "Cannot tell which firewall rules open SSH"; return 1; }
    while read -r address pid interface; do
        [[ -n "$address" && "$interface" != "lo" && "$interface" != "wg0" ]] || continue
        allowed="$networks"
        while read -r name source rest; do
            if [[ -n "$name" ]] && rule_covers "$name" "$interface"; then
                allowed+=$'\n'"${source/#any/$address}"
            fi
        done <<<"$rules"
        # python3 is there: ufw is written in it.
        if ! python3 -I -c '
import ipaddress, sys
address = ipaddress.ip_address(sys.argv[1])
address = getattr(address, "ipv4_mapped", None) or address
networks = [ipaddress.ip_network(n, strict=False) for n in sys.argv[2].split()]
sys.exit(not any(address in n for n in networks if n.version == address.version))' "$address" "$allowed"; then
            error "Someone is logged in over SSH from $address, outside the local network, and could not come back"
            error "If that is you, allow your network first, then run this again: sudo ufw allow from <network> to any port $DEFAULT_SSH_PORT proto tcp"
            error "If not, end that session, then run this again: sudo kill $pid"
            return 1
        fi
    done <<<"$peers"
}
