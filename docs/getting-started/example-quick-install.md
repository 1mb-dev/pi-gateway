---
title: Quick Install
nav_order: 1
parent: Example Guides
grand_parent: Getting Started
layout: default
---

# Quick Install

> **Not yet run on a Raspberry Pi.** CI runs the whole setup on Debian trixie, in containers. v1.4.0 cannot complete an install: use the `main` branch.

The steps are in [Quick Start]({{ site.baseurl }}/getting-started/quick-start/). This page lists what setup does and how to check it.

## What Setup Does

| Phase | Result |
|-------|--------|
| System Requirements | Stops on anything but Debian trixie or Raspberry Pi OS based on it |
| Dependencies | Updates the system, installs WireGuard, ufw, fail2ban and tools |
| System Hardening | Kernel settings, unattended updates, fail2ban, service and account limits |
| SSH Setup | Adds port 2222 beside 22, adds your key, turns off root login |
| VPN Setup | Creates the WireGuard server on UDP 51820 |
| Firewall | Denies incoming traffic except SSH and WireGuard |
| Timers, only if asked for | [DuckDNS updates]({{ site.baseurl }}/getting-started/example-setup-dynamic-dns/) and the [health ping]({{ site.baseurl }}/operations/daily-operations/#health-ping) |

It makes no login key on the Pi. The key you log in with is made on your computer and stays there.

## Check It

```bash
sudo ./scripts/service-status.sh
sudo ufw status verbose
sudo wg show
```

## Next Steps

1. [Finalize SSH]({{ site.baseurl }}/getting-started/example-configure-ssh/)
2. [Add VPN Clients]({{ site.baseurl }}/getting-started/example-add-vpn-clients/)
3. [Set Up Dynamic DNS]({{ site.baseurl }}/getting-started/example-setup-dynamic-dns/)
