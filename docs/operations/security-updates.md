---
layout: default
title: Security Updates
nav_order: 4
parent: Operations
---

# Security Best Practices

## Quick Security Checklist

- [ ] SSH key-based authentication only (disable password login)
- [ ] Custom SSH port configured (not default 22)
- [ ] Firewall enabled with minimal open ports
- [ ] fail2ban running and monitoring logs
- [ ] System packages updated regularly
- [ ] Strong VPN keys (WireGuard default is secure)
- [ ] Monitoring enabled for suspicious activity

## SSH Hardening

**Setup:**
- Disables root login
- Adds port 2222
- Allows SSH from the local network and the VPN only
- Bans addresses that keep failing, with fail2ban

**`sudo ./scripts/ssh-setup.sh --finalize`:**
- Disables password authentication
- Closes port 22
- Opens port 2222 to every address that reaches the machine

**Manual verification:**
```bash
# Check SSH configuration
sudo sshd -T | grep -E 'passwordauthentication|permitrootlogin'

# Verify fail2ban status
sudo fail2ban-client status sshd
```

## System Hardening

**Applied by `system-hardening.sh`:**
- Unattended Debian security and Raspberry Pi updates. When an update asks for a restart, the machine restarts at 04:00
- Kernel parameter hardening (sysctl)
- Network security settings
- Service hardening
- File system permissions

**Verify hardening:**
```bash
# Check kernel parameters
sudo sysctl net.ipv4.conf.all.rp_filter
sudo sysctl kernel.dmesg_restrict

# Review running services
systemctl list-units --type=service --state=running
```

**After an upgrade from v1.4.0 or older:** setup removes nothing that an older version left.

aide, rkhunter, chkrootkit and logwatch are not installed any more, and nor is the exim4 mail server that came with them. If nothing else on the Pi sends mail:

```bash
sudo apt purge aide aide-common rkhunter chkrootkit logwatch 'exim4*'
```

Private keys of the server and of removed VPN clients are still in old copies. The first command deletes the ones in fixed places, with the old configuration beside them. The second lists backups that were written elsewhere, for you to delete:

```bash
sudo rm -rf /etc/wireguard/keys /etc/wireguard/clients/archived /etc/pi-gateway/backups
sudo find / -xdev \( -name 'pi-gateway-backup-*.tar.gz' -o -path '*/pi-gateway/backups' -o -path '/var/backups/pi-gateway/*' -type d \)
```

## Firewall Configuration

**Default rules (UFW):**
- Deny all incoming by default
- Allow SSH from the local network and the VPN. After finalize, port 2222 from everywhere, rate limited
- Allow WireGuard VPN (51820/udp)
- Let VPN clients out, and nothing in to them

**Check firewall status:**
```bash
sudo ufw status verbose
sudo ufw show raw
```

## VPN Security

**WireGuard best practices:**
- Unique keys per client
- Rotate keys periodically (90 days recommended)
- Monitor active connections

**Manage VPN clients:**
```bash
# List clients
sudo ./scripts/vpn-client-manager.sh list

# Remove compromised client
sudo ./scripts/vpn-client-manager.sh remove <client-name>

# Generate new client
sudo ./scripts/vpn-client-manager.sh add <new-client>
```

## Monitoring & Alerts

**Key logs to monitor:**
```bash
# SSH authentication attempts
sudo journalctl -u ssh --since today

# Firewall blocks
sudo journalctl -k -g UFW -f

# fail2ban actions
sudo tail -f /var/log/fail2ban.log

# System authentication
sudo journalctl -t sudo -t sshd-session -f
```

## Updates & Maintenance

**Keep system secure:**
```bash
# Update packages
sudo apt update && sudo apt upgrade -y

# Update Pi Gateway
cd /path/to/pi-gateway
git pull
sudo ./setup.sh

# Check for security advisories
sudo apt list --upgradable
```

## Incident Response

**If compromised:**
1. Disconnect from network immediately
2. Change all SSH keys and VPN credentials
3. Review auth logs: `sudo journalctl -u ssh -g 'accepted|failed'`
4. Rebuild system from clean Pi Gateway installation
5. Report incident (see the [security policy](https://github.com/1mb-dev/pi-gateway/security/policy))

## Additional Hardening (Optional)

**For high-security environments:**
- Enable audit logging: `sudo apt install auditd`
- Use 2FA for SSH: `sudo apt install libpam-google-authenticator`
- Configure log forwarding to remote syslog server

## Security Resources

- [CIS Benchmark for Debian](https://www.cisecurity.org/benchmark/debian_linux)
- [SSH Hardening Guide](https://www.ssh.com/academy/ssh/sshd_config)
- [WireGuard Security](https://www.wireguard.com/formal-verification/)
- [fail2ban Documentation](https://fail2ban.readthedocs.io/)
