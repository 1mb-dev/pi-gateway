# Machines for tests/docker/run.sh. The gateway image holds only what a minimal Debian install
# with an SSH login has: a package the setup should install must not be added here.
FROM debian:trixie AS base
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update -q \
 && apt-get install -yq --no-install-recommends systemd systemd-sysv dbus openssh-server openssh-client \
    sudo iproute2 iputils-ping procps kmod ca-certificates curl wget git >/dev/null \
 && rm -f /usr/sbin/policy-rc.d /etc/ssh/ssh_host_* \
 && useradd -m -s /bin/bash -G sudo owner \
 && echo 'owner:owner-password' | chpasswd \
 && echo 'owner ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/owner
CMD ["/sbin/init"]

# Downloaded, not installed: setup still has to install these, and does not wait on the mirror.
FROM base AS gateway
RUN ssh-keygen -A && apt-get install -yq --download-only ufw fail2ban python3-systemd wireguard wireguard-tools \
    unattended-upgrades nftables qrencode rkhunter chkrootkit logwatch aide aide-common htop iotop nethogs tcpdump nmap \
    unzip gnupg lsb-release python3 tree vim nano >/dev/null

FROM base AS peer
RUN apt-get install -yq --no-install-recommends sshpass wireguard-tools iptables netcat-openbsd socat >/dev/null \
 && systemctl disable ssh
