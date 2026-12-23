#!/bin/bash
#
# Wayhome VPN Client Manager
# Adds, removes and lists WireGuard clients
#

set -euo pipefail
umask 077

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

readonly SERVER_CONFIG="$WG_CONFIG"
readonly CLIENT_DIR="/etc/wireguard/clients"
readonly VPN_PREFIX="10.13.13"

check_requirements() {
    check_root || exit 1

    if ! command -v wg >/dev/null 2>&1; then
        error "WireGuard is not installed"
        exit 1
    fi
    if [[ ! -s "$SERVER_CONFIG" ]]; then
        error "No WireGuard server configuration at $SERVER_CONFIG. Run setup first"
        exit 1
    fi

    init_logging
    mkdir -p "$CLIENT_DIR"
    # The directory is the lock: root owns it, so no other account can hold or replace it.
    exec 9</etc/wireguard
    flock -w 30 9 || die "Another client change is still running"
}

# The name becomes a file name and a line in wg0.conf.
check_name() {
    if [[ ! "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ ]]; then
        error "A client name starts with a letter or a digit and holds only letters, digits, '.', '_' and '-'"
        exit 1
    fi
}

value() { # key, file
    awk -v key="$1" '$1 == key && $2 == "=" { print $3; exit }' "$2"
}

public_key() { # file holding a PrivateKey line
    value PrivateKey "$1" | wg pubkey
}

next_ip() {
    local used i
    used="$(cat "$SERVER_CONFIG" "$CLIENT_DIR"/*.conf 2>/dev/null | grep -oE "$VPN_PREFIX\.[0-9]+" || true)"
    for i in {2..254}; do
        if ! grep -qx "$VPN_PREFIX\.$i" <<<"$used"; then
            echo "$VPN_PREFIX.$i"
            return 0
        fi
    done
    return 1
}

# syncconf leaves the sessions of unchanged peers alone; a service restart drops them.
apply_config() {
    if ip link show wg0 >/dev/null 2>&1; then
        wg syncconf wg0 <(wg-quick strip wg0)
    else
        warning "wg0 is not up. The change applies when it starts: sudo systemctl restart wg-quick@wg0"
    fi
}

add_client() {
    local name="$1" file="$CLIENT_DIR/$1.conf"
    local endpoint dns ip private_key server_key client_key config

    if [[ -e "$file" ]]; then
        error "Client '$name' already exists"
        return 1
    fi
    endpoint="$(get_endpoint || true)"
    if [[ -z "$endpoint" ]]; then
        error "No endpoint is stored. Set the name or address clients connect to: sudo $0 endpoint <host>"
        return 1
    fi
    dns="$(get_dns || read_dns cloudflare)"
    if ! ip="$(next_ip)"; then
        error "No free address in $VPN_PREFIX.0/24"
        return 1
    fi
    server_key="$(public_key "$SERVER_CONFIG")"
    private_key="$(wg genkey)"
    client_key="$(wg pubkey <<<"$private_key")"

    # The DNS servers are named on their own: the network a client is in can have the same addresses.
    write_file "$file" 600 <<CLIENT
[Interface]
PrivateKey = $private_key
Address = $ip/32
DNS = $dns

[Peer]
PublicKey = $server_key
Endpoint = $endpoint:$DEFAULT_VPN_PORT
AllowedIPs = 0.0.0.0/0, ::/0, ${dns//,//32,}/32
PersistentKeepalive = 25
CLIENT
    # Read first: a read that fails halfway must not become the new file.
    if ! config="$(cat "$SERVER_CONFIG")" ||
        ! printf '%s\n\n# Client: %s\n[Peer]\nPublicKey = %s\nAllowedIPs = %s/32\n' "$config" "$name" "$client_key" "$ip" |
        write_file "$SERVER_CONFIG" 600; then
        rm -f "$file"
        error "Cannot write $SERVER_CONFIG. Client '$name' was not added"
        return 1
    fi
    apply_config

    success "Added client '$name' ($ip)"
    info "Configuration: $file"
    if command -v qrencode >/dev/null 2>&1; then
        qrencode -t ansiutf8 <"$file"
    fi
}

# Prints wg0.conf without the peer that has this key. A section owns the comments above it; of
# those, only the client's own marker goes with it.
without_peer() { # public key, name
    awk -v key="$1" -v marker="# Client: $2" '
        function flush(    i, line, lines) {
            if (!drop) {
                printf "%s", section
            } else {
                lines = split(comments, line, "\n")
                for (i = 1; i < lines; i++)
                    if (line[i] != "" && line[i] != marker) print line[i]
            }
            section = ""; drop = 0
        }
        /^[[:space:]]*(#|$)/ { pending = pending $0 "\n"; next }
        /^[[:space:]]*\[/ { flush(); comments = pending; peer = tolower($0) ~ /\[peer\]/ }
        {
            section = section pending $0 "\n"; pending = ""
            line_key = $0; sub(/^[^=]*=[[:space:]]*/, "", line_key); sub(/[[:space:]]*(#.*)?$/, "", line_key)
            if (peer && tolower($0) ~ /^[[:space:]]*publickey[[:space:]]*=/ && line_key == key) drop = 1
        }
        END { flush(); printf "%s", pending }
    ' "$SERVER_CONFIG"
}

peer_keys() {
    sed -nE 's/^[[:space:]]*[Pp][Uu][Bb][Ll][Ii][Cc][Kk][Ee][Yy][[:space:]]*=[[:space:]]*([^[:space:]#]+).*/\1/p' "$SERVER_CONFIG"
}

# True unless wg0.conf has no peer marked as this client's, every IPv4 address in it is a single
# one, and none is this client's.
may_have_peer() { # client file, name
    local address
    ! grep -qxE "# Client: ${2//./\\.}[[:space:]]*" "$SERVER_CONFIG" || return 0
    address="$(value Address "$1")"
    address="${address%/32}"
    [[ "$address" =~ ^[0-9]+(\.[0-9]+){3}$ ]] || return 0
    peer_addresses | grep -F . | sed 's|/32$||' | grep -E "/|^${address//./\\.}$" >/dev/null
}

peer_addresses() {
    sed -nE 's/^[[:space:]]*[Aa][Ll][Ll][Oo][Ww][Ee][Dd][Ii][Pp][Ss][[:space:]]*=([^#]*).*/\1/p' "$SERVER_CONFIG" | tr -d ' \t\r' | tr ',' '\n'
}

remove_client() {
    local name="$1" file="$CLIENT_DIR/$1.conf" key config result="Its access has ended"

    if [[ ! -f "$file" ]]; then
        error "Client '$name' not found"
        return 1
    fi
    if ! key="$(public_key "$file")" || [[ -z "$key" ]]; then
        error "No usable PrivateKey in $file, so its peer cannot be told apart. Remove the peer from $SERVER_CONFIG by hand"
        return 1
    fi

    # With no peer left at all, as after a new server file, there is only the client's file to remove.
    if ! peer_keys | grep -xF "$key" >/dev/null; then
        if may_have_peer "$file" "$name"; then
            error "No peer in $SERVER_CONFIG has the key of '$name', so nothing was removed. Its access may be under another key: look for a peer that covers $(value Address "$file") and remove it by hand. If there is none, move $file away"
            return 1
        fi
        result="It had no peer in $SERVER_CONFIG"
    fi

    if ! config="$(without_peer "$key" "$name")" || ! write_file "$SERVER_CONFIG" 600 <<<"$config"; then
        error "Cannot write $SERVER_CONFIG. Client '$name' was not removed"
        return 1
    fi
    apply_config
    if { cat "$SERVER_CONFIG"; wg show wg0 peers 2>/dev/null || true; } | grep -F "$key" >/dev/null; then
        error "Client '$name' still has access"
        return 1
    fi

    rm -f "$file"
    success "Removed client '$name'. $result"
}

list_clients() {
    local file name key known="" clients=0

    for file in "$CLIENT_DIR"/*.conf; do
        [[ -f "$file" ]] || continue
        name="$(basename "$file" .conf)"
        clients=$((clients + 1))
        if ! key="$(public_key "$file" 2>/dev/null)"; then
            warning "No usable PrivateKey in $file"
            continue
        fi
        known+="$key "
        echo "$name $(value Address "$file")"
    done
    if [[ $clients -eq 0 ]]; then
        info "No clients"
    fi
    while read -r key; do
        [[ " $known" == *" $key "* ]] || warning "Peer $key has access but no file in $CLIENT_DIR"
    done < <(peer_keys)

    if ip link show wg0 >/dev/null 2>&1; then
        echo
        wg show wg0
    else
        warning "wg0 is not up"
    fi
}

show_client() {
    local file="$CLIENT_DIR/$1.conf"

    if [[ ! -f "$file" ]]; then
        error "Client '$1' not found"
        return 1
    fi
    cat "$file"
    if command -v qrencode >/dev/null 2>&1; then
        qrencode -t ansiutf8 <"$file"
    fi
}

show_help() {
    cat <<HELP
Wayhome VPN Client Manager

Usage: sudo $(basename "$0") <command>

  add <name>        Add a client and print its QR code
  remove <name>     Remove a client and end its access
  list              List clients and connections
  show <name>       Print a client's configuration and QR code
  endpoint [host]   Print or set the name or address clients connect to
  dns [server]      Print or set the DNS server for new clients: cloudflare,
                    google or IPv4 addresses with commas between them
HELP
}

main() {
    local command="${1:-}" name="${2:-}"

    case "$command" in
        add | remove | rm | show)
            check_name "$name"
            check_requirements
            case "$command" in
                add) add_client "$name" ;;
                show) show_client "$name" ;;
                *) remove_client "$name" ;;
            esac
            ;;
        list | ls)
            check_requirements
            list_clients
            ;;
        endpoint)
            check_root || exit 1
            if [[ $# -gt 1 ]]; then
                set_endpoint "$name"
                success "Clients added from now on connect to $(get_endpoint)"
            else
                get_endpoint || info "No endpoint is stored"
            fi
            ;;
        dns)
            check_root || exit 1
            if [[ $# -gt 1 ]]; then
                set_dns "$name" || exit 1
                success "Clients added from now on use the DNS server $(get_dns)"
            else
                get_dns || read_dns cloudflare
            fi
            ;;
        help | --help | -h)
            show_help
            ;;
        *)
            error "Unknown command: ${command:-none}"
            show_help
            exit 1
            ;;
    esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
