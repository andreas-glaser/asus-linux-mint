#!/bin/bash

# ASUS Linux Tools Installation Script for Linux Mint 22.3/27 and Ubuntu 24.04/26.04
# Version: 27.0.0
#
# This script installs a tested asusctl release for ASUS laptops.
# supergfxctl is available only as an explicit opt-in for specialised use cases.
# It will also configure the systemd services to start on boot.
#
# Requirements:
# - Linux Mint 22.3 or 27 (primary), or Ubuntu 24.04 or 26.04
# - Internet connection for downloading dependencies
# - Sudo privileges
# - ASUS ROG/TUF laptop with supported hardware
# 
# Usage (review before running because this script uses sudo):
#   curl --proto '=https' --tlsv1.2 -fLo install-asus-linux.sh \
#     https://github.com/andreas-glaser/asus-linux-mint/releases/latest/download/install-asus-linux.sh
#   less install-asus-linux.sh
#   chmod +x install-asus-linux.sh
#   ./install-asus-linux.sh
#   ./install-asus-linux.sh --dpkg
#
# --dpkg also needs make-dpkg.sh beside this script. Release assets include both.
# 
# To use a custom build directory:
#   ASUS_BUILD_DIR="/path/to/custom/dir" ./install-asus-linux.sh
# 
# For more information, visit: https://asus-linux.org/

set -euo pipefail

# Script configuration
SCRIPT_VERSION="27.0.0"
SUPPORTED_MINT_VERSIONS=("22.3" "27")
SUPPORTED_UBUNTU_VERSIONS=("24.04" "26.04")
PKG_NAME="asusctl-ogc"
# Bump when packaging changes without a new upstream asusctl release.
PKG_REVISION="1"

# Released installers download their lock from the main branch, so never change or
# remove a published lock in assets/. Add a new file for every update instead.
#
# Pinned upstream revisions. Keeping these immutable prevents an upstream branch
# change from silently becoming privileged code on user systems.
ASUSCTL_VERSION="6.5.0"
PKG_VERSION="${ASUSCTL_VERSION}-${PKG_REVISION}"
ASUSCTL_COMMIT="ec09e7629da3e4081d9c342e7f323e30158cccfd"
ASUSCTL_REPO="https://github.com/OpenGamingCollective/asusctl.git"
UPSTREAM_URL="https://github.com/OpenGamingCollective/asusctl"
# Upstream's own 6.5.0 lock has dependencies with RustSec advisories, so the
# project supplies the same lock with those dependencies updated.
ASUSCTL_LOCK_SHA256="7bbfd094e0acc4a35022ae51376e45e75c33093a178c155c02b56cd546df52c1"
ASUSCTL_LOCK_URL="https://raw.githubusercontent.com/andreas-glaser/asus-linux-mint/main/assets/asusctl-6.5.0-Cargo.lock"
SUPERGFXCTL_VERSION="5.2.7"
SUPERGFXCTL_COMMIT="a86383e1b2f32d4f87f8dd47f0d6b06690877c64"
SUPERGFXCTL_REPO="https://gitlab.com/asus-linux/supergfxctl.git"
SUPERGFXCTL_LOCK_SHA256="7e47716bc39e2923fd06bdf3df2d16d8492dc5e1cd7b8b7faa413b5dd034f7ff"
# Lock shipped up to 22.3.3; a rerun may still find it in the build directory.
SUPERGFXCTL_SUPERSEDED_LOCK_SHA256="88136ef5d9d64bc023ef6e4504b95c75e5bfb26c55a5fb0299f739a06c6e1ecd"
SUPERGFXCTL_LOCK_URL="https://raw.githubusercontent.com/andreas-glaser/asus-linux-mint/main/assets/supergfxctl-5.2.7-r2-Cargo.lock"

# Upstream kernel thresholds for specific components/features.
SUPERGFXCTL_MIN_KERNEL="6.1"
ASUS_ARMOURY_MIN_KERNEL="6.19"

# First systemd release that understands every directive in the asusctl units.
UNIT_HARDENING_MIN_SYSTEMD=258

# Keep build artifacts under the invoking account's registered home directory
# to constrain the scope of optional recursive cleanup.
ACCOUNT_HOME=$(getent passwd "$(id -u)" | cut -d: -f6)
BASE_DIR="${ASUS_BUILD_DIR:-$ACCOUNT_HOME/.local/src/asus-linux}"
CACHE_DIR="$BASE_DIR/packages"
SCRIPT_DIR=""
if ! SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P); then
    SCRIPT_DIR=""
fi

# Optional: install ROG Control Center GUI (build + desktop integration)
# Default: enabled for Linux Mint desktop users; set ASUS_INSTALL_ROG_GUI=0 to skip.
INSTALL_ROG_GUI="${ASUS_INSTALL_ROG_GUI:-1}"

# supergfxctl is no longer recommended as a general-purpose GPU switcher. It is
# retained as an opt-in for VFIO, eGPU, dGPU suspend, and monitoring use cases.
INSTALL_SUPERGFXCTL="${ASUS_INSTALL_SUPERGFXCTL:-0}"

# Firmware flashing is intentionally opt-in because it is independent of the
# ASUS utilities and may reboot devices or require AC power.
UPDATE_FIRMWARE="${ASUS_UPDATE_FIRMWARE:-0}"
RUST_TOOLCHAIN_BIN=""
DETECTED_DISTRIBUTION=""
STAGE_DIR=""
USE_DPKG=0

# Cleanup function for graceful error handling
cleanup() {
    local exit_code=$?
    if [[ -n "$STAGE_DIR" && -d "$STAGE_DIR" ]]; then
        rm -rf -- "$STAGE_DIR"
    fi
    if [ $exit_code -ne 0 ]; then
        print_error "Installation failed. You can try running the script again."
        print_error "Build directory: $BASE_DIR"
        print_error "Check logs above for specific error details."
    fi
    exit $exit_code
}

trap cleanup EXIT

# Function for colored output
print_status() {
    echo -e "\e[32m[INFO]\e[0m $1"
}

print_error() {
    echo -e "\e[31m[ERROR]\e[0m $1" >&2
}

print_warning() {
    echo -e "\e[33m[WARNING]\e[0m $1"
}

print_header() {
    echo -e "\e[1;34m"
    echo "========================================"
    echo "  ASUS Linux Tools Installation Script"
    echo "  Version $SCRIPT_VERSION"
    echo "========================================"
    echo -e "\e[0m"
}

validate_configuration() {
    local setting
    local canonical_base
    local canonical_home

    for setting in INSTALL_ROG_GUI INSTALL_SUPERGFXCTL UPDATE_FIRMWARE; do
        if [[ "${!setting}" != "0" && "${!setting}" != "1" ]]; then
            print_error "$setting must be either 0 or 1."
            return 1
        fi
    done

    if [[ "$BASE_DIR" != /* ]]; then
        print_error "ASUS_BUILD_DIR must be an absolute path."
        return 1
    fi

    if [ -L "$BASE_DIR" ]; then
        print_error "Refusing symlinked build directory: $BASE_DIR"
        return 1
    fi

    if [[ -z "$ACCOUNT_HOME" ]]; then
        print_error "Could not determine the invoking account's home directory."
        return 1
    fi
    canonical_home=$(realpath -m -- "$ACCOUNT_HOME")
    canonical_base=$(realpath -m -- "$BASE_DIR")
    if [[ "$canonical_base" != "$canonical_home"/* ]]; then
        print_error "ASUS_BUILD_DIR must remain below your account home: $canonical_home"
        return 1
    fi
}

has_packaged_install() {
    dpkg-query -W -f='${Status}' "$PKG_NAME" 2>/dev/null \
        | grep -Eq '^[a-z]+ ok (installed|unpacked|half-configured|half-installed|triggers-awaited|triggers-pending)$'
}

# Refuse unsafe or incomplete modes before dependencies, builds, or system
# changes. In particular, a plain install must never overwrite dpkg-owned files.
validate_install_mode() {
    local packaging_library="$SCRIPT_DIR/make-dpkg.sh"

    if [[ "$USE_DPKG" == "1" ]]; then
        if [[ ! -f "$packaging_library" || ! -r "$packaging_library" ]]; then
            print_error "--dpkg requires make-dpkg.sh beside this installer."
            print_error "Download both scripts from the same release, or run from a repository checkout."
            return 1
        fi
        if ! bash -n "$packaging_library"; then
            print_error "make-dpkg.sh has a syntax error; no installation changes were made."
            return 1
        fi
    elif has_packaged_install; then
        print_error "$PKG_NAME is installed and owns the ASUS files."
        print_error "Re-run with --dpkg to upgrade it, or remove it with 'sudo apt remove $PKG_NAME' first."
        return 1
    fi
    return 0
}

version_lt() {
    local left="$1"
    local right="$2"

    [[ "$left" != "$right" && "$(printf '%s\n%s\n' "$left" "$right" | sort -V | head -n 1)" == "$left" ]]
}

# Fetch one exact, pinned commit without trusting remotes configured in a
# pre-existing checkout. Refuse to overwrite local work or follow a source-dir
# symlink; both behaviours are safer than the previous unconditional hard reset.
prepare_source_checkout() {
    local name="$1"
    local repository="$2"
    local expected_commit="$3"
    local expected_lock_hash="$4"
    local superseded_lock_hash="${5:-}"
    local source_dir="$BASE_DIR/$name"
    local fetched_commit
    local lock_hash
    local lock_status
    local non_lock_status

    if [ -L "$source_dir" ]; then
        print_error "Refusing to use symlinked source directory: $source_dir"
        return 1
    fi

    if [ -e "$source_dir" ] && [ ! -d "$source_dir/.git" ]; then
        print_error "Source path exists but is not a Git checkout: $source_dir"
        return 1
    fi

    if [ ! -d "$source_dir/.git" ]; then
        mkdir -p "$source_dir"
        git -C "$source_dir" init --quiet
    else
        # Cargo.lock is the one file this installer deliberately supplies. A
        # rerun may therefore find that exact verified file in an otherwise
        # clean checkout; all other changes remain protected.
        non_lock_status=$(git -C "$source_dir" status --porcelain -- . ':(exclude)Cargo.lock')
        if [ -n "$non_lock_status" ]; then
            print_error "Refusing to overwrite local changes in $source_dir"
            print_error "Commit or remove those changes, then run the installer again."
            return 1
        fi

        lock_status=$(git -C "$source_dir" status --porcelain -- Cargo.lock)
        if [ -n "$lock_status" ] && [ -f "$source_dir/Cargo.lock" ]; then
            lock_hash=$(sha256sum "$source_dir/Cargo.lock" | awk '{print $1}')
            if [[ "$lock_hash" != "$expected_lock_hash" && "$lock_hash" != "$superseded_lock_hash" ]]; then
                print_error "Refusing to overwrite an unrecognized Cargo.lock in $source_dir"
                return 1
            fi
        fi
    fi

    print_status "Fetching pinned $name revision $expected_commit..."
    git -C "$source_dir" fetch --quiet --depth 1 "$repository" "$expected_commit"
    fetched_commit=$(git -C "$source_dir" rev-parse FETCH_HEAD)
    if [[ "$fetched_commit" != "$expected_commit" ]]; then
        print_error "Revision verification failed for $name."
        return 1
    fi

    git -c core.hooksPath=/dev/null -C "$source_dir" checkout --quiet --force --detach "$expected_commit"
    print_status "Verified $name revision $expected_commit."
}

install_verified_dependency_lock() {
    local component="$1"
    local filename="$2"
    local expected_hash="$3"
    local download_url="$4"
    local destination="$5"
    local bundled_lock="$SCRIPT_DIR/assets/$filename"
    local source_lock="$bundled_lock"
    local temporary_lock=""
    local actual_hash

    if [ ! -f "$bundled_lock" ]; then
        temporary_lock=$(mktemp)
        source_lock="$temporary_lock"
        print_status "Downloading the project-supplied $component dependency lock..."
        if ! curl --proto '=https' --tlsv1.2 --fail --silent --show-error --location \
            "$download_url" --output "$source_lock"; then
            rm -f "$temporary_lock"
            print_error "Failed to download the $component dependency lock."
            return 1
        fi
    fi

    actual_hash=$(sha256sum "$source_lock" | awk '{print $1}')
    if [[ "$actual_hash" != "$expected_hash" ]]; then
        [ -z "$temporary_lock" ] || rm -f "$temporary_lock"
        print_error "$component dependency-lock verification failed."
        return 1
    fi

    install -m 0644 "$source_lock" "$destination"
    [ -z "$temporary_lock" ] || rm -f "$temporary_lock"
    print_status "Verified $component dependency lock ($expected_hash)."
}

# asusctl's system units use PrivateBPF= and ProtectControlGroups=strict, which
# need systemd 258 and 257. Mint 22.3 and Ubuntu 24.04 ship systemd 255, which
# ignores both lines, so drop the first and use the closest supported value for
# the second. Newer releases get the upstream unit unchanged.
prepare_supported_systemd_unit() {
    local source_unit="$1"
    local destination_unit="$2"
    local systemd_version="$3"

    if [[ ! "$systemd_version" =~ ^[0-9]+$ ]]; then
        print_error "Could not determine the systemd version."
        return 1
    fi

    if (( systemd_version >= UNIT_HARDENING_MIN_SYSTEMD )); then
        cp -- "$source_unit" "$destination_unit"
        return 0
    fi

    sed \
        -e '/^PrivateBPF=/d' \
        -e 's/^ProtectControlGroups=strict$/ProtectControlGroups=true/' \
        "$source_unit" > "$destination_unit"

    if grep -Eq '^PrivateBPF=|^ProtectControlGroups=strict$' "$destination_unit"; then
        print_error "Failed to normalize systemd directives in $source_unit."
        return 1
    fi
}

read_release_value() {
    local key="$1"
    local release_file="$2"

    awk -F= -v wanted="$key" '
        $1 == wanted {
            value = substr($0, index($0, "=") + 1)
            if (value ~ /^".*"$/) {
                value = substr(value, 2, length(value) - 2)
            }
            print value
            exit
        }
    ' "$release_file"
}

is_listed() {
    local wanted="$1"
    local candidate
    shift

    for candidate in "$@"; do
        [[ "$candidate" != "$wanted" ]] || return 0
    done
    return 1
}

# Detect only the releases whose dependency and systemd paths this project
# explicitly validates. Parsing key/value files avoids executing their content.
detect_supported_distribution() {
    local mint_info_file="$1"
    local os_release_file="$2"
    local distribution_id
    local distribution_version
    local mint_edition

    if [ -f "$mint_info_file" ]; then
        distribution_version=$(read_release_value RELEASE "$mint_info_file")
        mint_edition=$(read_release_value EDITION "$mint_info_file")
        if ! is_listed "$distribution_version" "${SUPPORTED_MINT_VERSIONS[@]}"; then
            print_error "Linux Mint $distribution_version detected. Supported releases: ${SUPPORTED_MINT_VERSIONS[*]}."
            return 1
        fi
        DETECTED_DISTRIBUTION="Linux Mint $distribution_version $mint_edition"
        return 0
    fi

    if [ -f "$os_release_file" ]; then
        distribution_id=$(read_release_value ID "$os_release_file")
        distribution_version=$(read_release_value VERSION_ID "$os_release_file")
        if [[ "$distribution_id" == "ubuntu" ]] && is_listed "$distribution_version" "${SUPPORTED_UBUNTU_VERSIONS[@]}"; then
            DETECTED_DISTRIBUTION="Ubuntu $distribution_version"
            return 0
        fi
    fi

    print_error "Supported releases: Linux Mint ${SUPPORTED_MINT_VERSIONS[*]} and Ubuntu ${SUPPORTED_UBUNTU_VERSIONS[*]}."
    return 1
}

# asusd and power-profiles-daemon both write the platform profile. Desktops use
# power-profiles-daemon for their power mode switch, so leave the choice to the
# user instead of turning it off here.
warn_power_profile_conflict() {
    if systemctl is-active --quiet power-profiles-daemon.service 2>/dev/null; then
        print_warning "power-profiles-daemon is running. It and asusd can overwrite each other's power profile."
        print_warning "See 'Power profile keeps changing' in the README for the two ways to resolve this."
    fi
}

# Check if running on a supported system
check_system() {
    local kernel_version
    local product_name
    local system_vendor

    print_status "Checking system requirements..."

    # Check if script is run as root (which we don't want)
    if [ "$EUID" -eq 0 ]; then
        print_error "This script should not be run as root. Run as a regular user with sudo access."
        exit 1
    fi
    
    # Check for systemd
    if ! systemctl --version &> /dev/null; then
        print_error "This script requires systemd. Please install manually on non-systemd systems."
        exit 1
    fi
    
    if ! detect_supported_distribution /etc/linuxmint/info /etc/os-release; then
        exit 1
    fi
    print_status "Detected $DETECTED_DISTRIBUTION"

    if [ ! -r /sys/class/dmi/id/sys_vendor ]; then
        print_error "Could not verify the system vendor through DMI."
        return 1
    fi
    system_vendor=$(< /sys/class/dmi/id/sys_vendor)
    if [[ "$system_vendor" != *ASUS* && "$system_vendor" != *ASUSTeK* ]]; then
        print_error "Unsupported system vendor: $system_vendor"
        return 1
    fi
    product_name="unknown model"
    if [ -r /sys/class/dmi/id/product_name ]; then
        product_name=$(< /sys/class/dmi/id/product_name)
    fi
    print_status "Detected ASUS system: $product_name"
    
    # Check kernel version
    kernel_version=$(uname -r | cut -d. -f1,2)
    if [[ "$INSTALL_SUPERGFXCTL" == "1" ]] && version_lt "$kernel_version" "$SUPERGFXCTL_MIN_KERNEL"; then
        print_error "Optional supergfxctl requires Linux $SUPERGFXCTL_MIN_KERNEL or newer."
        return 1
    fi
    if version_lt "$kernel_version" "$ASUS_ARMOURY_MIN_KERNEL"; then
        if [[ "$DETECTED_DISTRIBUTION" == Linux\ Mint* ]]; then
            print_warning "asus-armoury TDP/PPT controls require Linux $ASUS_ARMOURY_MIN_KERNEL+; see Update Manager → View → Linux Kernels."
        else
            print_warning "asus-armoury TDP/PPT controls require Linux $ASUS_ARMOURY_MIN_KERNEL+; use Ubuntu's supported kernel updates in Software Updater."
        fi
    else
        print_status "Kernel $kernel_version meets the asus-armoury version requirement."
    fi

    # Conflicting switchers matter only for the optional supergfxctl daemon.
    if [[ "$INSTALL_SUPERGFXCTL" == "1" ]]; then
        local conflicting_packages=("optimus-manager" "suse-prime" "ubuntu-prime" "system76-power")
        local conflicts_found=false
        local pkg
        for pkg in "${conflicting_packages[@]}"; do
            if [[ "$(dpkg-query -W -f='${db:Status-Abbrev}' "$pkg" 2>/dev/null || true)" == ii* ]]; then
                print_warning "Conflicting package '$pkg' detected."
                conflicts_found=true
            fi
        done

        if [ "$conflicts_found" = true ]; then
            print_error "Remove conflicting GPU management software before installing supergfxctl."
            return 1
        fi
    fi

    warn_power_profile_conflict

    # Create build directory
    mkdir -p "$BASE_DIR"
    cd "$BASE_DIR"
    print_status "Using build directory: $BASE_DIR"
}

# Select and update the stable Rust toolchain. rustup itself is installed from
# the distribution's signed package repository in install_dependencies().
install_rust() {
    local rustup_executable
    local rustup_home
    local rustup_host

    if ! command -v rustup &> /dev/null; then
        print_error "rustup is unavailable after dependency installation."
        return 1
    fi

    print_status "Installing or updating the latest stable Rust toolchain..."
    rustup_home=$(rustup show home)
    rustup_host=$(rustup show | awk '/^Default host:/ { print $3; exit }')
    if [[ -z "$rustup_home" || -z "$rustup_host" ]]; then
        print_error "Could not determine rustup's toolchain location."
        return 1
    fi
    rustup_executable=$(readlink -f -- "$(command -v rustup)")
    if [[ "$rustup_executable" == "/usr/bin/rustup" ]]; then
        # Ubuntu's packaged proxies live in /usr/bin. Tell rustup that /usr is
        # their managed prefix so it does not incorrectly expect ~/.cargo/bin;
        # keep rustup itself managed and updated only by APT.
        CARGO_HOME=/usr rustup toolchain install stable --profile minimal --no-self-update
    else
        rustup toolchain install stable --profile minimal --no-self-update
    fi
    RUST_TOOLCHAIN_BIN="$rustup_home/toolchains/stable-$rustup_host/bin"
    if [[ ! -x "$RUST_TOOLCHAIN_BIN/cargo" || ! -x "$RUST_TOOLCHAIN_BIN/rustc" ]]; then
        print_error "The stable Rust toolchain was installed at an unexpected location."
        return 1
    fi
    "$RUST_TOOLCHAIN_BIN/cargo" --version >/dev/null
    print_status "Rust $("$RUST_TOOLCHAIN_BIN/rustc" --version) is ready."
}

cargo_stable() {
    PATH="$RUST_TOOLCHAIN_BIN:$PATH" "$RUST_TOOLCHAIN_BIN/cargo" "$@"
}

# Install build dependencies
install_dependencies() {
    print_status "Installing build dependencies..."
    sudo apt-get update
    
    # Install essential dependencies
    sudo apt-get install -y \
        git \
        build-essential \
        cmake \
        gettext \
        libclang-dev \
        libudev-dev \
        libdbus-1-dev \
        libsystemd-dev \
        libssl-dev \
        pkg-config \
        meson \
        ninja-build \
        curl

    if [[ "$USE_DPKG" == "1" ]]; then
        sudo apt-get install -y dpkg-dev
    fi

    # Bootstrap rustup from Ubuntu/Mint's authenticated APT repository. Avoid
    # replacing an existing rustup installation managed by the user.
    if ! command -v rustup &> /dev/null; then
        print_status "Installing the distribution-signed rustup package..."
        sudo apt-get install -y rustup
    fi

    # Optional dependencies for rog-control-center (GUI)
    if [[ "$INSTALL_ROG_GUI" == "1" ]]; then
        print_status "Installing optional GUI build dependencies (rog-control-center)..."
        sudo apt-get install -y \
            libfontconfig1-dev \
            libfreetype-dev \
            libexpat1-dev \
            libxkbcommon-dev \
            libx11-dev \
            libxcb-composite0-dev \
            libwayland-dev \
            libgbm-dev \
            libinput-dev \
            libseat-dev
    fi
        
    print_status "Build dependencies installed successfully."
}

# Update system firmware
update_firmware() {
    print_status "Updating system firmware..."
    print_warning "Firmware availability and results depend on hardware vendor support."
    
    # Check if fwupd is available
    if ! command -v fwupdmgr &> /dev/null; then
        print_status "Installing fwupd firmware update utility..."
        sudo apt-get install -y fwupd
    fi
    
    # Refresh firmware metadata and update firmware
    print_status "Refreshing firmware metadata..."
    if sudo fwupdmgr refresh --force; then
        print_status "✓ Firmware metadata refreshed successfully."
        
        print_status "Checking for firmware updates..."
        if sudo fwupdmgr update; then
            print_status "✓ Firmware updates completed successfully."
            print_warning "IMPORTANT: Some firmware updates may require a reboot to take effect."
        else
            print_warning "⚠ fwupdmgr did not complete an update successfully."
            print_warning "Review its output above; this can also mean that no supported update was available."
        fi
    else
        print_warning "⚠ Failed to refresh firmware metadata."
        print_warning "Continuing installation - firmware updates are recommended but not required."
    fi
    
    print_status "Firmware update step finished."
    print_status "Review fwupdmgr output above for the devices and changes actually applied."
}

# Releases up to 22.3.3 installed asusd-user. Upstream no longer develops it and
# its 6.5.0 build fails at startup, so clean it up when upgrading.
remove_legacy_user_daemon() {
    local binary="/usr/bin/asusd-user"
    local unit="/usr/lib/systemd/user/asusd-user.service"

    if [ ! -e "$binary" ] && [ ! -e "$unit" ]; then
        return 0
    fi

    print_status "Removing the discontinued asusd-user service from an earlier installation..."
    systemctl --user disable --now asusd-user.service 2>/dev/null || true
    sudo rm -f "$binary" "$unit"
    systemctl --user daemon-reload 2>/dev/null || true
}

# The GUI reads its translations from /usr/share/locale. Compile them from the
# pinned sources because cargo's build output path differs between versions.
install_gui_translations() {
    local source_dir="$1"
    local staging_dir="$2"
    local staged_root="${3:-}"
    local catalog
    local language

    for catalog in "$source_dir"/*/rog-control-center.po; do
        language=$(basename "$(dirname "$catalog")")
        # "en" is the empty extraction template.
        [[ "$language" != "en" ]] || continue
        mkdir -p "$staging_dir/$language"
        msgfmt -o "$staging_dir/$language/rog-control-center.mo" "$catalog"
        if [[ -n "$staged_root" ]]; then
            install -D -m 0644 "$staging_dir/$language/rog-control-center.mo" \
                "$staged_root/usr/share/locale/$language/LC_MESSAGES/rog-control-center.mo"
        else
            sudo install -D -m 0644 "$staging_dir/$language/rog-control-center.mo" \
                "/usr/share/locale/$language/LC_MESSAGES/rog-control-center.mo"
        fi
    done
}

# Fetch, verify, and build the pinned asusctl source without installing it.
build_asusctl() {
    print_status "Preparing asusctl $ASUSCTL_VERSION..."
    prepare_source_checkout "asusctl-$ASUSCTL_VERSION" "$ASUSCTL_REPO" "$ASUSCTL_COMMIT" "$ASUSCTL_LOCK_SHA256"
    install_verified_dependency_lock \
        "asusctl" \
        "asusctl-$ASUSCTL_VERSION-Cargo.lock" \
        "$ASUSCTL_LOCK_SHA256" \
        "$ASUSCTL_LOCK_URL" \
        "$BASE_DIR/asusctl-$ASUSCTL_VERSION/Cargo.lock"

    cd "$BASE_DIR/asusctl-$ASUSCTL_VERSION"
    if [[ "$INSTALL_ROG_GUI" != "1" ]]; then
        print_status "Skipping rog-control-center (GUI) because ASUS_INSTALL_ROG_GUI=0."
    fi

    print_status "Building asusctl (daemon + CLI) (this may take several minutes)..."
    cargo_stable build --release --locked -p asusctl -p asusd -p asus-shutdown
    if [[ "$INSTALL_ROG_GUI" == "1" ]]; then
        print_status "Building rog-control-center (GUI)..."
        # Linux Mint desktops commonly run X11; enable X11 backend to avoid runtime panics.
        cargo_stable build --release --locked -p rog-control-center --features "rog-control-center/x11"
    fi
}

# Install asusctl
install_asusctl() {
    local normalized_asusd_unit
    local normalized_shutdown_unit
    local normalized_unit_dir
    local systemd_version

    build_asusctl
    cd "$BASE_DIR/asusctl-$ASUSCTL_VERSION"

    print_status "Installing asusctl and asusd..."
    remove_legacy_user_daemon
    sudo install -D -m 0755 "./target/release/asusctl" "/usr/bin/asusctl"
    sudo install -D -m 0755 "./target/release/asusd" "/usr/bin/asusd"
    sudo install -D -m 0755 "./target/release/asus-shutdown" "/usr/bin/asus-shutdown"

    # Install system integration files (udev, dbus, systemd, data assets)
    sudo install -D -m 0644 "./data/asusd.rules" "/usr/lib/udev/rules.d/99-asusd.rules"
    sudo install -D -m 0644 "./data/asusd.conf" "/usr/share/dbus-1/system.d/asusd.conf"
    normalized_unit_dir="$BASE_DIR/asusctl-$ASUSCTL_VERSION/target/installer-units"
    mkdir -p "$normalized_unit_dir"
    systemd_version=$(systemctl --version | awk 'NR == 1 { print $2 }')
    normalized_asusd_unit="$normalized_unit_dir/asusd.service"
    normalized_shutdown_unit="$normalized_unit_dir/asus-shutdown.service"
    prepare_supported_systemd_unit "./data/asusd.service" "$normalized_asusd_unit" "$systemd_version"
    prepare_supported_systemd_unit "./data/asus-shutdown.service" "$normalized_shutdown_unit" "$systemd_version"
    sudo install -D -m 0644 "$normalized_asusd_unit" "/usr/lib/systemd/system/asusd.service"
    sudo install -D -m 0644 "$normalized_shutdown_unit" "/usr/lib/systemd/system/asus-shutdown.service"
    sudo install -D -m 0644 "./rog-aura/data/aura_support.ron" "/usr/share/asusd/aura_support.ron"

    if [ -d "./rog-anime/data/anime" ]; then
        sudo mkdir -p "/usr/share/asusd"
        sudo cp -a "./rog-anime/data/anime" "/usr/share/asusd/"
        sudo chown -R root:root "/usr/share/asusd/anime"
        sudo find "/usr/share/asusd/anime" -type d -exec chmod 0755 {} +
        sudo find "/usr/share/asusd/anime" -type f -exec chmod 0644 {} +
    else
        print_warning "Anime data directory not found; continuing without it."
    fi

    # Optional: install ROG Control Center desktop integration
    if [[ "$INSTALL_ROG_GUI" == "1" ]]; then
        sudo install -D -m 0755 "./target/release/rog-control-center" "/usr/bin/rog-control-center"
        sudo install -D -m 0644 "./rog-control-center/data/org.opengamingcollective.rog-control-center.desktop" "/usr/share/applications/org.opengamingcollective.rog-control-center.desktop"
        sudo install -D -m 0644 "./rog-control-center/data/rog-control-center.png" "/usr/share/icons/hicolor/512x512/apps/rog-control-center.png"
        sudo install -D -m 0644 "./rog-control-center/data/org.opengamingcollective.rog-control-center.metainfo.xml" "/usr/share/metainfo/org.opengamingcollective.rog-control-center.metainfo.xml"

        install_gui_translations "./rog-control-center/translations" \
            "$BASE_DIR/asusctl-$ASUSCTL_VERSION/target/installer-translations"

        if [ -d "./rog-aura/data/layouts" ]; then
            sudo mkdir -p "/usr/share/rog-gui/layouts"
            sudo cp -a "./rog-aura/data/layouts/." "/usr/share/rog-gui/layouts/"
            sudo chown -R root:root "/usr/share/rog-gui/layouts"
            sudo find "/usr/share/rog-gui/layouts" -type d -exec chmod 0755 {} +
            sudo find "/usr/share/rog-gui/layouts" -type f -exec chmod 0644 {} +
        fi

        sudo install -D -m 0644 "./data/icons/asus_notif_yellow.png" "/usr/share/icons/hicolor/512x512/apps/asus_notif_yellow.png"
        sudo install -D -m 0644 "./data/icons/asus_notif_green.png" "/usr/share/icons/hicolor/512x512/apps/asus_notif_green.png"
        sudo install -D -m 0644 "./data/icons/asus_notif_blue.png" "/usr/share/icons/hicolor/512x512/apps/asus_notif_blue.png"
        sudo install -D -m 0644 "./data/icons/asus_notif_red.png" "/usr/share/icons/hicolor/512x512/apps/asus_notif_red.png"
        sudo install -D -m 0644 "./data/icons/asus_notif_orange.png" "/usr/share/icons/hicolor/512x512/apps/asus_notif_orange.png"
        sudo install -D -m 0644 "./data/icons/asus_notif_white.png" "/usr/share/icons/hicolor/512x512/apps/asus_notif_white.png"

        sudo install -D -m 0644 "./data/icons/scalable/gpu-compute.svg" "/usr/share/icons/hicolor/scalable/status/gpu-compute.svg"
        sudo install -D -m 0644 "./data/icons/scalable/gpu-hybrid.svg" "/usr/share/icons/hicolor/scalable/status/gpu-hybrid.svg"
        sudo install -D -m 0644 "./data/icons/scalable/gpu-integrated.svg" "/usr/share/icons/hicolor/scalable/status/gpu-integrated.svg"
        sudo install -D -m 0644 "./data/icons/scalable/gpu-nvidia.svg" "/usr/share/icons/hicolor/scalable/status/gpu-nvidia.svg"
        sudo install -D -m 0644 "./data/icons/scalable/gpu-vfio.svg" "/usr/share/icons/hicolor/scalable/status/gpu-vfio.svg"
        sudo install -D -m 0644 "./data/icons/scalable/notification-reboot.svg" "/usr/share/icons/hicolor/scalable/status/notification-reboot.svg"
    fi

    # Reload daemons to recognize new service and rules
    sudo systemctl daemon-reload
    sudo udevadm control --reload-rules 2>/dev/null || true
    cd "$BASE_DIR"
    
    print_status "asusctl installed successfully."
}

# Build the same pinned source as the plain installer, then package and install
# it so dpkg owns the files. The staging area is removed by the EXIT trap.
install_asusctl_dpkg() {
    local systemd_version normalized_unit unit deb_path

    build_asusctl
    cd "$BASE_DIR/asusctl-$ASUSCTL_VERSION"

    SRC_DIR="$PWD"
    # shellcheck source=make-dpkg.sh
    source "$SCRIPT_DIR/make-dpkg.sh"

    stage_install

    # Normalize the staged copies, not the pinned source checkout, so a rerun
    # does not mistake our own unit fixes for local source modifications.
    systemd_version=$(systemctl --version | awk 'NR == 1 { print $2 }')
    for unit in asusd.service asus-shutdown.service; do
        normalized_unit="$STAGE_DIR/usr/lib/systemd/system/$unit.normalized"
        prepare_supported_systemd_unit \
            "$STAGE_DIR/usr/lib/systemd/system/$unit" \
            "$normalized_unit" "$systemd_version"
        mv -- "$normalized_unit" "$STAGE_DIR/usr/lib/systemd/system/$unit"
    done

    if [[ "$INSTALL_ROG_GUI" == "1" ]]; then
        # Upstream may also stage cargo-built catalogs. Use the plain installer's
        # msgfmt path so both modes ship the same verified translations.
        install_gui_translations "./rog-control-center/translations" \
            "$BASE_DIR/asusctl-$ASUSCTL_VERSION/target/installer-translations" \
            "$STAGE_DIR"
    fi

    write_package_metadata "$PKG_VERSION" "$ASUSCTL_VERSION"
    deb_path="$(build_deb "$PKG_VERSION")"
    remove_legacy_user_daemon
    install_deb "$deb_path"
    warn_stale_gui "$ASUSCTL_VERSION"

    cd "$BASE_DIR"
    print_status "asusctl $PKG_VERSION installed successfully (managed by apt)."
}

# Install supergfxctl
install_supergfxctl() {
    print_warning "Installing optional supergfxctl for a specialised GPU workflow."
    prepare_source_checkout "supergfxctl-$SUPERGFXCTL_VERSION" "$SUPERGFXCTL_REPO" "$SUPERGFXCTL_COMMIT" \
        "$SUPERGFXCTL_LOCK_SHA256" "$SUPERGFXCTL_SUPERSEDED_LOCK_SHA256"
    install_verified_dependency_lock \
        "supergfxctl" \
        "${SUPERGFXCTL_LOCK_URL##*/}" \
        "$SUPERGFXCTL_LOCK_SHA256" \
        "$SUPERGFXCTL_LOCK_URL" \
        "$BASE_DIR/supergfxctl-$SUPERGFXCTL_VERSION/Cargo.lock"

    # Build against the project-supplied, hash-verified dependency lock.
    cd "$BASE_DIR/supergfxctl-$SUPERGFXCTL_VERSION"
    print_status "Building supergfxctl (this may take several minutes)..."
    cargo_stable build --release --locked --features "daemon cli"
    print_status "Installing supergfxctl..."
    sudo install -D -m 0755 "./target/release/supergfxctl" "/usr/bin/supergfxctl"
    sudo install -D -m 0755 "./target/release/supergfxd" "/usr/bin/supergfxd"
    sudo install -D -m 0644 "./data/supergfxd.service" "/usr/lib/systemd/system/supergfxd.service"
    sudo install -D -m 0644 "./data/supergfxd.preset" "/usr/lib/systemd/system-preset/supergfxd.preset"
    sudo install -D -m 0644 "./data/org.supergfxctl.Daemon.conf" "/usr/share/dbus-1/system.d/org.supergfxctl.Daemon.conf"
    sudo install -D -m 0644 "./data/90-nvidia-screen-G05.conf" "/usr/share/X11/xorg.conf.d/90-nvidia-screen-G05.conf"
    sudo install -D -m 0644 "./data/90-supergfxd-nvidia-pm.rules" "/usr/lib/udev/rules.d/90-supergfxd-nvidia-pm.rules"
    
    # Reload systemd to recognize new service files
    sudo systemctl daemon-reload
    cd "$BASE_DIR"
    
    print_status "supergfxctl installed successfully."
}

# Check services, starting them directly only for unmanaged installs.
configure_services() {
    print_status "Checking systemd services..."

    # asusd is a static D-Bus unit. Plain installs restart it explicitly so the
    # running process cannot remain on the previous binary. Package postinst owns
    # service startup in --dpkg mode.
    if [ ! -f "/usr/lib/systemd/system/asusd.service" ]; then
        print_error "asusd.service not found. Installation may have failed."
        print_error "Expected unit file at /usr/lib/systemd/system/asusd.service."
        return 1
    fi
    if [[ "$USE_DPKG" == "1" ]]; then
        print_status "asusd.service is managed by the package's postinst."
    else
        sudo systemctl restart asusd.service
        print_status "asusd.service started with the newly installed binary."
    fi

    # asus-shutdown applies queued GPU firmware settings safely during shutdown.
    if [ ! -f "/usr/lib/systemd/system/asus-shutdown.service" ]; then
        print_error "asus-shutdown.service not found. GPU mode changes cannot be applied safely."
        return 1
    fi
    if [[ "$USE_DPKG" == "1" ]]; then
        print_status "asus-shutdown.service is managed by the package's postinst."
    else
        sudo systemctl enable asus-shutdown.service
        sudo systemctl restart asus-shutdown.service
        print_status "asus-shutdown.service enabled and started with the newly installed binary."
    fi
    
    if [[ "$INSTALL_SUPERGFXCTL" == "1" ]]; then
        # Enable and start the optional supergfxd service (system-level).
        if [ ! -f "/usr/lib/systemd/system/supergfxd.service" ]; then
            print_error "supergfxd.service not found. Installation may have failed."
            return 1
        fi
        sudo systemctl enable supergfxd.service
        sudo systemctl restart supergfxd.service
        print_status "supergfxd.service enabled and started with the newly installed binary."
    elif command -v supergfxctl &> /dev/null; then
        print_warning "Existing supergfxctl installation detected and left unchanged."
        print_warning "It is no longer installed by default; use ASUS_INSTALL_SUPERGFXCTL=1 to manage it here."
    fi
    
    # Mint users invoking this installer already have an administrative group
    # accepted by supergfxctl's D-Bus policy (normally sudo or adm). Do not add
    # broader group memberships automatically.
    if [[ "$INSTALL_SUPERGFXCTL" == "1" ]]; then
        if grep -Eq '^(adm|sudo|users|wheel)$' <<< "$(id -nG | tr ' ' '\n')"; then
            print_status "Existing group membership permits supergfxctl D-Bus access."
        else
            print_warning "Your groups do not match supergfxctl's D-Bus policy (adm, sudo, users, or wheel)."
            print_warning "Review the policy and grant the narrowest appropriate existing group manually."
        fi
    fi
}

# Verify installation
verify_installation() {
    print_status "Verifying installation..."
    local success=true
    local info_output
    local version
    
    # Check if binaries are accessible
    if command -v asusctl &> /dev/null; then
        info_output=$(asusctl info 2>&1 || true)
        if grep -Fq "Software version: $ASUSCTL_VERSION" <<< "$info_output"; then
            print_status "✓ asusctl: $ASUSCTL_VERSION"
        else
            print_error "✗ asusctl did not report the expected version $ASUSCTL_VERSION."
            [ -z "$info_output" ] || print_warning "$info_output"
            success=false
        fi
    else
        print_error "✗ asusctl command not found in PATH."
        success=false
    fi
    
    if [[ "$INSTALL_SUPERGFXCTL" == "1" ]]; then
        if command -v supergfxctl &> /dev/null; then
            version=$(supergfxctl --version 2>/dev/null || true)
            if [[ "$version" == "$SUPERGFXCTL_VERSION" ]]; then
                print_status "✓ supergfxctl: $version"
            else
                print_error "✗ supergfxctl did not report the expected version $SUPERGFXCTL_VERSION."
                success=false
            fi
        else
            print_error "✗ supergfxctl command not found in PATH."
            success=false
        fi
    fi
    
    # Check service status
    if sudo systemctl is-active --quiet asusd.service; then
        print_status "✓ asusd.service is running."
    else
        print_warning "⚠ asusd.service is not running. Check: sudo systemctl status asusd.service"
        success=false
    fi
    
    if [[ "$INSTALL_SUPERGFXCTL" == "1" ]]; then
        if sudo systemctl is-active --quiet supergfxd.service; then
            print_status "✓ supergfxd.service is running."
        else
            print_warning "⚠ supergfxd.service is not running. Check: sudo systemctl status supergfxd.service"
            success=false
        fi
    fi

    if sudo systemctl is-active --quiet asus-shutdown.service; then
        print_status "✓ asus-shutdown.service is running."
    else
        print_warning "⚠ asus-shutdown.service is not running."
        success=false
    fi
    
    # Return 0 for success, 1 for failure
    if [ "$success" = "true" ]; then
        return 0
    else
        return 1
    fi
}

# Show status and usage information
show_status() {
    print_status "Installation completed! Here's the current status:"
    
    echo
    echo "=== ASUSCTL STATUS ==="
    if command -v asusctl &> /dev/null; then
        asusctl info --show-supported 2>/dev/null || print_warning "Could not query supported ASUS controls. Service may still be starting."
    fi
    
    if [[ "$INSTALL_SUPERGFXCTL" == "1" ]]; then
        echo
        echo "=== SUPERGFXCTL STATUS ==="
        supergfxctl --status 2>/dev/null || print_warning "Could not get supergfxctl status. Service may still be starting."
    fi
    
    echo
    echo "=== USAGE INFORMATION ==="
    echo "• Use 'asusctl --help' for ASUS laptop control options"
    echo "• GPU modes: use the ROG Control Center; changes are applied safely at shutdown"
    echo "• Check service logs: 'sudo journalctl -u asusd.service -u asus-shutdown.service'"
    if [[ "$INSTALL_SUPERGFXCTL" == "1" ]]; then
        echo "• Use 'supergfxctl --help' for specialised VFIO, eGPU, and dGPU controls"
    fi
    if [[ "$INSTALL_ROG_GUI" == "1" ]]; then
        echo "• GUI application: Launch 'rog-control-center' from your application menu"
    else
        echo "• GUI application: Re-run installer with ASUS_INSTALL_ROG_GUI=1 to install 'rog-control-center'"
    fi
    if [[ "$USE_DPKG" == "1" ]]; then
        echo "• Installed package: dpkg-query -W $PKG_NAME"
        echo "• Remove the package with: sudo apt remove $PKG_NAME"
    fi
    echo "• Builds use rustup's stable toolchain without changing your existing default toolchain"
    echo "• Fan curve control depends on laptop model/firmware; inspect 'asusctl info --show-supported'."
    echo
    print_warning "Some GPU mode changes require a reboot to take effect."
    
    echo
    echo "=== NEXT STEPS ==="
    echo "1. Reboot to ensure all changes take effect"
    echo "2. Check ASUS controls with: asusctl info --show-supported"
    if [[ "$INSTALL_ROG_GUI" == "1" ]]; then
        echo "3. Launch 'ROG Control Center' from your application menu"
    else
        echo "3. (Optional) Re-run with ASUS_INSTALL_ROG_GUI=1 to install the GUI"
    fi
}

usage() {
    echo "Usage: $(basename "$0") [--dpkg]"
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dpkg)
                USE_DPKG=1
                shift
                ;;
            --help|-h)
                usage
                exit 0
                ;;
            *)
                print_error "Unknown option: $1"
                usage >&2
                trap - EXIT
                exit 2
                ;;
        esac
    done
}

# Main installation flow
main() {
    parse_args "$@"
    print_header
    print_status "Starting ASUS Linux tools installation..."
    print_status "Script version: $SCRIPT_VERSION"
    if [[ "$USE_DPKG" == "1" ]]; then
        print_status "Mode: .deb packaging (apt-managed), package version $PKG_VERSION"
    fi
    echo

    validate_configuration
    validate_install_mode
    check_system
    install_dependencies
    install_rust
    if [[ "$UPDATE_FIRMWARE" == "1" ]]; then
        update_firmware
    else
        print_status "Skipping firmware updates (set ASUS_UPDATE_FIRMWARE=1 to enable)."
    fi
    if [[ "$USE_DPKG" == "1" ]]; then
        install_asusctl_dpkg
    else
        install_asusctl
    fi
    if [[ "$INSTALL_SUPERGFXCTL" == "1" ]]; then
        install_supergfxctl
    fi
    configure_services
    
    if verify_installation; then
        show_status
        echo
        print_status "✅ Installation completed successfully!"
        print_status "Build directory preserved at: $BASE_DIR"
    else
        print_error "❌ Installation completed with some issues. Please check the output above."
        return 1
    fi
}

# Run main only when executed, not when sourced by validation tests.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
