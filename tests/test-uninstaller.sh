#!/bin/bash

set -euo pipefail

PROJECT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)

# shellcheck disable=SC1091
source "$PROJECT_DIR/uninstall-asus-linux.sh"

[[ "$SCRIPT_VERSION" == "27.0.0" ]] || {
    echo "FAIL: unexpected uninstaller release version" >&2
    exit 1
}

fail() {
    echo "FAIL: $1" >&2
    exit 1
}

assert_true() {
    local message="$1"
    shift
    "$@" || fail "$message"
}

assert_false() {
    local message="$1"
    shift
    if "$@"; then
        fail "$message"
    fi
}

original_base_dir="$BASE_DIR"
BASE_DIR="/"
assert_false "filesystem root must be rejected" validate_build_directory
BASE_DIR="relative/path"
assert_false "relative build directories must be rejected" validate_build_directory
BASE_DIR="$original_base_dir"
assert_true "default build directory must be accepted" validate_build_directory

test_root=$(mktemp -d)
trap 'rm -rf "$test_root"' EXIT
mkdir -p "$test_root/real"
ln -s "$test_root/real" "$test_root/link"
BASE_DIR="$test_root/link"
assert_false "symlinked build directories must be rejected" validate_build_directory

legacy_content_hash=$(printf 'blacklist nouveau\noptions nouveau modeset=0\n' | sha256sum | awk '{print $1}')
grep -Fq "local legacy_hash=\"$legacy_content_hash\"" "$PROJECT_DIR/uninstall-asus-linux.sh" \
    || fail "legacy Nouveau cleanup hash does not match content from older releases"

dpkg-query() {
    printf '%s\n' "$MOCK_DPKG_STATUS"
}
for MOCK_DPKG_STATUS in \
    "install ok installed" \
    "install ok unpacked" \
    "install ok half-configured" \
    "hold ok installed"; do
    assert_true "dpkg state must be detected: $MOCK_DPKG_STATUS" has_packaged_install
done
MOCK_DPKG_STATUS="deinstall ok config-files"
assert_false "residual package configuration is not an installed package" has_packaged_install
unset -f dpkg-query

: > "$test_root/remove-calls.log"
stop_services() { echo 'stop' >> "$test_root/remove-calls.log"; }
remove_binaries() { echo 'binaries' >> "$test_root/remove-calls.log"; }
remove_service_files() { echo 'services' >> "$test_root/remove-calls.log"; }
remove_config_files() { echo 'config' >> "$test_root/remove-calls.log"; }
sudo() {
    printf 'sudo %s\n' "$*" >> "$test_root/remove-calls.log"
}
remove_packaged
mapfile -t calls < "$test_root/remove-calls.log"
[[ "${calls[*]}" == "stop sudo apt-get remove -y asusctl-ogc binaries services config" ]] \
    || fail "packaged uninstall has the wrong apt/cleanup ordering: ${calls[*]}"
unset -f sudo stop_services remove_binaries remove_service_files remove_config_files

has_packaged_install() { return 0; }
systemctl() { return 1; }
assert_false "verify_removal must fail while the package is still installed" verify_removal
unset -f has_packaged_install systemctl

echo "Uninstaller unit tests passed."
