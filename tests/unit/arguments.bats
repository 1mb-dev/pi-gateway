#!/usr/bin/env bats
# Bad arguments stop every script before it does anything

setup() {
    ROOT="$BATS_TEST_DIRNAME/../.."
}

@test "setup.sh refuses an unknown option, a bad key, a bad endpoint and a bad DNS server" {
    [ "$(bash -c 'echo "${BASH_VERSINFO[0]}"')" -ge 5 ] || skip "needs bash 5"
    run bash "$ROOT/setup.sh" --no-such-option
    [ "$status" -eq 1 ]
    [[ "$output" == *"Unknown option"* ]]
    run bash "$ROOT/setup.sh" --dry-run --ssh-key "not a key"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Not an SSH public key"* ]]
    run bash "$ROOT/setup.sh" --dry-run --endpoint "gw:51820"
    [ "$status" -eq 1 ]
    [[ "$output" == *"endpoint"* ]]
    run bash "$ROOT/setup.sh" --dry-run --dns "2606:4700:4700::1111"
    [ "$status" -eq 1 ]
    [[ "$output" == *"DNS server"* ]]
    run bash "$ROOT/setup.sh" --ssh-key-file /nonexistent
    [ "$status" -eq 1 ]
    [[ "$output" == *"Cannot read"* ]]
}

@test "phase scripts refuse an unknown option" {
    for script in check-requirements install-dependencies system-hardening ssh-setup vpn-setup firewall-setup timers-setup backup; do
        run bash "$ROOT/scripts/$script.sh" --no-such-option
        [ "$status" -eq 1 ]
        [[ "$output" == *"Unknown option: --no-such-option"* ]]
    done
}

@test "a DuckDNS name without a token, or the other way round, is refused" {
    [ "$(bash -c 'echo "${BASH_VERSINFO[0]}"')" -ge 5 ] || skip "needs bash 5"
    echo 0f6f3c1e-0000-4000-8000-000000000000 >"$BATS_TEST_TMPDIR/token"
    run bash "$ROOT/setup.sh" --dry-run --duckdns home
    [ "$status" -eq 1 ]
    [[ "$output" == *"go together"* ]]
    run bash "$ROOT/setup.sh" --dry-run --duckdns-token-file "$BATS_TEST_TMPDIR/token"
    [ "$status" -eq 1 ]
    [[ "$output" == *"go together"* ]]
}

@test "only the timers phase gets the DuckDNS token" {
    [ "$(bash -c 'echo "${BASH_VERSINFO[0]}"')" -ge 5 ] || skip "needs bash 5"
    cd "$BATS_TEST_TMPDIR"
    mkdir scripts
    cp "$ROOT/setup.sh" .
    cp "$ROOT/scripts/common.sh" scripts/
    for script in check-requirements install-dependencies system-hardening ssh-setup vpn-setup firewall-setup timers-setup; do
        printf '#!/bin/bash\necho "%s read: $(cat) $(env)"\n' "$script" >"scripts/$script.sh"
        chmod +x "scripts/$script.sh"
    done
    echo 0f6f3c1e-0000-4000-8000-000000000000 >token
    DUCKDNS_TOKEN=inherited SUDO_USER=nobody run bash setup.sh --dry-run --non-interactive --duckdns home --duckdns-token-file token <<<"the terminal"
    [ "$status" -eq 0 ]
    [[ "$output" == *"timers-setup read: 0f6f3c1e-0000-4000-8000-000000000000"* ]]
    [ "$(grep -c 0f6f3c1e <<<"$output")" -eq 1 ]
    [[ "$output" != *"the terminal"* ]]
}

@test "the timers phase asks for no token where nobody can answer" {
    run bash "$ROOT/scripts/timers-setup.sh" --dry-run --duckdns home </dev/null
    [ "$status" -eq 1 ]
    [[ "$output" == *"--duckdns-token-file"* ]]
}

@test "the client manager refuses names that are not file names" {
    for name in ../x "a b" a/b -x .x "" '*'; do
        run bash "$ROOT/scripts/vpn-client-manager.sh" add "$name"
        [ "$status" -eq 1 ]
        [[ "$output" == *"client name"* ]]
    done
}

@test "the counter lint finds what ends a script under set -e" {
    printf 'if x; then ((n++)); fi\n' >"$BATS_TEST_TMPDIR/bad.sh"
    printf 'for ((i = 0; i < 3; i++)); do n=$((n + 1)); done\n' >"$BATS_TEST_TMPDIR/good.sh"
    run "$ROOT/tests/lint-counters.sh" "$BATS_TEST_TMPDIR/bad.sh"
    [ "$status" -eq 1 ]
    run "$ROOT/tests/lint-counters.sh" "$BATS_TEST_TMPDIR/good.sh"
    [ "$status" -eq 0 ]
}

@test "the lint finds a pipe into grep -q" {
    printf 'x || grep -qx a <<<"$b"; ufw status | grep -x active >/dev/null\n' >"$BATS_TEST_TMPDIR/good.sh"
    for grep in 'grep -qx' 'grep -F -q' 'grep --quiet' 'LC_ALL=C grep -q'; do
        printf 'if ufw status | %s active; then :; fi\n' "$grep" >"$BATS_TEST_TMPDIR/bad.sh"
        run "$ROOT/tests/lint-counters.sh" "$BATS_TEST_TMPDIR/bad.sh"
        [ "$status" -eq 1 ]
    done
    run "$ROOT/tests/lint-counters.sh" "$BATS_TEST_TMPDIR/good.sh"
    [ "$status" -eq 0 ]
}
