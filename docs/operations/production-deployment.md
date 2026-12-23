---
layout: default
title: Production Deployment
nav_order: 3
parent: Operations
---

# Pi Gateway Deployment Guide

> **Not yet run on a Raspberry Pi.** CI runs the whole setup on Debian trixie, in containers. v1.4.0 cannot complete an install: use the `main` branch.

A guide to deploying Pi Gateway.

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
# SSH into the Pi with the account made while flashing
ssh you@raspberrypi.local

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

### 2. Run Setup

```bash
# On your computer
scp ~/.ssh/id_ed25519.pub you@raspberrypi.local:

# On the Pi
sudo ./setup.sh --ssh-key-file ~/id_ed25519.pub --endpoint home.example.org
```

Setup turns off avahi, so `raspberrypi.local` stops working. Use the Pi's address from then on.

Then finalize SSH, as described in [Configure SSH Access]({{ site.baseurl }}/getting-started/example-configure-ssh/).

### 3. Verify Installation

```bash
sudo ./scripts/service-status.sh
sudo ufw status verbose
```

## Configuration Management

Give the Pi a fixed address in the router (DHCP reservation), not on the Pi. A changed address breaks port forwarding.

The VPN endpoint is stored in `/etc/pi-gateway/setup.conf`. Set it with `sudo ./scripts/vpn-client-manager.sh endpoint <host>`.

## Security Deployment

Setup opens only SSH and WireGuard. To open another port to the local network:

```bash
sudo ufw allow from 192.168.1.0/24 to any port 443 proto tcp
```

## Production Hardening

### 1. System Optimization

```bash
# Apply system hardening
sudo ./scripts/system-hardening.sh
```

## Network Configuration

### 1. Router Port Forwarding

Configure your router to forward these ports to your Pi:

| Service | Port | Protocol | Purpose |
|---------|------|----------|---------|
| WireGuard | 51820 | UDP | VPN access |
| SSH | 2222 | TCP | Remote administration, optional, only after finalize |

### 2. VPN Setup

```bash
# Create client configurations
sudo ./scripts/vpn-client-manager.sh add laptop
sudo ./scripts/vpn-client-manager.sh add phone
sudo ./scripts/vpn-client-manager.sh add tablet

# Show client configuration and QR code
sudo ./scripts/vpn-client-manager.sh show phone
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
sudo ./scripts/service-status.sh
```

To be told when the gateway goes silent, set up the [health ping]({{ site.baseurl }}/operations/daily-operations/#health-ping).

## Backup & Recovery

### 1. Disaster Recovery

Make a backup with `make backup` and keep it off the Pi. [Restore]({{ site.baseurl }}/operations/daily-operations/#restore) lists the steps for a new card.

## Security Best Practices

### 1. Regular Security Updates

```bash
# Manual security update
sudo apt update && sudo apt upgrade -y

# Update Pi Gateway
git pull && sudo ./setup.sh
```

### 2. Access Control

```bash
# Review access logs
sudo journalctl -u ssh -f
```

### 3. Certificate Management

```bash
# On your computer: a new SSH key. Add its .pub file on the Pi with ssh-setup.sh --ssh-key-file
ssh-keygen -t ed25519 -f ~/.ssh/pi-gateway-new

# On the Pi: new keys for one VPN client
sudo ./scripts/vpn-client-manager.sh remove phone
sudo ./scripts/vpn-client-manager.sh add phone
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
sudo ./scripts/vpn-client-manager.sh list
```

### 2. Log Analysis

```bash
# System logs
sudo journalctl -f

# Pi Gateway logs
sudo tail -f /var/log/pi-gateway/setup.log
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

# Bring back the firewall rules for SSH and WireGuard
sudo ./scripts/firewall-setup.sh
```

## Production Deployment Checklist

### Pre-Production

- [ ] Hardware setup completed
- [ ] Network configuration verified
- [ ] SSH key authentication working
- [ ] Firewall rules configured
- [ ] VPN server operational
- [ ] DNS configuration working
- [ ] Backup restored once on a spare card

### Security Verification

- [ ] Password authentication disabled
- [ ] Firewall active and configured
- [ ] Security hardening applied
- [ ] SSH keys rotated
- [ ] System updates current
- [ ] Audit logging enabled

### Performance Validation

- [ ] System performance tuned
- [ ] Backup copied off the Pi after the last client change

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