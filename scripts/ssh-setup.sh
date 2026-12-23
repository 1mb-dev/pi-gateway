#!/bin/bash
#
# Wayhome - SSH Setup
#
# Setup adds port 2222 beside port 22 and leaves password login as it is, so that nothing it does
# can shut the owner out. --finalize ends password login and port 22, once a key login works.
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

FINALIZE=false
NEW_KEYS=""
LOGIN_USER=""
LOGIN_HOME=""
WORK_DIR=""

show_help() {
    cat <<HELP
Usage: sudo $(basename "$0") [options]

  --ssh-key-file FILE   Let the public keys in FILE log in
  --ssh-key 'KEY'       The same, for one key given as text
  --finalize            End password login and port 22. Needs a key login open on port $DEFAULT_SSH_PORT
  -d, --dry-run         Print the changes, make none
HELP
}

parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --ssh-key-file)
                [[ -r "${2:-}" ]] || die "Cannot read the key file '${2:-}'"
                NEW_KEYS+="$(read_public_keys <"$2")"$'\n' || exit 1
                shift
                ;;
            --ssh-key)
                NEW_KEYS+="$(read_public_keys <<<"${2:-}")"$'\n' || exit 1
                shift
                ;;
            --finalize) FINALIZE=true ;;
            -d | --dry-run) DRY_RUN=true ;;
            -h | --help) show_help; exit 0 ;;
            *) die "Unknown option: $1" ;;
        esac
        shift
    done
}

# --- keys -------------------------------------------------------------------------------------

# As the account itself: root would follow a link the account put there.
as_user() {
    if [[ "$(id -un)" == "$LOGIN_USER" ]]; then
        "$@"
    else
        runuser -u "$LOGIN_USER" -- "$@"
    fi
}

read_authorized_keys() {
    # sshd skips spaces in front of a key.
    { as_user cat "$LOGIN_HOME/.ssh/authorized_keys" "$LOGIN_HOME/.ssh/authorized_keys2" 2>/dev/null || true; } | sed 's/^[[:space:]]*//'
}

fingerprint() { # one key line
    ssh-keygen -l -f - <<<"$1" 2>/dev/null | awk '{ print $2 }'
}

# Fingerprints of keys with no options in front. A forced command or a source restriction can
# make a key log in without giving a shell.
plain_fingerprints() {
    local line
    read_authorized_keys | grep -E '^(ssh-|ecdsa-|sk-)' | while IFS= read -r line; do fingerprint "$line"; done
}

add_keys() {
    local line blob present
    [[ -n "$NEW_KEYS" ]] || return 0

    present="$(read_authorized_keys | grep -vE '^[[:space:]]*#' || true)"
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        blob="$(awk '{ print $2 }' <<<"$line")"
        if grep -E '^(ssh-|ecdsa-|sk-)' <<<"$present" | grep -F -- "$blob" >/dev/null; then
            info "The key $(fingerprint "$line") is already there"
        elif grep -qF -- "$blob" <<<"$present"; then
            # A second line without them would lift the limits they set.
            warning "The key $(fingerprint "$line") is already there, with options in front of it. It stays as it is. Finalize needs a login with a key that has none"
        elif is_dry_run; then
            echo "[DRY-RUN] add the key $(fingerprint "$line") for $LOGIN_USER"
        else
            # shellcheck disable=SC2016  # expanded by the inner shell
            as_user env KEY="$line" bash -c '
                umask 077
                cd "$1" && mkdir -p .ssh && chmod 700 .ssh && touch .ssh/authorized_keys && chmod 600 .ssh/authorized_keys || exit 1
                # A last line without a newline would swallow the new key.
                [[ -z "$(tail -c 1 .ssh/authorized_keys)" ]] || echo >>.ssh/authorized_keys
                printf "%s\n" "$KEY" >>.ssh/authorized_keys
            ' _ "$LOGIN_HOME" || die "Cannot write the authorized keys of $LOGIN_USER"
            present+=$'\n'"$line"
            success "The key $(fingerprint "$line") can log in as $LOGIN_USER"
        fi
    done <<<"$NEW_KEYS"
}

# Every account that sshd lets in: the ones earlier runs added, and this one.
allowed_users() {
    { [[ ! -f "$SSH_DROPIN" ]] || sed -n 's/^AllowUsers //p' "$SSH_DROPIN"; echo "$LOGIN_USER"; } | tr ' ' '\n' | sort -u
}

# Finalize opens 2222 to everyone for all of them, so what it checks and prints covers all.
for_each_user() { # command...
    local users user status=0
    users="$(allowed_users)"
    local LOGIN_USER LOGIN_HOME # what the command sees
    for user in $users; do
        LOGIN_USER="$user"
        LOGIN_HOME="$(getent passwd "$user" | cut -d: -f6 || true)"
        [[ -z "$LOGIN_HOME" ]] || "$@" || status=1
    done
    return "$status"
}

print_keys() {
    local line keys
    keys="$(read_authorized_keys | grep -vE '^[[:space:]]*(#|$)' || true)"
    if [[ -z "$keys" ]]; then
        warning "$LOGIN_USER has no key, so this account cannot log in over SSH"
        return 0
    fi
    info "These keys can log in as $LOGIN_USER:"
    while IFS= read -r line; do ssh-keygen -l -f - <<<"$line" 2>/dev/null || true; done <<<"$keys"
}

# The private half of a login key belongs on the computer you log in from, not here.
check_no_local_keys() {
    local file line print private="" found=false
    for file in "$LOGIN_HOME"/* "$LOGIN_HOME"/.ssh/*; do
        if [[ -f "$file" ]] && as_user head -c 1024 "$file" 2>/dev/null | grep -a 'PRIVATE KEY' >/dev/null; then
            private+="$(as_user ssh-keygen -l -f "$file" 2>/dev/null | awk '{ print $2 }') "
        fi
    done
    while IFS= read -r line; do
        print="$(fingerprint "$line")"
        [[ -n "$print" ]] || continue
        if [[ " $private" == *" $print "* ]]; then
            error "The private half of the key $print is on this machine, and the key can log in. Remove its line from $LOGIN_HOME/.ssh/authorized_keys"
            found=true
        fi
    done < <(read_authorized_keys)
    [[ "$found" == "false" ]]
}

# --- sshd configuration -----------------------------------------------------------------------

# AllowUsers keeps the accounts an earlier run put there: a second administrator running setup
# must not shut out the first.
print_dropin() { # open|final
    local users
    users="$(allowed_users | xargs)"
    echo "# Written by Wayhome. sshd uses the first value it finds, and reads this directory first."
    if [[ "$1" == "open" ]]; then
        echo "# Not finalized: run scripts/ssh-setup.sh --finalize to end password login and port 22."
        echo "Port 22"
    fi
    cat <<CONF
Port $DEFAULT_SSH_PORT
AllowUsers $users
PermitRootLogin no
KbdInteractiveAuthentication no
LoginGraceTime 30
DisableForwarding yes
ClientAliveInterval 300
ClientAliveCountMax 2
CONF
    if [[ "$1" == "final" ]]; then
        printf '%s\n' "PasswordAuthentication no" "AuthenticationMethods publickey"
    fi
}

# Runs a command that sees the candidate installed, while everyone else sees the live files.
with_candidate() {
    # shellcheck disable=SC2016  # expanded by the inner shell
    unshare -m bash -c 'mount --bind "$1" /etc/ssh/sshd_config.d || exit 1; shift; "$@"' _ "$WORK_DIR/sshd_config.d" "$@"
}

match_blocks() { # extra sshd arguments
    with_candidate sshd -T -ddd "$@" \
        -C "user=$LOGIN_USER,host=gateway.invalid,addr=192.0.2.1,laddr=192.0.2.2,lport=$DEFAULT_SSH_PORT" 2>&1 |
        count_match_blocks
}

# The control shows that this sshd reports Match blocks at all.
check_no_match_blocks() {
    printf 'Match User nobody\n    X11Forwarding no\n' >"$WORK_DIR/control"
    if [[ "$(match_blocks -f "$WORK_DIR/control")" -lt 1 ]]; then
        error "Cannot tell whether this sshd has Match blocks"
        return 1
    fi
    if [[ "$(match_blocks)" -ne 0 ]]; then
        error "The sshd configuration has a Match block, which can override these settings. Remove it, then run this again"
        return 1
    fi
}

check_candidate() { # open|final
    local settings wanted
    local -a required=("port $DEFAULT_SSH_PORT" "permitrootlogin no" "kbdinteractiveauthentication no"
        "pubkeyauthentication yes" "allowusers $LOGIN_USER")

    # Gone when ssh was stopped, and sshd checks nothing without it.
    install -d -m 755 /run/sshd
    # sshd says what is wrong, and with which file.
    with_candidate sshd -t || return 1
    if ! with_candidate sshd -T -ddd 2>&1 | grep -F "$SSH_DROPIN" >/dev/null; then
        error "/etc/ssh/sshd_config does not read $(dirname "$SSH_DROPIN"). Put this line at its top: Include /etc/ssh/sshd_config.d/*.conf"
        return 1
    fi
    if [[ "$1" == "final" ]]; then
        check_no_match_blocks || return 1
        required+=("passwordauthentication no" "authenticationmethods publickey")
    fi

    settings="$(with_candidate sshd -T -C "user=$LOGIN_USER,host=gateway.invalid,addr=192.0.2.1,laddr=192.0.2.2,lport=$DEFAULT_SSH_PORT")" || return 1
    for wanted in "${required[@]}"; do
        if ! grep -qx "$wanted" <<<"$settings"; then
            error "Another sshd configuration file overrides '$wanted'. Look in /etc/ssh/sshd_config and /etc/ssh/sshd_config.d"
            return 1
        fi
    done
    if ! grep -E '^authorizedkeysfile .*\.ssh/authorized_keys( |$)' <<<"$settings" >/dev/null; then
        error "sshd does not read .ssh/authorized_keys. Look for AuthorizedKeysFile in the sshd configuration"
        return 1
    fi
    if grep -E '^(denyusers|denygroups|allowgroups) ' <<<"$settings"; then
        error "The sshd configuration limits who may log in with the lines above. Remove them, then run this again"
        return 1
    fi
    if [[ "$1" == "final" ]] && grep -E '^listenaddress ' <<<"$settings" | grep -vE ":$DEFAULT_SSH_PORT\$"; then
        error "The sshd configuration listens on the other addresses above. Remove their Port or ListenAddress lines, then run this again"
        return 1
    fi
}

# What sshd is told to listen on, compared with what it has. A port another program holds, or a
# reload that failed, shows up only here. sshd names an address twice when two files give its port.
wait_for_sshd() {
    local wanted listening i
    wanted="$(sshd_settings "$LOGIN_USER" | awk '/^listenaddress / { print $2 }' | sort -u)"
    # sshd names them all the same when the kernel runs without IPv6.
    [[ -e /proc/net/if_inet6 ]] || wanted="$(grep -v '^\[' <<<"$wanted" || true)"
    for ((i = 0; i < 20; i++)); do
        listening="$(ss -Hltnp | awk '/"sshd"/ { print $4 }' | sort -u)"
        if [[ -n "$wanted" && "$listening" == "$wanted" ]]; then
            return 0
        fi
        sleep 0.5
    done
    error "sshd should listen on: $(xargs <<<"$wanted"). It listens on: $(xargs <<<"$listening")"
    return 1
}

install_dropin() { # open|final
    local previous="$WORK_DIR/previous"

    if is_dry_run; then
        print_dropin "$1" | write_file "$SSH_DROPIN" 644
        run systemctl reload ssh
        return 0
    fi

    mkdir "$WORK_DIR/sshd_config.d"
    cp -a /etc/ssh/sshd_config.d/. "$WORK_DIR/sshd_config.d/"
    print_dropin "$1" >"$WORK_DIR/sshd_config.d/$(basename "$SSH_DROPIN")"
    chmod 644 "$WORK_DIR/sshd_config.d/$(basename "$SSH_DROPIN")"
    check_candidate "$1" || return 1

    if [[ -f "$SSH_DROPIN" ]]; then
        cp -p "$SSH_DROPIN" "$previous"
    fi
    if print_dropin "$1" | write_file "$SSH_DROPIN" 644 && systemctl reload-or-restart ssh && wait_for_sshd; then
        return 0
    fi
    error "sshd did not take the new settings. Putting the previous ones back"
    if [[ -f "$previous" ]]; then
        write_file "$SSH_DROPIN" 644 <"$previous"
    else
        rm -f "$SSH_DROPIN"
    fi
    systemctl reload-or-restart ssh
    return 1
}

# --- finalize ---------------------------------------------------------------------------------

plain_address() { # [address%zone] as ss and the journal write it
    local address="${1#\[}"
    address="${address%\]}"
    echo "${address%%%*}"
}

# Shows that a key from another machine logs in on 2222 right now. A connection alone is not a
# login, so the sshd process that holds it must have written "Accepted publickey" for the same
# address and port, with a key that is still authorized. Remote text never starts a journal
# message, and only root's sshd-session can write under these fields.
has_key_login() {
    local authorized own peer process address port pid entry fields
    authorized="$(plain_fingerprints)"
    own="$(ip -o addr show | awk '{ sub(/\/.*/, "", $4); print $4 }')"
    journalctl --sync

    while read -r _ _ _ peer process; do
        address="$(plain_address "${peer%:*}")"
        port="${peer##*:}"
        if [[ "$address" == 127.* ]] || grep -qxF -- "$address" <<<"$own"; then
            continue
        fi
        # shellcheck disable=SC2013  # words are what this wants
        for pid in $(grep -oE 'pid=[0-9]+' <<<"$process" | cut -d= -f2); do
            entry="$(journalctl -b -o cat _SYSTEMD_UNIT=ssh.service SYSLOG_IDENTIFIER=sshd-session _UID=0 "_PID=$pid" |
                awk -v start="Accepted publickey for $LOGIN_USER from " 'index($0, start) == 1 { last = substr($0, length(start) + 1) } END { print last }')"
            # ADDRESS port PORT ssh2: TYPE FINGERPRINT
            read -ra fields <<<"$entry"
            if [[ ${#fields[@]} -eq 6 && "$(plain_address "${fields[0]}")" == "$address" && "${fields[2]}" == "$port" ]] &&
                grep -qxF -- "${fields[5]}" <<<"$authorized"; then
                return 0
            fi
        done
    done < <(ss -Htnp state established "( sport = :$DEFAULT_SSH_PORT )")
    return 1
}

finalize() {
    print_section "Finalize SSH"

    add_keys
    is_dry_run || check_final_has_key "$LOGIN_USER" || exit 1

    # A finalized file with a daemon or firewall that did not follow is an interrupted run. Only
    # the login test is skipped for it: passwords may already be off.
    if ! has_final_dropin && ! is_dry_run && ! has_key_login; then
        die "There is no key login on port $DEFAULT_SSH_PORT from another machine. Open one, leave it open, and run this again: ssh -p $DEFAULT_SSH_PORT $LOGIN_USER@<this machine>"
    fi
    for_each_user check_no_local_keys || exit 1
    install_dropin final || die "SSH is not finalized"
    if command -v ufw >/dev/null; then
        set_ssh_rules final || die "sshd is finalized, its firewall rules are not. Run this again"
    fi
    if is_dry_run; then
        return 0
    fi
    is_ssh_final "$LOGIN_USER" || die "SSH is not finalized"

    success "SSH is finalized: port $DEFAULT_SSH_PORT, keys only, open to every address that can reach this machine"
    for_each_user print_keys
}

setup_ssh() {
    print_section "SSH"

    run ssh-keygen -A
    add_keys
    is_dry_run || check_final_has_key "$LOGIN_USER" || exit 1
    run systemctl enable --quiet ssh
    if has_final_dropin; then
        install_dropin final || die "SSH setup failed"
        success "SSH stays finalized: port $DEFAULT_SSH_PORT, keys only"
    else
        # SSH can take passwords from here on, so no rule may open it to everyone, whoever added it.
        # Ours go in now: a rule deleted for that can be the only one that let the owner in.
        if ! is_dry_run && command -v ufw >/dev/null; then
            check_no_open_ssh || exit 1
            check_sessions_stay_allowed || exit 1
            set_ssh_rules open || die "Cannot set the SSH rules"
        fi
        install_dropin open || die "SSH setup failed"
        success "SSH listens on ports 22 and $DEFAULT_SSH_PORT"
    fi
}

main() {
    parse_arguments "$@"
    check_root || exit 1
    LOGIN_USER="$(get_login_user)" || exit 1
    LOGIN_HOME="$(getent passwd "$LOGIN_USER" | cut -d: -f6)"
    init_logging
    if ! is_dry_run; then
        WORK_DIR="$(mktemp -d /run/wayhome-ssh.XXXXXX)"
        trap 'rm -rf "$WORK_DIR"' EXIT
    fi

    if [[ "$FINALIZE" == "true" ]]; then
        finalize
    else
        setup_ssh
    fi
}

main "$@"
