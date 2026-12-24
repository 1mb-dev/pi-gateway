---
title: Operations
nav_order: 6
layout: default
---

# Operations

Commands run on the gateway, in the `wayhome` directory, unless the text says otherwise.

## Status

```bash
sudo ./scripts/service-status.sh
```

It checks SSH, fail2ban, the firewall, the VPN, updates, the disk and the timers, and lists each VPN device with its last handshake. It changes nothing. It exits 0 when all is well, 1 when something failed and 2 when something needs a look.

After a restart, SSH, the firewall, fail2ban and the VPN start by themselves.

## Health ping

If the gateway goes down while you are away, you find out when you need it. To hear of it earlier, let it request a URL every 15 minutes while it is well. A service that expects the request tells you when it stays away, after a power cut or a dead card too.

1. Make a check at a service such as [healthchecks.io](https://healthchecks.io/), or at one you host outside your home. Set its period to 15 minutes and its grace time to an hour.
2. Give its URL to the gateway:

```bash
sudo ./scripts/timers-setup.sh --health-url https://hc-ping.com/your-check
```

No request is sent while SSH, fail2ban, the firewall, WireGuard or its forwarding is down, or when updates have stopped working. The ping shows that the gateway reaches out. It does not test the port forward.

To end it, delete `/etc/wayhome/health.curl` and run `sudo ./scripts/timers-setup.sh`.

## Change the network

After a move from Wi-Fi to a cable or back, or to another home address range, first redo the reservation and port forwards if the router is new or the gateway's address changed. Then run `sudo ./scripts/firewall-setup.sh`: the rules name the network card. Until SSH is finalized they name the home network too, so a new address range shuts SSH from there. Run the script over the VPN then, or with a screen and keyboard on the gateway.

## Update

[System updates]({{ site.baseurl }}/quick-start/#what-setup-changes) install by themselves. To update Wayhome:

```bash
git pull
sudo ./setup.sh
```

Setup can run again at any time. It keeps keys, VPN devices, settings and a finalized SSH.

## Back up

```bash
sudo ./scripts/backup.sh
```

This writes one file to your home directory and prints the commands that copy it to your computer and delete it from the gateway. It holds what a new system needs to become this gateway: the keys of the gateway and its VPN devices, SSH host keys and settings, the keys that can log in, and the DuckDNS token and health URL if you set them. Firewall rules you added are not in it: note them.

The file is not encrypted. Whoever has it can join your VPN, pose as the gateway and, with DuckDNS, point your name elsewhere. Whoever can change it can take over the system it is restored to. Keep it where only you can read and change it.

Make a new one after you add or remove a VPN device or an SSH key, and delete the older ones: they bring back access you removed.

## Restore

VPN devices need no change after a restore: the backup holds the keys they know.

Start from a fresh system, [prepared]({{ site.baseurl }}/quick-start/) with **the same account names** as before. With a screen and keyboard on it, print the fingerprint of its host key:

```bash
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

Then, on your computer, each of these commands shows a fingerprint and asks whether to go on. Answer yes only if it is the one you printed: another machine answering in its place would get every key. Without a screen there is nothing to compare, so carry the file over on a USB stick.

```bash
scp -o UserKnownHostsFile=/dev/null wayhome-backup-<date>.tgz you@192.168.1.100:
```

```bash
ssh -o UserKnownHostsFile=/dev/null you@192.168.1.100
```

On the gateway. If it had no VPN, leave `--non-interactive` out of the last line and answer no to the VPN:

```bash
sudo apt-get update
sudo apt-get install -y git
sudo tar -xzpf ~/wayhome-backup-<date>.tgz -C /
git clone https://github.com/1mb-dev/wayhome.git
cd wayhome
sudo ./setup.sh --non-interactive
```

If SSH was finalized, it is again: port 2222, keys only. Leave the session open until `ssh -p 2222 you@192.168.1.100` works in a new terminal. Then:

```bash
rm ~/wayhome-backup-<date>.tgz
sudo reboot
```

If the gateway has a new address, change the reservation and the forwards in the router. Add the firewall rules you noted.

## A lost device

1. End its VPN access: `sudo ./scripts/vpn-client-manager.sh remove phone`
2. If it held an SSH key, [remove the key]({{ site.baseurl }}/ssh/#remove-a-key) and run `sudo reboot`, which ends open sessions. If `~/.ssh/authorized_keys` has a line you do not know, [rebuild the gateway](#a-gateway-someone-else-got-into).
3. Make a new [backup](#back-up) in place of the older ones.
4. If it held a backup file, the gateway's keys are out: [rebuild the gateway](#a-gateway-someone-else-got-into).

From away, this takes another device that can log in.

## A gateway someone else got into

It holds the private keys of all its VPN devices, so they count as known.

1. Disconnect it and remove the port forwards.
2. Install a fresh system and follow the [quick start]({{ site.baseurl }}/quick-start/). Give the account a new password. Do not restore a backup: it brings the same keys back.
3. Delete the old tunnel on every VPN device, then add each again. Get a new DuckDNS token and a new health URL if you used them.

## Leave

There is no uninstall. Remove the port forwards in the router, then reinstall the system. Delete the tunnel on each device, the backups, and the DuckDNS name and health check if you made them.
