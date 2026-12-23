#!/bin/bash
#
# Pi Gateway - Service Status Checker
# Comprehensive health monitoring for all Pi Gateway services
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

SCRIPT_NAME="$(basename "$0")"
readonly SCRIPT_NAME

# Service definitions
declare -A SERVICES=(
    ["ssh"]="SSH Server"
    ["ufw"]="Firewall (UFW)"
    ["fail2ban"]="Intrusion Detection"
    ["wg-quick@wg0"]="WireGuard VPN"
)

declare -A SERVICE_PORTS=(
    ["ssh"]="2222"
    ["wireguard"]="51820"
)

declare -A SERVICE_CONFIGS=(
    ["ssh"]="/etc/ssh/sshd_config"
    ["ufw"]="/etc/ufw/user.rules"
    ["fail2ban"]="/etc/fail2ban/jail.d/pi-gateway.local"
    ["wireguard"]="/etc/wireguard/wg0.conf"
)

# Status tracking
TOTAL_SERVICES=0
RUNNING_SERVICES=0
FAILED_SERVICES=0
WARNING_SERVICES=0

print_header() {
    echo
    echo "════════════════════════════════════════════════════════════"
    echo "                    Pi Gateway Service Status                   "
    echo "════════════════════════════════════════════════════════════"
    echo
    echo "📊 Comprehensive Health Check for Pi Gateway Services"
    echo
}

print_summary() {
    echo
    echo "📈 Service Status Summary:"
    echo "  Running: $RUNNING_SERVICES/$TOTAL_SERVICES"
    echo "  Failed: $FAILED_SERVICES/$TOTAL_SERVICES"
    echo "  Warnings: $WARNING_SERVICES/$TOTAL_SERVICES"
    echo

    if [[ $FAILED_SERVICES -eq 0 && $WARNING_SERVICES -eq 0 ]]; then
        echo "🎉 All services are running perfectly!"
    elif [[ $FAILED_SERVICES -eq 0 ]]; then
        echo "WARNING: All services running with some warnings"
    else
        echo "❌ Some services have failed - attention required"
    fi
}

# Service checking functions
check_systemd_service() {
    local service="$1"
    local description="$2"

    echo "Checking: $description"

    TOTAL_SERVICES=$((TOTAL_SERVICES + 1))

    if ! systemctl cat "$service" >/dev/null 2>&1; then
        warning "$description: Service not installed"
        WARNING_SERVICES=$((WARNING_SERVICES + 1))
        return 1
    fi

    local status
    status=$(systemctl is-active "$service" 2>/dev/null || true)

    case $status in
        "active")
            success "$description: Active and running"
            RUNNING_SERVICES=$((RUNNING_SERVICES + 1))

            # Check if service is enabled
            if systemctl is-enabled "$service" >/dev/null 2>&1; then
                info "  └─ Service is enabled for automatic startup"
            else
                warning "  └─ Service is not enabled for automatic startup"
                WARNING_SERVICES=$((WARNING_SERVICES + 1))
            fi

            # Show uptime
            local uptime
            uptime=$(systemctl show "$service" --property=ActiveEnterTimestamp --value 2>/dev/null | head -1)
            if [[ -n "$uptime" && "$uptime" != "n/a" ]]; then
                info "  └─ Running since: $uptime"
            fi
            return 0
            ;;
        "inactive")
            error "$description: Inactive (stopped)"
            FAILED_SERVICES=$((FAILED_SERVICES + 1))
            return 1
            ;;
        "failed")
            error "$description: Failed to start"
            FAILED_SERVICES=$((FAILED_SERVICES + 1))

            # Show failure reason
            local failure_reason
            failure_reason=$(systemctl show "$service" --property=Result --value 2>/dev/null)
            if [[ -n "$failure_reason" && "$failure_reason" != "success" ]]; then
                error "  └─ Failure reason: $failure_reason"
            fi
            return 1
            ;;
        *)
            warning "$description: Unknown status ($status)"
            WARNING_SERVICES=$((WARNING_SERVICES + 1))
            return 1
            ;;
    esac
}

check_port_availability() {
    local port="$1"
    local service_name="$2"

    if command -v netstat >/dev/null 2>&1; then
        if netstat -ln | grep ":$port " >/dev/null; then
            success "Port $port ($service_name): Listening"
            return 0
        else
            warning "Port $port ($service_name): Not listening"
            return 1
        fi
    elif command -v ss >/dev/null 2>&1; then
        if ss -ln | grep ":$port " >/dev/null; then
            success "Port $port ($service_name): Listening"
            return 0
        else
            warning "Port $port ($service_name): Not listening"
            return 1
        fi
    else
        warning "Cannot check port $port: netstat/ss not available"
        return 1
    fi
}

check_ssh_finalized() {
    local user
    # From a timer or a root shell there is no login account to ask for.
    user="$(sed -n 's/^AllowUsers \([^ ]*\).*/\1/p' "$SSH_DROPIN" 2>/dev/null || true)"
    if [[ -n "$user" ]] && is_ssh_final "$user"; then
        success "SSH: finalized, keys only"
    else
        warning "SSH is not finalized: password login can be on. Run: sudo ./scripts/ssh-setup.sh --finalize"
        WARNING_SERVICES=$((WARNING_SERVICES + 1))
    fi
}

check_configuration_files() {
    echo
    echo "📁 Configuration File Status:"

    for service in "${!SERVICE_CONFIGS[@]}"; do
        local config_file="${SERVICE_CONFIGS[$service]}"
        local service_name="$service"

        if [[ -f "$config_file" ]]; then
            success "$service_name config: Found ($config_file)"

            # Check file permissions
            local perms
            perms=$(stat -c "%a" "$config_file" 2>/dev/null || echo "unknown")
            if [[ "$perms" =~ ^[0-7]{3}$ ]]; then
                info "  └─ Permissions: $perms"

                # Check for secure permissions
                if [[ "$service_name" == "ssh" && "$perms" != "600" ]]; then
                    warning "  └─ SSH config should have 600 permissions"
                elif [[ "$service_name" == "wireguard" && "$perms" != "600" ]]; then
                    warning "  └─ WireGuard config should have 600 permissions"
                fi
            fi

            # Check file size (empty configs are suspicious)
            local size
            size=$(stat -c "%s" "$config_file" 2>/dev/null || echo "0")
            if [[ "$size" -eq 0 ]]; then
                warning "  └─ Configuration file is empty"
            else
                info "  └─ File size: $size bytes"
            fi
        else
            warning "$service_name config: Not found ($config_file)"
        fi
    done
}

check_network_connectivity() {
    echo
    echo "🌐 Network Connectivity:"

    # Check internet connectivity
    if ping -c 1 -W 5 8.8.8.8 >/dev/null 2>&1; then
        success "Internet connectivity: Available"
    else
        error "Internet connectivity: Failed"
    fi

    # Check DNS resolution
    if getent hosts google.com >/dev/null 2>&1; then
        success "DNS resolution: Working"
    else
        warning "DNS resolution: Failed"
    fi

    # Check local network interface
    local primary_interface
    primary_interface=$(ip route | grep default | head -n1 | awk '{print $5}' 2>/dev/null || echo "unknown")

    if [[ "$primary_interface" != "unknown" ]]; then
        local ip_address
        ip_address=$(ip addr show "$primary_interface" | grep 'inet ' | head -n1 | awk '{print $2}' | cut -d'/' -f1 2>/dev/null || echo "unknown")

        if [[ "$ip_address" != "unknown" ]]; then
            success "Network interface: $primary_interface ($ip_address)"
        else
            warning "Network interface: $primary_interface (no IP)"
        fi
    else
        warning "Network interface: Cannot determine primary interface"
    fi
}

check_firewall_status() {
    echo
    echo "🔥 Firewall Status:"

    if command -v ufw >/dev/null 2>&1; then
        local ufw_status
        ufw_status=$(LC_ALL=C ufw status 2>/dev/null | head -1 | awk '{print $2}' || echo "unknown")

        case $ufw_status in
            "active")
                success "UFW Firewall: Active"

                # Show rule count
                local rule_count
                rule_count=$(ufw status numbered 2>/dev/null | grep -c "^\[" || echo "0")
                info "  └─ Active rules: $rule_count"
                ;;
            "inactive")
                error "UFW Firewall: Inactive. Run: sudo ./scripts/firewall-setup.sh"
                FAILED_SERVICES=$((FAILED_SERVICES + 1))
                ;;
            *)
                warning "UFW Firewall: Status unknown"
                WARNING_SERVICES=$((WARNING_SERVICES + 1))
                ;;
        esac
    else
        warning "UFW Firewall: Not installed"
    fi

    # Check iptables rules
    if command -v iptables >/dev/null 2>&1; then
        local iptables_rules
        iptables_rules=$(iptables -L | wc -l 2>/dev/null || echo "0")
        info "Raw iptables rules: $iptables_rules lines"
    fi
}

check_vpn_status() {
    echo
    echo "VPN Status:"

    # Check WireGuard interface
    if command -v wg >/dev/null 2>&1; then
        if wg show wg0 >/dev/null 2>&1; then
            success "WireGuard Interface: Active"

            # Show peer count
            local peer_count
            peer_count=$(wg show wg0 peers 2>/dev/null | wc -l || echo "0")
            info "  └─ Connected peers: $peer_count"

            # Show interface details
            local listen_port
            listen_port=$(wg show wg0 listen-port 2>/dev/null || echo "unknown")
            if [[ "$listen_port" != "unknown" ]]; then
                info "  └─ Listen port: $listen_port"
            fi
        else
            warning "WireGuard Interface: Not active"
        fi
    else
        warning "WireGuard: Not installed"
    fi
}

check_system_resources() {
    echo
    echo "💻 System Resources:"

    # Check CPU usage
    if command -v top >/dev/null 2>&1; then
        local cpu_usage
        cpu_usage=$(top -bn1 | grep "Cpu(s)" | awk '{print $2}' | sed 's/%us,//' 2>/dev/null || echo "unknown")
        if [[ "$cpu_usage" != "unknown" ]]; then
            success "CPU Usage: $cpu_usage%"
        fi
    fi

    # Check memory usage
    if command -v free >/dev/null 2>&1; then
        local memory_info
        memory_info=$(free -h | grep "Mem:" 2>/dev/null || echo "")
        if [[ -n "$memory_info" ]]; then
            local used
            local total
            used=$(echo "$memory_info" | awk '{print $3}')
            total=$(echo "$memory_info" | awk '{print $2}')
            success "Memory Usage: $used / $total"
        fi
    fi

    # Check disk usage
    local disk_usage
    disk_usage=$(df -h / | tail -1 | awk '{print $5}' 2>/dev/null || echo "unknown")
    if [[ "$disk_usage" != "unknown" ]]; then
        local usage_percent
        usage_percent=${disk_usage%\%}

        if [[ "$usage_percent" -lt 80 ]]; then
            success "Disk Usage: $disk_usage"
        elif [[ "$usage_percent" -lt 90 ]]; then
            warning "Disk Usage: $disk_usage (getting full)"
        else
            error "Disk Usage: $disk_usage (critically full)"
        fi
    fi

    # Check system uptime
    if command -v uptime >/dev/null 2>&1; then
        local uptime_info
        uptime_info=$(uptime | sed 's/.*up //' | sed 's/, [0-9]* user.*//' 2>/dev/null || echo "unknown")
        if [[ "$uptime_info" != "unknown" ]]; then
            success "System Uptime: $uptime_info"
        fi
    fi
}

# Main execution
main() {
    print_header

    # Check core services
    echo "🔧 Core Services:"
    for service in "${!SERVICES[@]}"; do
        # The package brings the unit, setup brings the file: without it the VPN was not chosen.
        if [[ "$service" == "wg-quick@wg0" && ! -e "$WG_CONFIG" ]]; then
            if systemctl is-enabled --quiet "$service" 2>/dev/null || systemctl is-active --quiet "$service"; then
                error "WireGuard VPN: $WG_CONFIG is missing, so it cannot start again"
                FAILED_SERVICES=$((FAILED_SERVICES + 1))
            else
                info "WireGuard VPN: not set up"
            fi
            continue
        fi
        check_systemd_service "$service" "${SERVICES[$service]}" || true
        echo
    done

    # Check network ports
    echo "🔌 Network Ports:"
    for service in "${!SERVICE_PORTS[@]}"; do
        check_port_availability "${SERVICE_PORTS[$service]}" "$service" || true
    done
    check_ssh_finalized

    # Additional checks
    check_configuration_files
    check_network_connectivity
    check_firewall_status
    check_vpn_status
    check_system_resources

    # Display summary
    print_summary

    echo
    echo "🔗 Quick Commands:"
    echo "  Service logs: journalctl -u <service-name>"
    echo "  System logs: journalctl -f"
    echo "  Restart service: sudo systemctl restart <service-name>"
    echo "  Full status: $0"
    echo

    # Exit with appropriate code
    if [[ $FAILED_SERVICES -gt 0 ]]; then
        exit 1
    elif [[ $WARNING_SERVICES -gt 0 ]]; then
        exit 2
    else
        exit 0
    fi
}

# Show help
show_help() {
    echo "Pi Gateway Service Status Checker"
    echo
    echo "Usage: $SCRIPT_NAME [OPTIONS]"
    echo
    echo "Options:"
    echo "  -h, --help     Show this help message"
    echo
    echo "Exit codes:"
    echo "  0  All services running normally"
    echo "  1  One or more services failed"
    echo "  2  Services running with warnings"
    echo
}

case "${1:-}" in
    -h|--help)
        show_help
        exit 0
        ;;
    "")
        check_root || exit 1
        main
        ;;
    *) die "Unknown option: $1" ;;
esac
