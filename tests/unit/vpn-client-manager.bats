#!/usr/bin/env bats
# Which lines leave wg0.conf with a client

setup() {
    eval "bats_$(declare -f run)"
    source "$BATS_TEST_DIRNAME/../../scripts/vpn-client-manager.sh"
    eval "$(declare -f bats_run | sed '1s/bats_run/run/')"
    set +u
}

# The real function on a file of the test's own.
remaining() { # key, name; config on stdin
    cat >"$BATS_TEST_TMPDIR/wg0.conf"
    bash -c 'eval "$1"; SERVER_CONFIG="$2"; without_peer "$3" "$4"' _ "$(declare -f without_peer)" "$BATS_TEST_TMPDIR/wg0.conf" "$1" "$2"
}

config() {
    cat <<'CONF'
[Interface]
PrivateKey = SERVER=

# Client: a
[Peer]
PublicKey = AAA=
AllowedIPs = 10.13.13.2/32

# keep this note
# Client: b
[Peer]
# written by hand
PublicKey = BBB=
AllowedIPs = 10.13.13.3/32

[Peer]
publickey=CCC=
AllowedIPs = 10.13.13.4/32
# last line
CONF
}

@test "the first client leaves, the others keep their markers" {
    run remaining AAA= a < <(config)
    [ "$status" -eq 0 ]
    [[ "$output" != *"AAA="* && "$output" != *"# Client: a"* && "$output" != *"10.13.13.2/"* ]]
    [[ "$output" == *"# Client: b"* && "$output" == *"BBB="* && "$output" == *"CCC="* && "$output" == *"SERVER="* ]]
}

@test "a middle client leaves with its marker, someone else's comment stays" {
    run remaining BBB= b < <(config)
    [ "$status" -eq 0 ]
    [[ "$output" != *"BBB="* && "$output" != *"# Client: b"* && "$output" != *"10.13.13.3/"* ]]
    [[ "$output" == *"# keep this note"* && "$output" == *"AAA="* && "$output" == *"CCC="* ]]
}

@test "a client without a marker, in another spelling, leaves too" {
    run remaining CCC= c < <(config)
    [ "$status" -eq 0 ]
    [[ "$output" != *"CCC="* && "$output" != *"10.13.13.4/"* && "$output" == *"# last line"* ]]
}

@test "an unknown key changes nothing" {
    run remaining ZZZ= z < <(config)
    [ "$status" -eq 0 ]
    [ "$output" = "$(config)" ]
}
