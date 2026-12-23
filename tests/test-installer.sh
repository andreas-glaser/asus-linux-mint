#!/bin/bash

set -euo pipefail

PROJECT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)

# shellcheck disable=SC1091
source "$PROJECT_DIR/install-asus-linux.sh"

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

[[ "$ASUSCTL_VERSION" == "6.5.0" ]] || fail "unexpected asusctl version"
[[ "$SCRIPT_VERSION" == "27.0.0" ]] || fail "unexpected installer release version"
[[ "${SUPPORTED_MINT_VERSIONS[*]}" == "22.3 27" ]] || fail "unexpected supported Mint release"
[[ "${SUPPORTED_UBUNTU_VERSIONS[*]}" == "24.04 26.04" ]] || fail "unexpected supported Ubuntu release"
[[ "$ASUSCTL_COMMIT" == "ec09e7629da3e4081d9c342e7f323e30158cccfd" ]] || fail "unexpected asusctl commit"
[[ "$SUPERGFXCTL_VERSION" == "5.2.7" ]] || fail "unexpected supergfxctl version"
[[ "$SUPERGFXCTL_COMMIT" == "a86383e1b2f32d4f87f8dd47f0d6b06690877c64" ]] || fail "unexpected supergfxctl commit"
[[ "$SUPERGFXCTL_MIN_KERNEL" == "6.1" ]] || fail "unexpected supergfxctl kernel threshold"
[[ "$ASUS_ARMOURY_MIN_KERNEL" == "6.19" ]] || fail "unexpected asus-armoury kernel threshold"
[[ "$INSTALL_SUPERGFXCTL" == "0" ]] || fail "supergfxctl must default to disabled"
[[ "$UPDATE_FIRMWARE" == "0" ]] || fail "firmware updates must default to disabled"
[[ "$USE_DPKG" == "0" ]] || fail "plain installation must remain the default"
[[ "$PKG_VERSION" == "6.5.0-1" ]] || fail "package version must include its Debian revision"
if grep -Eq 'apt install .*linux-(generic|image|headers)' "$PROJECT_DIR/install-asus-linux.sh"; then
    fail "installer must leave kernel management to Linux Mint"
fi
if grep -qi 'mainline' "$PROJECT_DIR/install-asus-linux.sh" "$PROJECT_DIR/README.md"; then
    fail "current installer documentation must not recommend mainline kernels"
fi
if ! grep -Fq 'sudo systemctl restart asusd.service' "$PROJECT_DIR/install-asus-linux.sh"; then
    fail "asusd must be restarted after replacing its binary during an upgrade"
fi
if grep -Fq 'systemctl enable --now asusd.service' "$PROJECT_DIR/install-asus-linux.sh"; then
    fail "enable --now does not restart an already-running asusd during an upgrade"
fi

if grep -Eq -- '-p asusd-user|install .*asusd-user' "$PROJECT_DIR/install-asus-linux.sh"; then
    fail "the discontinued asusd-user daemon must not be built or installed"
fi
if ! grep -Eq '^[[:space:]]+gettext \\$' "$PROJECT_DIR/install-asus-linux.sh"; then
    fail "asusctl builds need msgfmt from the gettext package"
fi

for managed_path in \
    /usr/bin/asusctl \
    /usr/bin/asusd \
    /usr/bin/asusd-user \
    /usr/bin/asus-shutdown \
    /usr/bin/rog-control-center \
    /usr/bin/supergfxctl \
    /usr/bin/supergfxd \
    /usr/lib/systemd/system/asusd.service \
    /usr/lib/systemd/system/asus-shutdown.service \
    /usr/lib/systemd/system/supergfxd.service \
    /usr/lib/systemd/user/asusd-user.service \
    /usr/share/applications/org.opengamingcollective.rog-control-center.desktop \
    /usr/share/metainfo/org.opengamingcollective.rog-control-center.metainfo.xml; do
    grep -Fq "\"$managed_path\"" "$PROJECT_DIR/uninstall-asus-linux.sh" \
        || fail "uninstaller does not cover $managed_path"
done

if grep -Eq 'gpu-\*|asus_notif_\*' "$PROJECT_DIR/uninstall-asus-linux.sh"; then
    fail "uninstaller must not use broad icon wildcards"
fi

assert_true "6.9 must compare lower than 6.14" version_lt 6.9 6.14
assert_false "6.14 must not compare lower than 6.9" version_lt 6.14 6.9
assert_false "7.0 must not compare lower than 6.19" version_lt 7.0 6.19
assert_true "22.2 must compare lower than 22.3" version_lt 22.2 22.3
assert_false "equal versions must not compare lower" version_lt 22.3 22.3

original_base_dir="$BASE_DIR"
BASE_DIR="/"
assert_false "filesystem root must be rejected as a build directory" validate_configuration
BASE_DIR="/tmp/asus-linux-build"
assert_false "build directories outside the account home must be rejected" validate_configuration
BASE_DIR="$original_base_dir"
assert_true "default configuration must be valid" validate_configuration

expected_lock_hash="$ASUSCTL_LOCK_SHA256"
actual_lock_hash=$(sha256sum "$PROJECT_DIR/assets/asusctl-$ASUSCTL_VERSION-Cargo.lock" | awk '{print $1}')
[[ "$actual_lock_hash" == "$expected_lock_hash" ]] || fail "asusctl dependency-lock hash mismatch"

expected_lock_hash="$SUPERGFXCTL_LOCK_SHA256"
actual_lock_hash=$(sha256sum "$PROJECT_DIR/assets/${SUPERGFXCTL_LOCK_URL##*/}" | awk '{print $1}')
[[ "$actual_lock_hash" == "$expected_lock_hash" ]] || fail "supergfxctl dependency-lock hash mismatch"

# Releases 22.3.3 and 27.0.0 download these from the main branch and verify them.
while read -r released_hash released_lock; do
    actual_lock_hash=$(sha256sum "$PROJECT_DIR/assets/$released_lock" | awk '{print $1}')
    [[ "$actual_lock_hash" == "$released_hash" ]] || fail "published lock $released_lock was changed or removed"
done <<'EOF'
92f9f3635b2522c8e407712fe1962ee1d41f46f96827482f31dac57afa821237 asusctl-6.3.11-Cargo.lock
88136ef5d9d64bc023ef6e4504b95c75e5bfb26c55a5fb0299f739a06c6e1ecd supergfxctl-5.2.7-Cargo.lock
7bbfd094e0acc4a35022ae51376e45e75c33093a178c155c02b56cd546df52c1 asusctl-6.5.0-Cargo.lock
7e47716bc39e2923fd06bdf3df2d16d8492dc5e1cd7b8b7faa413b5dd034f7ff supergfxctl-5.2.7-r2-Cargo.lock
EOF

test_root=$(mktemp -d)
trap 'rm -rf "$test_root"' EXIT

lock_destination="$test_root/Cargo.lock"
assert_true "bundled lock must pass verification" \
    install_verified_dependency_lock \
        "asusctl" \
        "asusctl-$ASUSCTL_VERSION-Cargo.lock" \
        "$ASUSCTL_LOCK_SHA256" \
        "https://example.invalid/unused" \
        "$lock_destination"
cmp -s "$PROJECT_DIR/assets/asusctl-$ASUSCTL_VERSION-Cargo.lock" "$lock_destination" \
    || fail "verified lock was not copied exactly"

assert_false "an incorrect lock hash must be rejected" \
    install_verified_dependency_lock \
        "asusctl" \
        "asusctl-$ASUSCTL_VERSION-Cargo.lock" \
        "0000000000000000000000000000000000000000000000000000000000000000" \
        "https://example.invalid/unused" \
        "$lock_destination"

unit_source="$test_root/upstream.service"
unit_destination="$test_root/supported.service"
printf '%s\n' \
    '[Service]' \
    'PrivateBPF=true' \
    'ProtectControlGroups=strict' \
    'ProtectSystem=strict' > "$unit_source"
prepare_supported_systemd_unit "$unit_source" "$unit_destination" 255
assert_false "unsupported PrivateBPF directive must be removed" grep -q '^PrivateBPF=' "$unit_destination"
grep -q '^ProtectControlGroups=true$' "$unit_destination" \
    || fail "control-group protection was not normalized to a valid boolean"
grep -q '^ProtectSystem=strict$' "$unit_destination" \
    || fail "unrelated systemd hardening directives must be preserved"
prepare_supported_systemd_unit "$unit_source" "$unit_destination" 259
cmp -s "$unit_source" "$unit_destination" \
    || fail "systemd releases that support every directive must get the upstream unit unchanged"
assert_false "an unknown systemd version must be rejected" \
    prepare_supported_systemd_unit "$unit_source" "$unit_destination" ""

mint_info="$test_root/linuxmint-info"
os_release="$test_root/os-release"
printf '%s\n' 'RELEASE=22.3' 'EDITION="Cinnamon"' > "$mint_info"
assert_true "Mint 22.3 must be accepted" detect_supported_distribution "$mint_info" "$os_release"
[[ "$DETECTED_DISTRIBUTION" == "Linux Mint 22.3 Cinnamon" ]] \
    || fail "Mint release was not identified correctly"

printf '%s\n' 'RELEASE=27' 'EDITION="Cinnamon"' > "$mint_info"
assert_true "Mint 27 must be accepted" detect_supported_distribution "$mint_info" "$os_release"
[[ "$DETECTED_DISTRIBUTION" == "Linux Mint 27 Cinnamon" ]] \
    || fail "Mint 27 was not identified correctly"

for unsupported_release in 22.2 27.1 2 "22.3 27" ""; do
    printf 'RELEASE=%s\n' "$unsupported_release" > "$mint_info"
    assert_false "Mint '$unsupported_release' must be rejected" \
        detect_supported_distribution "$mint_info" "$os_release"
done

rm -f "$mint_info"
printf '%s\n' 'ID=ubuntu' 'VERSION_ID="24.04"' > "$os_release"
assert_true "Ubuntu 24.04 must be accepted" detect_supported_distribution "$mint_info" "$os_release"
[[ "$DETECTED_DISTRIBUTION" == "Ubuntu 24.04" ]] \
    || fail "Ubuntu release was not identified correctly"

printf '%s\n' 'ID=ubuntu' 'VERSION_ID="26.04"' > "$os_release"
assert_true "Ubuntu 26.04 must be accepted" detect_supported_distribution "$mint_info" "$os_release"

printf '%s\n' 'ID=ubuntu' 'VERSION_ID="25.10"' > "$os_release"
assert_false "unvalidated Ubuntu releases must be rejected" \
    detect_supported_distribution "$mint_info" "$os_release"

printf '%s\n' 'ID=debian' 'VERSION_ID="12"' > "$os_release"
assert_false "unvalidated distributions must be rejected" \
    detect_supported_distribution "$mint_info" "$os_release"

upstream="$test_root/upstream"
mkdir -p "$upstream"
git -C "$upstream" init --quiet
git -C "$upstream" config user.name "Installer Test"
git -C "$upstream" config user.email "installer-test@example.invalid"
touch "$upstream/source-file"
git -C "$upstream" add source-file
git -C "$upstream" commit --quiet -m "test source"
expected_commit=$(git -C "$upstream" rev-parse HEAD)

BASE_DIR="$test_root/build"
mkdir -p "$BASE_DIR"
prepare_source_checkout "component" "$upstream" "$expected_commit" "$ASUSCTL_LOCK_SHA256"
actual_commit=$(git -C "$BASE_DIR/component" rev-parse HEAD)
[[ "$actual_commit" == "$expected_commit" ]] || fail "pinned checkout selected the wrong commit"

install -m 0644 "$PROJECT_DIR/assets/asusctl-$ASUSCTL_VERSION-Cargo.lock" "$BASE_DIR/component/Cargo.lock"
assert_true "a rerun must accept the exact installer-supplied lock" \
    prepare_source_checkout "component" "$upstream" "$expected_commit" "$ASUSCTL_LOCK_SHA256"

printf 'tampered lock\n' > "$BASE_DIR/component/Cargo.lock"
assert_false "a modified installer lock must not be overwritten" \
    prepare_source_checkout "component" "$upstream" "$expected_commit" "$ASUSCTL_LOCK_SHA256"
superseded_lock_hash=$(sha256sum "$BASE_DIR/component/Cargo.lock" | awk '{print $1}')
assert_true "a lock shipped by an earlier installer release must be accepted" \
    prepare_source_checkout "component" "$upstream" "$expected_commit" "$ASUSCTL_LOCK_SHA256" "$superseded_lock_hash"
install -m 0644 "$PROJECT_DIR/assets/asusctl-$ASUSCTL_VERSION-Cargo.lock" "$BASE_DIR/component/Cargo.lock"

touch "$BASE_DIR/component/local-change"
assert_false "dirty checkouts must not be overwritten" \
    prepare_source_checkout "component" "$upstream" "$expected_commit" "$ASUSCTL_LOCK_SHA256"

parse_args --dpkg
[[ "$USE_DPKG" == "1" ]] || fail "--dpkg did not select package mode"
USE_DPKG=0
rc=0
output=$("$PROJECT_DIR/install-asus-linux.sh" --unknown 2>&1) || rc=$?
[[ $rc -eq 2 ]] || fail "unknown options must exit with status 2"
[[ "$output" != *"Installation failed."* ]] \
    || fail "a usage error must not print the installation-failure trap"

original_script_dir="$SCRIPT_DIR"
SCRIPT_DIR="$test_root/missing"
USE_DPKG=1
assert_false "package mode must reject a missing make-dpkg.sh before building" validate_install_mode
SCRIPT_DIR="$PROJECT_DIR"
assert_true "package mode must accept the adjacent packaging library" validate_install_mode
mkdir -p "$test_root/bad-library"
printf 'if then\n' > "$test_root/bad-library/make-dpkg.sh"
SCRIPT_DIR="$test_root/bad-library"
assert_false "package mode must reject an invalid packaging library before building" validate_install_mode
SCRIPT_DIR="$PROJECT_DIR"

dpkg-query() {
    printf '%s\n' "$MOCK_DPKG_STATUS"
}
for MOCK_DPKG_STATUS in \
    "install ok installed" \
    "install ok unpacked" \
    "install ok half-configured" \
    "hold ok installed"; do
    USE_DPKG=0
    assert_false "plain mode must refuse dpkg state: $MOCK_DPKG_STATUS" validate_install_mode
done
MOCK_DPKG_STATUS="install ok installed"
USE_DPKG=1
assert_true "package mode must allow upgrading the same package" validate_install_mode
MOCK_DPKG_STATUS="deinstall ok config-files"
USE_DPKG=0
assert_true "residual package configuration must not block a plain install" validate_install_mode
unset -f dpkg-query
USE_DPKG=0
SCRIPT_DIR="$original_script_dir"

translations="$test_root/translations"
mkdir -p "$translations/it" "$translations/en"
printf 'msgid "test"\nmsgstr "test"\n' > "$translations/it/rog-control-center.po"
printf 'msgid "test"\nmsgstr ""\n' > "$translations/en/rog-control-center.po"
msgfmt() {
    local output=""
    while [[ $# -gt 0 ]]; do
        if [[ "$1" == "-o" ]]; then
            output="$2"
            shift 2
        else
            shift
        fi
    done
    printf 'mock catalog\n' > "$output"
}
install_gui_translations "$translations" "$test_root/compiled-translations" "$test_root/staged"
[[ -f "$test_root/staged/usr/share/locale/it/LC_MESSAGES/rog-control-center.mo" ]] \
    || fail "package staging must include compiled GUI translations"
[[ ! -e "$test_root/staged/usr/share/locale/en/LC_MESSAGES/rog-control-center.mo" ]] \
    || fail "the empty English template must not be installed"
unset -f msgfmt

echo "Installer unit tests passed."
