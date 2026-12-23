#!/bin/bash
#
# Pi Gateway - Dependency Installer
# Updates the system and installs the packages the other phases use
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

# Recommended packages are not installed, so what these need is listed: python3-systemd lets
# fail2ban read the journal, nftables is what it bans with.
# iptables-persistent must stay out: it removes ufw.
readonly PACKAGES=(
    # Used by setup and the client manager
    openssh-server ufw iptables nftables fail2ban python3-systemd
    wireguard-tools qrencode unattended-upgrades ca-certificates curl
    # Integrity and log checks
    rkhunter chkrootkit logwatch aide aide-common
    # Tools for the administrator
    wget git unzip gnupg lsb-release htop iotop nethogs tcpdump nmap python3 tree vim nano
)

apt_get() {
    # A fresh boot may still be running its own update; wait for it. Changed config files are kept.
    run_logged env DEBIAN_FRONTEND=noninteractive apt-get -y \
        -o DPkg::Lock::Timeout=600 \
        -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@"
}

main() {
    local command

    parse_phase_arguments "$@"
    check_root || exit 1
    init_logging

    print_section "Packages"
    info "Updating the system. This can take several minutes; details go to $PI_GATEWAY_LOG_FILE"
    apt_get update || die "Cannot update the package lists"
    apt_get upgrade || die "Cannot upgrade the installed packages"
    apt_get install --no-install-recommends "${PACKAGES[@]}" || die "Cannot install the packages"
    success "Packages installed"

    if ! is_dry_run; then
        for command in sshd ufw wg fail2ban-client unattended-upgrade; do
            command -v "$command" >/dev/null || die "$command is missing after the install"
        done
    fi
}

main "$@"
