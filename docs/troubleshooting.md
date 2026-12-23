---
title: Troubleshooting
nav_order: 7
layout: default
---

# Troubleshooting

Start with `sudo ./scripts/service-status.sh`, in the `wayhome` directory on the gateway. Most messages name the command that helps. This page covers those that need more.

## VPN

**`no handshake since the VPN started`**, or an old **`last handshake`**<br>
A connected device shakes hands about every two minutes. Turn the device's Wi-Fi off, switch the tunnel off and on, and watch for its packets on the gateway:

```bash
sudo tcpdump -ni any udp port 51820
```

*Nothing arrives:* the fault is before the gateway.

1. The router forwards UDP port 51820 to the gateway's address, and that address is reserved.
2. `sudo ./scripts/vpn-client-manager.sh endpoint` prints what new devices connect to. It must be the router's public address, or a name that resolves to it (`getent ahostsv4 <name>`). A device made with another one has to be removed and added again.
3. The router has [a public address]({{ site.baseurl }}/dynamic-dns/#check-the-address).
4. The network the device is on lets it out. Some guest networks block VPNs.

*Packets arrive, and still no handshake:* run `sudo ./scripts/firewall-setup.sh`, which opens the port on the gateway. If that does not help, remove the device and add it again.

**`Forwarding is off, so VPN clients reach only this machine`**<br>
`sudo ./scripts/firewall-setup.sh` turns it on.

**A handshake, but a machine at home does not answer.** Use its address, not a `.local` name. The network you are on can also have [the same address range]({{ site.baseurl }}/vpn-devices/#what-a-device-reaches) as home: try mobile data. If the gateway has moved between Wi-Fi and cable, run `sudo ./scripts/firewall-setup.sh`.

**`wg0.conf is missing, so it cannot start again`**<br>
Copy your newest [backup]({{ site.baseurl }}/operations/#back-up) to your home directory on the gateway, and take the file from it:

```bash
sudo tar -xzpf ~/wayhome-backup-<date>.tgz -C / etc/wireguard/wg0.conf
rm ~/wayhome-backup-<date>.tgz
sudo systemctl restart wg-quick@wg0
```

If devices changed after that backup, the ones you removed are back: `sudo ./scripts/vpn-client-manager.sh list` names each as a peer without a file, and the next entry ends its access. Then remove and add the ones made since.

If the restart fails because `wg0` already exists, run `sudo ip link delete wg0` and restart again. Without a backup, `sudo ./scripts/vpn-setup.sh` makes a server with a new key. Restart it the same way, then remove and add every device.

**`Peer ... has access but no file`**<br>
`/etc/wireguard/wg0.conf` lets in a key that no listed device has. Unless you added it by hand, delete its `[Peer]` section and run `sudo systemctl restart wg-quick@wg0`. If you cannot account for it, someone else may have put it there: see [A gateway someone else got into]({{ site.baseurl }}/operations/#a-gateway-someone-else-got-into).

## Setup

**`Setup stopped: ... failed`**<br>
The reason is above that line, the details in `/var/log/wayhome/setup.log`, which takes `sudo` to read. Fix it and run setup again: what is done stays.

**`This is ... Setup changes SSH and the firewall, and is tested on Debian 13 (trixie) only`**<br>
Install Debian 13, or Raspberry Pi OS based on it. There is no option to go on.

**`SSH still accepts passwords, and these rules open it to every address`**<br>
A firewall rule of your own opens an SSH port. Delete it as the message says, then run setup again.

**`Someone is logged in over SSH from ..., outside the local network, and could not come back`**<br>
The new firewall rules would shut that session out. If it is yours, run setup from the home network, or allow your network with the command shown. If not, someone else can log in: end the session with the other command, then see [A gateway someone else got into]({{ site.baseurl }}/operations/#a-gateway-someone-else-got-into).

**`The SSH settings here take keys only, and ... has none`**, **`The SSH settings here let in only: ...`**<br>
A restored backup brought SSH settings that would not let this account log in. Use the account names from before, with their keys in `~/.ssh/authorized_keys`.

## SSH

**`There is no key login on port 2222 from another machine`**<br>
Finalize wants to see one. Open `ssh -p 2222 you@192.168.1.100` on your computer and leave it open. If it asks for the account's password, it is not using the key. A key with options in front of it does not count.

**`The private half of the key ... is on this machine, and the key can log in`**<br>
Its private half is on the gateway. Remove its line from `authorized_keys`, and log in with a key made on your computer.

**`Another sshd configuration file overrides ...`**, **`The sshd configuration has a Match block`**<br>
Look in `/etc/ssh/sshd_config` and `/etc/ssh/sshd_config.d`. Remove the setting or the block, then run the script again.

**`sshd should listen on: ... It listens on: ...`**<br>
Another program can hold the port. `sudo ss -Hltnp` names it.

**No login any more.** See [Locked out]({{ site.baseurl }}/ssh/#locked-out).

## Updates

**`The list of security updates is out of date or missing`**<br>
`sudo apt-get update` prints the reason.

**`Last automatic update: none in three days`**<br>
`sudo journalctl -u apt-daily-upgrade` has the reason.

## DuckDNS and the health ping

`sudo journalctl -u wayhome-duckdns` and `sudo journalctl -u wayhome-health` have the reason for a failed run.

**`DuckDNS refused the update`**<br>
The name is not in the account, or the token is wrong. Run `sudo ./scripts/timers-setup.sh --duckdns home` again.

**`curl: (6)`**, **`curl: (7)`**, **`curl: (28)`**<br>
The gateway cannot resolve the name, or cannot reach the service.

**`the health URL answers with a redirect`**<br>
Give `--health-url` the address it leads to.

## Something else

[Open an issue](https://github.com/1mb-dev/wayhome/issues) with the message and the system it came from. Leave out keys, tokens and your public address.
