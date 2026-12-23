# Pi Gateway

[![Release](https://img.shields.io/github/v/release/1mb-dev/pi-gateway)](https://github.com/1mb-dev/pi-gateway/releases)
[![License](https://img.shields.io/github/license/1mb-dev/pi-gateway)](LICENSE)

> **Not yet run on a Raspberry Pi.** CI runs the whole setup on Debian trixie, in containers. v1.4.0 cannot complete an install: use the `main` branch.

**Setup scripts for a Raspberry Pi remote access gateway: SSH, VPN, firewall.**

## Overview

Pi Gateway sets up hardened SSH, WireGuard VPN, and firewall protection on a Raspberry Pi.

## When to Use This

Pi Gateway is for you if:
- You want SSH hardening, VPN, and firewall configured together as a single setup
- You prefer an opinionated configuration over assembling pieces yourself

Consider alternatives if:
- You only need a VPN — [PiVPN](https://pivpn.io/) is simpler for WireGuard-only setups
- You want fine-grained control over every setting — manual setup gives you that
- You're running on non-Raspberry Pi hardware — this project targets Pi OS specifically

## Installation

```bash
# Clone the repository
git clone https://github.com/1mb-dev/pi-gateway.git
cd pi-gateway

# On the Raspberry Pi, from the account you log in with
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
- Raspberry Pi 500 (or compatible Pi 4/5)
- Raspberry Pi OS based on Debian 13 (trixie)
- 32GB+ MicroSD card
- Reliable power supply & network connection

### Software
- Administrator access to home router
- A name that follows your public address, if it changes: a DuckDNS account, or a router that updates one
- SSH client for initial access

Extensions and remote desktop are not in this tree. v1.4.0 is the last release that carries them; they are unmaintained, and some open unauthenticated ports. An upgrade does not uninstall them. Remove the ones you no longer use by hand.

## Documentation

Full documentation at [1mb-dev.github.io/pi-gateway](https://1mb-dev.github.io/pi-gateway/).

### Getting Started
- [Quick Start Guide](docs/getting-started/quick-start.md) - From a fresh Pi to a VPN client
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
pi-gateway/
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

For issues and feature requests, please visit the [GitHub Issues](https://github.com/1mb-dev/pi-gateway/issues) page.