---
title: Quick start
nav_order: 2
layout: default
---

# Quick start

From a fresh system on the home router to a phone or laptop that uses the home connection from outside.

## Before you start

- A Raspberry Pi or another machine, with 1 GB of memory or more and 2 GB of free storage. Start from a fresh system: setup [changes its settings and closes its ports](#what-setup-changes).
- A screen and a keyboard you can connect to it. If SSH shuts you out, they are the way back in.
- A router with a public address, on which you can forward a port. [Check the address]({{ site.baseurl }}/dynamic-dns/#check-the-address) first.
- An SSH key on your computer. `ssh-keygen -t ed25519` makes one.

In the examples, `you` is your account on the gateway and `192.168.1.100` its address.

## 1. Prepare the machine

**A Raspberry Pi:**

1. In [Raspberry Pi Imager](https://www.raspberrypi.com/software/), choose Raspberry Pi OS Lite, the release based on Debian 13 (trixie). In its settings, set an account name and a password, and switch on SSH with password login.
2. Put the card in, connect the machine to the router with a cable and power it on.
3. Find its address in the router's list of devices. `ping raspberrypi.local`, or the hostname you set, shows it too.

The 64-bit and the 32-bit system are both accepted.

**Another machine:** install Debian 13 with the SSH server. Leave the root password empty in the installer, so that your account can use `sudo`.

## 2. Run setup

On your computer:

```bash
scp ~/.ssh/id_ed25519.pub you@192.168.1.100:
```

```bash
ssh you@192.168.1.100
```

On the gateway:

```bash
sudo apt-get update
sudo apt-get install -y git
git clone https://github.com/1mb-dev/wayhome.git
cd wayhome
```

Then run setup. VPN devices need an endpoint, the address or name your home is reached at. There are two ways.

**A static public address, or a name your router keeps up to date:** give either as the endpoint.

```bash
sudo ./setup.sh --ssh-key-file ~/id_ed25519.pub --endpoint 203.0.113.10
```

**An address that changes:** add a name at [duckdns.org](https://www.duckdns.org/), `home` in this example, and copy its token. Run setup and press Enter when it asks what VPN clients connect to.

```bash
sudo ./setup.sh --ssh-key-file ~/id_ed25519.pub
```

When setup has finished, run this. It stores the name, asks for the token and keeps the name pointed at your home.

```bash
sudo ./scripts/timers-setup.sh --duckdns home
```

Settle this before you add a device: it [keeps the endpoint it was made with]({{ site.baseurl }}/vpn-devices/#change-a-device). [Dynamic DNS]({{ site.baseurl }}/dynamic-dns/) has the check, and other providers.

Setup asks a few questions before it changes anything. Answer yes to the VPN. If a phase fails, setup stops and says why. Fix it and run setup again.

## 3. End password login

Password login stays on for the local network and VPN devices, so that a missing key cannot lock you out. From your computer, log in with the key and leave the session open:

```bash
ssh -p 2222 you@192.168.1.100
```

Then, on the gateway, in the `wayhome` directory:

```bash
sudo ./scripts/ssh-setup.sh --finalize
```

Finalize ends password login and port 22, and opens port 2222 to every address that reaches the gateway. Check in a new terminal on your computer that the login on 2222 still works before you close the first session.

## 4. Set up the router

1. Reserve the gateway's address (DHCP reservation), so that it stays the same. A changed address breaks the forward.
2. Forward UDP port 51820 to the gateway: the router then passes on what arrives there from the internet.
3. Only after password login has ended, and only if you want SSH without the VPN: forward TCP port 2222.

## 5. Connect a phone or laptop

Install the [WireGuard app](https://www.wireguard.com/install/) on the device. On the gateway, add it:

```bash
sudo ./scripts/vpn-client-manager.sh add phone
```

Scan the QR code in the app. A laptop is added the same way and [takes its configuration as text]({{ site.baseurl }}/vpn-devices/#connect). Turn the phone's Wi-Fi off, so that it comes in from outside, and switch the tunnel on. Websites then see your home address. Open something at home by its address too, such as the router's own page.

On the gateway, `sudo ./scripts/service-status.sh` lists the phone with its last handshake, the last time the two agreed on keys. If there is none, see [Troubleshooting]({{ site.baseurl }}/troubleshooting/#vpn).

Next: [a shell from your phone]({{ site.baseurl }}/ssh/#add-a-key), or [a port for a service on the gateway]({{ site.baseurl }}/vpn-devices/#open-a-port).

## 6. Restart once

On the gateway, `sudo reboot` makes updated software run. Then make a [backup]({{ site.baseurl }}/operations/#back-up).

Before you travel, set up a second device that can log in: without one, a [lost device]({{ site.baseurl }}/operations/#a-lost-device) keeps its access until you are home.

## What setup changes

- **Packages:** upgrades all, then installs what it uses and a few tools for the terminal.
- **Updates:** Debian security updates install by themselves, on a Raspberry Pi all updates from its own archives too. When one asks for a restart, the machine restarts at 04:00.
- **SSH:** adds port 2222 and your key. Root cannot log in, nor can accounts that did not run setup.
- **Firewall:** closes incoming ports except SSH and UDP 51820, to the home network and VPN devices too. Rules you add stay. Ports [a Docker container publishes]({{ site.baseurl }}/vpn-devices/#open-a-port) get past it.
- **fail2ban:** five failed logins in ten minutes ban an address for an hour, longer for repeats.
- **System:** network and kernel settings, process limits, a umask of 027, password aging for new accounts, no password login for root and system accounts.
- **Off:** Bluetooth, avahi, CUPS, ModemManager and triggerhappy. Without avahi, `raspberrypi.local` stops working: use the address.

## Options

| Option | Meaning |
|---|---|
| `--ssh-key-file FILE` | Let the public keys in FILE log in |
| `--ssh-key 'KEY'` | The same, for one key given as text |
| `--endpoint HOST` | Name or address VPN devices connect to |
| `--dns SERVER` | DNS server for VPN devices: `cloudflare` (default), `google` or IPv4 addresses with commas |
| `--duckdns NAME` | Keep `NAME.duckdns.org` pointed at this network |
| `--duckdns-token-file FILE` | The DuckDNS token, needed with `--duckdns`. Delete the file afterwards |
| `--health-url URL` | Request URL every 15 minutes while the gateway is well |
| `--non-interactive` | Install everything, ask nothing |
| `--dry-run` | Print the changes, make none |
