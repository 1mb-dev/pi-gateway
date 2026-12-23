---
title: VPN devices
nav_order: 3
layout: default
---

# VPN devices

Each phone or laptop gets its own client, with its own key. Commands run on the gateway, in the `wayhome` directory, unless the text says otherwise.

## Add

```bash
sudo ./scripts/vpn-client-manager.sh add phone
```

This prints a QR code and writes `/etc/wireguard/clients/phone.conf`. The file holds the device's private key, and only root can read it.

If it says `No endpoint is stored`, store the endpoint, the static address or the name your router is reached at. Then add the device again:

```bash
sudo ./scripts/vpn-client-manager.sh endpoint home.example.org
```

## Connect

**Phone or tablet:** in the [WireGuard app](https://www.wireguard.com/install/), tap "+" and scan the QR code. To see the code again: `sudo ./scripts/vpn-client-manager.sh show phone`

**Mac or Windows:** add the device, then print its configuration as text:

```bash
sudo ./scripts/vpn-client-manager.sh add laptop
sudo ./scripts/vpn-client-manager.sh show laptop
```

Copy the text, from `[Interface]` to the `PersistentKeepalive` line, into a file `laptop.conf` on the laptop. Import it in the WireGuard app, then delete the file.

**Linux:** on the laptop, install WireGuard, on Debian with `sudo apt install wireguard-tools openresolv`. Save the same text as `/etc/wireguard/gateway.conf`, mode 600, then run `sudo wg-quick up gateway`.

To check, use another network, such as mobile data. `ping 10.13.13.1` on the device answers through the tunnel, and `sudo ./scripts/service-status.sh` on the gateway shows the last handshake.

## What a device reaches

- **The internet, from the home connection.** All of the device's traffic goes through the gateway, at the home connection's upload speed at most.
- **The home network**, all of it: setup sets no limit per device. A network on a second network card of the gateway is not included, and the firewall lets VPN devices open no connection to each other.
- **The gateway**, at `10.13.13.1`: `ssh -p 2222 you@10.13.13.1`. Services on it need [an open port](#open-a-port).

For machines at home, use the address they have there, such as `http://192.168.1.20`. A firewall on them has to let the gateway's address in. Names ending in `.local` do not cross the tunnel. If your router knows your machines by name, make it the [DNS server](#dns) and those names can work too.

Two limits:

- **The same address range.** Where the network you are on uses the same addresses as home, those addresses can lead to that network, and machines at home then do not answer. Mobile data avoids it. The gateway stays reachable at `10.13.13.1`.
- **IPv4 only.** The device's configuration sends IPv6 into the tunnel, where it stops.

## Open a port

A service installed on the gateway is closed to other machines until you open its port. For one on port 443, to VPN devices:

```bash
sudo ufw allow in on wg0 to any port 443 proto tcp
```

They find it at `https://10.13.13.1`. A service that listens on `127.0.0.1` alone stays out of reach: let it listen on every address.

To the home network as well:

```bash
sudo ufw allow from 192.168.1.0/24 to any port 443 proto tcp
```

`sudo ufw delete` and the rest of the line takes a rule back. Setup keeps your rules when it runs again.

**Docker goes past the firewall.** A port published with `-p 8088:80` is open to VPN devices, the home network and any other address that reaches the gateway, without a rule, and `ufw status` does not show it. Publish it as `-p 10.13.13.1:8088:80` for VPN devices, or as `-p 127.0.0.1:8088:80` for the gateway. A home machine that routes `10.13.13.1` through the gateway still gets in, and with Debian's `docker.io` one that routes `127.0.0.1` does too, so give the service a login.

## Send only home traffic

One device can keep its other traffic out of the tunnel. In its own WireGuard configuration, change the `AllowedIPs` line: replace `0.0.0.0/0, ::/0` with the VPN network and the home network. The addresses after them are the DNS servers, and stay. With the default DNS servers and a home network of `192.168.1.0/24`:

```
AllowedIPs = 10.13.13.0/24, 192.168.1.0/24, 1.1.1.1/32, 1.0.0.1/32
```

The rest then leaves from the network the device is on, IPv6 included. On Linux, such a tunnel may not start on a network with the home address range, the home network itself included.

## DNS

The DNS server sees the name of every site a device looks up. Setup asks which one to use: `cloudflare`, `google` or your own. To change it for devices added later:

```bash
sudo ./scripts/vpn-client-manager.sh dns google
sudo ./scripts/vpn-client-manager.sh dns 192.168.1.1
```

A server on the home network, the router included, has to answer requests from the gateway's address. For a server on the gateway itself, give `10.13.13.1` and open its port:

```bash
sudo ./scripts/vpn-client-manager.sh dns 10.13.13.1
sudo ufw allow in on wg0 to any port 53
```

## Change a device

A device keeps the endpoint and the DNS server it was made with. To give it others, remove it, add it again and connect it with the new code.

## List and remove

```bash
sudo ./scripts/vpn-client-manager.sh list
sudo ./scripts/vpn-client-manager.sh remove phone
```

Removing ends the device's access at once. The others stay connected. Then make a new [backup]({{ site.baseurl }}/operations/#back-up) in place of the older ones.
