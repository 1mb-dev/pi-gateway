---
title: Quick Start
nav_order: 1
parent: Getting Started
layout: default
---

# Quick Start

> **Not yet run on a Raspberry Pi.** CI runs the whole setup on Debian trixie, in containers. v1.4.0 cannot complete an install: use the `main` branch.

## Before You Start

- A machine with Debian 13 (trixie), or a Raspberry Pi 4 or newer with Raspberry Pi OS based on it
- An account on it that can use `sudo`
- An SSH key on your own computer. `ssh-keygen -t ed25519` makes one
- A name or address your router is reached at, for the VPN. A [dynamic DNS name]({{ site.baseurl }}/getting-started/example-setup-dynamic-dns/) works

## 1. Run Setup

Copy your public key to the Pi, then run setup there:

```bash
# On your computer
scp ~/.ssh/id_ed25519.pub you@192.168.1.100:

# On the Pi
git clone https://github.com/1mb-dev/wayhome.git
cd wayhome
sudo ./setup.sh --ssh-key-file ~/id_ed25519.pub --endpoint home.example.org
```

Setup asks which parts to install. `--non-interactive` installs everything and asks nothing. `--dry-run` prints the changes and makes none.

## 2. End Password Login

Setup leaves password login on, for the local network only, so that a missing key cannot lock you out. Log in with your key on port 2222 and leave that session open:

```bash
ssh -p 2222 you@192.168.1.100
```

Then, on the Pi:

```bash
sudo ./scripts/ssh-setup.sh --finalize
```

This ends password login and port 22, and opens port 2222 to every address that reaches the Pi. It refuses when no key login is open on 2222.

## 3. Set Up the Router

1. Reserve the Pi's current address (DHCP reservation). A changed address breaks the forward.
2. Forward UDP port 51820 to the Pi, for the VPN.
3. Forward TCP port 2222 only if you want SSH from outside without the VPN, and only after `--finalize`.

## 4. Add a VPN Client

```bash
sudo ./scripts/vpn-client-manager.sh add phone
```

See [Add VPN Clients]({{ site.baseurl }}/getting-started/example-add-vpn-clients/).

## If Something Fails

Setup stops at the first phase that fails and says why. Fix it and run setup again: finished parts, keys and VPN clients are kept. Details are in `/var/log/wayhome/setup.log`. See also [Troubleshooting]({{ site.baseurl }}/operations/troubleshooting/).
