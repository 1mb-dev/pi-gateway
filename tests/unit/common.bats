#!/usr/bin/env bats
# Input rules and file writes in scripts/common.sh

setup() {
    # Sourcing it replaces bats' run with the project's
    eval "bats_$(declare -f run)"
    source "$BATS_TEST_DIRNAME/../../scripts/common.sh"
    eval "$(declare -f bats_run | sed '1s/bats_run/run/')"
    cd "$BATS_TEST_TMPDIR"
}

@test "an endpoint is a host name or an address" {
    for endpoint in gw.example.test gw 192.0.2.7 2001:db8::7 my-pi.duckdns.org; do
        run check_endpoint "$endpoint"
        [ "$status" -eq 0 ]
    done
}

@test "an endpoint is nothing else" {
    for endpoint in "" "gw:51820" "cafe:51820" ":" "a b" "-gw" "gw." 'x;id' $'gw\nPostUp = id' "http://gw" "[2001:db8::7]" "*"; do
        run check_endpoint "$endpoint"
        [ "$status" -eq 1 ]
    done
}

@test "a DNS server is cloudflare, google or IPv4 addresses" {
    while IFS='|' read -r given expected; do
        run read_dns "$given"
        [ "$status" -eq 0 ]
        [ "$output" = "$expected" ]
    done <<'CASES'
cloudflare|1.1.1.1, 1.0.0.1
google|8.8.8.8, 8.8.4.4
192.168.1.53|192.168.1.53
9.9.9.9,149.112.112.112|9.9.9.9, 149.112.112.112
9.9.9.9, 149.112.112.112|9.9.9.9, 149.112.112.112
CASES
}

@test "a DNS server is nothing else" {
    for given in "" quad9 256.1.1.1 1.1.1 1.1.1.1.1 01.1.1.1 127.0.0.1 0.0.0.0 2606:4700:4700::1111 "9.9.9.9," ",9.9.9.9" \
        "9.9.9.9 1.1.1.1" "9.9.9.9,127.0.0.1" "9.9.9.9,x" '1.1.1.1;id' $'1.1.1.1\nPostUp = id' '*'; do
        run read_dns "$given"
        [ "$status" -eq 1 ]
        [[ "$output" == *"DNS server"* ]]
    done
}

@test "public keys are read, comments and blank lines skipped" {
    ssh-keygen -q -t ed25519 -N "" -C "me@laptop" -f one
    ssh-keygen -q -t rsa -b 2048 -N "" -f two
    { echo "# mine"; echo; cat one.pub; cat two.pub; } >keys
    run read_public_keys <keys
    [ "$status" -eq 0 ]
    [ "$output" = "$(cat one.pub two.pub)" ]
}

@test "a key file without a last newline, or with Windows line ends, is read" {
    ssh-keygen -q -t ed25519 -N "" -f one
    printf '%s' "$(cat one.pub)" >keys
    run read_public_keys <keys
    [ "$status" -eq 0 ]
    printf '%s\r\n' "$(cat one.pub)" >keys
    run read_public_keys <keys
    [ "$status" -eq 0 ]
    [ "$output" = "$(cat one.pub)" ]
}

@test "a private key is refused and not repeated" {
    ssh-keygen -q -t ed25519 -N "" -f one
    run read_public_keys <one
    [ "$status" -eq 1 ]
    [[ "$output" != *"$(sed -n 2p one)"* ]]
    [[ "$output" == *"Not an SSH public key"* ]]
}

@test "a key comment may hold any letter, but no control character" {
    ssh-keygen -q -t ed25519 -N "" -C "josé@laptop" -f one
    run read_public_keys <one.pub
    [ "$status" -eq 0 ]
    run read_public_keys <<<"$(cat one.pub)"$'\e[2J'
    [ "$status" -eq 1 ]
}

@test "one bad line refuses the whole file" {
    ssh-keygen -q -t ed25519 -N "" -f one
    { cat one.pub; echo "ssh-ed25519 AAAA nonsense"; } >keys
    run read_public_keys <keys
    [ "$status" -eq 1 ]
}

@test "options before a key, short RSA keys and empty input are refused" {
    ssh-keygen -q -t ed25519 -N "" -f one
    run read_public_keys <<<"command=\"id\" $(cat one.pub)"
    [ "$status" -eq 1 ]
    ssh-keygen -q -t rsa -b 1024 -N "" -f short || skip "this ssh-keygen makes no 1024-bit keys"
    run read_public_keys <short.pub
    [ "$status" -eq 1 ]
    run read_public_keys </dev/null
    [ "$status" -eq 1 ]
}

@test "write_file replaces content and mode, and leaves no temporary file" {
    echo old >target
    write_file target 600 <<<"new"
    [ "$(cat target)" = "new" ]
    [ "$(find . -type f | wc -l)" -eq 1 ]
    [ -n "$(find target -perm 600)" ]
}

@test "a dry run writes nothing and runs nothing" {
    DRY_RUN=true
    write_file target 600 <<<"new"
    run_logged touch logged
    # bats has a run of its own, so ours is called in a fresh shell
    bash -c 'source "$1"; DRY_RUN=true; run touch plain' _ "$WAYHOME_ROOT/scripts/common.sh"
    [ -z "$(find . -type f)" ]
}

@test "a DuckDNS name is one label, with or without the domain" {
    run read_duckdns_name my-home.duckdns.org
    [ "$status" -eq 0 ]
    [ "$output" = my-home ]
    for name in "" -home home- a.b "a b" 'a&token=x' 'a"b' $'a\nb' home.duckdns.org.; do
        run read_duckdns_name "$name"
        [ "$status" -eq 1 ]
    done
}

@test "a DuckDNS token is read from one line, and a bad one is not repeated" {
    for end in '' '\n' '\r\n'; do
        run read_duckdns_token < <(printf "0f6f3c1e-0000-4000-8000-000000000000$end")
        [ "$status" -eq 0 ]
        [ "$output" = 0f6f3c1e-0000-4000-8000-000000000000 ]
    done
    for token in "" short 'secret-secret"' 'secret-secret&ip=1' 'secret secret'; do
        run read_duckdns_token <<<"$token"
        [ "$status" -eq 1 ]
        [[ "$output" != *secret* ]]
    done
}

@test "a health URL cannot leave its quotes" {
    for url in https://hc.example.test/ping/0f6f-3c1e http://192.0.2.7:8000/x?a=b http://[2001:db8::7]/x; do
        run check_health_url "$url"
        [ "$status" -eq 0 ]
    done
    for url in "" hc.example.test file:///etc/shadow 'https://x/"' $'https://x/\noutput=/etc/passwd' 'https://x/\' 'https://x/ y'; do
        run check_health_url "$url"
        [ "$status" -eq 1 ]
    done
}
