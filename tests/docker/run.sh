#!/bin/bash
#
# Runs the real setup in systemd containers and checks the result from a second and third machine.
#
# Usage: tests/docker/run.sh [-r REF] [flow|stopped|nokey|clients|day2 ...]
#   -r REF       test a commit instead of the working tree
#   SETUP_ARGS   replaces the arguments given to setup.sh
#   LOG_DIR      keeps the logs there
#
# Containers are privileged and share the host kernel, WireGuard included. No Raspberry Pi is
# involved: this shows what the scripts do on Debian trixie, not on Pi hardware or Pi OS.

# shellcheck disable=SC2016,SC2015  # single quotes: expanded in the container, not here
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
REF=""
if [[ "${1:-}" == "-r" ]]; then
    REF="${2:?-r needs a commit}"
    shift 2
fi
ENDPOINT="gw.example.test"
SETUP_ARGS="${SETUP_ARGS---non-interactive --ssh-key-file /home/owner/key.pub --endpoint $ENDPOINT}"
LOG_DIR="${LOG_DIR:-$(mktemp -d)}"
RUN="wayhome-$$"
SSH="ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=4"
KEY_SSH="$SSH -i /root/key -o BatchMode=yes"
PASS_SSH="sshpass -p owner-password $SSH -o PubkeyAuthentication=no -o PreferredAuthentications=password"
# Off-LAN addresses, both on the outside machine: INTERNET connects in, FAR is reached through the VPN.
INTERNET="10.77.0.2"
FAR="10.99.0.1"

# --- machines ---------------------------------------------------------------------------------

gw() { docker exec "$NET-gw" bash -c "$1"; }
owner() { docker exec -u owner -w /home/owner/wayhome "$NET-gw" bash -c "$1"; }
client() { docker exec "$NET-client" bash -c "$1"; }
outside() { docker exec "$NET-outside" bash -c "$1"; }

address() {
    docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$NET-$1"
}

wait_boot() {
    local state i
    for ((i = 0; i < 120; i++)); do
        state="$(docker exec "$NET-$1" systemctl is-system-running 2>/dev/null)"
        [[ "$state" == "running" || "$state" == "degraded" ]] && return 0
        sleep 0.5
    done
    report "not ok" "$1 boots" "state after 60s: $state"
}

machine() { # name, image, interface name
    docker run -d --name "$NET-$1" --hostname "$1" --label "$RUN" --privileged \
        --network "name=$NET,driver-opt=com.docker.network.endpoint.ifname=${3:-eth0}" \
        --cgroupns=private --tmpfs /run --tmpfs /tmp "$2" >/dev/null
}

tree() {
    if [[ -n "$REF" ]]; then
        git -C "$ROOT" archive "$REF"
    else
        git -C "$ROOT" ls-files -co --exclude-standard -- ':!tests/bats-core' |
            while read -r file; do [[ -e "$ROOT/$file" ]] && echo "$file"; done |
            COPYFILE_DISABLE=1 tar -C "$ROOT" -cf - -T -
    fi
}

start_gateway() { # interface name
    machine gw wayhome-gateway "${1:-eth0}"
    wait_boot gw
    docker exec -u owner "$NET-gw" mkdir -p /home/owner/wayhome
    tree | docker exec -i -u owner "$NET-gw" tar -C /home/owner/wayhome -xf - 2>/dev/null
    owner 'sudo true' # leaves a marker in the home directory, before any snapshot
}

start() {
    echo "# $1 starts (${SECONDS}s)"
    NET="$RUN-$1"
    docker network create --ipv6 --label "$RUN" "$NET" >/dev/null || return 1
    machine client wayhome-peer
    machine outside wayhome-peer
    start_gateway
    client 'ssh-keygen -q -t ed25519 -N "" -f /root/key; ssh-keygen -q -t ed25519 -N "" -f /root/old'
    client 'cat /root/key.pub' | docker exec -i -u owner "$NET-gw" bash -c 'cat > /home/owner/key.pub'
    outside "ip addr add $INTERNET/32 dev lo; ip addr add $FAR/32 dev lo; sysctl -qw net.ipv4.ip_forward=1"
    docker exec -d "$NET-outside" socat TCP-LISTEN:8080,fork,reuseaddr 'SYSTEM:echo $SOCAT_PEERADDR'
    route
}

# Addresses can change when the gateway restarts, and its extra routes are gone.
route() {
    GW="$(address gw)"
    gw "ip route replace $INTERNET via $(address outside); ip route replace $FAR via $(address outside)"
    outside "ip route replace 10.13.13.0/24 via $GW"
    client "sed '/$ENDPOINT/d' /etc/hosts > /tmp/hosts; echo '$GW $ENDPOINT' >> /tmp/hosts; cat /tmp/hosts > /etc/hosts"
}

# shellcheck disable=SC2317,SC2329  # called by the trap
clean() {
    local ids
    ids="$(docker ps -aq --filter "label=$RUN")"
    # shellcheck disable=SC2086
    [[ -n "$ids" ]] && docker rm -f $ids >/dev/null
    docker network ls -q --filter "label=$RUN" | while read -r id; do docker network rm "$id" >/dev/null; done
}

# --- checks -----------------------------------------------------------------------------------

SETUP_OK=true

report() { # result, description, output
    echo "$1 - $2 (${SECONDS}s)"
    [[ "$1" == "ok" ]] || tail -n 6 <<<"$3" | sed 's/^/      /'
}

ok() { # description, command...: passes when the command succeeds
    local description="$1" output
    shift
    if output="$("$@" 2>&1)"; then report ok "$description" ""; else report "not ok" "$description" "$output"; fi
}

fails() { # description, command...: passes when the command fails
    local description="$1" output
    shift
    if output="$("$@" 2>&1)"; then report "not ok" "$description" "succeeded: $output"; else report ok "$description" ""; fi
}

refuses() { # description, text, command...: passes when the command fails and says why
    local description="$1" text="$2" output
    shift 2
    if output="$("$@" 2>&1)"; then
        report "not ok" "$description" "succeeded: $output"
    elif grep -qi -- "$text" <<<"$output"; then
        report ok "$description" ""
    else
        report "not ok" "$description" "failed without '$text': $output"
    fi
}

# For what is also true of a machine nothing ran on.
ok_after_setup() {
    if [[ "$SETUP_OK" == "true" ]]; then ok "$@"; else report "not ok" "$1" "setup did not finish"; fi
}

# Two empty results are not a match.
same() { [[ -n "$1" && "$1" == "$2" ]] || { diff <(echo "$1") <(echo "$2"); return 1; }; }

# Names the rule when a hash of ufw's files differs.
rules() { gw 'ufw show added'; }

snapshot() {
    gw 'find /etc /usr/local /home/owner -xdev \( -type f -o -type l \) -printf "%p %m %u:%g %l " \
            \( -type l -printf "link\n" -o -exec sha256sum {} \; \) | awk "{\$NF=\"\"; print}" | sort'
}

setup() { # description, arguments
    if owner "sudo ./setup.sh $2" >"$LOG_DIR/$NET-setup.log" 2>&1 </dev/null; then
        SETUP_OK=true
        report ok "$1" ""
    else
        SETUP_OK=false
        report "not ok" "$1" "$(cat "$LOG_DIR/$NET-setup.log")"
    fi
}

sshd_has() { gw "sshd -T -C user=owner,host=x,addr=192.0.2.1" | grep -x "$1"; }
sshd_ports() { same "$(gw "sshd -T" | awk '/^port /{print $2}' | sort -nu | xargs)" "$1"; }

# Every rule for a port names a LAN network or the VPN interface as its source.
only_from_lan() {
    local rules
    rules="$(gw 'ufw status' | grep -E "^$1/tcp" | grep -v 'on wg0')"
    [[ -n "$rules" ]] && ! grep -E 'Anywhere' <<<"$rules"
}

check_common() {
    ok "firewall is active, denies incoming and allows outgoing" gw 'ufw status verbose | tee /dev/stderr | grep "^Status: active" >/dev/null && ufw status verbose | grep "^Default: deny (incoming), allow (outgoing)" >/dev/null'
    ok "root login is off" sshd_has 'permitrootlogin no'
    ok "keyboard-interactive login is off" sshd_has 'kbdinteractiveauthentication no'
    ok "WireGuard listens on 51820" gw '[[ "$(wg show wg0 listen-port)" == 51820 ]]'
    ok "IPv4 forwarding is on" gw '[[ "$(< /proc/sys/net/ipv4/ip_forward)" == 1 ]]'
    ok "IPv6 is not forwarded" gw '[[ "$(< /proc/sys/net/ipv6/conf/all/forwarding)" == 0 ]]'
    ok "fail2ban watches sshd" gw 'fail2ban-client status sshd'
    ok "the services start at boot" gw 'for unit in ssh ufw fail2ban wg-quick@wg0; do systemctl is-enabled $unit || exit 1; done'
    ok "port 22 is closed to the internet" outside "! nc -z -w 3 -s $INTERNET $GW 22"
    ok "WireGuard keys are readable by root only" gw 'test -d /etc/wireguard && ! find /etc/wireguard -perm /077 -type f | grep .'
}

check_open() {
    check_common
    ok "ssh listens on 22 and 2222" sshd_ports '22 2222'
    ok "port 22 is allowed from the LAN only" only_from_lan 22
    ok "port 2222 is allowed from the LAN only" only_from_lan 2222
    ok "port 2222 is closed to the internet" outside "! nc -z -w 3 -s $INTERNET $GW 2222 && nc -z -w 3 $GW 2222"
    ok "the supplied key logs in on 2222" client "$KEY_SSH -p 2222 owner@$GW true"
    ok_after_setup "password login still works" client "$PASS_SSH -p 22 owner@$GW true"
}

check_final() {
    check_common
    ok "ssh listens on 2222 only" sshd_ports '2222'
    ok "password login is off" sshd_has 'passwordauthentication no'
    ok "a new key session connects on 2222" client "$KEY_SSH -p 2222 owner@$GW true"
    ok "a key session connects on 2222 over IPv6" client "$KEY_SSH -p 2222 owner@$(gw "ip -6 -o addr show dev eth0 scope global" | awk '{sub("/.*","",$4); print $4; exit}') true"
    refuses "a password login on 2222 is refused" "denied" client "$PASS_SSH -p 2222 owner@$GW true"
    fails "port 22 is closed to the LAN" client "nc -z -w 3 $GW 22"
    ok "port 2222 is open to the internet" outside "nc -z -w 3 -s $INTERNET $GW 2222"
    gw 'fail2ban-client unban --all' >/dev/null 2>&1
}

tunnel_up() { # client file on the gateway
    gw "cat $1" | grep -v '^DNS' | docker exec -i "$NET-client" bash -c 'umask 077; cat > /etc/wireguard/wg0.conf'
    client 'wg-quick down wg0; wg-quick up wg0' >/dev/null 2>&1
    client 'ping -I wg0 -c 1 -W 5 10.13.13.1'
}

handshake() { client '[[ "$(wg show wg0 latest-handshakes | cut -f2)" -gt 0 ]]'; }

# --- scenarios --------------------------------------------------------------------------------

scenario_flow() {
    start flow || return 1
    client 'cat /root/old.pub' | docker exec -i -u owner "$NET-gw" bash -c \
        'umask 077; mkdir -p ~/.ssh; tr -d "\n" > ~/.ssh/authorized_keys'
    gw 'sysctl -qw net.ipv4.ip_forward=0'

    setup "setup finishes" "$SETUP_ARGS"
    check_open
    ok_after_setup "the key that was there still logs in" client "$SSH -i /root/old -o BatchMode=yes -p 22 owner@$GW true"
    ok_after_setup "no private key was made in the login account" gw '! grep -rl "PRIVATE KEY" /home/owner --exclude-dir=wayhome'
    ok "setup says ssh is not finalized" grep -qi 'not finalized' "$LOG_DIR/$NET-setup.log"
    ok "setup advises a fixed address in the router" grep -q 'DHCP reservation' "$LOG_DIR/$NET-setup.log"

    ok "setup raised no warning but the one about ssh" same "$(grep -c WARNING "$LOG_DIR/$NET-setup.log") $(grep -c 'WARNING. SSH is not finalized' "$LOG_DIR/$NET-setup.log")" "2 1"

    ok_after_setup "setup installed no mail server" gw '! ss -Hltn | grep ":25 "'
    ok "status says ssh is not finalized" owner 'sudo ./scripts/service-status.sh | grep -i "not finalized"'

    outside "for i in 1 2 3 4 5 6; do sshpass -p wrong $SSH -o PubkeyAuthentication=no -p 22 owner@$GW true; done" >/dev/null 2>&1
    sleep 3
    ok "failed logins are banned" gw "fail2ban-client get sshd banip | grep -F '$(address outside)'"
    fails "a banned address cannot connect" outside "nc -z -w 3 $GW 22"
    gw 'fail2ban-client unban --all' >/dev/null 2>&1

    ok "a client can be added" owner 'sudo ./scripts/vpn-client-manager.sh add phone'
    ok "the client reaches the gateway through the tunnel" tunnel_up /etc/wireguard/clients/phone.conf
    ok "the client reaches another network, from the gateway's address" same "$(client "nc -w 4 $FAR 8080")" "$GW"
    docker exec -d "$NET-gw" python3 -c 'import socket
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("10.13.13.1", 53))
while True: s.sendto(b"answer", s.recvfrom(99)[1])'
    sleep 1
    fails "a DNS server on the gateway is closed to clients" client 'echo | nc -u -w 2 10.13.13.1 53 | grep answer'
    gw 'ufw allow in on wg0 to any port 53' >/dev/null 2>&1
    ok "the documented rule opens it" client 'echo | nc -u -w 2 10.13.13.1 53 | grep answer'
    gw 'ufw delete allow in on wg0 to any port 53' >/dev/null 2>&1
    docker exec -d "$NET-client" socat TCP-LISTEN:8081,fork,reuseaddr 'SYSTEM:echo open'
    sleep 1
    ok "the gateway reaches a port on the client" gw 'timeout 4 bash -c "< /dev/tcp/10.13.13.2/8081"'
    fails "another machine does not" outside 'nc -z -w 3 10.13.13.2 8081'

    local lan
    lan="$(gw 'ip -o -4 route show dev eth0 scope link' | awk '{print $1; exit}')"
    docker exec -d -w /srv "$NET-gw" python3 -m http.server 443
    sleep 2
    ok "a service listens on 443" gw 'ss -Hltn | grep "0.0.0.0:443 "'
    fails "it is closed to VPN devices" client 'nc -z -w 3 10.13.13.1 443'
    fails "and to the home network" outside "nc -z -w 3 $GW 443"
    owner 'sudo ufw allow in on wg0 to any port 443 proto tcp' >/dev/null 2>&1
    ok "the rule for wg0 opens it to VPN devices" client 'nc -z -w 3 10.13.13.1 443'
    fails "but not to the home network" outside "nc -z -w 3 $GW 443"
    owner "sudo ufw allow from $lan to any port 443 proto tcp" >/dev/null 2>&1
    ok "the rule for the home network opens it there" outside "nc -z -w 3 $GW 443"
    fails "but not to the internet" outside "nc -z -w 3 -s $INTERNET $GW 443"
    owner 'sudo ufw delete allow in on wg0 to any port 443 proto tcp' >/dev/null 2>&1
    fails "without its rule it is closed to VPN devices again" client 'nc -z -w 3 10.13.13.1 443'
    owner "sudo ufw delete allow from $lan to any port 443 proto tcp" >/dev/null 2>&1
    gw 'pkill -f "[h]ttp.server"'

    ok "all traffic of a client goes through the tunnel" client 'ip route get 9.9.9.9 | grep "dev wg0" && ip -6 route get 2620:fe::fe | grep "dev wg0"'
    gw 'umask 077; sed "s|0.0.0.0/0, ::/0|10.13.13.0/24, 10.99.0.0/24|" /etc/wireguard/clients/phone.conf > /root/narrow.conf'
    ok "a client narrowed to the home network connects" tunnel_up /root/narrow.conf
    ok "it reaches that network, from the gateway's address" same "$(client "nc -w 4 $FAR 8080")" "$GW"
    ok "its lookups go through the tunnel" client 'ip route get 1.1.1.1 | grep "dev wg0"'
    ok "its other traffic does not" client 'ip route get 9.9.9.9 | grep "dev eth0"'
    fails "nor does IPv6" client 'ip -6 route get 2620:fe::fe | grep "dev wg0"'
    ok "the client connects with the whole file again" tunnel_up /etc/wireguard/clients/phone.conf

    gw 'ufw allow 9999/tcp' >/dev/null 2>&1
    local before rules_before
    before="$(snapshot)" rules_before="$(rules)"
    setup "setup runs a second time" "$SETUP_ARGS"
    ok_after_setup "the second run keeps every firewall rule" same "$rules_before" "$(rules)"
    ok_after_setup "the second run changes nothing" same "$before" "$(snapshot)"
    ok_after_setup "peers and an added firewall rule survive it" gw 'wg show wg0 peers | grep . && ufw status | grep 9999/tcp'

    finalize="sudo ./scripts/ssh-setup.sh --finalize"
    refuses "finalize refuses with nobody on 2222" "no key login" owner "$finalize"
    docker exec -d "$NET-client" bash -c "sleep 300 | nc $GW 2222"
    sleep 1
    refuses "finalize refuses with a bare connection to 2222" "no key login" owner "$finalize"
    docker exec -d "$NET-client" bash -c "$KEY_SSH -p 22 owner@$GW sleep 300"
    sleep 2
    refuses "finalize refuses with a key login on 22 beside it" "no key login" owner "$finalize"
    docker exec -d "$NET-client" bash -c "$PASS_SSH -p 2222 owner@$GW sleep 300"
    sleep 2
    refuses "finalize refuses with a password login on 2222" "no key login" owner "$finalize"
    docker exec "$NET-client" cat /root/key | docker exec -i "$NET-gw" bash -c 'umask 077; cat > /root/key'
    docker exec -d "$NET-gw" bash -c "$KEY_SSH -p 2222 owner@127.0.0.1 sleep 300"
    sleep 2
    refuses "finalize refuses with a login from the gateway itself" "no key login" owner "$finalize"
    gw 'rm /root/key; pkill -f "[s]sh .*127.0.0.1"' >/dev/null 2>&1
    ok_after_setup "refusing changed nothing" sshd_ports '22 2222'

    gw 'echo "PasswordAuthentication yes" > /etc/ssh/sshd_config.d/50-cloud-init.conf'
    docker exec -d "$NET-client" bash -c "$KEY_SSH -p 2222 owner@$GW sleep 300"
    sleep 2
    gw 'printf "Match Address fd00:77::/64\n    PasswordAuthentication yes\n" > /etc/ssh/sshd_config.d/60-match.conf'
    refuses "finalize refuses beside a Match block" "Match block" owner "$finalize"
    gw 'rm /etc/ssh/sshd_config.d/60-match.conf; echo "AuthenticationMethods publickey,password" > /etc/ssh/sshd_config.d/00-first.conf'
    refuses "finalize refuses when an earlier file decides" "authenticationmethods" owner "$finalize"
    gw 'rm /etc/ssh/sshd_config.d/00-first.conf'
    owner 'ssh-keygen -q -t ed25519 -N "" -C made-here -f ~/.ssh/id_ed25519 && { echo; cat ~/.ssh/id_ed25519.pub; } >> ~/.ssh/authorized_keys'
    refuses "finalize refuses while a key made on the gateway can log in" "private half .* is on this machine" owner "$finalize"
    owner 'mv ~/.ssh/id_ed25519 ~/id_ed25519; rm ~/.ssh/id_ed25519.pub'
    refuses "the same with the key in the home directory" "private half .* is on this machine" owner "$finalize"
    owner 'sed -i "/made-here/d" ~/.ssh/authorized_keys; rm ~/id_ed25519'
    ok_after_setup "refusing changed nothing, again" sshd_ports '22 2222'
    gw 'useradd -m bob; sed -i "s/^AllowUsers .*/AllowUsers bob owner/" /etc/ssh/sshd_config.d/10-wayhome.conf
        runuser -u bob -- bash -c "mkdir -m 700 ~/.ssh; ssh-keygen -q -t ed25519 -N \"\" -C made-here -f ~/.ssh/id_ed25519; cp ~/.ssh/id_ed25519.pub ~/.ssh/authorized_keys"'
    refuses "finalize refuses while such a key can log in to another account" "/home/bob/.ssh/authorized_keys" owner "$finalize"
    gw 'userdel -r bob; sed -i "s/^AllowUsers .*/AllowUsers owner/" /etc/ssh/sshd_config.d/10-wayhome.conf' >/dev/null 2>&1
    owner 'ssh-keygen -q -t ed25519 -N "" -C late -f /tmp/late'
    ok "finalize accepts a key login on 2222" owner "$finalize --ssh-key-file /tmp/late.pub"
    ok "a key given to finalize is added" owner 'grep "late$" ~/.ssh/authorized_keys'
    client 'pkill ssh; pkill nc' >/dev/null 2>&1
    check_final

    ok "status finds everything well" owner 'sudo ./scripts/service-status.sh'
    ok "status finds it from a root shell too" gw '/home/owner/wayhome/scripts/service-status.sh'
    gw 'printf "Match Address 10.0.0.0/8\n    PasswordAuthentication yes\n" > /etc/ssh/sshd_config.d/60-match.conf'
    fails "status sees a Match block added later" owner 'sudo ./scripts/service-status.sh'
    gw 'rm /etc/ssh/sshd_config.d/60-match.conf; ufw disable' >/dev/null
    fails "status sees a firewall that is off" owner 'sudo ./scripts/service-status.sh'
    gw 'ufw --force enable' >/dev/null

    local restore='sudo tar -xzpf ~/wayhome-backup-*.tgz -C / etc/wireguard/wg0.conf'
    owner 'sudo ./scripts/backup.sh' >/dev/null 2>&1
    gw 'mv /etc/wireguard/wg0.conf /root/wg0.conf'
    refuses "status sees a running VPN that lost its server file" "wg0.conf is missing" owner 'sudo ./scripts/service-status.sh'
    ok "the file comes back from a backup" owner "$restore && sudo cmp /etc/wireguard/wg0.conf /root/wg0.conf"
    ok "the VPN restarts with it" owner 'sudo systemctl restart wg-quick@wg0'
    ok "the client connects to it" tunnel_up /etc/wireguard/clients/phone.conf
    gw 'rm /etc/wireguard/wg0.conf; systemctl restart wg-quick@wg0' >/dev/null 2>&1
    refuses "status sees the lost file after a failed restart" "wg0.conf is missing" owner 'sudo ./scripts/service-status.sh'
    ok "the VPN restarts once the file is back and the old wg0 is deleted" owner "$restore && sudo ip link delete wg0 && sudo systemctl restart wg-quick@wg0"
    ok "the client connects again" tunnel_up /etc/wireguard/clients/phone.conf
    owner 'rm ~/wayhome-backup-*.tgz'
    # The file is needed to stop it.
    gw 'systemctl stop wg-quick@wg0; mv /etc/wireguard/wg0.conf /root/wg0.conf'
    refuses "status sees it when the VPN is down" "wg0.conf is missing" owner 'sudo ./scripts/service-status.sh'
    gw 'mv /root/wg0.conf /etc/wireguard/wg0.conf; systemctl start wg-quick@wg0'
    gw 'useradd -m bob; sed -i "s/^AllowUsers .*/AllowUsers bob owner/" /etc/ssh/sshd_config.d/10-wayhome.conf'
    ok "finalize succeeds beside an account without a key, and names it" owner "set -o pipefail; $finalize | grep 'bob has no key'"
    gw 'userdel -r bob; sed -i "s/^AllowUsers .*/AllowUsers owner/" /etc/ssh/sshd_config.d/10-wayhome.conf; systemctl reload ssh' >/dev/null 2>&1

    # As if the power went between installing the file and reloading sshd, with nobody logged in.
    gw 'cd /etc/ssh/sshd_config.d && mv 10-wayhome.conf /root/final.conf && printf "Port 22\nPort 2222\n" > 10-wayhome.conf &&
        systemctl reload ssh && sleep 1 && mv /root/final.conf 10-wayhome.conf && ufw delete limit 2222/tcp && ufw allow from any to any port 22 proto tcp comment "Wayhome SSH"' >/dev/null 2>&1
    ok "finalize finishes an interrupted finalize" owner "$finalize"
    check_final

    before="$(snapshot)" rules_before="$(rules)"
    setup "setup runs after finalize" "$SETUP_ARGS"
    ok_after_setup "it keeps every firewall rule" same "$rules_before" "$(rules)"
    ok_after_setup "it changes nothing" same "$before" "$(snapshot)"

    gw 'printf "net.ipv4.ip_forward=0\nnet.ipv6.conf.all.forwarding=0\n" > /etc/sysctl.d/00-harness.conf'
    # Stands in for Docker, beside a tunnel that is slow to start.
    gw 'printf "[Service]\nType=oneshot\nExecStart=/bin/sh -c \"ip -4 addr show wg0 > /root/docker-saw\"\n[Install]\nWantedBy=multi-user.target\n" > /etc/systemd/system/docker.service
        mkdir -p /etc/systemd/system/wg-quick@wg0.service.d
        printf "[Service]\nExecStartPre=/bin/sleep 5\n" > /etc/systemd/system/wg-quick@wg0.service.d/slow.conf
        systemctl enable docker' >/dev/null 2>&1
    docker restart -t 10 "$NET-gw" >/dev/null
    wait_boot gw
    route
    echo "# after a restart"
    ok "Docker starts once the VPN address is there" gw 'grep -F 10.13.13.1/24 /root/docker-saw'
    gw 'systemctl disable docker; rm /etc/systemd/system/docker.service /etc/systemd/system/wg-quick@wg0.service.d/slow.conf; systemctl daemon-reload' >/dev/null 2>&1
    check_final
    ok "the client reconnects" tunnel_up /etc/wireguard/clients/phone.conf
    ok "the client has a handshake" handshake
    ok "the client reaches another network, from the gateway's address" same "$(client "nc -w 4 $FAR 8080")" "$GW"

    # The way back that the SSH guide gives to someone locked out.
    client 'cat /root/key' | docker exec -i "$NET-outside" bash -c 'umask 077; cat > /root/key'
    docker exec -d "$NET-outside" bash -c "$KEY_SSH -b $INTERNET -p 2222 owner@$GW sleep 60"
    sleep 3
    gw 'rm /etc/ssh/sshd_config.d/10-wayhome.conf; systemctl reload ssh'
    gw 'ufw allow in on eth0 to any port 2222 proto tcp' >/dev/null 2>&1
    rules_before="$(rules)"
    refuses "taking finalize back refuses beside a rule that opens ssh" "open it to every address" owner 'sudo ./scripts/ssh-setup.sh'
    ok "refusing changed no firewall rule" same "$rules_before" "$(rules)"
    gw 'ufw delete allow in on eth0 to any port 2222 proto tcp; ufw allow 2222/tcp' >/dev/null 2>&1
    ok "a rule for the same port takes the place of the one finalize added" gw 'ufw show added | grep -x "ufw allow 2222/tcp" && ! ufw show added | grep "^ufw limit 2222/tcp"'
    refuses "it refuses beside that rule too" "open it to every address" owner 'sudo ./scripts/ssh-setup.sh'
    ok "ssh does not listen on 2222" sshd_ports '22'
    gw 'ufw limit 2222/tcp comment "Wayhome SSH"' >/dev/null 2>&1
    rules_before="$(rules)"
    refuses "it refuses to shut out a session from the internet" "outside the local network" owner 'sudo ./scripts/ssh-setup.sh'
    ok "refusing changed no firewall rule, again" same "$rules_before" "$(rules)"
    ok "the command it names ends that session" owner "\$(sudo ./scripts/ssh-setup.sh 2>&1 | grep -oE 'sudo kill [0-9]+') && sleep 1 && ! ss -Htn state established '( sport = :2222 )' | grep -F $INTERNET"
    ok "finalize can be taken back" owner 'sudo ./scripts/ssh-setup.sh'
    ok "ssh listens on 22 and 2222 again" sshd_ports '22 2222'
    ok "port 2222 is allowed from the LAN only, before the firewall phase runs" only_from_lan 2222
    ok "the firewall phase finishes after it" owner 'sudo ./scripts/firewall-setup.sh'
    ok "port 2222 is allowed from the LAN only again" only_from_lan 2222

    gw 'ufw --force reset && ufw --force enable' >/dev/null 2>&1
    fails "with the firewall on and no rule for ssh, nobody can log in" client "$KEY_SSH -p 2222 owner@$GW true"
    ok "ssh setup finishes then" owner 'sudo ./scripts/ssh-setup.sh'
    ok "the local network can log in again" client "$KEY_SSH -p 2222 owner@$GW true"
    ok "and nobody else" only_from_lan 2222
}

# Setup stops halfway and is run again.
scenario_stopped() {
    start stopped || return 1
    local ifindex keys="--ssh-key-file /home/owner/second.pub --ssh-key-file /home/owner/second.pub"
    owner "ssh-keygen -q -t ed25519 -N '' -f /tmp/second && mv /tmp/second.pub ~/second.pub"
    gw 'echo "Port 2222" >> /etc/ssh/sshd_config; mkdir -p -m 700 /etc/wireguard; echo "[Interface]" > /etc/wireguard/wg0.conf'
    refuses "setup stops at a wg0.conf without a key" "VPN Setup failed" owner "sudo ./setup.sh $SETUP_ARGS $keys </dev/null"
    ok "ssh is closed to the internet by then" outside "nc -z -w 3 $GW 2222 && ! nc -z -w 3 -s $INTERNET $GW 2222"
    ok "a port that the owner's sshd file names too is no obstacle" sshd_ports '22 2222'
    ok "every key given to setup is there once" owner 'for key in ~/key.pub ~/second.pub; do [[ "$(grep -cF "$(cut -d" " -f2 $key)" ~/.ssh/authorized_keys)" == 1 ]] || exit 1; done'

    gw 'rm /etc/wireguard/wg0.conf'
    setup "setup finishes on the next run" "$SETUP_ARGS"
    check_open
    gw 'wg-quick down wg0' >/dev/null 2>&1
    fails "wg0 is down" gw 'wg show wg0'
    ok "vpn setup brings it back" owner 'sudo ./scripts/vpn-setup.sh && sudo wg show wg0'
    ifindex="$(gw 'cat /sys/class/net/wg0/ifindex')"
    ok "vpn setup runs beside a wg0 that is up" owner 'sudo ./scripts/vpn-setup.sh'
    ok "it leaves that one alone" same "$ifindex" "$(gw 'cat /sys/class/net/wg0/ifindex')"
    gw 'systemctl stop wg-quick@wg0; wg-quick up wg0' >/dev/null 2>&1
    ok "a wg0 brought up by hand is there" gw 'wg show wg0 && ! systemctl is-active wg-quick@wg0'
    refuses "vpn setup does not take it for the service" "WireGuard does not start" owner 'sudo ./scripts/vpn-setup.sh'
}

scenario_nokey() {
    start nokey || return 1
    local before
    before="$(snapshot)"
    ok "a dry run finishes" owner 'sudo ./setup.sh --dry-run --non-interactive </dev/null'
    ok "a dry run without sudo finishes" owner './setup.sh --dry-run --non-interactive </dev/null'
    ok "a dry run changes nothing" same "$before" "$(snapshot)"
    ok "a dry run goes through every phase" owner './setup.sh --dry-run --non-interactive </dev/null | grep "\[6/6\]"'

    ok "the questions lead to every phase" owner 'printf "y\ngw.example.test\n\n\ny\n" | ./setup.sh --dry-run | grep "\[6/6\] VPN Setup"'
    ok "an empty answer about DNS means Cloudflare" owner 'printf "y\ngw.example.test\n\n\ny\n" | ./setup.sh --dry-run | grep "DNS server 1.1.1.1, 1.0.0.1"'
    ok "the answer about DNS is used" owner 'printf "y\ngw.example.test\ngoogle\n\ny\n" | ./setup.sh --dry-run | grep "DNS server 8.8.8.8, 8.8.4.4"'
    before="$(owner 'printf "n\n\ny\n" | ./setup.sh --dry-run' 2>&1)"
    ok "without the VPN the firewall is still installed" grep "\[5/5\] Firewall" <<<"$before"
    fails "and no VPN phase runs" grep "VPN Setup" <<<"$before"
    fails "nor does the dry run name a VPN rule" grep -E "51820|wg0 out on|99-wayhome-vpn" <<<"$before"
    before="$(owner 'printf "y\ngw.example.test\n\n\ny\n" | ./setup.sh --dry-run' 2>&1)"
    ok "with the VPN it names the port" grep "ufw allow 51820/udp" <<<"$before"
    ok "and the forwarding" grep "write /etc/sysctl.d/99-wayhome-vpn.conf" <<<"$before"
    refuses "a wrong answer about DNS stops setup" "DNS server must be" owner 'printf "y\ngw.example.test\nquad9\n\ny\n" | ./setup.sh --dry-run'
    before="$(owner 'printf "y\ngw.example.test\n\ny\n" | ./setup.sh --dry-run --dns 192.168.1.53' 2>&1)"
    ok "--dns is used" grep "DNS server 192.168.1.53" <<<"$before"
    fails "with --dns there is no question about it" grep "sees the name of every site" <<<"$before"

    owner 'echo 0f6f3c1e-1111-4222-8333-444455556666 > /tmp/token'
    before="$(owner 'printf "y\n\n\ny\n" | ./setup.sh --dry-run --duckdns home --duckdns-token-file /tmp/token --health-url https://hc.example.test/x' 2>&1)"
    ok "with a DuckDNS name they skip the endpoint and add the timers" grep "\[7/7\] Timers" <<<"$before"
    fails "a dry run does not print the token" grep -F 0f6f3c1e <<<"$before"

    refuses "with nobody to answer, setup stops and says so" "non-interactive" owner './setup.sh --dry-run --ssh-key-file ~/key.pub --endpoint gw.example.test </dev/null'

    # Raspberry Pi kernels are built without Yama.
    gw 'mount -t tmpfs none /proc/sys/kernel/yama'
    ok "this kernel has no kernel.yama setting" gw '! sysctl kernel.yama.ptrace_scope'
    setup "setup finishes without a key" "--non-interactive"
    ok "a dry run of the firewall names the rules of a VPN that is there" owner 'sudo ./scripts/firewall-setup.sh --dry-run | grep "ufw allow 51820/udp"'
    ok "without sudo it says that it cannot tell" owner './scripts/firewall-setup.sh --dry-run 2>&1 | grep "Only a run with sudo"'
    ok "ssh listens on 22 and 2222" sshd_ports '22 2222'
    ok "it says passwords stay on" grep -qi 'password login stays on' "$LOG_DIR/$NET-setup.log"
    ok "without an endpoint it names both ways to set one" grep 'endpoint <host>.*timers-setup.sh --duckdns <name>' "$LOG_DIR/$NET-setup.log"
    ok_after_setup "password login works" client "$PASS_SSH -p 22 owner@$GW true"
    ok "a backup is written for an account without a key" owner 'sudo ./scripts/backup.sh && tar -tzf ~/wayhome-backup-*.tgz | grep -x etc/wireguard/wg0.conf && rm ~/wayhome-backup-*.tgz'
    docker exec -d "$NET-client" bash -c "$PASS_SSH -p 2222 owner@$GW sleep 60"
    sleep 2
    refuses "finalize refuses" "no key login" owner 'sudo ./scripts/ssh-setup.sh --finalize'
    refuses "adding a client refuses without an endpoint" "endpoint" owner 'sudo ./scripts/vpn-client-manager.sh add phone'

    # The codename in the first pattern is Debian's own; main's file matched no security update.
    ok "updates come from Debian security and the archives of Raspberry Pi OS" gw \
        'unattended-upgrade --dry-run --debug 2>&1 | grep "^Allowed origins are:" | grep "codename=trixie-security,label=Debian-Security" | grep "origin=Raspberry Pi Foundation,codename=trixie" | grep "origin=Raspbian,codename=trixie"'

    ok "an update that asks for a restart gets one at 04:00" gw \
        'apt-config dump | grep -x "Unattended-Upgrade::Automatic-Reboot \"true\";" && apt-config dump | grep -x "Unattended-Upgrade::Automatic-Reboot-Time \"04:00\";"'

    gw ': > /etc/wireguard/wg0.conf; echo "[Interface" > /etc/wireguard/wg0.conf.tmp; systemctl stop wg-quick@wg0' >/dev/null 2>&1
    ok "setup recovers from an empty wg0.conf" owner 'sudo ./scripts/vpn-setup.sh'
    ok "WireGuard is up again" gw 'wg show wg0 public-key | grep = && ! grep -x "\[Interface" /etc/wireguard/wg0.conf'
    gw 'rm -f /etc/ssh/sshd_config.d/10-wayhome.conf; echo "Nonsense yes" > /etc/ssh/sshd_config.d/90-bad.conf'
    refuses "ssh setup refuses beside a broken sshd file" "Nonsense" owner 'sudo ./scripts/ssh-setup.sh'
    ok_after_setup "it leaves nothing behind" gw 'cd /etc/ssh/sshd_config.d && rm 90-bad.conf && sshd -t && [[ -z "$(ls -A | grep wayhome)" ]]'

    owner 'mkdir -p -m 700 ~/.ssh; sed "s/^/#/" ~/key.pub > ~/.ssh/authorized_keys; sudo ./scripts/ssh-setup.sh --ssh-key-file ~/key.pub' >/dev/null 2>&1
    ok "a key that was commented out can log in once it is added" client "$KEY_SSH -p 2222 owner@$GW true"
    owner 'sed -i "s|^ssh-|from=\"10.255.0.0/16\" ssh-|" ~/.ssh/authorized_keys; cp ~/.ssh/authorized_keys ~/keys-before'
    ok "a key with options is named" owner 'set -o pipefail; sudo ./scripts/ssh-setup.sh --ssh-key-file ~/key.pub | grep "with options"'
    ok "its options stay the only way in" owner 'grep "^from=" ~/keys-before && cmp ~/keys-before ~/.ssh/authorized_keys'
    owner 'sed "s/^/  /" ~/key.pub > ~/.ssh/authorized_keys; rm ~/keys-before'
    ok "a key behind spaces counts as a plain one" owner 'set -o pipefail; sudo ./scripts/ssh-setup.sh --ssh-key-file ~/key.pub | grep "already there$"'
    owner 'cp ~/key.pub ~/.ssh/authorized_keys'
    gw 'systemctl stop ssh; ls -d /run/sshd' >/dev/null 2>&1
    ok "ssh setup repairs a stopped sshd" owner 'sudo ./scripts/ssh-setup.sh'
    gw 'mkdir -p /run/sshd; systemctl start ssh' >/dev/null 2>&1

    gw 'rm /etc/ssh/sshd_config.d/10-wayhome.conf; systemctl reload ssh; ufw allow 2222/tcp comment "Mine"' >/dev/null 2>&1
    refuses "ssh setup refuses beside a rule that opens 2222" "open it to every address" owner 'sudo ./scripts/ssh-setup.sh'
    ok "ssh does not listen on 2222 then" sshd_ports '22'
    gw 'ufw delete allow 2222/tcp' >/dev/null 2>&1

    gw 'rm /etc/sysctl.d/99-wayhome-vpn.conf; sysctl -qw net.ipv4.ip_forward=0
        systemctl stop wg-quick@wg0; grep PrivateKey /etc/wireguard/wg0.conf > /root/old-key' >/dev/null 2>&1
    ok "ssh and vpn setup finish again" owner 'sudo ./scripts/ssh-setup.sh && sudo ./scripts/vpn-setup.sh'
    ok "the server keeps its key" gw 'grep -xF "$(cat /root/old-key)" /etc/wireguard/wg0.conf'
    ok "the vpn alone does not turn on forwarding" gw '[[ "$(< /proc/sys/net/ipv4/ip_forward)" == 0 ]]'
    # SSH open to everyone, by a rule that firewall setup takes for its own.
    gw 'ufw limit 2222/tcp comment "Wayhome SSH"' >/dev/null 2>&1
    docker exec -d "$NET-outside" bash -c "$PASS_SSH -b $INTERNET -p 2222 owner@$GW sleep 40"
    sleep 3
    ok "a connection from the internet is there" gw "ss -Htn state established '( sport = :2222 )' | grep -F $INTERNET"
    gw 'ufw deny from 203.0.113.0/24 to any port 22 proto tcp; ufw route allow in on wg0 out on wlan9 comment "Wayhome VPN clients"' >/dev/null 2>&1
    before="$(rules)"
    refuses "the firewall refuses to shut out a session that rule lets in" "outside the local network" owner 'sudo ./scripts/firewall-setup.sh'
    ok "refusing changed no rule" same "$before" "$(rules)"
    outside 'pkill ssh' >/dev/null 2>&1
    gw 'ufw delete deny from 203.0.113.0/24 to any port 22 proto tcp' >/dev/null 2>&1
    gw 'ip -6 route add 2000::/3 dev eth0' >/dev/null 2>&1 # as a neighbour's router advertisement does
    ok "a wide network and an old forwarding rule are there first" gw 'ip -6 route show dev eth0 | grep "^2000::/3" && ufw show added | grep wlan9'
    ok "firewall setup finishes over them" owner 'sudo ./scripts/firewall-setup.sh'
    fails "a network wider than a LAN is not taken for one" gw 'ufw show added | grep "2000::/3"'
    gw 'ip -6 route del 2000::/3 dev eth0' >/dev/null 2>&1
    fails "the forwarding rule for an interface no longer used is gone" gw 'ufw show added | grep wlan9'
    ok "forwarding is on behind the firewall" gw '[[ "$(< /proc/sys/net/ipv4/ip_forward)" == 1 ]]'
    ok "it closes ssh to the internet" only_from_lan 2222
    gw 'ufw route allow in on eth0 out on wg0' >/dev/null 2>&1
    ok "a rule added by hand stays" owner 'sudo ./scripts/firewall-setup.sh && sudo ufw show added | grep "out on wg0"'
    gw 'ufw default deny outgoing' >/dev/null 2>&1
    ok "outgoing traffic blocked by hand stays blocked" owner 'sudo ./scripts/firewall-setup.sh && sudo ufw status verbose | grep "deny (outgoing)"'
    gw 'ufw default allow outgoing' >/dev/null 2>&1
    local rule
    for rule in 'allow 22/tcp' 'allow OpenSSH' 'limit 20:30/tcp' 'allow in on eth0' 'allow proto tcp from any to any port 80,2222' 'allow from 0.0.0.0/1 to any port 22 proto tcp' 'allow 2222/tcp comment "Mine"'; do
        gw "ufw $rule" >/dev/null 2>&1
        refuses "the firewall refuses beside '$rule'" "open it to every address" owner 'sudo ./scripts/firewall-setup.sh'
        gw "ufw delete $rule" >/dev/null 2>&1
    done
    gw 'echo "Port 8022" > /etc/ssh/sshd_config.d/20-more.conf; systemctl reload ssh; ufw allow 8022/tcp' >/dev/null 2>&1
    refuses "the firewall refuses beside a rule for another port sshd has" "open it to every address" owner 'sudo ./scripts/firewall-setup.sh'
    gw 'echo "ListenAddress 0.0.0.0:8022" > /etc/ssh/sshd_config.d/20-more.conf' # not reloaded: ssh would leave 22 and 2222
    refuses "the same for a port that only a ListenAddress names" "open it to every address" owner 'sudo ./scripts/firewall-setup.sh'
    gw 'ufw delete allow 8022/tcp; rm /etc/ssh/sshd_config.d/20-more.conf; systemctl reload ssh' >/dev/null 2>&1
    gw 'ip link add wlan8 type dummy; ip link set wlan8 up; ip route add default dev wlan8 metric 600; ufw allow in on wlan8 to any port 22 proto tcp' >/dev/null 2>&1
    refuses "the firewall refuses beside a rule for a second way to the internet" "open it to every address" owner 'sudo ./scripts/firewall-setup.sh'
    gw 'ufw delete allow in on wlan8 to any port 22 proto tcp; ip link del wlan8; ufw allow in on eth+ to any port 22 proto tcp' >/dev/null 2>&1
    refuses "the firewall refuses beside a rule for eth+" "open it to every address" owner 'sudo ./scripts/firewall-setup.sh'
    gw 'ufw delete allow in on eth+ to any port 22 proto tcp; mv /etc/ufw/user6.rules /root/user6.rules' >/dev/null 2>&1
    refuses "the firewall refuses when it cannot read the rules" "Cannot tell which firewall rules open SSH" owner 'sudo ./scripts/firewall-setup.sh'
    gw 'mv /root/user6.rules /etc/ufw/user6.rules'
    gw 'ufw allow in on tailscale0; ufw allow 80,443/tcp; ufw allow 2222/udp; ufw allow from 172.16.0.0/12 to any port 22 proto tcp' >/dev/null 2>&1
    ok "the firewall accepts rules that do not open ssh, and names the interface of one that does" owner 'set -o pipefail; sudo ./scripts/firewall-setup.sh | grep "on: tailscale0"'
    gw 'ufw delete allow in on tailscale0; ufw delete allow from 172.16.0.0/12 to any port 22 proto tcp; ufw disable' >/dev/null 2>&1
    docker exec -d "$NET-outside" bash -c "sleep 25 | nc -s $INTERNET $GW 2222"
    sleep 2
    ok "a connection without a login is there" gw "ss -Htn state established '( sport = :2222 )' | grep -F $INTERNET"
    ok "it does not stop the firewall" owner 'sudo ./scripts/firewall-setup.sh'
    docker exec -d "$NET-outside" nc -l -k -s "$INTERNET" -p 8099
    docker exec -d -u owner "$NET-gw" bash -c "cp /bin/bash ~/sshd-x; ~/sshd-x -c 'exec 3<>/dev/tcp/$INTERNET/8099; read -t 25 <&3'"
    sleep 1
    ok "a connection out, by a process that calls itself sshd, is there" gw "ss -Htnp state established | grep -F '$INTERNET:8099' | grep sshd-x"
    ok "it does not stop the firewall either" owner 'sudo ./scripts/firewall-setup.sh'
    gw 'ufw disable' >/dev/null
    docker exec -d "$NET-outside" bash -c "$PASS_SSH -b $INTERNET -p 22 owner@$GW sleep 60"
    sleep 2
    refuses "the firewall refuses to shut out a session from another network" "outside the local network" owner 'sudo ./scripts/firewall-setup.sh'
    gw "ip route replace $INTERNET dev eth0"
    refuses "the same with that network attached directly" "outside the local network" owner 'sudo ./scripts/firewall-setup.sh'
    route
    gw "ufw allow from 10.77.0.0/24 to any port 22 proto tcp" >/dev/null 2>&1
    ok "it goes on once a rule lets that network in" owner 'sudo ./scripts/firewall-setup.sh'

    refuses "phase scripts refuse unknown arguments" "unknown option" owner 'sudo ./scripts/vpn-setup.sh regenerate-keys'
}

# Runs without setup: the server file is written by hand.
scenario_clients() {
    start clients || return 1
    local manage="sudo ./scripts/vpn-client-manager.sh" name before address
    gw 'apt-get install -y wireguard-tools iptables >/dev/null 2>&1
        umask 077
        printf "[Interface]\nPrivateKey = %s\nAddress = 10.13.13.1/24\nListenPort = 51820\n\n# added by hand\n[Peer]\nPublicKey = %s\nAllowedIPs = 10.13.13.200/32\n" \
            "$(wg genkey)" "$(wg genkey | wg pubkey)" > /etc/wireguard/wg0.conf
        cp /etc/wireguard/wg0.conf /root/before.conf
        systemctl start wg-quick@wg0' >/dev/null 2>&1

    refuses "add refuses until an endpoint is stored" "endpoint" owner "$manage add first"
    owner "$manage dns google" >/dev/null 2>&1
    ok "with only a DNS server stored, the endpoint is reported missing" owner "$manage endpoint 2>&1 | grep 'No endpoint is stored'"
    gw 'rm /etc/wayhome/setup.conf'
    ok "an endpoint can be stored" owner "$manage endpoint $ENDPOINT"
    refuses "an endpoint that is not a name or an address is refused" "endpoint" owner "$manage endpoint 'x; id'"
    for name in first second; do
        ok "add $name" owner "$manage add $name"
    done
    ok "both are live and in wg0.conf" gw '[[ "$(wg show wg0 peers | wc -l)" == 3 && "$(grep -c "^\[Peer\]" /etc/wireguard/wg0.conf)" == 3 ]]'
    ok "client files are 0600 and carry the endpoint" gw "[[ \"\$(stat -c %a /etc/wireguard/clients/first.conf /etc/wireguard/clients/second.conf | xargs)\" == '600 600' ]] && grep -x 'Endpoint = $ENDPOINT:51820' /etc/wireguard/clients/first.conf"
    ok "with no DNS server stored, clients use Cloudflare" gw 'grep -x "DNS = 1.1.1.1, 1.0.0.1" /etc/wireguard/clients/first.conf'
    refuses "a DNS server that is not one is refused" "DNS server must be" owner "$manage dns 'x; id'"
    refuses "the gateway's own address in the network is refused" "give that address" owner "$manage dns $GW"
    ok "its address in the VPN is not, and the firewall rule it needs is named" owner "$manage dns 10.13.13.1 2>&1 | grep 'sudo ufw allow in on wg0 to any port 53'"
    gw 'ip link add ptp type dummy && ip addr add 10.8.0.6 peer 10.8.0.5/32 dev ptp && ip link set ptp up'
    refuses "its address on a link with one other machine is refused" "give that address" owner "$manage dns 10.8.0.6"
    ok "the address of that machine is not" owner "$manage dns 10.8.0.5"
    gw 'ip link del ptp'
    owner "$manage dns 10.13.13.1" >/dev/null 2>&1
    ok "add dnstest with it" owner "$manage add dnstest"
    ok "that client connects" tunnel_up /etc/wireguard/clients/dnstest.conf
    client 'wg-quick down wg0' >/dev/null 2>&1
    owner "$manage remove dnstest" >/dev/null 2>&1
    ok "a DNS server of the owner's can be stored" owner "$manage dns 192.168.1.53"
    ok "the endpoint stays stored next to it" same "$(owner "$manage endpoint")" "$ENDPOINT"
    ok "add dnstest" owner "$manage add dnstest"
    ok "the new client uses it, an earlier one keeps its own" gw 'grep -x "DNS = 192.168.1.53" /etc/wireguard/clients/dnstest.conf && grep -x "DNS = 1.1.1.1, 1.0.0.1" /etc/wireguard/clients/first.conf'
    client 'ip link add lan type dummy && ip addr add 192.168.1.9/24 dev lan && ip link set lan up'
    ok "the client connects from a network with the same addresses" tunnel_up /etc/wireguard/clients/dnstest.conf
    ok "that network is attached directly" client 'ip route get 192.168.1.7 | grep "dev lan"'
    ok "lookups still go through the tunnel" client 'ip route get 192.168.1.53 | grep "dev wg0"'
    client 'wg-quick down wg0; ip link del lan' >/dev/null 2>&1
    ok "remove dnstest" owner "$manage remove dnstest"
    ok "client files send IPv6 into the tunnel" gw 'grep "^AllowedIPs = .*::/0" /etc/wireguard/clients/first.conf'
    for name in ../x 'a b' 'a/b' -x .hidden '*'; do
        refuses "the name '$name' is refused" "name" owner "$manage add '$name'"
        refuses "removing '$name' is refused" "name" owner "$manage remove '$name'"
    done
    refuses "a name in use is refused" "exists" owner "$manage add first"

    first_key="$(gw 'grep PrivateKey /etc/wireguard/clients/first.conf | cut -d" " -f3 | wg pubkey')"
    second_key="$(gw 'grep PrivateKey /etc/wireguard/clients/second.conf | cut -d" " -f3 | wg pubkey')"
    ok "the second client connects" tunnel_up /etc/wireguard/clients/second.conf
    before="$(gw "wg show wg0 latest-handshakes | grep -F '$second_key'")"
    gw 'cp /etc/wireguard/wg0.conf /root/wg; printf "%s\n" "#!/bin/bash" "case \"\$*\" in *marker=*) echo \"[Interface]\"; exit 1 ;; esac" "exec /usr/bin/awk \"\$@\"" > /usr/local/bin/awk; chmod 755 /usr/local/bin/awk'
    refuses "a removal that fails halfway says so" "was not removed" owner "$manage remove first"
    ok "wg0.conf is as it was" gw 'cmp /root/wg /etc/wireguard/wg0.conf; code=$?; rm /usr/local/bin/awk; exit $code'
    ok "remove first" owner "$manage remove first"
    fails "the first peer is gone from wg0.conf and from the interface" gw "{ cat /etc/wireguard/wg0.conf; wg show wg0 peers; } | grep -F '$first_key'"
    ok "the second keeps its handshake" same "$before" "$(gw "wg show wg0 latest-handshakes | grep -F '$second_key'")"
    ok "the second still reaches the gateway" client 'ping -I wg0 -c 1 -W 5 10.13.13.1'
    gw 'cp /etc/wireguard/wg0.conf /root/wg'
    gw "sed -i 's|^PublicKey = $second_key|PublicKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=|' /etc/wireguard/wg0.conf"
    refuses "removing a client whose peer has another key is refused" "nothing was removed" owner "$manage remove second"
    for address in 10.13.13.3 10.13.13.0/24; do
        gw "sed -i -E 's#^AllowedIPs = 10.13.13.3(/32)?\$#AllowedIPs = $address#' /etc/wireguard/wg0.conf; grep -x 'AllowedIPs = $address' /etc/wireguard/wg0.conf" >/dev/null || echo "not ok - cannot write $address"
        refuses "the same when that peer's address is written $address" "nothing was removed" owner "$manage remove second"
    done
    gw 'cat /root/wg > /etc/wireguard/wg0.conf; echo "[Interface]" > /etc/wireguard/clients/broken.conf'
    ok "a client file without a key does not end the list" owner "$manage list | tee /dev/stderr | grep 'second'"
    ok "vpn setup names peers without a client file" owner 'set -o pipefail; sudo ./scripts/vpn-setup.sh | grep "has access but no file"'
    gw 'rm /etc/wireguard/clients/broken.conf'
    ok "remove second" owner "$manage remove second"
    gw 'cp /etc/wireguard/wg0.conf /root/wg'
    owner "$manage add third" >/dev/null 2>&1
    gw 'cat /root/wg > /etc/wireguard/wg0.conf'
    owner "$manage add marked" >/dev/null 2>&1
    gw 'sed -i "/^# Client: marked/,\$ { s|^PublicKey = .*|PublicKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=|; s|^AllowedIPs = .*|AllowedIPs = 10.13.13.99/32| }" /etc/wireguard/wg0.conf'
    ok "a peer marked as a client's has another key and address" gw 'grep -A 3 "^# Client: marked" /etc/wireguard/wg0.conf | grep "10.13.13.99/32"'
    refuses "removing that client is refused" "nothing was removed" owner "$manage remove marked"
    gw 'cat /root/wg > /etc/wireguard/wg0.conf; rm /etc/wireguard/clients/marked.conf'
    ok "a client without a peer, as after a new server file, can be removed and added again" owner "$manage remove third | tee /dev/stderr | grep 'had no peer' && $manage add third && $manage remove third | grep 'access has ended'"
    fails "the second peer is gone from wg0.conf and from the interface" gw "{ cat /etc/wireguard/wg0.conf; wg show wg0 peers; } | grep -F '$second_key'"
    fails "the second no longer reaches the gateway" client 'ping -I wg0 -c 2 -W 2 10.13.13.1'
    ok "wg0.conf is what it was before the clients" gw 'diff -B /root/before.conf /etc/wireguard/wg0.conf && [[ "$(stat -c %a /etc/wireguard/wg0.conf)" == 600 ]]'
}

# Stands in for www.duckdns.org and for whoever expects the health ping, so that no request leaves.
# It answers late, which leaves time to look at the process list.
# A request for /moved is sent on to /ping.
start_stub() {
    outside 'cd /root && openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 2 -subj /CN=www.duckdns.org \
        -addext subjectAltName=DNS:www.duckdns.org -keyout stub.key -out stub.crt && cat stub.key stub.crt > stub.pem' >/dev/null 2>&1
    docker exec -i "$NET-outside" bash -c 'cat > /root/stub; chmod +x /root/stub; echo -n OK > /root/reply; touch /root/hits' <<'STUB'
#!/bin/bash
read -r request
while read -r header && [[ "$header" != $'\r' ]]; do :; done
echo "$request" >>/root/hits
[[ "$request" != *" /moved"* ]] || { printf 'HTTP/1.1 301 Moved\r\nLocation: /ping/moved\r\nContent-Length: 0\r\nConnection: close\r\n\r\n'; exit; }
sleep 2
printf 'HTTP/1.1 200 OK\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s' "$(stat -c %s /root/reply)" "$(</root/reply)"
STUB
    docker exec -d "$NET-outside" socat OPENSSL-LISTEN:443,fork,reuseaddr,cert=/root/stub.pem,verify=0 EXEC:/root/stub
    docker exec -d "$NET-outside" socat TCP-LISTEN:80,fork,reuseaddr EXEC:/root/stub
}

trust_stub() {
    outside 'cat /root/stub.crt' | docker exec -i "$NET-gw" bash -c 'cat > /usr/local/share/ca-certificates/stub.crt; update-ca-certificates' >/dev/null 2>&1
    stub_names
}

# Docker writes the file anew when the machine restarts.
stub_names() { gw "echo '$(address outside) www.duckdns.org health.example.test' >> /etc/hosts"; }

hits() { outside "grep -cF -- '$1' /root/hits || true"; }

more_hits() { # text, hits before, seconds
    local i
    for ((i = 0; i < $3; i++)); do
        [[ "$(hits "$1")" -le "$2" ]] || return 0
        sleep 1
    done
    echo "no request with $1"
    return 1
}

sends_no_ping() { # reason
    local before output
    before="$(hits /ping/)"
    if output="$(gw '/usr/local/sbin/wayhome-health' 2>&1)"; then
        echo "it succeeded"
        return 1
    fi
    [[ "$output" == *"$1"* && "$(hits /ping/)" == "$before" ]] || { echo "$output"; return 1; }
}

interface_settings() { # interface
    local values
    values="$(gw 'cd /proc/sys/net && for key in ipv4/conf/IF/send_redirects ipv4/conf/IF/secure_redirects ipv4/conf/IF/accept_redirects \
        ipv4/conf/IF/accept_source_route ipv4/conf/IF/rp_filter ipv6/conf/IF/accept_redirects; do cat "${key/IF/'"$1"'}"; done' | xargs)"
    same "$values" "0 0 0 0 2 0"
}

identity() { gw 'wg show wg0 public-key; wg show wg0 allowed-ips; ssh-keygen -l -f /etc/ssh/ssh_host_ed25519_key.pub; cat /etc/wayhome/*'; }

scenario_day2() {
    local token=0f6f3c1e-1111-4222-8333-444455556666 update ping before archive identity_before
    ENDPOINT=home.duckdns.org
    update="GET /update?domains=home&token=$token&ip= HTTP" ping="GET /ping/abc HTTP"
    start day2 || return 1
    start_stub
    trust_stub
    owner "umask 077; echo $token > ~/token"
    client 'cat /root/key.pub' | docker exec -i -u owner "$NET-gw" bash -c 'umask 077; mkdir -p ~/.ssh; cat > ~/.ssh/authorized_keys'

    # Set to what Raspberry Pi OS and the kernel leave there.
    gw 'cd /proc/sys/net; echo 1 | tee ipv4/conf/eth0/{send_redirects,secure_redirects,accept_redirects} ipv6/conf/eth0/accept_redirects' >/dev/null
    setup "setup finishes with a DuckDNS name and a health URL" \
        "--non-interactive --duckdns home.duckdns.org --duckdns-token-file /home/owner/token --health-url http://health.example.test/ping/abc --dns google"
    ok "setup raised no warning but the one about ssh" same "$(grep -c WARNING "$LOG_DIR/$NET-setup.log") $(grep -c 'WARNING. SSH is not finalized' "$LOG_DIR/$NET-setup.log")" "2 1"
    ok "DuckDNS got the name and the token" more_hits "$update" 0 1
    ok "the health URL got a request, before the first automatic update" more_hits "$ping" 0 1
    ok "VPN clients connect to the DuckDNS name" same "$(owner 'sudo ./scripts/vpn-client-manager.sh endpoint')" "$ENDPOINT"
    ok "VPN clients use the DNS server given to setup" same "$(owner 'sudo ./scripts/vpn-client-manager.sh dns')" "8.8.8.8, 8.8.4.4"
    ok "the token and the URL are readable by root only" gw '[[ "$(stat -c "%a %U" /etc/wayhome/*.curl | sort -u)" == "600 root" && "$(ls /etc/wayhome/*.curl | wc -l)" == 2 ]]'
    ok "the token is in no log" gw "test -s /var/log/wayhome/setup.log && ! grep -rF $token /var/log/wayhome && ! journalctl | grep -F $token"
    fails "nor in what setup printed" grep -F "$token" "$LOG_DIR/$NET-setup.log"
    before="$(gw 'systemctl start wayhome-duckdns & for i in {1..100}; do list="$(ps -eo args)"; grep "^curl -q" <<<"$list" >/dev/null && break; sleep 0.1; done; echo "$list"; wait')"
    ok "an update is running" grep '^curl -q' <<<"$before"
    fails "its token is not in the process list" grep -F "$token" <<<"$before"
    ok_after_setup "the timers run copies that only root can change" gw '[[ "$(stat -c "%a %U" /usr/local/sbin/wayhome-* | sort -u)" == "755 root" ]]'
    ok "redirects are off on the interface itself" interface_settings eth0

    outside 'echo -n KO > /root/reply'
    refuses "the update fails when DuckDNS answers KO" "refused the update" gw 'systemctl start wayhome-duckdns || { journalctl -u wayhome-duckdns -n 5; exit 1; }'
    # The timer also runs by itself, and a run under way has not failed yet.
    refuses "status sees it" "DuckDNS: the last run failed" owner 'for i in {1..10}; do
        output="$(sudo ./scripts/service-status.sh 2>&1)"; code=$?
        grep "the last run failed" <<<"$output" && exit $code; sleep 1; done; echo "$output"'
    outside 'echo -n OK > /root/reply'
    ok "running the timers phase again repairs it" owner 'sudo ./scripts/timers-setup.sh && sudo ./scripts/service-status.sh | grep "DuckDNS: on"'
    ok "the next update works" gw 'systemctl start wayhome-duckdns'

    owner "printf '%s\n' $token | sudo ./scripts/timers-setup.sh --duckdns other --duckdns-token-file /dev/stdin" >/dev/null 2>&1
    ok "new clients follow to another DuckDNS name" same "$(owner 'sudo ./scripts/vpn-client-manager.sh endpoint')" other.duckdns.org
    owner 'sudo ./scripts/vpn-client-manager.sh endpoint own.example.test' >/dev/null
    owner "printf '%s\n' $token | sudo ./scripts/timers-setup.sh --duckdns home --duckdns-token-file /dev/stdin" >/dev/null 2>&1
    ok "an endpoint of one's own stays" same "$(owner 'sudo ./scripts/vpn-client-manager.sh endpoint')" own.example.test
    owner "sudo ./scripts/vpn-client-manager.sh endpoint $ENDPOINT" >/dev/null

    before="$(hits "$ping")"
    ok "a well gateway sends the ping" gw 'systemctl start wayhome-health'
    ok "it arrives" more_hits "$ping" "$before" 1
    gw 'systemctl stop wg-quick@wg0'
    ok "no ping without WireGuard" sends_no_ping "WireGuard is not running"
    refuses "status sees it, too" "WireGuard is not running" owner 'sudo ./scripts/service-status.sh'
    gw 'systemctl start wg-quick@wg0; wg-quick down wg0' >/dev/null 2>&1
    ok "no ping when wg0 was taken down by hand" sends_no_ping "WireGuard is not running"
    refuses "status sees that" "wg0 is not up" owner 'sudo ./scripts/service-status.sh'
    gw 'systemctl restart wg-quick@wg0; sysctl -qw net.ipv4.ip_forward=0'
    ok "no ping without forwarding" sends_no_ping "forwarding is off"
    refuses "status sees the same" "Forwarding is off" owner 'sudo ./scripts/service-status.sh'
    gw 'sysctl -qw net.ipv4.ip_forward=1; ufw disable' >/dev/null
    ok "no ping without the firewall" sends_no_ping "the firewall is off"
    gw 'ufw --force enable; systemctl stop fail2ban' >/dev/null
    ok "no ping without fail2ban" sends_no_ping "fail2ban is not running"
    gw 'systemctl start fail2ban; mkdir /root/lists; mv /var/lib/apt/lists/*-security_InRelease /root/lists/'
    ok "no ping without a list of security updates" sends_no_ping "no current list"
    gw 'cd /root/lists && for file in *; do sed "s/^Valid-Until: .*/Valid-Until: $(date -Ru -d "1 hour ago")/" "$file" > "/var/lib/apt/lists/$file"; done'
    ok "nor with one that has expired" sends_no_ping "no current list"
    refuses "status sees it as well" "security updates is out of date" owner 'sudo ./scripts/service-status.sh'
    gw 'sed -i "s/^ID=.*/ID=raspbian/" /etc/os-release'
    ok "a ping on Raspbian, which has none" gw '/usr/local/sbin/wayhome-health'
    gw 'ln -sf ../usr/lib/os-release /etc/os-release; cp -p /root/lists/* /var/lib/apt/lists/'
    refuses "apt cannot fetch it" "Failed to fetch" gw 'apt-get -o Acquire::Retries=0 -o Acquire::http::Proxy=http://127.0.0.1:9 update 2>&1; exit 1'
    ok "apt keeps the old one" gw 'cmp /root/lists/*-security_InRelease /var/lib/apt/lists/*-security_InRelease'
    ok "a ping again with a current list" gw '/usr/local/sbin/wayhome-health'
    gw 'touch -d "4 days ago" /var/lib/apt/periodic/upgrade-stamp'
    ok "no ping when the last upgrade is four days old" sends_no_ping "automatic updates"
    refuses "status sees that upgrade" "Last automatic update: none in three days" owner 'sudo ./scripts/service-status.sh'
    gw 'rm -f /var/lib/apt/periodic/{unattended-upgrades,upgrade}-stamp; /usr/lib/apt/apt.systemd.daily install' >/dev/null 2>&1
    ok "the nightly upgrade renews the file" gw 'test -e /var/lib/apt/periodic/upgrade-stamp'
    ok "a ping again once all is back" gw '/usr/local/sbin/wayhome-health'
    gw 'cp /etc/wayhome/health.curl /root/; sed -i "s#/ping/abc#/moved#" /etc/wayhome/health.curl'
    ok "a redirect is refused" sends_no_ping "answers with a redirect"
    gw 'cp /root/health.curl /etc/wayhome/; systemctl disable ufw wayhome-health.timer; systemctl reset-failed wayhome-health.service' >/dev/null 2>&1 # it can have run meanwhile
    before="$(owner 'sudo ./scripts/service-status.sh' 2>&1)"
    ok "status sees a firewall that will not start again" grep "sudo systemctl enable ufw" <<<"$before"
    ok "and such a timer" grep "Health ping: on, but" <<<"$before"
    gw 'systemctl enable ufw wayhome-health.timer' >/dev/null 2>&1

    before="$(snapshot)"
    ok "the timers phase runs a second time" owner 'sudo ./scripts/timers-setup.sh'
    ok "it changes nothing" same "$before" "$(snapshot)"
    gw 'mv /etc/wayhome/health.curl /root/'
    before="$(hits "$ping")"
    ok "without a URL the ping does nothing" gw '/usr/local/sbin/wayhome-health'
    ok "no request was made" same "$before" "$(hits "$ping")"
    ok "the timers phase takes the health timer away" owner 'sudo ./scripts/timers-setup.sh && ! systemctl cat wayhome-health.timer && systemctl is-active wayhome-duckdns.timer'
    gw 'mv /root/health.curl /etc/wayhome/'
    ok "and brings it back" owner 'sudo ./scripts/timers-setup.sh && systemctl is-active wayhome-health.timer'

    owner 'sudo ./scripts/vpn-client-manager.sh add phone' >/dev/null 2>&1
    owner 'sudo ./scripts/vpn-client-manager.sh add tablet' >/dev/null 2>&1
    ok "the client connects" tunnel_up /etc/wireguard/clients/phone.conf
    before="$(owner 'sudo ./scripts/service-status.sh' 2>&1)"
    ok "status names a connected client" grep -E 'phone: last handshake [0-9]+ seconds ago' <<<"$before"
    ok "status names one that never connected" grep 'tablet: no handshake' <<<"$before"
    ok "status counts bans" grep -E 'Banned now: [0-9]+$' <<<"$before"
    owner 'sudo ./scripts/vpn-client-manager.sh remove tablet' >/dev/null 2>&1
    ok "a removed client leaves no key behind" gw 'test -e /etc/wireguard/clients/phone.conf && ! find /etc/wireguard | grep tablet'

    docker exec -d "$NET-client" bash -c "$KEY_SSH -p 2222 owner@$GW sleep 60"
    sleep 2
    ok "finalize succeeds" owner 'sudo ./scripts/ssh-setup.sh --finalize'
    ok "status finds everything well" owner 'sudo ./scripts/service-status.sh'

    docker restart -t 10 "$NET-gw" >/dev/null
    outside ': > /root/hits'
    wait_boot gw
    route
    stub_names
    echo "# after a restart"
    ok "the timer updates DuckDNS by itself" more_hits "$update" 0 150
    ok "the timer sends the ping by itself" more_hits "$ping" 0 60
    ok "redirects are still off on the interface" interface_settings eth0

    owner 'mkdir ~/dotfiles && mv ~/.ssh/authorized_keys ~/dotfiles/ && ln -s ../dotfiles/authorized_keys ~/.ssh/authorized_keys'
    gw 'useradd -m bob; ln -s /root/.ssh /home/bob/.ssh; mkdir -p /root/.ssh; echo "ssh-ed25519 root" > /root/.ssh/authorized_keys; cp /etc/ssh/sshd_config.d/10-wayhome.conf /root/; sed -i "s/^AllowUsers .*/& bob/" /etc/ssh/sshd_config.d/10-wayhome.conf'
    ok "a backup is written" owner 'sudo ./scripts/backup.sh'
    archive="$(owner 'ls ~/wayhome-backup-*.tgz')"
    ok "a linked key file is in it as a file" gw "tar -xzOf $archive home/owner/.ssh/authorized_keys | cmp - /home/owner/dotfiles/authorized_keys"
    fails "it holds nothing that another account linked to and cannot read" gw "tar -tzf $archive | grep home/bob"
    gw 'userdel -r bob; mv /root/10-wayhome.conf /etc/ssh/sshd_config.d/' >/dev/null 2>&1
    owner "rm $archive; sudo ./scripts/backup.sh" >/dev/null 2>&1
    archive="$(owner 'ls ~/wayhome-backup-*.tgz')"
    ok "only the login account can read it" same "$(gw "stat -c '%a %U' $archive")" "600 owner"
    ok "it can be copied from another machine" client "${KEY_SSH/#ssh/scp} -P 2222 'owner@$GW:$archive' /root/"
    identity_before="$(identity)"
    client "ssh-keyscan -p 2222 $GW 2>/dev/null | sed 's/^[^ ]* /gateway /' > /root/known; test -s /root/known" || report "not ok" "the host keys are known" ""
    client 'wg-quick down wg0' >/dev/null 2>&1

    # A new card, in a machine that is on Wi-Fi.
    docker rm -f "$NET-gw" >/dev/null
    start_gateway wlan0
    gw 'rm /etc/ssh/ssh_host_*; ssh-keygen -A; systemctl restart ssh' >/dev/null 2>&1
    route
    trust_stub
    echo "# on a new machine (${SECONDS}s)"
    ok "its interface has another name" gw 'ip route show default | grep "dev wlan0"'
    fails "it has other host keys" client "ssh-keyscan $GW 2>/dev/null | grep -F \"\$(awk '/ed25519/ { print \$3 }' /root/known)\""
    ok "the backup can be copied to it" client "${PASS_SSH/ssh /scp } -P 22 /root/$(basename "$archive") owner@$GW:"
    ok "the backup unpacks" owner 'sudo tar -xzpf ~/wayhome-backup-*.tgz -C /'
    owner 'mv ~/.ssh/authorized_keys ~/keys'
    refuses "setup refuses the finalized settings for an account without a key" "owner has none" owner 'sudo ./setup.sh --non-interactive </dev/null 2>&1 | tee /tmp/refused; exit "${PIPESTATUS[0]}"'
    ok "it refuses before the first phase" gw 'test -s /tmp/refused && ! grep "\[1/" /tmp/refused'
    refuses "finalize refuses them too" "owner has none" owner 'sudo ./scripts/ssh-setup.sh --finalize'
    ok "password login still works after that" client "$PASS_SSH -p 22 owner@$GW true"
    refuses "it refuses with a key given as an option too, which it would add too late" "owner has none" owner 'sudo ./setup.sh --non-interactive --ssh-key "$(cat ~/keys)" </dev/null'
    owner 'mv ~/keys ~/.ssh/authorized_keys'
    gw 'sed -i.saved "s/^AllowUsers .*/AllowUsers alice/" /etc/ssh/sshd_config.d/10-wayhome.conf'
    refuses "setup refuses the settings of another account" "let in only: alice" owner 'sudo ./setup.sh --non-interactive </dev/null'
    gw 'cd /etc/ssh/sshd_config.d && mv 10-wayhome.conf.saved 10-wayhome.conf'
    setup "setup finishes on the restored files, without any option" "--non-interactive"
    ok "it raised no warning" same "$(grep WARNING "$LOG_DIR/$NET-setup.log")" "[WARNING] Not a Raspberry Pi"
    ok "server key, peers, host key and settings are those of the old machine" same "$identity_before" "$(identity)"
    docker restart -t 10 "$NET-gw" >/dev/null
    outside ': > /root/hits'
    wait_boot gw
    route
    stub_names
    echo "# after its restart"
    ok "the owner's key logs in on 2222, to a host the computer knows" client "ssh -i /root/key -o BatchMode=yes -o UserKnownHostsFile=/root/known -o HostKeyAlias=gateway -o StrictHostKeyChecking=yes -p 2222 owner@$GW true"
    refuses "a password login is refused" "denied" client "$PASS_SSH -p 2222 owner@$GW true"
    ok "the client connects with the file it had" client 'wg-quick up wg0 >/dev/null 2>&1; ping -I wg0 -c 1 -W 5 10.13.13.1'
    ok "the client reaches another network, from the gateway's address" same "$(client "nc -w 4 $FAR 8080")" "$GW"
    ok "DuckDNS is updated from the new machine" more_hits "$update" 0 150
    ok "status finds everything well there" owner 'sudo ./scripts/service-status.sh'
}

# --- run --------------------------------------------------------------------------------------

command -v docker >/dev/null || { echo "docker is needed"; exit 1; }
trap clean EXIT
SECONDS=0
trap 'exit 130' INT TERM
mkdir -p "$LOG_DIR"
for target in gateway peer; do
    docker build -q --target "$target" -t "wayhome-$target" - <"$ROOT/tests/docker/Dockerfile" >"$LOG_DIR/build-$target.log" 2>&1 ||
        { cat "$LOG_DIR/build-$target.log"; exit 1; }
done

# Containers share the kernel Docker runs on and cannot load modules into it.
docker run --rm --label "$RUN" wayhome-peer test -d /sys/module/wireguard ||
    { echo "The kernel Docker runs on has not loaded WireGuard. There: sudo modprobe wireguard"; exit 1; }

run_all() { for scenario in "$@"; do ("scenario_$scenario" && echo "# $scenario done") >"$LOG_DIR/$scenario.log" 2>&1; done; }
if [[ $# -eq 0 ]]; then
    set -- clients nokey stopped flow day2
    run_all clients nokey stopped &
    run_all flow &
    run_all day2 &
else
    for scenario in "$@"; do run_all "$scenario" & done
fi
wait

for scenario in "$@"; do
    echo "== $scenario"
    cat "$LOG_DIR/$scenario.log"
done
passed=0 failed=0
for scenario in "$@"; do
    passed=$((passed + $(grep -c '^ok' "$LOG_DIR/$scenario.log")))
    failed=$((failed + $(grep -c '^not ok' "$LOG_DIR/$scenario.log")))
    if ! grep -qx "# $scenario done" "$LOG_DIR/$scenario.log"; then
        echo "not ok - $scenario did not run to its end"
        failed=$((failed + 1))
    fi
done
echo "== $passed passed, $failed failed in ${SECONDS}s, logs in $LOG_DIR"
[[ $failed -eq 0 && $passed -gt 0 ]]
