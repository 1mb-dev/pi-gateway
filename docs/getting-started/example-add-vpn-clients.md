---
title: Add VPN Clients
nav_order: 2
parent: Example Guides
grand_parent: Getting Started
layout: default
---

# Add VPN Clients

Each device gets its own client. Run these on the Pi, in the `pi-gateway` directory.

## Add

```bash
sudo ./scripts/vpn-client-manager.sh add phone
```

This prints a QR code and writes `/etc/wireguard/clients/phone.conf`. The file holds the client's private key. Only root can read it.

If no endpoint is stored yet, set the name or address your router is reached at:

```bash
sudo ./scripts/vpn-client-manager.sh endpoint home.example.org
```

A client keeps the endpoint it was made with.

## DNS

The DNS server sees the name of every site a client looks up. Setup asks which one to use: `cloudflare`, `google` or your own. To change it:

```bash
sudo ./scripts/vpn-client-manager.sh dns google
sudo ./scripts/vpn-client-manager.sh dns 192.168.1.53
```

Give IPv4 addresses, with commas between them if there are two. A server on another machine in your network works, as long as it answers the gateway.

For a server on the gateway itself, give `10.13.13.1` and open its port to VPN clients:

```bash
sudo ./scripts/vpn-client-manager.sh dns 10.13.13.1
sudo ufw allow in on wg0 to any port 53
```

A client keeps the DNS server it was made with. To change one, remove it and add it again.

## Connect

**iOS and Android:** in the WireGuard app, tap "+", then scan the QR code. To see it again:

```bash
sudo ./scripts/vpn-client-manager.sh show phone
```

**macOS and Windows:** copy the file to the computer and import it in the WireGuard app. Delete the copy afterwards.

**Linux:** save it as `/etc/wireguard/gateway.conf`, mode 600, then `sudo wg-quick up gateway`. The file sets a DNS server, which needs `resolvconf` on Debian: `sudo apt install openresolv`.

All of the client's traffic goes through the Pi. The tunnel carries IPv4 only: IPv6 traffic is sent into it and stops there.

## List and Remove

```bash
sudo ./scripts/vpn-client-manager.sh list
sudo ./scripts/vpn-client-manager.sh remove phone
```

Removing ends the client's access at once. Other clients stay connected.

## Check

On the Pi, `sudo wg show` lists a recent handshake for a connected client. On the client, `ping 10.13.13.1` answers through the tunnel.

## Problems

**No handshake.** The router must forward UDP port 51820 to the Pi's current address, and the endpoint must resolve to the router. Test from another network, such as mobile data.

**A handshake, but nothing beyond the Pi.** Check that `sysctl net.ipv4.ip_forward` is 1 and that `sudo ufw status` is active. `sudo ./scripts/firewall-setup.sh` sets both.
