---
title: SSH
nav_order: 4
layout: default
---

# SSH

SSH reaches the gateway itself. Forwarding through it is off: use the [VPN]({{ site.baseurl }}/vpn-devices/) to reach other machines.

## Two states

| | After setup | After `--finalize` |
|---|---|---|
| Ports | 22 and 2222 | 2222 |
| Login | Keys, and passwords as before | Keys only |
| Open to | The local network; VPN devices on 2222 | Every address that reaches the gateway, rate limited |

In both states root cannot log in.

## Finalize

1. From your computer, log in with the key and leave the session open: `ssh -p 2222 you@192.168.1.100`
2. On the gateway, in the `wayhome` directory: `sudo ./scripts/ssh-setup.sh --finalize`
3. In a new terminal on your computer, check that the login on 2222 still works before you close the first session.
4. Only then, and only if you want SSH without the VPN, forward TCP port 2222 in the router.

Finalize refuses, and leaves both ports and passwords as they are, when:

- no key login from another machine is open on port 2222
- it finds, directly in your home directory or `~/.ssh` on the gateway, the private half of a key that can log in
- another file in the sshd configuration overrides these settings, or has a `Match` block

## A shorter command

In `~/.ssh/config` on your computer:

```
Host gateway
    HostName 192.168.1.100
    Port 2222
    User you
```

Then `ssh gateway` is enough. From a VPN device the gateway is `10.13.13.1`. From outside without the VPN it is the name your router is reached at.

## Add a key

Make the key on the device that will use it: on a computer with `ssh-keygen -t ed25519`, on a phone in an SSH app. Only the public half goes to the gateway: the `.pub` file, or the line the app shows. While passwords work, from a computer:

```bash
ssh-copy-id -p 2222 you@192.168.1.100
```

At any time, and for a phone, paste the public half on the gateway, in the `wayhome` directory:

```bash
sudo ./scripts/ssh-setup.sh --ssh-key 'ssh-ed25519 AAAA... name@phone'
```

With the VPN on, the phone's app then connects to `10.13.13.1`, port 2222, as `you`.

## Remove a key

Check first that another key logs in: after finalize there is no password to fall back on. Then delete the line from `~/.ssh/authorized_keys` on the gateway, and from `~/.ssh/authorized_keys2` and other accounts that have it. Sessions that are open stay open until they end. Make a new [backup]({{ site.baseurl }}/operations/#back-up) in place of the older ones.

## Let another account log in

Only accounts that ran setup or this script can log in. Run it from the other account, which needs `sudo` and its own clone of the repository:

```bash
sudo ./scripts/ssh-setup.sh --ssh-key-file theirs.pub
```

## Locked out

**`Permission denied (publickey)`.** On your computer, `ssh -v -p 2222 you@192.168.1.100` shows which key your computer offers. Its public half has to be in `~/.ssh/authorized_keys` on the gateway.

**Refused or timed out.** After finalize, port 22 is closed: use `-p 2222`. fail2ban can also have [banned your address]({{ site.baseurl }}/quick-start/#what-setup-changes). From another address, or at the gateway's own keyboard:

```bash
sudo fail2ban-client status sshd
sudo fail2ban-client set sshd unbanip 192.168.1.50
```

**No key that works.** Take the forward of port 2222 out of the router. Then, with a screen and keyboard on the gateway, in the `wayhome` directory, go back to the state before finalize:

```bash
sudo rm /etc/ssh/sshd_config.d/10-wayhome.conf
sudo systemctl reload ssh
sudo ./scripts/ssh-setup.sh
sudo ./scripts/firewall-setup.sh
```

This lets in only the account that runs it: other accounts [run the script again](#let-another-account-log-in). If a script stops because someone is logged in from outside, it names the command that ends that session. Add a key, finalize again, and only then forward the port again.
