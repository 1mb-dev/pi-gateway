# Wayhome

[![Release](https://img.shields.io/github/v/release/1mb-dev/wayhome)](https://github.com/1mb-dev/wayhome/releases)
[![License](https://img.shields.io/github/license/1mb-dev/wayhome)](LICENSE)

> **Not yet run on a Raspberry Pi.** CI runs the whole setup on Debian trixie, in containers. v1.4.0 cannot complete an install: use the `main` branch.

**Your network, your gateway, your control.**

## Overview

Wayhome by 1mb is a gateway for reaching a self-hosted network from outside, on a machine you own. Remote connections come in over WireGuard or SSH, each with a key, and the firewall refuses the rest. They end at your machine, not at a company's.

It is a set of scripts for Debian 13, to read first and then run. A Raspberry Pi is the recommended device, not a requirement.

## When to Use This

Wayhome is for you if:
- You want SSH hardening, VPN, and firewall configured together as a single setup
- You prefer an opinionated configuration over assembling pieces yourself

Consider alternatives if:
- You only need a VPN — [PiVPN](https://pivpn.io/) is simpler for WireGuard-only setups
- You want fine-grained control over every setting — manual setup gives you that
- Your network has no public address, or you cannot forward a port on the router: there is no relay, so Wayhome does not work there

## Installation

```bash
# Clone the repository
git clone https://github.com/1mb-dev/wayhome.git
cd wayhome

# On the gateway, from the account you log in with
sudo ./setup.sh
```

Setup leaves password login on for the local network. Log in with a key on port 2222, then end password login and port 22:

```bash
sudo ./scripts/ssh-setup.sh --finalize
```

Port 2222 is then open to every address that reaches the machine, keys only.

## Features

**Core Security:**
- SSH with keys only, once finalized, and fail2ban
- WireGuard VPN server with client management
- Firewall configuration (UFW) with secure defaults
- System security hardening

**Upkeep:**
- One file with the keys and settings a new card needs
- DuckDNS updates, optional
- A health ping that stops when the gateway is not well, optional

## Requirements

### Hardware
- A Raspberry Pi 4 or 5, recommended, or another machine
- 32GB+ of storage
- Reliable power supply & network connection

### Software
- Debian 13 (trixie), or Raspberry Pi OS based on it
- Administrator access to home router
- A name that follows your public address, if it changes: a DuckDNS account, or a router that updates one
- SSH client for initial access

Extensions and remote desktop are not in this tree. v1.4.0 is the last release that carries them; they are unmaintained, and some open unauthenticated ports.

Wayhome was called Pi Gateway before. Setup refuses an install or a backup made under that name: start from a fresh system.

## Documentation

Full documentation at [1mb-dev.github.io/wayhome](https://1mb-dev.github.io/wayhome/).

### Getting Started
- [Quick Start Guide](docs/getting-started/quick-start.md) - From a fresh system to a VPN client
- [Setup Guide](docs/getting-started/setup.md) - Detailed installation instructions
- [Deployment Guide](docs/operations/production-deployment.md) - Production deployment

### Daily Operations
- [Daily Operations](docs/operations/daily-operations.md) - How to use installed services
- [Troubleshooting](docs/operations/troubleshooting.md) - Common issues and solutions

### Advanced Topics
- [Security Updates](docs/operations/security-updates.md) - Security hardening and updates
- [Technical Architecture](docs/reference/technical-blog.md) - Technical deep dive
- [Release Notes](docs/reference/release-notes.md) - Version history

## Project Structure

```
wayhome/
├── setup.sh                      # Master setup script
├── scripts/                      # Modular service scripts
├── docs/                         # Documentation
└── tests/                       # Validation scripts
```

## Development & Testing

```bash
make test-unit              # BATS unit tests, no system changes
make test-docker            # The real setup, in Docker containers
make lint                   # Code quality checks
```

`make test-docker` needs privileged containers and WireGuard in the kernel. Setup's kernel settings reach the machine Docker runs on, and stay until it restarts. It runs Debian trixie, not Raspberry Pi hardware or Raspberry Pi OS.

## Contributing

1. Fork the repository
2. Create a feature branch
3. Make your changes
4. Run `make test` and `make validate`
5. Submit a pull request

## License

MIT License - see [LICENSE](LICENSE) file for details.

## Support

For issues and feature requests, please visit the [GitHub Issues](https://github.com/1mb-dev/wayhome/issues) page.