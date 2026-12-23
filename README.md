# Wayhome

**Your home internet and home network, from anywhere**

Wayhome by 1mb sets up a personal gateway: a Raspberry Pi on your home router that your phone and laptop connect back to. While you are away they use your home internet connection, and reach your home network and the gateway itself.

WireGuard carries their traffic straight home, and SSH gives a shell on the gateway. Setup adds a firewall unless you say no. With it, both need a key from outside, and setup opens nothing else.

Your router needs a public address, static or changing, and a port you can forward. There is no relay, so it does not work where the provider shares one address between customers (CGNAT). A network that blocks VPNs blocks this one. Away from home, a device is as fast as your home upload at most.

Start from a fresh system: Raspberry Pi OS based on Debian 13, or Debian 13 on another machine. Setup changes its settings, there is no uninstall, and updates can restart it at 04:00. Your own services can run there too, on [ports you open](https://1mb-dev.github.io/wayhome/operations/daily-operations/#firewall-management).

Sites see your home address, so this is not anonymity. It does not publish services to the internet, and it does not limit what a VPN device reaches on your home network.

## Install

On the gateway, from the account you log in with:

```bash
sudo apt-get update && sudo apt-get install -y git
git clone https://github.com/1mb-dev/wayhome.git
cd wayhome
sudo ./setup.sh
```

This installs from `main`. The v1.4.0 release cannot complete an install.

Setup asks before it changes anything, and `./setup.sh --dry-run` prints the changes without making them. Password login stays on until you end it. The [quick start](https://1mb-dev.github.io/wayhome/getting-started/quick-start/) covers that, the router and the first phone or laptop. The VPN needs UDP 51820 forwarded. For SSH from outside without the VPN, forward TCP 2222 too, once password login has ended.

Wayhome was called Pi Gateway before. Setup refuses an install or a backup made under that name: start from a fresh system.

The rest is in the [docs](https://1mb-dev.github.io/wayhome/). Bugs go in [issues](https://github.com/1mb-dev/wayhome/issues), and [CONTRIBUTING](CONTRIBUTING.md) has the test commands. [MIT](LICENSE) licensed.
