---
title: Manual Setup
nav_order: 2
parent: Getting Started
layout: default
---

# Manual Setup Guide

> **Not yet run on a Raspberry Pi.** CI runs the whole setup on Debian trixie, in containers. v1.4.0 cannot complete an install: use the `main` branch.

Detailed step-by-step installation of Pi Gateway for users who prefer manual control.

## Prerequisites

### Hardware Requirements

- **Raspberry Pi**: Pi 4 or Pi 5 recommended (Pi 3 supported with limited performance)
- **Storage**: 32GB+ MicroSD card (Class 10 or better) or USB SSD
- **Network**: Ethernet connection recommended for initial setup
- **Power**: Official Raspberry Pi power supply
- **Optional**: Case with adequate cooling

### Software Requirements

- **Raspberry Pi OS**: based on Debian 13 (trixie). Setup stops on other releases
- **Network Access**: Internet connection for package downloads
- **Router Access**: Administrative access to configure port forwarding
- **SSH Client**: For remote access (PuTTY, Terminal, etc.)

### Network Prerequisites

- **Static/Reserved IP**: Configure your router to assign a consistent IP to your Pi
- **Port Forwarding**: Access to router settings for VPN and remote access setup
- **Dynamic DNS**: Needed when your public address changes. Setup can keep a [DuckDNS name]({{ site.baseurl }}/getting-started/example-setup-dynamic-dns/) current

## Hardware Setup

### 1. Prepare the MicroSD Card

```bash
# Download Raspberry Pi Imager
# https://www.raspberrypi.org/software/

# Flash Raspberry Pi OS Lite (recommended for headless setup)
# Enable SSH in advanced options
# Set username/password
# Configure WiFi if needed
```

### 2. Initial Boot

1. Insert MicroSD card into Pi
2. Connect ethernet cable (recommended for setup)
3. Connect power supply
4. Wait 2-3 minutes for first boot

### 3. Find Your Pi's IP Address

```bash
# Method 1: Check router admin panel
# Look for "raspberrypi" in connected devices

# Method 2: Network scan (from your computer)
nmap -sn 192.168.1.0/24

# Method 3: Use Pi Finder tools
# Download from Raspberry Pi website
```

## Initial Pi Configuration

### 1. SSH Connection

```bash
# Replace with your Pi's IP address
ssh you@192.168.1.100
```

### 2. Basic System Update

```bash
# Update package lists and system
sudo apt update && sudo apt upgrade -y

# Reboot if kernel was updated
sudo reboot
```

### 3. Raspberry Pi Configuration

```bash
# Open configuration tool
sudo raspi-config

# Recommended settings:
# 1. Change User Password (if not done during imaging)
# 2. Network Options > Hostname (optional)
# 3. Interfacing Options > SSH (ensure enabled)
# 4. Advanced Options > Memory Split > 16 (for headless)
# 5. Finish and reboot
```

## Installing Pi Gateway

### 1. Clone Repository

```bash
# Clone the Pi Gateway repository
git clone https://github.com/1mb-dev/pi-gateway.git
cd pi-gateway
```

### 2. Run Setup

```bash
# On your computer
scp ~/.ssh/id_ed25519.pub you@192.168.1.100:

# On the Pi
sudo ./setup.sh --ssh-key-file ~/id_ed25519.pub --endpoint home.example.org
```

| Option | Meaning |
|--------|---------|
| `--ssh-key-file FILE` | Let the public keys in FILE log in |
| `--ssh-key 'KEY'` | The same, for one key given as text |
| `--endpoint HOST` | Name or address VPN clients connect to |
| `--dns SERVER` | DNS server for VPN clients: `cloudflare`, `google` or IPv4 addresses with commas between them. Default: `cloudflare` |
| `--duckdns NAME` | Keep `NAME.duckdns.org` pointed at this network. Needs the next option |
| `--duckdns-token-file FILE` | File with the DuckDNS token |
| `--health-url URL` | Request URL every 15 minutes while the gateway is well |
| `--non-interactive` | Install everything, ask nothing |
| `--dry-run` | Print the changes, make none |

Run it with `sudo` from the account you log in with. It is safe to run again.

Setup turns off avahi, so names such as `raspberrypi.local` stop working. Use the Pi's address from then on.

### 3. Finalize SSH

Log in with your key on port 2222, leave the session open, then on the Pi:

```bash
sudo ./scripts/ssh-setup.sh --finalize
```

Until then password login stays on for the local network. See [Configure SSH Access]({{ site.baseurl }}/getting-started/example-configure-ssh/).

### 4. Set Up the Router

Reserve the Pi's current address (DHCP reservation), then forward:

| Service | External port | To the Pi | Protocol |
|---------|---------------|-----------|----------|
| WireGuard | 51820 | 51820 | UDP |
| SSH, optional, only after finalize | 2222 | 2222 | TCP |

### 5. Add VPN Clients

```bash
sudo ./scripts/vpn-client-manager.sh add phone
```

See [Add VPN Clients]({{ site.baseurl }}/getting-started/example-add-vpn-clients/).

## Verification

```bash
sudo ./scripts/service-status.sh
sudo ufw status verbose
sudo fail2ban-client status sshd
sudo wg show

# After finalize: "passwordauthentication no"
sudo sshd -T | grep passwordauthentication
```

## Common Setup Issues

### Network Issues

```bash
# If unable to reach external network
ping 8.8.8.8

# Check DNS resolution
nslookup google.com

# Verify network interface
ip addr show
```

## Next Steps

After successful installation:

1. **Test Services**: Verify all components work correctly
2. **Configure Devices**: Set up VPN clients on your devices
3. **Watch It**: Use `make status`, or let a [health ping]({{ site.baseurl }}/operations/daily-operations/#health-ping) tell you
4. **Back It Up**: Use `make backup`, and copy the file off the Pi
5. **Read Usage Guide**: See [Daily Operations]({{ site.baseurl }}/operations/daily-operations/) for daily operations

## Getting Help

- **Status Check**: `sudo ./scripts/service-status.sh`
- **Logs**: `make logs`, and `/var/log/pi-gateway/setup.log` for setup
- **Troubleshooting**: See [Troubleshooting]({{ site.baseurl }}/operations/troubleshooting/)
- **Issues**: [GitHub Issues](https://github.com/1mb-dev/pi-gateway/issues)