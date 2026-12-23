#!/bin/bash

set -euo pipefail

PROJECT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
ORIGINAL_PATH="$PATH"

PKG_NAME="asusctl-ogc"
CACHE_DIR=""
SRC_DIR=""
INSTALL_ROG_GUI=1
UPSTREAM_URL="https://github.com/OpenGamingCollective/asusctl"
STAGE_DIR=""

print_status()  { echo "[INFO] $1"; }
print_error()   { echo "[ERROR] $1" >&2; }
print_warning() { echo "[WARNING] $1"; }
print_success() { echo "[SUCCESS] $1"; }

# shellcheck source=make-dpkg.sh
source "$PROJECT_DIR/make-dpkg.sh"

fail() {
    echo "FAIL: $1" >&2
    exit 1
}

assert_file() {
    [[ -f "$1" ]] || fail "missing file: $1"
}

assert_no_file() {
    [[ ! -e "$1" ]] || fail "unexpected path: $1"
}

assert_contains() {
    grep -Fq -- "$2" "$1" || fail "$1 does not contain: $2"
}

TEST_ROOT=$(mktemp -d)
trap 'rm -rf "$TEST_ROOT"' EXIT
MOCK_BIN="$TEST_ROOT/mock-bin"
mkdir -p "$MOCK_BIN"
export PATH="$MOCK_BIN:$PATH"

MOCK_APT_LOG="$TEST_ROOT/apt-calls.log"
MOCK_DPKG_DEB_LOG="$TEST_ROOT/dpkg-deb-calls.log"
MOCK_MAKE_LOG="$TEST_ROOT/make-calls.log"
export MOCK_APT_LOG MOCK_DPKG_DEB_LOG MOCK_MAKE_LOG

cat > "$MOCK_BIN/sudo" <<'MOCK'
#!/bin/bash
"$@"
MOCK

cat > "$MOCK_BIN/apt-get" <<'MOCK'
#!/bin/bash
printf '%s\n' "$*" >> "$MOCK_APT_LOG"
MOCK

cat > "$MOCK_BIN/dpkg" <<'MOCK'
#!/bin/bash
if [[ "$1" == "--print-architecture" ]]; then
    echo "amd64"
fi
MOCK

cat > "$MOCK_BIN/dpkg-deb" <<'MOCK'
#!/bin/bash
printf '%s\n' "$*" >> "$MOCK_DPKG_DEB_LOG"
out=""
for arg in "$@"; do
    out="$arg"
done
printf 'fake deb\n' > "$out"
MOCK

cat > "$MOCK_BIN/du" <<'MOCK'
#!/bin/bash
printf '100\t%s\n' "$2"
MOCK

cat > "$MOCK_BIN/pgrep" <<'MOCK'
#!/bin/bash
exit 1
MOCK

cat > "$MOCK_BIN/dpkg-shlibdeps" <<'MOCK'
#!/bin/bash
echo "shlibs:Depends=libc6 (>= 2.39), libgcc-s1"
MOCK

chmod +x "$MOCK_BIN"/*

setup_fake_source() {
    SRC_DIR="$TEST_ROOT/src"
    CACHE_DIR="$TEST_ROOT/cache"
    rm -rf "$SRC_DIR" "$CACHE_DIR"
    mkdir -p "$SRC_DIR/target/release" "$SRC_DIR/data/icons" \
        "$SRC_DIR/rog-control-center/data" "$SRC_DIR/rog-aura/data/layouts" \
        "$SRC_DIR/rog-anime/data/anime"

    local binary
    for binary in asusctl asusd asus-shutdown rog-control-center; do
        printf 'fake %s\n' "$binary" > "$SRC_DIR/target/release/$binary"
        chmod +x "$SRC_DIR/target/release/$binary"
        # Make these older than the Makefile. Staging must use --old-file rather
        # than triggering upstream's unfiltered cargo-build prerequisites.
        touch -d '2000-01-01 UTC' "$SRC_DIR/target/release/$binary"
    done

    printf 'service unit\n' > "$SRC_DIR/data/asusd.service"
    printf 'shutdown unit\n' > "$SRC_DIR/data/asus-shutdown.service"
    printf 'udev rule\n' > "$SRC_DIR/data/asusd.rules"
    printf 'dbus config\n' > "$SRC_DIR/data/asusd.conf"
    printf 'icon\n' > "$SRC_DIR/data/icons/asus_notif_yellow.png"
    printf 'aura support\n' > "$SRC_DIR/rog-aura/data/aura_support.ron"
    printf 'layout\n' > "$SRC_DIR/rog-aura/data/layouts/test.ron"
    printf 'anime\n' > "$SRC_DIR/rog-anime/data/anime/test.ron"
    printf 'desktop file\n' > "$SRC_DIR/rog-control-center/data/org.opengamingcollective.rog-control-center.desktop"
    printf 'metainfo\n' > "$SRC_DIR/rog-control-center/data/org.opengamingcollective.rog-control-center.metainfo.xml"
    printf 'icon\n' > "$SRC_DIR/rog-control-center/data/rog-control-center.png"
    printf 'MIT\n' > "$SRC_DIR/LICENSE"

    cat > "$SRC_DIR/Makefile" <<'MAKEFILE'
DESTDIR ?=
prefix ?= /usr
DESTDIR_REALPATH := $(if $(DESTDIR),$(shell realpath $(DESTDIR)),)

target/release/asusd: Makefile
	@echo "REBUILD $@" >> "$$MOCK_MAKE_LOG"
	@exit 1

target/release/asus-shutdown: Makefile
	@echo "REBUILD $@" >> "$$MOCK_MAKE_LOG"
	@exit 1

target/release/asusctl: Makefile
	@echo "REBUILD $@" >> "$$MOCK_MAKE_LOG"
	@exit 1

target/release/rog-control-center: Makefile
	@echo "REBUILD $@" >> "$$MOCK_MAKE_LOG"
	@exit 1

install-asusd: target/release/asusd
	@echo "$@" >> "$$MOCK_MAKE_LOG"
	install -D -m 0755 target/release/asusd $(DESTDIR)$(prefix)/bin/asusd

install-asus-shutdown: target/release/asus-shutdown
	@echo "$@" >> "$$MOCK_MAKE_LOG"
	install -D -m 0755 target/release/asus-shutdown $(DESTDIR)$(prefix)/bin/asus-shutdown

install-asusctl: target/release/asusctl
	@echo "$@" >> "$$MOCK_MAKE_LOG"
	install -D -m 0755 target/release/asusctl $(DESTDIR)$(prefix)/bin/asusctl

install-rog_gui: target/release/rog-control-center
	@echo "$@" >> "$$MOCK_MAKE_LOG"
	install -D -m 0755 target/release/rog-control-center $(DESTDIR)$(prefix)/bin/rog-control-center

install-data-rog_gui: target/release/rog-control-center
	@echo "$@" >> "$$MOCK_MAKE_LOG"
	install -D -m 0644 rog-control-center/data/org.opengamingcollective.rog-control-center.desktop $(DESTDIR)$(prefix)/share/applications/org.opengamingcollective.rog-control-center.desktop
	install -D -m 0644 rog-control-center/data/org.opengamingcollective.rog-control-center.metainfo.xml $(DESTDIR)$(prefix)/share/metainfo/org.opengamingcollective.rog-control-center.metainfo.xml
	install -D -m 0644 rog-control-center/data/rog-control-center.png $(DESTDIR)$(prefix)/share/icons/hicolor/512x512/apps/rog-control-center.png
	install -D -m 0644 data/icons/asus_notif_yellow.png $(DESTDIR)$(prefix)/share/icons/hicolor/512x512/apps/asus_notif_yellow.png
	cd rog-aura/data/layouts && find . -type f -name "*.ron" -exec install -D -m 0644 {} $(DESTDIR_REALPATH)$(prefix)/share/rog-gui/layouts/{} \;

install-data-asusd:
	@echo "$@" >> "$$MOCK_MAKE_LOG"
	install -D -m 0644 data/asusd.service $(DESTDIR)$(prefix)/lib/systemd/system/asusd.service
	install -D -m 0644 data/asus-shutdown.service $(DESTDIR)$(prefix)/lib/systemd/system/asus-shutdown.service
	install -D -m 0644 data/asusd.rules $(DESTDIR)$(prefix)/lib/udev/rules.d/99-asusd.rules
	install -D -m 0644 data/asusd.conf $(DESTDIR)$(prefix)/share/dbus-1/system.d/asusd.conf
	install -D -m 0644 rog-aura/data/aura_support.ron $(DESTDIR)$(prefix)/share/asusd/aura_support.ron
	cd rog-anime/data && find ./anime -type f -exec install -D -m 0644 {} $(DESTDIR_REALPATH)$(prefix)/share/asusd/{} \;

.PHONY: install-asusd install-asus-shutdown install-asusctl install-rog_gui install-data-rog_gui install-data-asusd
MAKEFILE
}

cleanup_stage() {
    if [[ -n "$STAGE_DIR" && -d "$STAGE_DIR" ]]; then
        rm -rf -- "$STAGE_DIR"
    fi
    STAGE_DIR=""
}

setup_fake_source
: > "$MOCK_MAKE_LOG"
export DEBUG=1 X11=1 STRIP_BINARIES=1 VENDORED=1 FROZEN=1
MAKEFLAGS=-n MAKEFILES=/nonexistent
export MAKEFLAGS MAKEFILES
stage_install
unset DEBUG X11 STRIP_BINARIES VENDORED FROZEN MAKEFLAGS MAKEFILES
assert_file "$STAGE_DIR/usr/bin/asusctl"
assert_file "$STAGE_DIR/usr/bin/asusd"
assert_file "$STAGE_DIR/usr/bin/asus-shutdown"
assert_file "$STAGE_DIR/usr/bin/rog-control-center"
assert_file "$STAGE_DIR/usr/share/asusctl/LICENSE"
assert_file "$STAGE_DIR/usr/lib/systemd/system/asusd.service"
assert_file "$STAGE_DIR/usr/lib/systemd/system/asus-shutdown.service"
assert_file "$STAGE_DIR/usr/lib/udev/rules.d/99-asusd.rules"
assert_file "$STAGE_DIR/usr/share/dbus-1/system.d/asusd.conf"
assert_file "$STAGE_DIR/usr/share/asusd/aura_support.ron"
assert_file "$STAGE_DIR/usr/share/asusd/anime/test.ron"
assert_file "$STAGE_DIR/usr/share/applications/org.opengamingcollective.rog-control-center.desktop"
assert_file "$STAGE_DIR/usr/share/metainfo/org.opengamingcollective.rog-control-center.metainfo.xml"
assert_file "$STAGE_DIR/usr/share/icons/hicolor/512x512/apps/rog-control-center.png"
assert_file "$STAGE_DIR/usr/share/icons/hicolor/512x512/apps/asus_notif_yellow.png"
assert_file "$STAGE_DIR/usr/share/rog-gui/layouts/test.ron"
assert_no_file "$STAGE_DIR/usr/bin/asusd-user"
assert_no_file "$STAGE_DIR/usr/lib/systemd/user/asusd-user.service"
if grep -Eq 'asusd_user|REBUILD' "$MOCK_MAKE_LOG"; then
    fail "staging requested asusd-user or rebuilt a prerequisite"
fi
[[ $(stat -c '%a' "$STAGE_DIR") == "755" ]] || fail "package root must be 0755"
cleanup_stage

INSTALL_ROG_GUI=0
stage_install
assert_no_file "$STAGE_DIR/usr/bin/rog-control-center"
assert_no_file "$STAGE_DIR/usr/share/applications/org.opengamingcollective.rog-control-center.desktop"
assert_file "$STAGE_DIR/usr/lib/systemd/system/asusd.service"
cleanup_stage
INSTALL_ROG_GUI=1

rm "$SRC_DIR/target/release/asusd"
rc=0
stage_install >/dev/null 2>&1 || rc=$?
[[ $rc -ne 0 ]] || fail "staging must reject a missing built binary"
cleanup_stage
setup_fake_source

stage_install
depends=$(resolve_depends)
[[ "$depends" == "libc6 (>= 2.39), libgcc-s1" ]] || fail "dpkg-shlibdeps output was not used"
assert_no_file "$STAGE_DIR/.shlibdeps"
cat > "$MOCK_BIN/dpkg-shlibdeps" <<'MOCK'
#!/bin/bash
exit 1
MOCK
chmod +x "$MOCK_BIN/dpkg-shlibdeps"
depends=$(resolve_depends)
[[ "$depends" == "libc6, libgcc-s1, libudev1, libdbus-1-3, libssl3 | libssl3t64" ]] \
    || fail "dpkg-shlibdeps failure must use the fallback dependencies"
assert_no_file "$STAGE_DIR/.shlibdeps"
cleanup_stage

stage_install
write_package_metadata "6.5.0-1" "6.5.0"
assert_contains "$STAGE_DIR/DEBIAN/control" "Package: asusctl-ogc"
assert_contains "$STAGE_DIR/DEBIAN/control" "Version: 6.5.0-1"
assert_contains "$STAGE_DIR/DEBIAN/control" "Architecture: amd64"
assert_contains "$STAGE_DIR/DEBIAN/control" "Maintainer: asus-linux-mint <andreas-glaser@users.noreply.github.com>"
assert_contains "$STAGE_DIR/DEBIAN/control" " asusctl release 6.5.0."
for script in preinst postinst prerm postrm; do
    [[ -x "$STAGE_DIR/DEBIAN/$script" ]] || fail "$script must be executable"
    sh -n "$STAGE_DIR/DEBIAN/$script" || fail "$script has invalid shell syntax"
done
assert_contains "$STAGE_DIR/DEBIAN/preinst" "rog-control-center.desktop"
if grep -Fq '/usr/local/bin' "$STAGE_DIR/DEBIAN/preinst"; then
    fail "preinst must not delete out-of-scope /usr/local files"
fi
assert_contains "$STAGE_DIR/DEBIAN/postinst" "install -d -m 0755 /etc/asusd"
assert_contains "$STAGE_DIR/DEBIAN/postinst" "systemctl enable asus-shutdown.service"
assert_contains "$STAGE_DIR/DEBIAN/postinst" "systemctl restart asusd.service"
assert_contains "$STAGE_DIR/DEBIAN/postinst" "systemctl restart asus-shutdown.service"
assert_contains "$STAGE_DIR/DEBIAN/prerm" "systemctl stop asus-shutdown.service"
assert_contains "$STAGE_DIR/DEBIAN/prerm" "systemctl disable asus-shutdown.service"

deb_path=$(build_deb "6.5.0-1")
[[ "$deb_path" == "$CACHE_DIR/asusctl-ogc_6.5.0-1_amd64.deb" ]] \
    || fail "build_deb returned the wrong path: $deb_path"
assert_file "$deb_path"
assert_contains "$MOCK_DPKG_DEB_LOG" "--root-owner-group"

: > "$MOCK_APT_LOG"
install_deb "$deb_path"
assert_contains "$MOCK_APT_LOG" "install -y --reinstall $deb_path"

cat > "$MOCK_BIN/dpkg-deb" <<'MOCK'
#!/bin/bash
out=""
for arg in "$@"; do
    out="$arg"
done
printf 'partial archive\n' > "$out"
exit 1
MOCK
chmod +x "$MOCK_BIN/dpkg-deb"
rc=0
build_deb "6.5.0-1" >/dev/null 2>&1 || rc=$?
[[ $rc -ne 0 ]] || fail "a failed dpkg-deb build must fail the installer"
assert_no_file "$deb_path"

cat > "$MOCK_BIN/pgrep" <<'MOCK'
#!/bin/bash
echo "12345"
MOCK
chmod +x "$MOCK_BIN/pgrep"
readlink() {
    printf '/usr/bin/rog-control-center (deleted)\n'
}
warning=$(warn_stale_gui "6.5.0")
[[ "$warning" == *"still running the previous binary"* ]] \
    || fail "warn_stale_gui did not report the deleted binary"
[[ "$warning" == *"Quit and relaunch it to use 6.5.0"* ]] \
    || fail "warn_stale_gui did not report the target version"
unset -f readlink
cleanup_stage

# Validate the generated control data and archive with real dpkg tools when
# available. This writes only inside TEST_ROOT and never installs the package.
PATH="$ORIGINAL_PATH"
if command -v dpkg-deb >/dev/null 2>&1 && command -v dpkg >/dev/null 2>&1; then
    STAGE_DIR="$TEST_ROOT/real-stage"
    CACHE_DIR="$TEST_ROOT/real-cache"
    mkdir -p "$STAGE_DIR/usr/share/asusctl"
    printf 'MIT\n' > "$STAGE_DIR/usr/share/asusctl/LICENSE"
    write_package_metadata "6.5.0-1" "6.5.0"
    real_deb=$(build_deb "6.5.0-1")
    [[ $(dpkg-deb -f "$real_deb" Package) == "asusctl-ogc" ]] \
        || fail "real dpkg-deb read the wrong package name"
    [[ $(dpkg-deb -f "$real_deb" Version) == "6.5.0-1" ]] \
        || fail "real dpkg-deb read the wrong package version"
    for script in preinst postinst prerm postrm; do
        dpkg-deb --ctrl-tarfile "$real_deb" | tar -xOf - "./$script" | sh -n \
            || fail "archived $script has invalid shell syntax"
    done
    cleanup_stage
else
    echo "SKIP: real dpkg tools are unavailable"
fi

echo "dpkg library unit tests passed."
