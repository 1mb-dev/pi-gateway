---
title: Dynamic DNS
nav_order: 5
layout: default
---

# Dynamic DNS

Many home connections change their public address from time to time. Your phone and laptop then need a name that follows it. With a static address you need no name: give the address as the [endpoint]({{ site.baseurl }}/vpn-devices/#add).

## Check the address

At home, with any VPN off, compare two IPv4 addresses (the kind with four numbers): the internet (WAN) address on the router's status page and the one a website reports as yours. If they match, you have a public address.

If they differ, another router stands between yours and the internet. If there is a second box at home, such as the provider's modem in front of your router, set that box to bridge mode and compare again. If there is none, or they still differ, the provider shares one address between customers (CGNAT): a port forward on your router is not enough, and Wayhome does not work there. A name does not help, because it leads to the provider's router and not to yours. Ask the provider for a public address, static or changing.

## DuckDNS

Set the name up before you add VPN devices. One added earlier has to be [added again]({{ site.baseurl }}/vpn-devices/#change-a-device).

1. Log in at [duckdns.org](https://www.duckdns.org/), add a name and note the token.
2. On the gateway, in the `wayhome` directory, with your name in place of `home`:

```bash
sudo ./scripts/timers-setup.sh --duckdns home
```

It asks for the token, updates the name at once and then every 5 minutes. Only root can read the stored token. If no endpoint is stored, VPN devices added from then on connect to `home.duckdns.org`. Otherwise it prints the command that changes the endpoint. Setup can do the same in its first run, with the token in a file: see its [options]({{ site.baseurl }}/quick-start/#options).

A device that is connected while the address changes may need its tunnel switched off and on.

### Check it

On the gateway:

```bash
sudo systemctl start wayhome-duckdns && echo updated
getent ahostsv4 home.duckdns.org
```

The second command must print the public address the router shows. If the update fails, see [Troubleshooting]({{ site.baseurl }}/troubleshooting/#duckdns-and-the-health-ping).

### Change or end it

For another name or token, run the first command again. To end the updates:

```bash
sudo rm /etc/wayhome/duckdns.curl
sudo ./scripts/timers-setup.sh
```

The name stays stored as the endpoint. Before you add a device, store another, as below.

## Another provider

Many routers update a name themselves. Set it up there, then store the name on the gateway:

```bash
sudo ./scripts/vpn-client-manager.sh endpoint home.example.org
```
