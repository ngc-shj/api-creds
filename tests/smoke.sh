#!/bin/bash
# Hermetic smoke tests for api-creds. Every case runs against a fresh HOME,
# XDG_* and TMPDIR under one mktemp -d root; passphrases are piped on stdin.
# Usage: bash tests/smoke.sh
# shellcheck disable=SC2016  # literal $ and backticks in test values are the point

set -uo pipefail

SCRIPT=${API_CREDS_SCRIPT:-"$(cd "$(dirname "$0")/.." && pwd)/api-creds"}
ROOT=$(mktemp -d)
trap 'rm -rf "${ROOT}"' EXIT
PW="correct horse"
PASS=0
FAIL=0

new_env() {
    T=$(mktemp -d "${ROOT}/case.XXXXXX")
    export HOME="${T}/home" XDG_CONFIG_HOME="${T}/config" XDG_DATA_HOME="${T}/data" \
        XDG_STATE_HOME="${T}/state" TMPDIR="${T}/tmp"
    mkdir -p "${HOME}" "${TMPDIR}"
    DATA="${XDG_DATA_HOME}/api-creds"
    CONF="${XDG_CONFIG_HOME}/api-creds"
}

ac() { bash "${SCRIPT}" "$@"; }

# Initialise a store holding FOO=$1
seed() {
    printf '%s\n%s\n' "${PW}" "${PW}" | ac list >/dev/null 2>&1
    printf '%s\n' "${PW}" | ac add FOO "$1" >/dev/null 2>&1
}

check() {
    local name=$1
    shift
    if "$@"; then
        PASS=$((PASS + 1))
        echo "ok   - ${name}"
    else
        FAIL=$((FAIL + 1))
        echo "FAIL - ${name}"
    fi
}

# --- cases ------------------------------------------------------------------

t_use_roundtrip_special_chars() {
    new_env
    local v='a b"c$d`e\f&g|h'"'"'i $(touch pwned)'
    seed "${v}"
    local out
    out=$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null) || return 1
    [ "$(eval "${out}"; printf '%s' "${FOO}")" = "${v}" ] && [ ! -e pwned ] && [ ! -e "${HOME}/pwned" ]
}

t_use_stdout_is_only_export() {
    new_env
    seed plain
    local out
    out=$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)
    [ "${out}" = "export FOO=plain" ]
}

t_run_passes_value_and_exit_status() {
    new_env
    local v='x"y$z'
    seed "${v}"
    local out rc
    out=$(printf '%s\n' "${PW}" | ac run FOO -- printenv FOO 2>/dev/null) || return 1
    [ "${out}" = "${v}" ] || return 1
    printf '%s\n' "${PW}" | ac run FOO sh -c 'exit 7' >/dev/null 2>&1
    rc=$?
    [ ${rc} -eq 7 ]
}

t_wrong_passphrase_rejected() {
    new_env
    seed secret
    ! printf 'wrong pass\n' | ac use FOO >/dev/null 2>&1
}

t_key_file_without_marker_rejected() {
    new_env
    seed secret
    local f="${DATA}/.master.key.enc" key
    key=$(tail -c +6 "${f}" | openssl enc -aes-256-cbc -d -pbkdf2 -iter 600000 -md sha256 \
        -pass fd:3 3< <(printf '%s\n' "${PW}") | sed -n 2p)
    [ ${#key} -eq 44 ] || return 1
    # The real key and passphrase, but without the marker line
    { printf 'ACK2\n'; printf '%s\n' "${key}" \
        | openssl enc -aes-256-cbc -e -pbkdf2 -iter 600000 -md sha256 -pass fd:3 3< <(printf '%s\n' "${PW}"); } \
        > "${T}/nomarker"
    mv "${T}/nomarker" "${f}"
    ! printf '%s\n' "${PW}" | ac use FOO >/dev/null 2>&1
}

t_change_passphrase() {
    new_env
    seed secret
    printf '%s\n%s\n%s\n' "${PW}" "new passphrase" "new passphrase" | ac change-passphrase >/dev/null 2>&1 || return 1
    ! printf '%s\n' "${PW}" | ac use FOO >/dev/null 2>&1 || return 1
    [ "$(printf 'new passphrase\n' | ac use FOO 2>/dev/null)" = "export FOO=secret" ]
}

t_rotate_key_keeps_data() {
    new_env
    seed secret
    local before after
    before=$(od -An -tx1 "${DATA}/.master.key.enc" | tr -d ' \n')
    printf '%s\n' "${PW}" | ac rotate-key >/dev/null 2>&1 || return 1
    after=$(od -An -tx1 "${DATA}/.master.key.enc" | tr -d ' \n')
    [ "${before}" != "${after}" ] || return 1
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = "export FOO=secret" ] || return 1
    ! ls "${DATA}"/*.bak >/dev/null 2>&1
}

t_list_empty_store() {
    new_env
    local out
    out=$(printf '%s\n%s\n' "${PW}" "${PW}" | ac list 2>/dev/null) || return 1
    [ "${out}" = $'Registered credentials:\n  No credentials registered.' ]
}

t_remove() {
    new_env
    seed secret
    printf '%s\n' "${PW}" | ac remove FOO >/dev/null 2>&1 || return 1
    ! printf '%s\n' "${PW}" | ac use FOO >/dev/null 2>&1 || return 1
    ! printf '%s\n' "${PW}" | ac remove FOO >/dev/null 2>&1
}

t_invalid_name_rejected() {
    new_env
    seed secret
    ! printf '%s\n' "${PW}" | ac add 'x;touch pwned;y' v >/dev/null 2>&1 || return 1
    ! printf '%s\n' "${PW}" | ac add 'A.B' v >/dev/null 2>&1 || return 1
    # the valid twin of the same call still succeeds
    printf '%s\n' "${PW}" | ac add A_B v >/dev/null 2>&1
}

t_tampered_store_rejected() {
    new_env
    seed secret
    local f="${CONF}/credentials.enc" size
    size=$(wc -c < "${f}" | tr -d ' ')
    # flip one ciphertext byte near the end
    printf '\x00' | dd of="${f}" bs=1 seek=$((size - 20)) conv=notrunc 2>/dev/null
    ! printf '%s\n' "${PW}" | ac use FOO >/dev/null 2>&1
}

t_forged_mac_rejected() {
    new_env
    seed secret
    local f="${CONF}/credentials.enc"
    # keep the ciphertext, replace only the stored MAC
    { printf 'ACv2:%064d\n' 0; tail -c +71 "${f}"; } > "${T}/forged"
    mv "${T}/forged" "${f}"
    ! printf '%s\n' "${PW}" | ac use FOO >/dev/null 2>&1
}

t_no_plaintext_left_behind() {
    new_env
    seed 'sk-very-secret-value'
    printf '%s\n' "${PW}" | ac run FOO -- false >/dev/null 2>&1
    printf '%s\n' "${PW}" | ac use FOO >/dev/null 2>&1
    [ -z "$(ls -A "${TMPDIR}")" ] || return 1
    ! grep -rq 'sk-very-secret-value' "${T}" 2>/dev/null
}

t_completion_has_no_side_effects() {
    new_env
    ac completion bash < /dev/null | grep -q 'complete -F' || return 1
    ac completion zsh < /dev/null | grep -q 'compdef' || return 1
    [ ! -e "${XDG_CONFIG_HOME}" ] && [ ! -e "${XDG_DATA_HOME}" ]
}

t_names_cache_for_completion() {
    new_env
    seed secret
    [ "$(cat "${XDG_STATE_HOME}/api-creds/names")" = "FOO" ]
}

t_reset_requires_confirmation() {
    new_env
    seed secret
    ! ac reset < /dev/null >/dev/null 2>&1 || return 1
    [ -f "${DATA}/.master.key.enc" ] || return 1
    ac reset --yes >/dev/null 2>&1 || return 1
    [ ! -f "${DATA}/.master.key.enc" ]
}

t_sourced_use_exports() {
    new_env
    seed 'v"1'
    local out
    out=$(printf '%s\n' "${PW}" | bash -c 'source "$1" use FOO 2>/dev/null; sh -c "printf %s \"\$FOO\""' _ "${SCRIPT}")
    [ "${out}" = 'v"1' ]
}

# Builds a v1 store exactly as the previous version wrote it.
make_v1_store() {
    mkdir -p "${DATA}" "${CONF}"
    local key
    key=$(openssl rand -base64 32)
    printf '%s\n' "${key}" > "${T}/k"
    # v1 passed the passphrase with a captured leading newline in argv
    openssl enc -aes-256-cbc -pbkdf2 -iter 10000 -salt -in "${T}/k" \
        -out "${DATA}/.master.key.enc" -k $'\n'"${PW}"
    printf '%s\n' 'salt:hash' > "${DATA}/.passphrase.hash"
    printf '# AI API Credentials file\n\nFOO="legacy v$al"\nBAR="b"\n' \
        | openssl enc -aes-256-cbc -e -pbkdf2 -iter 10000 -md sha256 \
            -out "${CONF}/credentials.enc" -pass file:"${T}/k"
    V1_KEY=${key}
}

t_v1_migration() {
    new_env
    make_v1_store
    rm -f "${T}/k"
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = 'export FOO=legacy\ v\$al' ] || return 1
    [ "$(head -c 4 "${DATA}/.master.key.enc")" = "ACK2" ] || return 1
    [ "$(head -c 5 "${CONF}/credentials.enc")" = "ACv2:" ] || return 1
    [ ! -e "${DATA}/.passphrase.hash" ] || return 1
    [ "$(printf '%s\n' "${PW}" | ac use BAR 2>/dev/null)" = "export BAR=b" ]
}

t_v1_rollback_refused() {
    new_env
    make_v1_store
    cp "${CONF}/credentials.enc" "${T}/old.enc"
    printf '%s\n' "${PW}" | ac list >/dev/null 2>&1 || return 1
    cp "${T}/old.enc" "${CONF}/credentials.enc"
    ! printf '%s\n' "${PW}" | ac use FOO >/dev/null 2>&1
}

t_ssh_mode_migration() {
    new_env
    make_v1_store
    # SSH mode: plaintext key in .master.key.bak, no passphrase-wrapped key
    printf '%s\n' "${V1_KEY}" > "${DATA}/.master.key.bak"
    rm -f "${DATA}/.master.key.enc" "${DATA}/.passphrase.hash" "${T}/k"
    printf 'x\n' > "${DATA}/.master.salt"
    printf 'x\n' > "${DATA}/.master.key.sig"
    printf 'ssh_agent=enabled\nssh_key=%s/.ssh/id_rsa\n' "${HOME}" > "${CONF}/ssh_config"
    printf '%s\n%s\n' "${PW}" "${PW}" | ac list >/dev/null 2>&1 || return 1
    [ ! -e "${DATA}/.master.key.bak" ] && [ ! -e "${CONF}/ssh_config" ] || return 1
    [ "$(printf '%s\n' "${PW}" | ac use BAR 2>/dev/null)" = "export BAR=b" ]
}

t_interrupted_rotation_recovers() {
    new_env
    seed secret
    cp "${DATA}/.master.key.enc" "${T}/old-key"
    printf '%s\n' "${PW}" | ac rotate-key >/dev/null 2>&1 || return 1
    # State after a crash between the credential rename and the key rename
    mv "${DATA}/.master.key.enc" "${DATA}/.master.key.enc.new"
    cp "${T}/old-key" "${DATA}/.master.key.enc"
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = "export FOO=secret" ] || return 1
    [ ! -e "${DATA}/.master.key.enc.new" ]
}

t_interrupted_rotation_before_switch_discards() {
    new_env
    seed secret
    # State after a crash before the credential rename: pending key does not match
    printf '%s\n' "${PW}" | ac rotate-key >/dev/null 2>&1 || return 1
    cp "${DATA}/.master.key.enc" "${T}/rotated-key"
    printf '%s\n' "${PW}" | ac rotate-key >/dev/null 2>&1 || return 1
    cp "${T}/rotated-key" "${DATA}/.master.key.enc.new"
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = "export FOO=secret" ] || return 1
    [ ! -e "${DATA}/.master.key.enc.new" ]
}

t_missing_key_does_not_reinitialise() {
    new_env
    seed secret
    rm -f "${DATA}/.master.key.enc"
    ! printf '%s\n%s\n' "${PW}" "${PW}" | ac list >/dev/null 2>&1 || return 1
    [ ! -e "${DATA}/.master.key.enc" ]
}

for t in $(declare -F | awk '{print $3}' | grep '^t_'); do
    check "${t#t_}" "${t}"
done
echo "passed: ${PASS}, failed: ${FAIL}"
[ ${FAIL} -eq 0 ]
