#!/usr/bin/env bash
# install.sh - install api-creds for the current user from this checkout
#
# Copies the script and its common-password list to PREFIX/lib/api-creds and
# links PREFIX/bin/api-creds to it. The credential store (under the XDG
# directories) is never touched, by installing, upgrading or uninstalling.

set -euo pipefail
umask 022

readonly MARKER=".installed-by-api-creds"
readonly FILES="api-creds data/seclists-10k-most-common.txt LICENSE THIRD_PARTY_NOTICES"

info() { printf '%s\n' "$*" >&2; }
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

usage() {
    cat << EOF
Usage: install.sh [--prefix DIR] [--uninstall]

Installs api-creds to DIR/lib/api-creds and links DIR/bin/api-creds to it.
DIR defaults to \$PREFIX, or ~/.local. Running it again upgrades in place.

  --prefix DIR   Install under DIR
  --uninstall    Remove what install.sh installed; your credentials are kept
EOF
}

PREFIX=${PREFIX:-"${HOME}/.local"}
UNINSTALL=0
while [ $# -gt 0 ]; do
    case $1 in
        --prefix)
            [ $# -ge 2 ] || die "--prefix needs a directory."
            PREFIX=$2
            shift 2
            ;;
        --prefix=*) PREFIX=${1#--prefix=}; shift ;;
        --uninstall) UNINSTALL=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; die "Unknown option: $1" ;;
    esac
done
[ -n "${PREFIX}" ] || die "The prefix is empty."
case ${PREFIX} in
    /*) ;;
    *) PREFIX="$(pwd)/${PREFIX}" ;;
esac

SRC=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
LIB="${PREFIX}/lib/api-creds"
BIN="${PREFIX}/bin"
LINK="${BIN}/api-creds"

# is_ours: LIB was made by install.sh, so it may be replaced or removed
is_ours() { [ -d "${LIB}" ] && [ ! -L "${LIB}" ] && [ -f "${LIB}/${MARKER}" ]; }

# link_is_ours: LINK is missing or a symlink to LIB's script
link_is_ours() {
    [ ! -e "${LINK}" ] && [ ! -L "${LINK}" ] && return 0
    [ -L "${LINK}" ] && [ "$(readlink -- "${LINK}")" = "${LIB}/api-creds" ]
}

uninstall() {
    local removed=0
    if [ -L "${LINK}" ] && link_is_ours; then
        rm -f -- "${LINK}"
        removed=1
    elif [ -e "${LINK}" ] || [ -L "${LINK}" ]; then
        info "Left ${LINK} alone: install.sh did not create it."
    fi
    if is_ours; then
        rm -rf -- "${LIB}"
        removed=1
    elif [ -e "${LIB}" ]; then
        info "Left ${LIB} alone: install.sh did not create it."
    fi
    [ ${removed} = 1 ] || die "api-creds is not installed under ${PREFIX}."
    info "Uninstalled api-creds from ${PREFIX}."
    info "Your credentials are kept; run 'api-creds reset' before uninstalling to discard them."
}

# Refuses a source that would install a broken or tampered copy
check_source() {
    local f expected digest
    for f in ${FILES}; do
        [ -f "${SRC}/${f}" ] || die "${SRC}/${f} is missing; run install.sh from a complete checkout."
    done
    command -v openssl >/dev/null 2>&1 || die "openssl is required."
    bash -n "${SRC}/api-creds" || die "${SRC}/api-creds does not parse."
    expected=$(sed -n 's/^readonly PASSWORD_LIST_SHA256="\([0-9a-f]*\)"$/\1/p' "${SRC}/api-creds")
    digest=$(openssl dgst -sha256 < "${SRC}/data/seclists-10k-most-common.txt")
    [ -n "${expected}" ] && [ "${digest##* }" = "${expected}" ] ||
        die "The common-password list does not match the checksum recorded in api-creds."
}

# The program must not land in the store's own directories
check_target() {
    local d
    for d in "${XDG_CONFIG_HOME:-${HOME}/.config}" "${XDG_DATA_HOME:-${HOME}/.local/share}" \
             "${XDG_STATE_HOME:-${HOME}/.local/state}"; do
        [ "${LIB}" != "${d}/api-creds" ] || die "${LIB} is where api-creds keeps your store; choose another prefix."
    done
    if [ -e "${LIB}" ] || [ -L "${LIB}" ]; then
        is_ours || die "${LIB} exists and was not created by install.sh; remove it or choose another prefix."
    fi
    link_is_ours || die "${LINK} exists and is not a link to ${LIB}/api-creds; remove it first."
}

install() {
    local stage old f
    check_source
    check_target
    mkdir -p -- "${PREFIX}/lib" "${BIN}"
    # Stage next to LIB so the switch is a rename on the same filesystem
    stage=$(mktemp -d "${PREFIX}/lib/.api-creds.XXXXXX")
    trap 'rm -rf -- "${stage}"' EXIT
    # mktemp makes it private; the copy is a program, readable like one
    chmod 755 "${stage}"
    mkdir -p -- "${stage}/data"
    for f in ${FILES}; do
        cp -- "${SRC}/${f}" "${stage}/${f}"
        chmod 644 "${stage}/${f}"
    done
    chmod 755 "${stage}/api-creds"
    printf 'Installed from %s\n' "${SRC}" > "${stage}/${MARKER}"
    # The old copy goes into a directory of our own making: only it is deleted
    old=""
    if is_ours; then
        old=$(mktemp -d "${PREFIX}/lib/.api-creds-old.XXXXXX")
        trap 'rm -rf -- "${stage}"; rmdir -- "${old}" 2>/dev/null || true' EXIT
        mv -- "${LIB}" "${old}/api-creds"
    fi
    if ! mv -- "${stage}" "${LIB}"; then
        [ -z "${old}" ] || mv -- "${old}/api-creds" "${LIB}"
        die "Could not move the new copy into ${LIB}."
    fi
    trap - EXIT
    [ -z "${old}" ] || rm -rf -- "${old}"
    if [ ! -L "${LINK}" ]; then
        ln -s -- "${LIB}/api-creds" "${LINK}"
    fi
    info "Installed api-creds to ${LIB}"
    info "Linked ${LINK}"
    case ":${PATH}:" in
        *":${BIN}:"*) ;;
        *) info "Note: ${BIN} is not in your PATH; add it to use 'api-creds' by name." ;;
    esac
    info "Shell completion: run 'api-creds completion' for setup instructions."
}

if [ ${UNINSTALL} = 1 ]; then
    uninstall
else
    install
fi
