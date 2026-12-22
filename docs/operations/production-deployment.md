---
layout: default
title: Production Deployment
nav_order: 3
parent: Operations
---

# Pi Gateway Deployment Guide

> **Not working yet.** `setup.sh` stops at its first phase, before it changes anything, so Pi Gateway cannot complete an install. Reproduced on bash 5.2; not yet run on a Pi. CI does not run a real install.

A guide to deploying Pi Gateway, once it can complete an install.

## Table of Contents

- [Pre-Deployment Checklist](#pre-deployment-checklist)
- [Hardware Setup](#hardware-setup)
- [Initial Installation](#initial-installation)
- [Configuration Management](#configuration-management)
- [Security Deployment](#security-deployment)
- [Production Hardening](#production-hardening)
- [Monitoring & Maintenance](#monitoring--maintenance)
- [Backup & Recovery](#backup--recovery)
- [Network Configuration](#network-configuration)
- [Troubleshooting](#troubleshooting)

## Pre-Deployment Checklist

### Hardware Requirements

✅ **Minimum Specifications**
- Raspberry Pi 4 Model B (4GB RAM minimum, 8GB recommended)
- 64GB+ MicroSD card (Class 10 or better)
- Reliable power supply (3.5A USB-C)
- Ethernet connection for initial setup
- Internet connectivity

✅ **Network Requirements**
- Static IP assignment or DHCP reservation
- Router admin access for port forwarding
- DNS provider account (for DDNS)
- Firewall configuration access

✅ **Accounts & Credentials**
- SSH key pair generated
- Dynamic DNS account setup
- Email account for notifications

## Hardware Setup

### 1. Raspberry Pi Preparation

```bash
# Flash Raspberry Pi OS Lite to SD card
# Enable SSH before first boot
touch /Volumes/boot/ssh

# Configure WiFi (if needed)
cat > /Volumes/boot/wpa_supplicant.conf << EOF
country=US
ctrl_interface=DIR=/var/run/wpa_supplicant GROUP=netdev
update_config=1

network={
    ssid="YourNetworkName"
    psk="YourPassword"
    key_mgmt=WPA-PSK
}
EOF
```

### 2. Initial Boot Configuration

```bash
# SSH into the Pi (default credentials: pi/raspberry)
ssh pi@raspberrypi.local

# Update system
sudo apt update && sudo apt upgrade -y

# Change default password
passwd

# Configure locale and timezone
sudo raspi-config
```

## Initial Installation

### 1. Clone Pi Gateway

```bash
# Clone the repository
git clone https://github.com/1mb-dev/pi-gateway.git
cd pi-gateway

# Check system requirements
make check
```

### 2. Quick Start Installation

```bash
# Run complete setup
make setup

# Alternative: Step-by-step setup
./scripts/check-requirements.sh
./scripts/install-dependencies.sh
./scripts/system-hardening.sh
./scripts/ssh-setup.sh
./scripts/firewall-setup.sh
./scripts/vpn-setup.sh
```

### 3. Verify Installation

```bash
# Verify services
./scripts/service-status.sh

# Test VPN connectivity
./scripts/vpn-client-manager.sh add test-device
```

## Configuration Management

### 1. Environment Configuration

Create production configuration:

```bash
# Edit main configuration
sudo nano /etc/pi-gateway/config.conf

# Key settings to configure:
ENVIRONMENT="production"
ENABLE_MONITORING=true
ENABLE_AUTO_UPDATES=true
BACKUP_ENABLED=true
NOTIFICATION_EMAIL="admin@yourdomain.com"
```

### 2. Network Configuration

```bash
# Configure static IP
sudo nano /etc/dhcpcd.conf

# Add:
interface eth0
static ip_address=192.168.1.100/24
static routers=192.168.1.1
static domain_name_servers=1.1.1.1 8.8.8.8
```

### 3. Dynamic DNS Setup

```bash
# Configure DDNS
./scripts/ddns-setup.sh

# Follow prompts for your provider:
# - DuckDNS: Enter domain and token
# - No-IP: Enter username and password
# - Cloudflare: Enter API key and zone
```

## Security Deployment

### 1. SSH Hardening

```bash
# Apply SSH security settings
./scripts/ssh-setup.sh

# Copy your public key
ssh-copy-id -i ~/.ssh/id_rsa.pub pi@your-pi-ip

# Verify key-based login works
ssh -i ~/.ssh/id_rsa pi@your-pi-ip

# Disable password authentication
sudo sed -i 's/#PasswordAuthentication yes/PasswordAuthentication no/' /etc/ssh/sshd_config
sudo systemctl restart ssh
```

### 2. Firewall Configuration

```bash
# Configure UFW firewall
./scripts/firewall-setup.sh

# Verify firewall status
sudo ufw status verbose

# Common ports to allow:
sudo ufw allow 22/tcp     # SSH
sudo ufw allow 51820/udp  # WireGuard VPN
sudo ufw allow 80/tcp     # HTTP (if needed)
sudo ufw allow 443/tcp    # HTTPS (if needed)
```

## Production Hardening

### 1. System Optimization

```bash
# Apply system hardening
./scripts/system-hardening.sh
```

## Network Configuration

### 1. Router Port Forwarding

Configure your router to forward these ports to your Pi:

| Service | Port | Protocol | Purpose |
|---------|------|----------|---------|
| SSH | 22 | TCP | Remote administration |
| WireGuard | 51820 | UDP | VPN access |
| HTTP | 80 | TCP | Web services (optional) |
| HTTPS | 443 | TCP | Secure web services (optional) |

### 2. VPN Setup

```bash
# Setup WireGuard VPN server
./scripts/vpn-setup.sh

# Create client configurations
./scripts/vpn-client-manager.sh add laptop
./scripts/vpn-client-manager.sh add phone
./scripts/vpn-client-manager.sh add tablet

# Show client configuration and QR code
./scripts/vpn-client-manager.sh show phone
```

### 3. DNS Configuration

```bash
# Configure local DNS resolution
echo "192.168.1.100 pi-gateway.local" | sudo tee -a /etc/hosts
```

## Monitoring & Maintenance

### 1. System Monitoring

```bash
# Check service health
./scripts/service-status.sh
```

## Backup & Recovery

### 1. Disaster Recovery

```bash
# Emergency restoration procedure
# 1. Fresh Pi OS installation
# 2. Clone Pi Gateway repository

git clone https://github.com/1mb-dev/pi-gateway.git
cd pi-gateway
```

## Security Best Practices

### 1. Regular Security Updates

```bash
# Manual security update
sudo apt update && sudo apt upgrade -y

# Update Pi Gateway
git pull && make update
```

### 2. Access Control

```bash
# Review access logs
sudo journalctl -u ssh -f
```

### 3. Certificate Management

```bash
# Generate new SSH keys regularly
ssh-keygen -t ed25519 -f ~/.ssh/pi-gateway-new

# Update WireGuard keys
./scripts/vpn-setup.sh regenerate-keys
```

## Performance Tuning

### 1. System Optimization

```bash
# CPU and memory optimization
echo 'vm.swappiness=10' | sudo tee -a /etc/sysctl.conf

# Storage optimization
sudo tune2fs -o journal_data_writeback /dev/mmcblk0p2
```

## Troubleshooting

### 1. Common Issues

**SSH Connection Issues:**
```bash
# Check SSH service
sudo systemctl status ssh

# Verify firewall
sudo ufw status

# Check logs
sudo journalctl -u ssh -f
```

**VPN Connection Problems:**
```bash
# Check WireGuard status
sudo wg show

# Restart VPN service
sudo systemctl restart wg-quick@wg0

# Check configuration
./scripts/vpn-client-manager.sh list
```

### 2. Log Analysis

```bash
# System logs
sudo journalctl -f

# Pi Gateway logs
tail -f /var/log/pi-gateway/*.log
```

### 3. Emergency Procedures

**System Recovery:**
```bash
# Boot from recovery media
# Mount SD card
# Fix configuration files
```

**Network Recovery:**
```bash
# Reset network configuration
sudo dhclient -r && sudo dhclient

# Restart networking
sudo systemctl restart networking

# Reset firewall
sudo ufw --force reset
```

## Production Deployment Checklist

### Pre-Production

- [ ] Hardware setup completed
- [ ] Network configuration verified
- [ ] SSH key authentication working
- [ ] Firewall rules configured
- [ ] VPN server operational
- [ ] DNS configuration working
- [ ] Backup system tested

### Security Verification

- [ ] Password authentication disabled
- [ ] Firewall active and configured
- [ ] Security hardening applied
- [ ] SSH keys rotated
- [ ] System updates current
- [ ] Audit logging enabled

### Performance Validation

- [ ] System performance tuned
- [ ] Backup schedule verified

### Documentation

- [ ] Network diagram created
- [ ] Service inventory documented
- [ ] Recovery procedures tested
- [ ] Contact information updated
- [ ] Change management process defined

## Support and Resources

- **Documentation**: [Pi Gateway Wiki](https://github.com/1mb-dev/pi-gateway/wiki)
- **Issues**: [GitHub Issues](https://github.com/1mb-dev/pi-gateway/issues)
- **Community**: [Discussion Forum](https://github.com/1mb-dev/pi-gateway/discussions)
- **Updates**: Watch the repository for release notifications

---

**Note**: This deployment guide assumes a production environment. For development or testing, many security steps can be relaxed. Always test changes in a non-production environment first.