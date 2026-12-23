#!/bin/bash
#
# Wayhome - System Requirements Checker
# Read-only. Needs no root. Exits 1 if setup would not work here
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

# A 1 GB board reports about 900 MB: the firmware keeps the rest.
readonly MIN_RAM_MB=850
readonly MIN_FREE_MB=2048

FAILED=0

fail() {
    error "$1"
    FAILED=$((FAILED + 1))
}

check_operating_system() {
    local id="" codename="" name="an unknown system"
    if [[ -r /etc/os-release ]]; then
        # shellcheck source=/dev/null
        read -r id codename name < <(. /etc/os-release && echo "${ID:-none} ${VERSION_CODENAME:-none} ${PRETTY_NAME:-unnamed}")
    fi
    if [[ "$codename" == "trixie" && ("$id" == "debian" || "$id" == "raspbian") ]]; then
        success "Operating system: $name"
    else
        fail "This is $name. Setup changes SSH and the firewall, and is tested on Debian 13 (trixie) only"
    fi

    if [[ -d /run/systemd/system ]]; then
        success "systemd is running"
    else
        fail "systemd is not running"
    fi
}

check_hardware() {
    local model="" ram_mb free_mb
    if [[ -r /proc/device-tree/model ]]; then
        model="$(tr -d '\0' </proc/device-tree/model)"
    fi
    if [[ "$model" == *"Raspberry Pi"* ]]; then
        success "Hardware: $model"
    else
        warning "Not a Raspberry Pi"
    fi

    ram_mb="$(awk '/^MemTotal:/ { print int($2 / 1024) }' /proc/meminfo)"
    if [[ "$ram_mb" -ge "$MIN_RAM_MB" ]]; then
        success "Memory: $ram_mb MB"
    else
        fail "Memory: $ram_mb MB, $MIN_RAM_MB MB needed"
    fi

    free_mb="$(df -Pm / | awk 'NR == 2 { print $4 }')"
    if [[ "$free_mb" -ge "$MIN_FREE_MB" ]]; then
        success "Free space: $free_mb MB"
    else
        fail "Free space: $free_mb MB, $MIN_FREE_MB MB needed"
    fi

    if [[ -d /sys/module/wireguard ]] || PATH="$PATH:/usr/sbin:/sbin" modinfo wireguard >/dev/null 2>&1; then
        success "The kernel has WireGuard"
    else
        fail "The kernel has no WireGuard module"
    fi
}

check_network() {
    local interface
    if interface="$(get_default_interface)"; then
        success "Network interface: $interface"
    else
        FAILED=$((FAILED + 1))
    fi

    if ! getent hosts deb.debian.org >/dev/null; then
        fail "Cannot resolve deb.debian.org"
    # A connection, not a ping: some networks drop ICMP, and apt does not need it.
    elif timeout 10 bash -c '</dev/tcp/deb.debian.org/80' 2>/dev/null; then
        success "The Debian package server answers"
    else
        fail "Cannot connect to deb.debian.org"
    fi
}

main() {
    parse_phase_arguments "$@"
    check_no_old_install || exit 1
    init_logging

    print_section "System requirements"
    check_operating_system
    check_hardware
    check_network

    if [[ $FAILED -gt 0 ]]; then
        die "$FAILED requirements not met"
    fi
    success "Requirements met"
}

main "$@"
