---
layout: home
title: Wayhome by 1mb
nav_order: 1
has_children: false
---

# Wayhome Documentation

> **Not yet run on a Raspberry Pi.** CI runs the whole setup on Debian trixie, in containers. v1.4.0 cannot complete an install: use the `main` branch.

**Your network, your gateway, your control.**

Wayhome by 1mb is a gateway for reaching a self-hosted network from outside, on a machine you own. Remote connections come in over WireGuard or SSH, each with a key, and the firewall refuses the rest. They end at your machine, not at a company's.

## Quick Links

- **[Quick Start]({{ site.baseurl }}/getting-started/)**: Installation
- **[Setup Guide]({{ site.baseurl }}/getting-started/setup/)**: Step-by-step installation
- **[Guides]({{ site.baseurl }}/guides/)**: Task-focused documentation
- **[Operations]({{ site.baseurl }}/operations/)**: Daily management and troubleshooting
- **[Development]({{ site.baseurl }}/development/)**: Contributing and extending

## What is Wayhome?

Wayhome is a set of scripts for Debian 13. A Raspberry Pi is the recommended device, not a requirement. The scripts set up:

- **SSH hardening**: Keys only once finalized, fail2ban protection
- **WireGuard VPN**: Encrypted remote access to home network
- **Firewall protection**: UFW with secure defaults
- **System hardening**: Security best practices applied

## Requirements

- A Raspberry Pi 4 or 5, recommended, or another machine
- Debian 13 (trixie), or Raspberry Pi OS based on it
- 32GB+ of storage
- Administrator access to router
- SSH client for initial access

## Where to Start

**New to Wayhome?**
→ Start with [Quick Start Guide]({{ site.baseurl }}/getting-started/)

**Ready to dive deep?**
→ Read [System Architecture]({{ site.baseurl }}/guides/architecture/)

**Need help?**
→ Check [Troubleshooting]({{ site.baseurl }}/operations/troubleshooting/)

**Want to contribute?**
→ See [Development Guide]({{ site.baseurl }}/development/)

---

## Navigation

<div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(250px, 1fr)); gap: 20px; margin: 20px 0;">

<div style="border: 1px solid #e0e0e0; padding: 15px; border-radius: 5px;">
  <h3><a href="{{ site.baseurl }}/getting-started/">Getting Started</a></h3>
  <p>Installation, setup, and first steps</p>
</div>

<div style="border: 1px solid #e0e0e0; padding: 15px; border-radius: 5px;">
  <h3><a href="{{ site.baseurl }}/guides/">Guides</a></h3>
  <p>SSH, VPN, firewall, and architecture</p>
</div>

<div style="border: 1px solid #e0e0e0; padding: 15px; border-radius: 5px;">
  <h3><a href="{{ site.baseurl }}/operations/">Operations</a></h3>
  <p>Daily management, monitoring, troubleshooting</p>
</div>

<div style="border: 1px solid #e0e0e0; padding: 15px; border-radius: 5px;">
  <h3><a href="{{ site.baseurl }}/development/">Development</a></h3>
  <p>Contributing, testing, extending</p>
</div>

<div style="border: 1px solid #e0e0e0; padding: 15px; border-radius: 5px;">
  <h3><a href="{{ site.baseurl }}/reference/">Reference</a></h3>
  <p>Technical deep-dive, blog, FAQ</p>
</div>

</div>

---

**Version:** v1.4.0
**License:** MIT
**GitHub:** [1mb-dev/wayhome](https://github.com/1mb-dev/wayhome)
