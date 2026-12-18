#!/bin/bash
# Hermetic smoke tests for api-creds. Every case runs against a fresh HOME,
# XDG_* and TMPDIR under one mktemp -d root; passphrases are piped on stdin.
# Usage: bash tests/smoke.sh   (SMOKE_ONLY=<name prefix> runs matching cases)
# shellcheck disable=SC2016,SC2012  # literal $ and backticks in test values are the point; ls output is fixed names

set -uo pipefail

SCRIPT=${API_CREDS_SCRIPT:-"$(cd "$(dirname "$0")/.." && pwd)/api-creds"}
LIST_SRC="$(cd "$(dirname "${SCRIPT}")" && pwd)/data/seclists-10k-most-common.txt"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
ROOT=$(mktemp -d)
trap 'rm -rf "${ROOT}"' EXIT
PW="correct horse battery"
TAB_CHAR=$'\t'
PASS=0
FAIL=0
SKIP=0

new_env() {
    T=$(mktemp -d "${ROOT}/case.XXXXXX")
    export HOME="${T}/home" XDG_CONFIG_HOME="${T}/config" XDG_DATA_HOME="${T}/data" \
        XDG_STATE_HOME="${T}/state" TMPDIR="${T}/tmp"
    mkdir -p "${HOME}" "${TMPDIR}"
    DATA="${XDG_DATA_HOME}/api-creds"
    CONF="${XDG_CONFIG_HOME}/api-creds"
}

ac() { bash "${SCRIPT}" "$@"; }

# install_copy DIR: the script and its data as a checkout at DIR
install_copy() {
    mkdir -p "$1/data"
    cp "${SCRIPT}" "$1/api-creds"
    cp "${LIST_SRC}" "$1/data/"
}

# Initialise a store holding FOO=$1
seed() {
    printf '%s\n%s\n' "${PW}" "${PW}" | ac list >/dev/null 2>&1
    printf '%s\n' "${PW}" | ac add FOO "$1" >/dev/null 2>&1
}

check() {
    local name=$1
    shift
    local rc=0
    "$@" || rc=$?
    if [ ${rc} -eq 0 ]; then
        PASS=$((PASS + 1))
        echo "ok   - ${name}"
    elif [ ${rc} -eq 77 ]; then
        SKIP=$((SKIP + 1))
        echo "skip - ${name}"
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
    ! printf 'wrong pass\n' | ac use FOO >/dev/null 2>&1 || return 1
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = "export FOO=secret" ]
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
    printf '%s\n%s\n%s\n' "${PW}" "new long passphrase" "new long passphrase" | ac change-passphrase >/dev/null 2>&1 || return 1
    ! printf '%s\n' "${PW}" | ac use FOO >/dev/null 2>&1 || return 1
    [ "$(printf 'new long passphrase\n' | ac use FOO 2>/dev/null)" = "export FOO=secret" ]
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

t_corrupted_ciphertext_rejected() {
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
    local secret='sk-very-secret-value' b64
    b64=$(printf '%s' "${secret}" | openssl base64 -A)
    seed "${secret}"
    printf '%s\n' "${PW}" | ac run FOO -- false >/dev/null 2>&1
    printf '%s\n' "${PW}" | ac use FOO >/dev/null 2>&1
    printf 'wrong pass\n' | ac use FOO >/dev/null 2>&1
    printf '%s\n' "${PW}" | ac rotate-key >/dev/null 2>&1 || return 1
    [ "$(ls -A "${CONF}")" = "credentials.enc" ] || return 1
    [ "$(ls -A "${DATA}" | tr '\n' ' ')" = ".lock .master.key.enc " ] || return 1
    ! grep -rqF -e "${secret}" -e "${b64}" "${T}" 2>/dev/null
}

t_completion_has_no_side_effects() {
    new_env
    local out
    out=$(ac completion bash < /dev/null) || return 1
    printf '%s' "${out}" | grep -q 'complete -F' || return 1
    out=$(ac completion zsh < /dev/null) || return 1
    printf '%s' "${out}" | grep -q 'compdef' || return 1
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

# Builds a store exactly as version 1.0 (master branch) wrote it: plaintext
# .master.key, credentials keyed by that file.
make_v0_store() {
    mkdir -p "${DATA}" "${CONF}"
    openssl rand -base64 32 > "${DATA}/.master.key"
    printf '%s\n' "$1" | openssl enc -aes-256-cbc -e -pbkdf2 -iter 10000 -md sha256 \
        -out "${CONF}/credentials.enc" -pass file:"${DATA}/.master.key"
    V0_KEY=$(cat "${DATA}/.master.key")
}

t_v0_plaintext_key_migration() {
    new_env
    make_v0_store $'# AI API Credentials file\nFOO="v0 value"'
    cp "${DATA}/.master.key" "${DATA}/.master.key.20240101000000.bak"
    local err
    err=$(printf '%s\n%s\n' "${PW}" "${PW}" | ac list 2>&1 >/dev/null) || return 1
    [ ! -e "${DATA}/.master.key" ] || return 1
    printf '%s' "${err}" | grep -q 'UNENCRYPTED' || return 1
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = 'export FOO=v0\ value' ]
}

t_old_plaintext_key_does_not_open_migrated_store() {
    new_env
    make_v0_store $'FOO="v0"'
    printf '%s\n%s\n' "${PW}" "${PW}" | ac list >/dev/null 2>&1 || return 1
    # An attacker holding a copy of the old key and able to drop the key file
    printf '%s\n' "${V0_KEY}" > "${DATA}/.master.key"
    rm -f "${DATA}/.master.key.enc"
    ! printf '%s\n%s\n' "${PW}" "${PW}" | ac list >/dev/null 2>&1 || return 1
    [ "$(head -c 5 "${CONF}/credentials.enc")" = "ACv2:" ]
}

t_v0_invalid_entry_refused_unless_dropped() {
    new_env
    make_v0_store $'FOO="ok"\nmy-key="lost"'
    ! printf '%s\n%s\n' "${PW}" "${PW}" | ac list >/dev/null 2>&1 || return 1
    [ -e "${DATA}/.master.key" ] || return 1
    printf '%s\n%s\n' "${PW}" "${PW}" | API_CREDS_DROP_INVALID_ENTRIES=1 ac list >/dev/null 2>&1 || return 1
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = "export FOO=ok" ]
}

t_planted_legacy_key_on_v2_store_ignored() {
    new_env
    seed secret
    openssl rand -base64 32 > "${DATA}/.master.key.bak"
    printf 'ssh_agent=enabled\n' > "${CONF}/ssh_config"
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = "export FOO=secret" ] || return 1
    [ ! -e "${DATA}/.master.key.bak" ] && [ ! -e "${CONF}/ssh_config" ]
}

t_missing_or_empty_credentials_fail() {
    new_env
    seed secret
    mv "${CONF}/credentials.enc" "${T}/saved"
    ! printf '%s\n' "${PW}" | ac list >/dev/null 2>&1 || return 1
    : > "${CONF}/credentials.enc"
    ! printf '%s\n' "${PW}" | ac list >/dev/null 2>&1 || return 1
    mv "${T}/saved" "${CONF}/credentials.enc"
    printf '%s\n' "${PW}" | ac list >/dev/null 2>&1
}

t_interrupted_first_setup_restarts() {
    new_env
    mkdir -p "${DATA}"
    printf 'junk\n' > "${DATA}/.master.key.enc.new"
    printf '%s\n%s\n' "${PW}" "${PW}" | ac list >/dev/null 2>&1 || return 1
    [ ! -e "${DATA}/.master.key.enc.new" ] && [ -f "${DATA}/.master.key.enc" ]
}

t_file_permissions_repaired() {
    new_env
    seed secret
    chmod 644 "${CONF}/credentials.enc" "${DATA}/.master.key.enc"
    printf '%s\n' "${PW}" | ac list >/dev/null 2>&1 || return 1
    [ "$(ls -l "${CONF}/credentials.enc" | cut -c1-10)" = "-rw-------" ] \
        && [ "$(ls -l "${DATA}/.master.key.enc" | cut -c1-10)" = "-rw-------" ]
}

t_symlinked_store_file_refused() {
    new_env
    seed secret
    mv "${CONF}/credentials.enc" "${T}/real.enc"
    ln -s "${T}/real.enc" "${CONF}/credentials.enc"
    ! printf '%s\n' "${PW}" | ac list >/dev/null 2>&1
}

t_concurrent_adds_keep_both() {
    new_env
    seed secret
    local i
    for i in 1 2 3 4; do
        printf '%s\n' "${PW}" | ac add "K${i}" "v${i}" >/dev/null 2>&1 &
    done
    wait
    local names
    names=$(printf '%s\n' "${PW}" | ac list 2>/dev/null | tr -d ' ' | sort | tr '\n' ' ')
    [ "${names}" = "FOO K1 K2 K3 K4 Registeredcredentials: " ]
}

t_short_passphrase_rejected() {
    new_env
    ! printf '%s\n%s\n' 'fourteen chars' 'fourteen chars' | ac list >/dev/null 2>&1 || return 1
    [ ! -e "${DATA}/.master.key.enc" ] || return 1
    printf '%s\n%s\n' 'fifteen chars!!' 'fifteen chars!!' | ac list >/dev/null 2>&1
}

t_common_passphrases_rejected() {
    new_env
    local reason p err loc utf8
    utf8=$(locale -a 2>/dev/null | grep -i -m 1 -E '^(C|en_US)\.utf-?8$')
    # Each line: the reason that must be given, a tab, the passphrase.
    # Judged in the C locale and, when there is one, a UTF-8 locale.
    while IFS=$'\t' read -r reason p; do
        for loc in C ${utf8}; do
            err=$(printf '%s\n%s\n' "${p}" "${p}" | LC_ALL=${loc} ac list 2>&1 >/dev/null) && return 1
            printf '%s' "${err}" | grep -q "${reason}" || { echo "  ${loc} ${p}: ${err}" >&2; return 1; }
            [ ! -e "${DATA}/.master.key.enc" ] || return 1
        done
    done <<'CASES'
common password	password12345678
common password	Password1234567!
common password	passwordpassword
common password	starwars12345678
common password	StarWars-2024-2025!
common password	l3tm3in-l3tm3in!!
common password	p4ssw0rdp4ssw0rd
common password	trustno1trustno1
common password	trustno1-trustno1
common password	administrator123456
common password	loginloginlogin1
common password	P@ssw0rd123456!
common password	password12345678ü
common password	ｐａｓｓｗｏｒｄ１２３４５６７
common password	P@ssw0rd123456!éüßñ
common password	P@ssw0rd123456!éüßñçå
sequence	qwertyuiop12345
sequence	a12345678901234
sequence	1qaz2wsx3edc4rfv
sequence	qwertyuiop12345ß
sequence	qwerty·uiop·asdf
only digits	839201746583920
only digits	１２３４５６７８９０１２３４５
too repetitive	aaaaaaaaaaaaaaaaa
too repetitive	ａｂｃａｂｃａｂｃａｂｃａｂｃ
no letters or digits	~!@#$%^&*()_+-=
CASES
    # Five CJK characters are 15 bytes; length counts characters in any locale
    err=$(printf '%s\n%s\n' '日本語です' '日本語です' | LC_ALL=C ac list 2>&1 >/dev/null) && return 1
    printf '%s' "${err}" | grep -q 'at least 15 characters'
}

t_strong_passphrases_accepted() {
    local p
    # A phrase is compared with the list as a whole, so a common word inside it is fine
    for p in '9471-2285-6630-xyz' '8392-0174-6583-920' 'my admin login on mars' \
             'my starwars defense plan' 'password manager for my cat' \
             "my${TAB_CHAR}administrator${TAB_CHAR}defense plan 2026!"; do
        new_env
        printf '%s\n%s\n' "${p}" "${p}" | ac list >/dev/null 2>&1 || { echo "  ${p}" >&2; return 1; }
        [ -e "${DATA}/.master.key.enc" ] || return 1
    done
}

t_strong_non_ascii_passphrases_accepted() {
    local p utf8
    utf8=$(locale -a 2>/dev/null | grep -i -m 1 -E '^(C|en_US)\.utf-?8$')
    [ -n "${utf8}" ] || return 77
    for p in '日本語のとても長いパスフレーズです' 'Мой секретный пароль admin'; do
        new_env
        printf '%s\n%s\n' "${p}" "${p}" | LC_ALL=${utf8} ac list >/dev/null 2>&1 || return 1
        [ -e "${DATA}/.master.key.enc" ] || return 1
    done
}

t_existing_short_passphrase_still_unlocks() {
    new_env
    # A store created while the minimum was 12 characters
    install_copy "${T}/old"
    sed 's/^readonly MIN_PASS_LEN=.*/readonly MIN_PASS_LEN=12/' "${SCRIPT}" > "${T}/old/api-creds"
    printf '%s\n%s\n' 'twelve chars' 'twelve chars' | bash "${T}/old/api-creds" list >/dev/null 2>&1 || return 1
    printf '%s\n' 'twelve chars' | ac add FOO bar >/dev/null 2>&1 || return 1
    [ "$(printf '%s\n' 'twelve chars' | ac use FOO 2>/dev/null)" = "export FOO=bar" ]
}

t_completion_rejects_unsafe_program_name() {
    new_env
    local link="${T}/api-creds;touch pwned;#"
    ln -s "${SCRIPT}" "${link}"
    ! bash "${link}" completion bash >/dev/null 2>&1
}

t_completion_ignores_unsafe_cache_lines() {
    new_env
    mkdir -p "${XDG_STATE_HOME}/api-creds"
    printf 'GOOD_NAME\n$(touch %s/pwned)\n' "${T}" > "${XDG_STATE_HOME}/api-creds/names"
    local out
    local func
    func="_$(basename "${SCRIPT}" | tr -c 'A-Za-z0-9_\n' '_')_creds"
    out=$(bash -c 'eval "$(bash "$1" completion bash)"; "$2"' _ "${SCRIPT}" "${func}")
    [ "${out}" = "GOOD_NAME" ] && [ ! -e "${T}/pwned" ]
}

# Re-encrypts the store's plaintext with a valid MAC, so only the record
# validation can reject what the callback appends.
rewrite_store_plaintext() {
    local key mac_key plain mac
    key=$(tail -c +6 "${DATA}/.master.key.enc" | openssl enc -aes-256-cbc -d -pbkdf2 -iter 600000 \
        -md sha256 -pass fd:3 3< <(printf '%s\n' "${PW}") | sed -n 2p)
    mac_key=$(printf 'api-creds mac v2' | openssl dgst -sha256 -mac HMAC \
        -macopt hexkey:"$(printf '%s' "${key}" | od -An -v -tx1 | tr -d ' \n')" -binary | od -An -v -tx1 | tr -d ' \n')
    plain=$(tail -c +71 "${CONF}/credentials.enc" | openssl enc -aes-256-cbc -d -pbkdf2 -iter 10000 \
        -md sha256 -pass fd:3 3< <(printf '%s\n' "${key}"))
    printf '%s\n%s' "${plain}" "$1" | openssl enc -aes-256-cbc -e -pbkdf2 -iter 10000 -md sha256 \
        -pass fd:3 3< <(printf '%s\n' "${key}") > "${T}/ct"
    mac=$(openssl dgst -sha256 -mac HMAC -macopt hexkey:"${mac_key}" -binary < "${T}/ct" | od -An -v -tx1 | tr -d ' \n')
    { printf 'ACv2:%s\n' "${mac}"; cat "${T}/ct"; } > "${CONF}/credentials.enc"
}

t_store_with_invalid_record_rejected() {
    new_env
    seed secret
    # Allow side: a valid extra record under a recomputed MAC is accepted
    rewrite_store_plaintext "BAR${TAB_CHAR}$(printf 'b' | openssl base64 -A)"$'\n'
    [ "$(printf '%s\n' "${PW}" | ac use BAR 2>/dev/null)" = "export BAR=b" ] || return 1
    rewrite_store_plaintext $'BAD LINE\n'
    ! printf '%s\n' "${PW}" | ac use FOO >/dev/null 2>&1
}

t_hmac_selftest_failure_aborts_before_writing() {
    new_env
    mkdir -p "${T}/shim"
    printf '#!/bin/sh\nprintf " 00\\n"\n' > "${T}/shim/od"
    chmod +x "${T}/shim/od"
    local out
    out=$(printf '%s\n%s\n' "${PW}" "${PW}" | PATH="${T}/shim:${PATH}" ac list 2>&1) && return 1
    printf '%s' "${out}" | grep -q 'self-test' || return 1
    [ ! -e "${DATA}/.master.key.enc" ] && [ ! -e "${CONF}/credentials.enc" ]
}

t_change_passphrase_bad_input_keeps_old() {
    new_env
    seed secret
    ! printf '%s\n%s\n%s\n' "${PW}" "new long passphrase" "different one" | ac change-passphrase >/dev/null 2>&1 || return 1
    ! printf '%s\n%s\n%s\n' "${PW}" "short" "short" | ac change-passphrase >/dev/null 2>&1 || return 1
    ! printf '%s\n%s\n%s\n' "wrong pass" "new long passphrase" "new long passphrase" | ac change-passphrase >/dev/null 2>&1 || return 1
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = "export FOO=secret" ]
}

t_rotate_failure_keeps_store() {
    new_env
    seed secret
    local real before_key before_cred
    real=$(command -v openssl)
    mkdir -p "${T}/shim"
    printf '#!/bin/sh\n[ "$1" = rand ] && exit 1\nexec "%s" "$@"\n' "${real}" > "${T}/shim/openssl"
    chmod +x "${T}/shim/openssl"
    before_key=$(od -An -tx1 "${DATA}/.master.key.enc")
    before_cred=$(od -An -tx1 "${CONF}/credentials.enc")
    ! printf '%s\n' "${PW}" | PATH="${T}/shim:${PATH}" ac rotate-key >/dev/null 2>&1 || return 1
    [ "$(od -An -tx1 "${DATA}/.master.key.enc")" = "${before_key}" ] || return 1
    [ "$(od -An -tx1 "${CONF}/credentials.enc")" = "${before_cred}" ] || return 1
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = "export FOO=secret" ]
}

t_pending_path_not_a_file_refused() {
    new_env
    seed secret
    local before_key before_cred
    before_key=$(od -An -tx1 "${DATA}/.master.key.enc")
    before_cred=$(od -An -tx1 "${CONF}/credentials.enc")
    mkfifo "${DATA}/.master.key.enc.new"
    ! printf '%s\n' "${PW}" | ac rotate-key >/dev/null 2>&1 || return 1
    [ "$(od -An -tx1 "${DATA}/.master.key.enc")" = "${before_key}" ] || return 1
    [ "$(od -An -tx1 "${CONF}/credentials.enc")" = "${before_cred}" ] || return 1
    rm -f "${DATA}/.master.key.enc.new"
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = "export FOO=secret" ]
}

t_interrupted_first_setup_with_data_recovers() {
    new_env
    seed secret
    mv "${DATA}/.master.key.enc" "${DATA}/.master.key.enc.new"
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = "export FOO=secret" ] || return 1
    [ ! -e "${DATA}/.master.key.enc.new" ]
}

t_ssh_mode_without_backup_fails_untouched() {
    new_env
    make_v1_store
    rm -f "${DATA}/.master.key.enc" "${T}/k"
    printf 'ssh_agent=enabled\n' > "${CONF}/ssh_config"
    local before
    before=$(od -An -tx1 "${CONF}/credentials.enc")
    ! printf '%s\n%s\n' "${PW}" "${PW}" | ac list >/dev/null 2>&1 || return 1
    [ ! -e "${DATA}/.master.key.enc" ] && [ "$(od -An -tx1 "${CONF}/credentials.enc")" = "${before}" ]
}

t_export_output() {
    new_env
    seed 'a b'
    printf '%s\n' "${PW}" | ac add BAR 'x"y' >/dev/null 2>&1 || return 1
    [ "$(printf '%s\n' "${PW}" | ac export 2>/dev/null)" = $'export FOO=a\\ b\nexport BAR=x\\"y' ]
}

t_run_multiple_names_and_unknown() {
    new_env
    seed v1
    printf '%s\n' "${PW}" | ac add BAR v2 >/dev/null 2>&1 || return 1
    [ "$(printf '%s\n' "${PW}" | ac run FOO BAR -- sh -c 'printf %s "$FOO$BAR"' 2>/dev/null)" = "v1v2" ] || return 1
    ! printf '%s\n' "${PW}" | ac run NOPE -- true >/dev/null 2>&1
}

t_sourced_use_in_zsh() {
    command -v zsh >/dev/null 2>&1 || return 77
    new_env
    seed 'z"1'
    [ "$(printf '%s\n' "${PW}" | zsh -f -c 'source "$1" use FOO 2>/dev/null; printf %s "$FOO"' _ "${SCRIPT}")" = 'z"1' ]
}

t_interrupted_v0_migration_recovers() {
    new_env
    make_v0_store $'FOO="v0"'
    printf '%s\n%s\n' "${PW}" "${PW}" | ac list >/dev/null 2>&1 || return 1
    cp "${DATA}/.master.key.enc" "${T}/newkey"
    # State after a crash between writing the pending key and rewriting the
    # credentials: old store intact, a pending key from the aborted attempt.
    rm -f "${DATA}/.master.key.enc"
    make_v0_store $'FOO="v0"'
    cp "${T}/newkey" "${DATA}/.master.key.enc.new"
    printf '%s\n%s\n' "${PW}" "${PW}" | ac list >/dev/null 2>&1 || return 1
    [ ! -e "${DATA}/.master.key" ] || return 1
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = "export FOO=v0" ]
}

t_legacy_leftovers_kept_when_store_fails_mac() {
    new_env
    make_v0_store $'FOO="v0"'
    cp "${DATA}/.master.key" "${T}/oldkey"
    printf '%s\n%s\n' "${PW}" "${PW}" | ac list >/dev/null 2>&1 || return 1
    cp "${T}/oldkey" "${DATA}/.master.key"
    cp "${CONF}/credentials.enc" "${T}/good.enc"
    printf 'x' >> "${CONF}/credentials.enc"
    ! printf '%s\n' "${PW}" | ac list >/dev/null 2>&1 || return 1
    [ -e "${DATA}/.master.key" ] || return 1
    # Allow side: with the store intact, the leftover is removed after unlock
    cp "${T}/good.enc" "${CONF}/credentials.enc"
    printf '%s\n' "${PW}" | ac list >/dev/null 2>&1 || return 1
    [ ! -e "${DATA}/.master.key" ]
}

t_planted_plain_key_on_v2_store_ignored() {
    new_env
    seed secret
    local before
    before=$(od -An -tx1 "${CONF}/credentials.enc")
    openssl rand -base64 32 > "${DATA}/.master.key"
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = "export FOO=secret" ] || return 1
    [ "$(od -An -tx1 "${CONF}/credentials.enc")" = "${before}" ] && [ ! -e "${DATA}/.master.key" ]
}

t_run_releases_lock() {
    new_env
    seed secret
    printf '%s\n' "${PW}" | ac run FOO -- sleep 6 >/dev/null 2>&1 &
    local pid=$! start out
    sleep 2
    start=$(date +%s)
    out=$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)
    local elapsed=$(( $(date +%s) - start ))
    wait "${pid}"
    [ "${out}" = "export FOO=secret" ] && [ ${elapsed} -lt 4 ]
}

t_failed_final_rename_reported_and_recovered() {
    new_env
    seed secret
    mkdir -p "${T}/shim"
    printf '#!/bin/sh\ncase "$2:$3" in *.master.key.enc.new:*.master.key.enc) exit 1 ;; esac\nexec /bin/mv "$@"\n' > "${T}/shim/mv"
    chmod +x "${T}/shim/mv"
    local out
    out=$(printf '%s\n' "${PW}" | PATH="${T}/shim:${PATH}" ac rotate-key 2>&1) && return 1
    printf '%s' "${out}" | grep -q 'next command completes the update' || return 1
    ! printf '%s' "${out}" | grep -q 'previous key is still in use' || return 1
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = "export FOO=secret" ] || return 1
    [ ! -e "${DATA}/.master.key.enc.new" ]
}

t_reset_v0_store_keeps_plain_key_backup() {
    new_env
    make_v0_store $'FOO="v0"'
    local out
    out=$(ac reset --yes 2>&1) || return 1
    [ ! -e "${DATA}/.master.key" ] || return 1
    ls "${DATA}"/.master.key.[0-9]*.bak >/dev/null 2>&1 || return 1
    printf '%s' "${out}" | grep -q 'UNENCRYPTED' || return 1
    printf '%s\n%s\n' "${PW}" "${PW}" | ac list >/dev/null 2>&1
}

t_reset_v2_store_no_false_plaintext_warning() {
    new_env
    seed secret
    local out
    out=$(ac reset --yes 2>&1) || return 1
    [ -n "$(ls "${DATA}"/.master.key.enc.*.bak 2>/dev/null)" ] || return 1
    ! printf '%s' "${out}" | grep -q 'UNENCRYPTED'
}

t_reserved_names_refused() {
    new_env
    seed secret
    ! printf '%s\n' "${PW}" | ac add PATH /tmp >/dev/null 2>&1 || return 1
    ! printf '%s\n' "${PW}" | ac add LD_PRELOAD x >/dev/null 2>&1 || return 1
    ! printf '%s\n' "${PW}" | ac add UID 1 >/dev/null 2>&1 || return 1
    printf '%s\n' "${PW}" | ac add MY_PATH_KEY x >/dev/null 2>&1
}

t_v0_reserved_name_refuses_migration() {
    new_env
    make_v0_store $'FOO="ok"\nPROMPT_COMMAND="touch pwned"'
    ! printf '%s\n%s\n' "${PW}" "${PW}" | ac list >/dev/null 2>&1 || return 1
    [ -e "${DATA}/.master.key" ]
}

t_v0_invalid_name_error_is_quoted() {
    new_env
    make_v0_store $'FOO="ok"\nBAD\e]0;pwn\a="x"'
    local err
    err=$(printf '%s\n%s\n' "${PW}" "${PW}" | ac list 2>&1 >/dev/null) && return 1
    printf '%s' "${err}" | grep -q 'not a valid variable name' || return 1
    case ${err} in *$'\e'*) return 1 ;; esac
    err=$(printf '%s\n%s\n' "${PW}" "${PW}" | API_CREDS_DROP_INVALID_ENTRIES=1 ac list 2>&1 >/dev/null) || return 1
    printf '%s' "${err}" | grep -q 'Dropping legacy entry' || return 1
    case ${err} in *$'\e'*) return 1 ;; esac
}

t_v0_missing_credentials_refuses_migration() {
    new_env
    make_v0_store $'FOO="v0"'
    rm -f "${CONF}/credentials.enc"
    ! printf '%s\n%s\n' "${PW}" "${PW}" | ac list >/dev/null 2>&1 || return 1
    # The old key must survive: it is the only key for a restored backup
    [ "$(cat "${DATA}/.master.key")" = "${V0_KEY}" ] && [ ! -e "${DATA}/.master.key.enc" ]
}

t_v0_empty_credentials_migrates() {
    new_env
    make_v0_store ''
    : > "${CONF}/credentials.enc"
    local out
    out=$(printf '%s\n%s\n' "${PW}" "${PW}" | ac list 2>/dev/null) || return 1
    printf '%s' "${out}" | grep -q 'No credentials registered' || return 1
    [ ! -e "${DATA}/.master.key" ] && [ -e "${DATA}/.master.key.enc" ]
}

t_reset_backup_collision_changes_nothing() {
    new_env
    seed secret
    local now i
    now=$(date +%s)
    # Occupy the key's backup name for every second the reset could run in
    for i in 0 1 2 3 4 5; do
        : > "${DATA}/.master.key.enc.$(date -r $((now + i)) +%Y%m%d%H%M%S 2>/dev/null || date -d "@$((now + i))" +%Y%m%d%H%M%S).bak"
    done
    ! ac reset --yes >/dev/null 2>&1 || return 1
    ! ls "${CONF}"/*.bak >/dev/null 2>&1 || return 1
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = "export FOO=secret" ]
}

t_reset_failed_move_rolls_back() {
    new_env
    seed secret
    mkdir -p "${T}/bin"
    printf '#!/bin/sh\ncase $1 in *.master.key.enc) exit 1 ;; esac\nexec /bin/mv "$@"\n' > "${T}/bin/mv"
    chmod +x "${T}/bin/mv"
    ! PATH="${T}/bin:${PATH}" ac reset --yes >/dev/null 2>&1 || return 1
    ! ls "${CONF}"/*.bak >/dev/null 2>&1 || return 1
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = "export FOO=secret" ]
}

t_reset_ignores_signals_between_moves() {
    local sig
    for sig in INT HUP TERM; do
        new_env
        seed secret
        mkdir -p "${T}/bin"
        # The signal arrives right after the credentials file is moved
        printf '#!/bin/sh\n/bin/mv "$@" || exit 1\ncase $1 in *credentials.enc) kill -%s $PPID ;; esac\n' "${sig}" > "${T}/bin/mv"
        chmod +x "${T}/bin/mv"
        PATH="${T}/bin:${PATH}" ac reset --yes >/dev/null 2>&1
        [ ! -e "${CONF}/credentials.enc" ] && [ ! -e "${DATA}/.master.key.enc" ] || return 1
    done
}

t_reset_killed_between_moves_finishes_next_run() {
    new_env
    seed secret
    mkdir -p "${T}/bin"
    # SIGKILL cannot be ignored: the process dies after the first move
    printf '#!/bin/sh\n/bin/mv "$@" || exit 1\ncase $1 in *credentials.enc) kill -KILL $PPID ;; esac\n' > "${T}/bin/mv"
    chmod +x "${T}/bin/mv"
    PATH="${T}/bin:${PATH}" ac reset --yes >/dev/null 2>&1 && return 1
    [ -f "${DATA}/.reset-pending" ] && [ -f "${DATA}/.master.key.enc" ] || return 1
    local out
    out=$(printf '%s\n%s\n' "${PW}" "${PW}" | ac list 2>&1) || return 1
    printf '%s' "${out}" | grep -q 'Completed a reset that was interrupted' || return 1
    printf '%s' "${out}" | grep -q 'No credentials registered' || return 1
    [ ! -e "${DATA}/.reset-pending" ] || return 1
    ls "${CONF}"/credentials.enc.*.bak "${DATA}"/.master.key.enc.*.bak >/dev/null 2>&1
}

t_completion_help_runs_nothing() {
    new_env
    local out
    out=$(ac completion 2>/dev/null) || return 1
    printf '%s' "${out}" | grep -qF 'eval "$(api-creds completion bash)"'
}

t_preexisting_reserved_entry_removable() {
    new_env
    seed secret
    # An entry stored by an earlier build, before ENV became reserved
    rewrite_store_plaintext "ENV${TAB_CHAR}$(printf 'x' | openssl base64 -A)"$'\n'
    local out
    out=$(printf '%s\n' "${PW}" | ac export 2>/dev/null) || return 1
    [ "${out}" = "export FOO=secret" ] || return 1
    local err
    err=$(printf '%s\n' "${PW}" | ac use ENV 2>&1 >/dev/null) && return 1
    printf '%s' "${err}" | grep -q 'ENV is reserved' || return 1
    printf '%s\n' "${PW}" | ac remove ENV >/dev/null 2>&1 || return 1
    [ "$(printf '%s\n' "${PW}" | ac list 2>/dev/null)" = $'Registered credentials:\n  FOO' ]
}

t_added_reserved_names_refused() {
    new_env
    seed secret
    local n err
    for n in PROMPT PROMPT2 RPROMPT RPS1 SPROMPT GCONV_PATH OPENSSL_CONF \
             JAVA_TOOL_OPTIONS _JAVA_OPTIONS JDK_JAVA_OPTIONS \
             NODE_PATH OPENSSL_MODULES CLASSPATH PERLLIB LUA_PATH LUA_CPATH_5_4 \
             GIT_SSH_COMMAND GIT_CONFIG_COUNT PAGER EDITOR; do
        err=$(printf '%s\n' "${PW}" | ac add "${n}" x 2>&1 >/dev/null) && return 1
        printf '%s' "${err}" | grep -q "${n} is reserved" || return 1
    done
    # A name that merely shares a prefix stays usable
    printf '%s\n' "${PW}" | ac add PROMPTS x >/dev/null 2>&1 || return 1
    printf '%s\n' "${PW}" | ac add GIT_TOKEN x >/dev/null 2>&1
}

t_v0_reserved_name_error_is_quoted() {
    new_env
    make_v0_store $'FOO="ok"\nLD_\e]0;pwn\a="x"'
    local err
    err=$(printf '%s\n%s\n' "${PW}" "${PW}" | ac list 2>&1 >/dev/null) && return 1
    printf '%s' "${err}" | grep -q 'reserved name' || return 1
    case ${err} in *$'\e'*) return 1 ;; esac
}

t_run_restores_core_limit() {
    new_env
    seed secret
    local out
    # Skip only when the hard limit forbids the precondition
    (ulimit -Sc 1234) 2>/dev/null || return 77
    out=$(ulimit -Sc 1234 && printf '%s\n' "${PW}" | ac run FOO -- bash -c 'ulimit -Sc' 2>/dev/null) || return 1
    [ "${out}" = "1234" ]
}

# Installed as a chain of symlinks, relative and absolute, in paths with spaces
t_symlinked_install_finds_list() {
    new_env
    local top=${T} inst="${T}/my apps/api creds" bin="${T}/my bin" link
    install_copy "${inst}"
    mkdir -p "${bin}" "${top}/links"
    ln -s "${inst}/api-creds" "${top}/links/absolute"
    ln -s "../my apps/api creds/api-creds" "${top}/links/relative"
    ln -s "../links/relative" "${bin}/chained"
    ln -s "${top}/links/absolute" "${bin}/api-creds"
    for link in "${top}/links/absolute" "${top}/links/relative" "${bin}/chained" "${bin}/api-creds"; do
        new_env
        printf '%s\n%s\n' "${PW}" "${PW}" | bash "${link}" list >/dev/null 2>&1 || { echo "  ${link}" >&2; return 1; }
        [ -e "${DATA}/.master.key.enc" ] || return 1
    done
    # Found in PATH by name, as "bash api-creds" and "source api-creds" do
    new_env
    (cd "${T}" && printf '%s\n%s\n' "${PW}" "${PW}" | PATH="${bin}:${PATH}" bash api-creds list >/dev/null 2>&1) || return 1
    [ -e "${DATA}/.master.key.enc" ] || return 1
    new_env
    (cd "${T}" && printf '%s\n%s\n' "${PW}" "${PW}" | PATH="${bin}:${PATH}" bash -c 'source api-creds list' >/dev/null 2>&1) || return 1
    [ -e "${DATA}/.master.key.enc" ]
}

t_sourced_symlink_in_zsh_finds_list() {
    command -v zsh >/dev/null 2>&1 || return 77
    new_env
    local inst="${T}/my apps/api creds" bin="${T}/my bin"
    install_copy "${inst}"
    mkdir -p "${bin}"
    ln -s "../my apps/api creds/api-creds" "${bin}/api-creds"
    printf '%s\n%s\n' "${PW}" "${PW}" | zsh -f -c 'source "$1" list' _ "${bin}/api-creds" >/dev/null 2>&1 || return 1
    [ -e "${DATA}/.master.key.enc" ] || return 1
    new_env
    (cd "${T}" && printf '%s\n%s\n' "${PW}" "${PW}" | PATH="${bin}:${PATH}" zsh -f -c 'source api-creds list' >/dev/null 2>&1) || return 1
    [ -e "${DATA}/.master.key.enc" ]
}

# A broken install refuses new passphrases but still unlocks and diagnoses
t_missing_list_refuses_new_passphrase_only() {
    new_env
    seed secret
    local inst="${T}/inst" err out
    install_copy "${inst}"
    rm "${inst}/data/seclists-10k-most-common.txt"
    err=$(printf '%s\n%s\n%s\n' "${PW}" "new long passphrase" "new long passphrase" \
        | bash "${inst}/api-creds" change-passphrase 2>&1 >/dev/null) && return 1
    printf '%s' "${err}" | grep -q 'common-password list .* is missing' || return 1
    [ "$(printf '%s\n' "${PW}" | bash "${inst}/api-creds" use FOO 2>/dev/null)" = "export FOO=secret" ] || return 1
    bash "${inst}/api-creds" completion bash < /dev/null >/dev/null 2>&1 || return 1
    out=$(bash "${inst}/api-creds" debug < /dev/null 2>/dev/null) || return 1
    printf '%s' "${out}" | grep -q 'common passwords: .*unusable' || return 1
    new_env
    ! printf '%s\n%s\n' "${PW}" "${PW}" | bash "${inst}/api-creds" list >/dev/null 2>&1 || return 1
    [ ! -e "${DATA}/.master.key.enc" ]
}

t_unreadable_or_altered_list_refused() {
    new_env
    local inst="${T}/inst" err list
    install_copy "${inst}"
    list="${inst}/data/seclists-10k-most-common.txt"
    printf 'extra\n' >> "${list}"
    err=$(printf '%s\n%s\n' "${PW}" "${PW}" | bash "${inst}/api-creds" list 2>&1 >/dev/null) && return 1
    printf '%s' "${err}" | grep -q 'does not match its recorded checksum' || return 1
    [ ! -e "${DATA}/.master.key.enc" ] || return 1
    cp "${LIST_SRC}" "${list}"
    chmod 000 "${list}"
    # root reads it anyway
    [ -r "${list}" ] && return 77
    err=$(printf '%s\n%s\n' "${PW}" "${PW}" | bash "${inst}/api-creds" list 2>&1 >/dev/null) && return 1
    printf '%s' "${err}" | grep -q 'is not readable' || return 1
    [ ! -e "${DATA}/.master.key.enc" ]
}

t_password_list_override() {
    new_env
    local own="${T}/own list.txt" err
    printf 'zebracrossing\n' > "${own}"
    err=$(printf '%s\n%s\n' 'zebra-crossing-2024!' 'zebra-crossing-2024!' \
        | API_CREDS_PASSWORD_LIST=${own} ac list 2>&1 >/dev/null) && return 1
    printf '%s' "${err}" | grep -q 'common password' || return 1
    # The override replaces the bundled list rather than adding to it
    printf '%s\n%s\n' 'starwars12345678' 'starwars12345678' | API_CREDS_PASSWORD_LIST=${own} ac list >/dev/null 2>&1 || return 1
    new_env
    ! printf '%s\n%s\n' "${PW}" "${PW}" | API_CREDS_PASSWORD_LIST="${T}/none" ac list >/dev/null 2>&1
}

# The passphrase and its derived forms stay off every command line
t_passphrase_not_in_argv() {
    new_env
    local shims="${T}/shims" cmd real p
    mkdir -p "${shims}"
    for cmd in grep tr wc openssl sed awk od head tail cat dd mv cp rm; do
        real=$(command -v "${cmd}") || continue
        printf '#!/bin/sh\nprintf "%%s\\n" "$0 $*" >> "%s"\nexec "%s" "$@"\n' "${T}/argv.log" "${real}" > "${shims}/${cmd}"
        chmod +x "${shims}/${cmd}"
    done
    for p in 'starwars12345678' 'my starwars defense plan'; do
        printf '%s\n%s\n' "${p}" "${p}" | PATH="${shims}:${PATH}" ac list >/dev/null 2>&1
    done
    [ -e "${DATA}/.master.key.enc" ] || return 1
    # The shims saw the blocklist lookup, so the check below means something
    grep -q 'grep -Fqix -f - ' "${T}/argv.log" || return 1
    ! grep -q -e starwars -e mystarwars "${T}/argv.log"
}

# --- installer ----------------------------------------------------------------

# checkout_copy DIR: a checkout at DIR with the files install.sh needs
checkout_copy() {
    mkdir -p "$1/data"
    cp "${REPO}/install.sh" "${REPO}/api-creds" "${REPO}/LICENSE" "${REPO}/THIRD_PARTY_NOTICES" "$1/"
    cp "${LIST_SRC}" "$1/data/"
}

t_installer_installs_working_copy() {
    new_env
    local prefix="${T}/my prefix" src="${T}/my checkout" out
    checkout_copy "${src}"
    bash "${src}/install.sh" --prefix "${prefix}" >/dev/null 2>&1 || return 1
    [ -L "${prefix}/bin/api-creds" ] && [ -x "${prefix}/lib/api-creds/api-creds" ] || return 1
    # Readable by others like any installed program, also for a shared prefix
    case $(ls -ld "${prefix}/lib/api-creds") in drwxr-xr-x*) ;; *) return 1 ;; esac
    # Runs from the installed copy, not the checkout
    rm -rf "${src}"
    printf '%s\n%s\n' "${PW}" "${PW}" | "${prefix}/bin/api-creds" list >/dev/null 2>&1 || return 1
    [ -e "${DATA}/.master.key.enc" ] || return 1
    out=$("${prefix}/bin/api-creds" debug 2>/dev/null) || return 1
    grep -q "common passwords: .*/my prefix/lib/api-creds/data/.* (ok)" <<< "${out}"
}

t_installer_upgrade_keeps_store() {
    new_env
    seed secret
    local prefix="${T}/prefix" src="${T}/src"
    checkout_copy "${src}"
    bash "${src}/install.sh" --prefix "${prefix}" >/dev/null 2>&1 || return 1
    printf '# upgraded\n' >> "${src}/api-creds"
    PREFIX=${prefix} bash "${src}/install.sh" >/dev/null 2>&1 || return 1
    tail -n 1 "${prefix}/lib/api-creds/api-creds" | grep -q '^# upgraded$' || return 1
    # No staging or backup directories are left behind
    [ "$(ls -A "${prefix}/lib")" = "api-creds" ] || return 1
    [ "$(printf '%s\n' "${PW}" | "${prefix}/bin/api-creds" use FOO 2>/dev/null)" = "export FOO=secret" ]
}

t_installer_refuses_foreign_files() {
    new_env
    local prefix="${T}/prefix" src="${T}/src"
    checkout_copy "${src}"
    mkdir -p "${prefix}/bin" "${prefix}/lib/api-creds"
    printf 'mine\n' > "${prefix}/lib/api-creds/notes"
    ! bash "${src}/install.sh" --prefix "${prefix}" >/dev/null 2>&1 || return 1
    [ "$(cat "${prefix}/lib/api-creds/notes")" = mine ] && [ ! -e "${prefix}/bin/api-creds" ] || return 1
    ! bash "${src}/install.sh" --prefix "${prefix}" --uninstall >/dev/null 2>&1 || return 1
    [ -e "${prefix}/lib/api-creds/notes" ] || return 1
    rm -rf "${prefix}/lib/api-creds"
    printf '#!/bin/sh\n' > "${prefix}/bin/api-creds"
    ! bash "${src}/install.sh" --prefix "${prefix}" >/dev/null 2>&1 || return 1
    [ "$(cat "${prefix}/bin/api-creds")" = '#!/bin/sh' ] && [ ! -e "${prefix}/lib/api-creds" ]
}

t_installer_refuses_altered_list() {
    new_env
    local prefix="${T}/prefix" src="${T}/src" err
    checkout_copy "${src}"
    printf 'extra\n' >> "${src}/data/seclists-10k-most-common.txt"
    err=$(bash "${src}/install.sh" --prefix "${prefix}" 2>&1) && return 1
    grep -q 'does not match the checksum' <<< "${err}" || return 1
    [ ! -e "${prefix}/lib/api-creds" ] && [ ! -e "${prefix}/bin/api-creds" ] || return 1
    rm "${src}/data/seclists-10k-most-common.txt"
    ! bash "${src}/install.sh" --prefix "${prefix}" >/dev/null 2>&1 || return 1
    [ ! -e "${prefix}/lib/api-creds" ]
}

# Directories next to the install that install.sh did not make are left alone
t_installer_upgrade_spares_neighbours() {
    new_env
    local prefix="${T}/prefix" src="${T}/src" d
    checkout_copy "${src}"
    bash "${src}/install.sh" --prefix "${prefix}" >/dev/null 2>&1 || return 1
    # exec keeps the PID, so $$ is the PID the installer sees
    bash -c 'mkdir -p "$1/lib/api-creds.old.$$" && touch "$1/lib/api-creds.old.$$/sentinel" &&
        exec bash "$2/install.sh" --prefix "$1"' _ "${prefix}" "${src}" >/dev/null 2>&1 || return 1
    for d in "${prefix}"/lib/api-creds.old.*; do
        [ -e "${d}/sentinel" ] || return 1
    done
    # No staging or backup directories are left behind
    for d in "${prefix}"/lib/.[!.]*; do
        [ ! -e "${d}" ] || return 1
    done
    [ -d "${prefix}/lib/api-creds" ]
}

t_custom_list_with_option_like_name() {
    new_env
    # A relative path that grep would otherwise read as an option
    printf 'zebracrossing\n' > "${T}/--files-without-match"
    local err
    err=$(cd "${T}" && printf '%s\n%s\n' 'zebra-crossing-2024!' 'zebra-crossing-2024!' \
        | API_CREDS_PASSWORD_LIST=--files-without-match ac list 2>&1 >/dev/null) && return 1
    printf '%s' "${err}" | grep -q 'common password'
}

t_installer_refuses_store_directory() {
    new_env
    local src="${T}/src"
    checkout_copy "${src}"
    # PREFIX/lib/api-creds would be the store's data directory
    ! XDG_DATA_HOME="${T}/p/lib" bash "${src}/install.sh" --prefix "${T}/p" >/dev/null 2>&1 || return 1
    [ ! -e "${T}/p/lib/api-creds" ]
}

t_installer_uninstall_keeps_store() {
    new_env
    seed secret
    local prefix="${T}/prefix" src="${T}/src"
    checkout_copy "${src}"
    bash "${src}/install.sh" --prefix "${prefix}" >/dev/null 2>&1 || return 1
    bash "${src}/install.sh" --prefix "${prefix}" --uninstall >/dev/null 2>&1 || return 1
    [ ! -e "${prefix}/lib/api-creds" ] && [ ! -L "${prefix}/bin/api-creds" ] || return 1
    [ "$(printf '%s\n' "${PW}" | ac use FOO 2>/dev/null)" = "export FOO=secret" ]
}

for t in $(declare -F | awk '{print $3}' | grep "^t_${SMOKE_ONLY:-}"); do
    check "${t#t_}" "${t}"
done
echo "passed: ${PASS}, failed: ${FAIL}, skipped: ${SKIP}"
[ ${FAIL} -eq 0 ]
