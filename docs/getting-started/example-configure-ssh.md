---
title: Configure SSH Access
nav_order: 3
parent: Example Guides
grand_parent: Getting Started
layout: default
---

# Configure SSH Access

SSH has two states. After setup it is open: ports 22 and 2222, local network and VPN only, password login as it was. After `--finalize` it is closed down: port 2222 only, keys only, reachable from every address that reaches the Pi.

In the examples, `you` is the account you ran setup from and `192.168.1.100` is the Pi.

## Make a Key

On your computer, not on the Pi:

```bash
ssh-keygen -t ed25519
```

The private key stays on your computer. Only the `.pub` file goes to the Pi.

## Add a Key

Before finalize, while passwords still work, from your computer:

```bash
ssh-copy-id -p 2222 you@192.168.1.100
```

At any time, on the Pi:

```bash
sudo ./scripts/ssh-setup.sh --ssh-key 'ssh-ed25519 AAAA... name@laptop'
sudo ./scripts/ssh-setup.sh --ssh-key-file laptop.pub
```

## Finalize

1. From your computer, log in with the key and leave the session open: `ssh -p 2222 you@192.168.1.100`
2. On the Pi: `sudo ./scripts/ssh-setup.sh --finalize`
3. In a new terminal, check that `ssh -p 2222 you@192.168.1.100` still works before you close the first session.

Finalize refuses, and changes nothing, when:

- no key login from another machine is open on port 2222
- a key that was made on the Pi can still log in. v1.4.0 made one and printed its private half. Remove its line from `~/.ssh/authorized_keys`
- another file in the sshd configuration overrides these settings, or has a `Match` block

## Remove a Key

Delete its line from `~/.ssh/authorized_keys` on the Pi. Open sessions stay open until they end.

## Let Another Account Log In

Only accounts that ran setup can log in. Run it from the other account, which needs `sudo`:

```bash
sudo ./scripts/ssh-setup.sh --ssh-key-file theirs.pub
```

## A Shorter Command

In `~/.ssh/config` on your computer:

```
Host gateway
    HostName home.example.org
    Port 2222
    User you
```

Then `ssh gateway` is enough. Port forwarding through SSH is off. Use the VPN to reach other machines.

## Problems

**Permission denied (publickey).** `ssh -v -p 2222 you@192.168.1.100` shows which key is offered. Compare it with `~/.ssh/authorized_keys` on the Pi.

**Connection refused or timed out.** After finalize, port 22 is closed: use `-p 2222`. fail2ban also blocks an address for an hour after five failed logins. On the Pi:

```bash
sudo fail2ban-client status sshd
sudo fail2ban-client set sshd unbanip 192.168.1.50
```

**Locked out.** With a keyboard and screen on the Pi, remove `/etc/ssh/sshd_config.d/10-pi-gateway.conf`, run `sudo systemctl reload ssh`, then `sudo ./scripts/ssh-setup.sh` and `sudo ./scripts/firewall-setup.sh`. This brings back the state from before finalize. If a script stops because someone is logged in from outside, it names the command that ends that session.
