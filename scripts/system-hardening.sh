#!/bin/bash
#
# Pi Gateway - System Hardening
# Updates, kernel settings, accounts, services, limits, fail2ban and integrity databases
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

configure_automatic_updates() {
    print_section "Automatic updates"

    # Debian's own 50unattended-upgrades covers Debian security. This adds the archive that Pi
    # kernels and firmware come from.
    write_file /etc/apt/apt.conf.d/52pi-gateway 644 <<'CONF'
Unattended-Upgrade::Origins-Pattern {
    "origin=Raspberry Pi Foundation,codename=${distro_codename}";
};
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-Time "04:00";
CONF
    write_file /etc/apt/apt.conf.d/20auto-upgrades 644 <<'CONF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Download-Upgradeable-Packages "1";
APT::Periodic::AutocleanInterval "7";
APT::Periodic::Unattended-Upgrade "1";
CONF
    run systemctl enable --quiet unattended-upgrades apt-daily.timer apt-daily-upgrade.timer
    success "Debian security and Raspberry Pi updates install by themselves"
}

apply_kernel_settings() {
    local file=/etc/sysctl.d/99-pi-gateway-hardening.conf
    print_section "Kernel settings"

    # Forwarding is left alone here. The firewall phase turns it on.
    write_file "$file" 644 <<'CONF'
# Written by Pi Gateway

# No source routing, no redirects
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv6.conf.all.accept_source_route = 0
net.ipv6.conf.default.accept_source_route = 0
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0
net.ipv4.conf.all.secure_redirects = 0
net.ipv4.conf.default.secure_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0

# Spoofed and malformed packets
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.conf.all.log_martians = 1
net.ipv4.conf.default.log_martians = 1
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1

# SYN floods
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_max_syn_backlog = 2048
net.ipv4.tcp_synack_retries = 2

# Kernel and process information
kernel.randomize_va_space = 2
kernel.dmesg_restrict = 1
kernel.kptr_restrict = 2
kernel.yama.ptrace_scope = 1
fs.suid_dumpable = 0
fs.protected_hardlinks = 1
fs.protected_symlinks = 1
CONF
    # -e: Raspberry Pi kernels have no kernel.yama. A value the kernel refuses still fails.
    run_logged sysctl -e -p "$file" || die "The kernel refused a setting in $file"
    success "Kernel settings applied"
}

is_locked() { [[ "$(passwd --status "$1" 2>/dev/null | cut -d' ' -f2)" == "L" ]]; }

harden_accounts() {
    local account
    print_section "Accounts"

    backup_file /etc/login.defs
    run sed -i -e 's/^PASS_MAX_DAYS.*/PASS_MAX_DAYS\t90/' -e 's/^PASS_MIN_DAYS.*/PASS_MIN_DAYS\t7/' \
        -e 's/^PASS_WARN_AGE.*/PASS_WARN_AGE\t14/' /etc/login.defs
    success "New accounts get password aging"

    for account in root daemon bin sys sync games man lp mail news uucp proxy www-data backup list irc; do
        if id "$account" >/dev/null 2>&1 && ! is_locked "$account"; then
            run passwd --quiet --lock "$account"
        fi
    done
    success "Root and system accounts have no password login"

    if ! grep -qx 'umask 027' /etc/bash.bashrc; then
        backup_file /etc/bash.bashrc
        { cat /etc/bash.bashrc; echo 'umask 027'; } | write_file /etc/bash.bashrc 644
    fi
    success "New files are not readable by other accounts"
}

disable_services() {
    local service
    print_section "Services"

    for service in bluetooth hciuart triggerhappy avahi-daemon.socket avahi-daemon cups cups-browsed ModemManager; do
        if systemctl is-enabled --quiet "$service" 2>/dev/null; then
            run systemctl disable --quiet --now "$service"
            info "Disabled $service"
        fi
    done
    success "Services a gateway does not need are off"
}

set_permissions() {
    local entry
    print_section "File permissions"

    for entry in passwd:644 group:644 shadow:640 gshadow:640 fstab:644 ssh/sshd_config:600; do
        if [[ -f "/etc/${entry%:*}" ]]; then
            run chmod "${entry#*:}" "/etc/${entry%:*}"
        fi
    done
    success "Permissions set on account, mount and SSH files"
}

configure_limits() {
    print_section "Limits"

    write_file /etc/security/limits.d/99-pi-gateway.conf 644 <<'CONF'
# Written by Pi Gateway
* soft nproc 1024
* hard nproc 2048
* hard core 0
* soft nofile 65536
* hard nofile 65536
CONF
    write_file /etc/logrotate.d/pi-gateway 644 <<CONF
$PI_GATEWAY_LOG_DIR/*.log {
    weekly
    rotate 12
    compress
    delaycompress
    missingok
    notifempty
    create 600 root root
}
CONF
    success "Process limits and log rotation set"
}

configure_fail2ban() {
    print_section "fail2ban"

    # The only jail this project writes. trixie has no auth.log, so it reads the journal.
    # ignoreip: v1.4.0 left a jail.local that exempts every private address.
    write_file /etc/fail2ban/jail.d/pi-gateway.local 644 <<CONF
[sshd]
enabled = true
port = 22,$DEFAULT_SSH_PORT
backend = systemd
maxretry = 5
findtime = 10m
bantime = 1h
bantime.increment = true
ignoreip = 127.0.0.1/8 ::1
CONF
    run systemctl enable --quiet fail2ban
    run systemctl restart fail2ban
    if ! is_dry_run && ! timeout 30 bash -c 'until fail2ban-client status sshd >/dev/null 2>&1; do sleep 1; done'; then
        die "fail2ban does not watch sshd. See: journalctl -u fail2ban"
    fi
    success "fail2ban bans addresses that keep failing to log in"
}

# Last: both record the files as they are now.
initialize_integrity_checks() {
    print_section "Integrity databases"

    if [[ ! -s /var/lib/aide/aide.db ]]; then
        info "Building the aide database. This can take several minutes"
        run_logged aideinit --yes --force || warning "aide has no database. Run: sudo aideinit"
    fi
    run_logged rkhunter --propupd --nocolors || warning "rkhunter has no database. Run: sudo rkhunter --propupd"
    success "Integrity checks prepared"
}

main() {
    parse_phase_arguments "$@"
    check_root || exit 1
    init_logging

    configure_automatic_updates
    apply_kernel_settings
    harden_accounts
    disable_services
    set_permissions
    configure_limits
    configure_fail2ban
    initialize_integrity_checks
    success "System hardening finished"
}

main "$@"
