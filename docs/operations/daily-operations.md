---
title: Daily Operations
nav_order: 1
parent: Operations
layout: default
---

# Wayhome Usage Guide

Daily operations and management guide for your Wayhome homelab system.

## Table of Contents

1. [Daily Operations](#daily-operations)
2. [VPN Management](#vpn-management)
3. [SSH Access](#ssh-access)
4. [Service Management](#service-management)
5. [Monitoring & Maintenance](#monitoring--maintenance)
6. [Security Management](#security-management)
7. [Backup & Recovery](#backup--recovery)
8. [Troubleshooting](#troubleshooting)

## Daily Operations

### Quick Status Check

```bash
# SSH, firewall, VPN clients, updates, timers. The same as: sudo ./scripts/service-status.sh
make status

# View recent logs
make logs
```

`make status` itself always succeeds. The script exits 0 when all is well, 1 when something failed and 2 when something needs a look, such as SSH that is not finalized.

### Health Ping

The gateway can request a URL every 15 minutes while it is well. A service that expects the request tells you when it stays away. That covers a power cut and a dead card too, which the Pi cannot report itself.

1. Make a check at a service such as [healthchecks.io](https://healthchecks.io/), or one you host outside your home. Set its period to 15 minutes and its grace time to an hour.
2. On the Pi: `sudo ./scripts/timers-setup.sh --health-url https://hc-ping.com/your-check`

The URL stays in sudo's log, and other accounts on the Pi can see it while the command runs. Whoever has it can keep the check green. If that happens, make a new check.

No request is sent while SSH, fail2ban, the firewall, WireGuard or its forwarding is down, when the list of security updates is missing or has expired, which takes a week, or when automatic updates have not worked for three days. A URL that answers with a redirect is refused: use the address it leads to. `journalctl -u wayhome-health` has the reason. The ping needs the firewall, and leaves out WireGuard when it is not set up.

It shows that the gateway can reach out, not that anyone can reach in: a missing port forward stays unseen.

To end it, delete `/etc/wayhome/health.curl` and run `sudo ./scripts/timers-setup.sh`.

### System Health

```bash
# Check system resources
htop
# or
top

# Disk usage
df -h

# Memory usage
free -h

# Network connections
ss -tulpn
```

## VPN Management

### Client Management

#### Add New VPN Client

```bash
# Generate new client configuration
sudo ./scripts/vpn-client-manager.sh add client-name

# Configuration saved to: /etc/wireguard/clients/client-name.conf
# Share this file with the client device
```

#### Remove VPN Client

```bash
# Remove client access
sudo ./scripts/vpn-client-manager.sh remove client-name

# Other clients stay connected
```

#### List Active Clients

```bash
# Show connected VPN clients
sudo wg show

# Detailed client information
sudo ./scripts/vpn-client-manager.sh list
```

### VPN Server Management

#### Restart VPN Service

```bash
# Restart WireGuard
sudo systemctl restart wg-quick@wg0

# Check service status
sudo systemctl status wg-quick@wg0
```

#### Update VPN Configuration

```bash
# Edit main VPN configuration
sudo nano /etc/wireguard/wg0.conf

# Restart service after changes
sudo systemctl restart wg-quick@wg0
```

### Client Device Setup

#### Windows

1. Install [WireGuard for Windows](https://www.wireguard.com/install/)
2. Import configuration file from `/etc/wireguard/clients/`
3. Activate tunnel

#### macOS

```bash
# Install WireGuard
brew install wireguard-tools

# Import configuration
sudo cp client-name.conf /etc/wireguard/
sudo wg-quick up client-name
```

#### iOS/Android

1. Install WireGuard app from App Store/Play Store
2. Scan QR code or import configuration file
3. Activate connection

#### Linux

```bash
# Install WireGuard
sudo apt install wireguard

# Import configuration
sudo cp client-name.conf /etc/wireguard/
sudo wg-quick up client-name

# Auto-start on boot
sudo systemctl enable wg-quick@client-name
```

## SSH Access

### Connecting to Your Pi

#### From External Network

```bash
# Using dynamic DNS hostname
ssh -p 2222 you@your-hostname.duckdns.org

# Using external IP (if static)
ssh -p 2222 you@your.external.ip.address
```

#### From Internal Network

```bash
# Direct internal IP
ssh -p 2222 you@192.168.1.100

# Or via VPN
ssh -p 2222 you@10.13.13.1
```

### SSH Key Management

#### Add New SSH Key

```bash
# On your Pi, add a new authorized key
echo "ssh-rsa AAAAB3N... user@device" >> ~/.ssh/authorized_keys
```

#### Remove SSH Key

```bash
# Edit authorized_keys file
nano ~/.ssh/authorized_keys

# Remove the unwanted key line
# Save and exit
```

#### Generate SSH Key Pair (on client)

```bash
# Generate new key pair
ssh-keygen -t ed25519 -C "your-email@example.com"

# Copy public key to Pi
# (password login is off after finalize, so ssh-copy-id no longer works)
scp -P 2222 ~/.ssh/id_ed25519.pub you@your-hostname.duckdns.org:   # from a computer that can log in
# On the Pi:
sudo ./scripts/ssh-setup.sh --ssh-key-file ~/id_ed25519.pub
```

## Service Management

### Core Services

#### SSH Service

```bash
# Restart SSH
sudo systemctl restart ssh

# Check SSH configuration
sudo sshd -T

# View SSH logs
sudo journalctl -u ssh
```

#### Firewall Management

```bash
# Check firewall status
sudo ufw status verbose

# Add new rule
sudo ufw allow from 192.168.1.0/24 to any port 443 proto tcp

# Remove rule
sudo ufw delete allow from 192.168.1.0/24 to any port 443 proto tcp

# Bring back the rules for SSH and WireGuard
sudo ./scripts/firewall-setup.sh
```

#### Fail2ban

```bash
# Check banned IPs
sudo fail2ban-client status sshd

# Unban IP address
sudo fail2ban-client set sshd unbanip 1.2.3.4

# Check fail2ban logs
sudo tail -f /var/log/fail2ban.log
```

### Custom Services

#### Add Custom Service

```bash
# Create service file
sudo nano /etc/systemd/system/my-service.service

# Enable and start
sudo systemctl enable my-service
sudo systemctl start my-service
```

## Monitoring & Maintenance

### System Monitoring

#### Resource Usage

```bash
# CPU and memory
htop

# Disk I/O
iotop

# Network usage
iftop

# System temperature
vcgencmd measure_temp
```

#### Log Monitoring

```bash
# System logs
sudo journalctl -f

# SSH access logs
sudo tail -f /var/log/auth.log

# VPN logs
sudo journalctl -u wg-quick@wg0 -f

# Firewall logs
sudo tail -f /var/log/ufw.log
```

### Automated Monitoring

#### Set Up Log Rotation

```bash
# Configure logrotate
sudo nano /etc/logrotate.d/wayhome

# Example configuration:
/var/log/wayhome/*.log {
    weekly
    rotate 4
    compress
    notifempty
    create 644 wayhome wayhome
}
```

#### Health Check Script

```bash
# Run periodic health checks
crontab -e

# Add line for hourly health check:
0 * * * * /opt/wayhome/scripts/health-check.sh
```

### Updates & Upgrades

#### System Updates

```bash
# Update package lists
sudo apt update

# Upgrade packages
sudo apt upgrade -y

# Upgrade distribution (caution!)
sudo apt full-upgrade

# Remove unnecessary packages
sudo apt autoremove
```

#### Wayhome Updates

```bash
# Update Wayhome
cd /opt/wayhome
git pull origin main

# Run update script if available
./scripts/update.sh
```

## Security Management

### Security Monitoring

#### Check for Intrusions

```bash
# Review authentication logs
sudo grep "Failed password" /var/log/auth.log

# Check fail2ban activity
sudo fail2ban-client status

# Review UFW logs
sudo tail -f /var/log/ufw.log
```

#### Security Audit

```bash
# Check listening services
sudo ss -tulpn

# Review user accounts
cat /etc/passwd

# Check sudo users
grep sudo /etc/group

# Review cron jobs
sudo crontab -l
```

### Hardening Maintenance

#### Update Security Rules

```bash
# Change fail2ban limits or the addresses it never bans (ignoreip), under a [sshd] line,
# in a file read after the one setup writes
sudo nano /etc/fail2ban/jail.d/zz-local.local

# Restart fail2ban
sudo systemctl restart fail2ban

# Update firewall rules
sudo ufw status numbered
sudo ufw delete [number]
```

## Backup & Recovery

### Keys and Settings

```bash
make backup
```

This writes `wayhome-backup-<date>.tgz` to your home directory and prints the command that copies it to your computer. It holds the WireGuard server and its clients, the SSH host keys and settings, the keys that can log in, and the DuckDNS and health ping settings.

The file is not encrypted. Whoever has it can connect to your home network as one of your VPN clients, pose as your gateway and, with DuckDNS set up, point your DuckDNS names elsewhere. A restore puts its files in place as root, so whoever can change it can take over the new gateway. Keep the copy where only you can read and change it, and delete the one on the Pi: a backup on the card is lost with the card.

Make a new one after adding or removing a VPN client or an SSH key. An older one brings back access that was removed since.

### Restore

A `pi-gateway-backup-<date>.tgz`, made before the project was called Wayhome, cannot be restored. Do not unpack it on the new card: setup refuses the card afterwards.

On a new card, with Raspberry Pi OS and **the same account names** as before:

```bash
# On the Pi, at its own screen and keyboard: the fingerprint of the new card
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub

# On your computer. Answer yes only to that fingerprint
scp -o UserKnownHostsFile=/dev/null wayhome-backup-<date>.tgz you@192.168.1.100:
ssh -o UserKnownHostsFile=/dev/null you@192.168.1.100

# On the Pi
sudo tar -xzpf ~/wayhome-backup-<date>.tgz -C /
git clone https://github.com/1mb-dev/wayhome.git
cd wayhome
sudo ./setup.sh --non-interactive
rm ~/wayhome-backup-<date>.tgz
sudo reboot
```

The new card has a host key of its own until the backup is unpacked, and whoever answers in its place gets every key. Without a screen, carry the file on a USB stick.

`--non-interactive` installs the VPN and the firewall too. Without it, setup asks. Firewall rules you added yourself are not in the backup.

VPN clients connect with the files they have, and SSH shows the host key your computer knows. If SSH was finalized, it is again: port 2222, keys only. Stay logged in until a key login on 2222 works. If the Pi has a new address, change the reservation and the port forwards in the router.

### System Backup

#### Full System Backup

```bash
# Create system image (external system)
sudo dd if=/dev/sdX of=pi-backup.img bs=4M status=progress

# Compress image
gzip pi-backup.img
```

#### Incremental Backup

```bash
# Backup important directories
sudo rsync -a --exclude='.cache' /home/ /mnt/backup/home/
sudo rsync -a /etc/ /mnt/backup/etc/
```

## Troubleshooting

### Common Issues

#### Can't Connect via SSH

```bash
# Check SSH service
sudo systemctl status ssh

# Verify port configuration
sudo sshd -T | grep '^port'

# Check firewall
sudo ufw status

# Test local connection
ssh -p 2222 you@localhost
```

#### VPN Not Working

```bash
# Check WireGuard status
sudo systemctl status wg-quick@wg0

# Verify configuration
sudo wg show

# Check firewall rules
sudo ufw status | grep 51820

# Test connectivity
ping 10.13.13.1
```

#### High CPU/Memory Usage

```bash
# Identify resource-heavy processes
htop
top

# Check for runaway processes
ps aux --sort=-%cpu | head -10
ps aux --sort=-%mem | head -10

# Restart problematic services
sudo systemctl restart service-name
```

### Performance Optimization

#### Reduce Memory Usage

```bash
# Adjust GPU memory split
sudo raspi-config
# Advanced Options > Memory Split > 16

# Disable unnecessary services
sudo systemctl disable bluetooth
sudo systemctl disable cups
```

#### Network Optimization

```bash
# Adjust network settings
echo 'net.core.rmem_max = 134217728' | sudo tee -a /etc/sysctl.conf
echo 'net.core.wmem_max = 134217728' | sudo tee -a /etc/sysctl.conf

# Apply changes
sudo sysctl -p
```

## Quick Reference Commands

```bash
# Service status
make status                          # What runs, who is connected

# VPN management
sudo wg show                        # Show VPN status
sudo ./scripts/vpn-client-manager.sh add <name>   # Add VPN client
sudo ./scripts/vpn-client-manager.sh list  # List VPN clients

# Logs
make logs                           # Recent logs
sudo journalctl -f                  # Live log stream
sudo tail -f /var/log/auth.log     # SSH access logs

# Security
sudo ufw status                     # Firewall status
sudo fail2ban-client status        # Intrusion detection
sudo ss -tulpn                     # Listening ports

# Backup
make backup                         # Keys and settings, in one file
```

---

**Next**: [Troubleshooting]({{ site.baseurl }}/operations/troubleshooting/) | **Previous**: [Setup Guide]({{ site.baseurl }}/getting-started/setup/)