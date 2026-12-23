---
title: Set Up Dynamic DNS
nav_order: 4
parent: Example Guides
grand_parent: Getting Started
layout: default
---

# Set Up Dynamic DNS

Most home connections change their public address now and then. VPN clients need a name that follows it.

## DuckDNS

> CI runs this against a stand-in for DuckDNS. No update to the real service has been run.

1. Log in at [duckdns.org](https://www.duckdns.org/), add a name, and note the token shown there.
2. On the Pi, in the `pi-gateway` directory, with your name in place of `home`:

```bash
sudo ./scripts/timers-setup.sh --duckdns home
```

It asks for the token, updates the name at once and then every 5 minutes. The token is stored in `/etc/pi-gateway/duckdns.curl`, readable by root only. If no endpoint is stored yet, new VPN clients connect to `home.duckdns.org`.

Setup takes the same option. There the token comes from a file:

```bash
sudo ./setup.sh --ssh-key-file ~/id_ed25519.pub --duckdns home --duckdns-token-file ~/token
rm ~/token
```

### Check It

```bash
sudo systemctl start pi-gateway-duckdns && echo updated
systemctl list-timers 'pi-gateway-*'
getent ahostsv4 home.duckdns.org
```

The name must resolve to the public address the router shows. If the router shows another address than the one the name gets, the provider shares one address between customers (CGNAT), and no port forward can work.

### Change or End It

For another name or token, run the command again. New VPN clients then get the new name, unless you stored another endpoint. Clients added earlier keep the endpoint they were made with. To end it:

```bash
sudo rm /etc/pi-gateway/duckdns.curl
sudo ./scripts/timers-setup.sh
```

## Another Provider

Many routers update a name themselves. Set it up there, or with the provider's own client, then store the name on the Pi:

```bash
sudo ./scripts/vpn-client-manager.sh endpoint home.example.org
```

## Problems

`journalctl -u pi-gateway-duckdns` has the reason.

| Message | Meaning |
|---------|---------|
| `DuckDNS refused the update` | The name is not in the account, or the token is wrong |
| `curl: (6)` | The Pi cannot resolve names |
| `curl: (7)` or `curl: (28)` | DuckDNS cannot be reached |

## Next Steps

- [Add VPN Clients]({{ site.baseurl }}/getting-started/example-add-vpn-clients/)
- [Daily Operations]({{ site.baseurl }}/operations/daily-operations/)
