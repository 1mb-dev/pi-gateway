---
layout: home
title: Wayhome by 1mb
nav_order: 1
---

# Wayhome

**Your home internet and home network, from anywhere**

Wayhome by 1mb sets up a personal gateway: a Raspberry Pi on your home router that your phone and laptop connect back to. While you are away they use your home internet connection, and reach your home network and the gateway itself.

[wayhome.1mb.dev](https://wayhome.1mb.dev/) has it on one page: check your home, set up the gateway, add your phone.

WireGuard carries their traffic straight home. SSH gives a shell on the gateway. From outside both need a key, and setup opens nothing else.

## Who it is for

Someone who wants their home connection while away, has a [public address]({{ site.baseurl }}/dynamic-dns/#check-the-address), static or changing, can forward a port on the router and is at home in a terminal.

## Where it runs

Raspberry Pi OS based on Debian 13, or Debian 13 on another machine. Start from a fresh system: setup changes its settings and closes its incoming ports, there is no uninstall, and updates can restart it at 04:00. Services of your own can run on it too, on [ports you open]({{ site.baseurl }}/vpn-devices/#open-a-port). Away from home, a device is as fast as the home connection's upload at most, and cannot connect from a network that blocks VPNs. [What setup changes]({{ site.baseurl }}/quick-start/#what-setup-changes) has the list.

## What it is not

- Not a mesh or a relay: where the provider shares one address between customers (CGNAT), it does not work.
- Not anonymity: VPN traffic leaves from the home connection.
- Not a way to publish services to the internet.
- Not a wall inside your home: setup does not limit what a VPN device reaches on the home network.

## Pages

- [Quick start]({{ site.baseurl }}/quick-start/): prepare the machine, run setup, connect a phone or laptop
- [VPN devices]({{ site.baseurl }}/vpn-devices/): add phones and laptops, open a port for a service on the gateway, choose the DNS server
- [SSH]({{ site.baseurl }}/ssh/): end password login, add a phone's or laptop's key, get back in
- [Dynamic DNS]({{ site.baseurl }}/dynamic-dns/): a name that follows your address
- [Operations]({{ site.baseurl }}/operations/): status, updates, backup, restore, a lost device
- [Troubleshooting]({{ site.baseurl }}/troubleshooting/): no connection, and what the messages mean
