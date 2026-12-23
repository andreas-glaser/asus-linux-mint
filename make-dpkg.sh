#!/bin/bash
# make-dpkg.sh - Shared .deb packaging logic for asusctl-ogc
#
# This is a Bash library, not a standalone script. It must be sourced by a
# caller that provides the following variables and functions:
#
# Required variables (must be set before sourcing):
#   PKG_NAME        - package name (for example, asusctl-ogc)
#   CACHE_DIR       - directory for the built .deb
#   SRC_DIR         - asusctl source checkout directory
#   INSTALL_ROG_GUI - 1 to include the GUI, 0 to skip it
#   UPSTREAM_URL    - homepage URL for the control file
#
# Required functions (must be defined by the caller):
#   print_status, print_error, print_warning, print_success
#
# Output variables (set by functions in this library):
#   STAGE_DIR - set by stage_install(), cleaned up by the caller's trap

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    echo "make-dpkg.sh is a library and must be sourced, not executed." >&2
    exit 1
fi

# Stage the build into a DESTDIR tree using upstream's own install rules, so the
# file list follows upstream instead of drifting from it. asusd-user is
# deliberately excluded: this project stopped shipping it in 27.0.0.
stage_install() {
    STAGE_DIR="$(mktemp -d -t asusctl-stage-XXXXXX)"
    # install-data-asusd resolves DESTDIR with realpath, so it must exist first.
    # mktemp creates the directory 0700; the package root must be 0755.
    chmod 0755 "$STAGE_DIR"

    print_status "Staging files into a temporary package root..."

    local targets=(install-asusd install-asus-shutdown install-asusctl)
    local binaries=(asusctl asusd asus-shutdown)
    local make_args=()
    local binary
    if [[ "$INSTALL_ROG_GUI" == "1" ]]; then
        targets+=(install-rog_gui install-data-rog_gui)
        binaries+=(rog-control-center)
    fi
    targets+=(install-data-asusd)

    for binary in "${binaries[@]}"; do
        if [[ ! -x "$SRC_DIR/target/release/$binary" ]]; then
            print_error "Expected built binary is missing: $SRC_DIR/target/release/$binary"
            return 1
        fi
        make_args+=(--old-file="target/release/$binary")
    done

    # Individual targets rather than the aggregate install target, which always
    # pulls in asusd-user and the GUI. --old-file prevents upstream prerequisites
    # from triggering an unfiltered cargo build with ambient toolchain/features.
    env -u MAKEFLAGS -u MAKEFILES -u DEBUG -u X11 -u STRIP_BINARIES -u VENDORED -u FROZEN \
        make -C "$SRC_DIR" "${make_args[@]}" "${targets[@]}" DESTDIR="$STAGE_DIR" prefix=/usr

    install -D -m 0644 "$SRC_DIR/LICENSE" "$STAGE_DIR/usr/share/asusctl/LICENSE"
}

# Resolve shared library dependencies from the built binaries. Falls back to a
# conservative list if dpkg-shlibdeps is unavailable or unhappy.
resolve_depends() {
    local fallback="libc6, libgcc-s1, libudev1, libdbus-1-3, libssl3 | libssl3t64"
    local shlibdeps_dir binaries depends

    if ! command -v dpkg-shlibdeps &> /dev/null; then
        printf '%s\n' "$fallback"
        return
    fi

    mapfile -t binaries < <(find "$STAGE_DIR/usr/bin" -type f 2>/dev/null)
    if [[ ${#binaries[@]} -eq 0 ]]; then
        printf '%s\n' "$fallback"
        return
    fi

    # dpkg-shlibdeps insists on being run from a tree containing debian/control.
    # Keep its temporary tree inside STAGE_DIR so the caller's EXIT trap also
    # cleans it up when setup or dependency resolution fails.
    shlibdeps_dir="$STAGE_DIR/.shlibdeps"
    mkdir -p "$shlibdeps_dir/debian"
    cat > "$shlibdeps_dir/debian/control" <<EOF
Source: $PKG_NAME
Package: $PKG_NAME
Architecture: any
EOF

    # Always remove the temporary directory, including when dpkg-shlibdeps fails.
    if depends=$(cd "$shlibdeps_dir" && dpkg-shlibdeps -O --ignore-missing-info "${binaries[@]}" 2>/dev/null \
        | sed -n 's/^shlibs:Depends=//p'); then
        :
    else
        depends=""
    fi
    rm -rf -- "$shlibdeps_dir"

    if [[ -n "$depends" ]]; then
        printf '%s\n' "$depends"
    else
        printf '%s\n' "$fallback"
    fi
}

# Write DEBIAN/ control and maintainer scripts into the staged tree. The first
# argument is the full Debian version, including its packaging revision.
write_package_metadata() {
    local version="$1"
    local upstream_version="${2:-$version}"
    local arch depends installed_size debian_dir

    arch="$(dpkg --print-architecture)"
    depends="$(resolve_depends)"
    installed_size="$(du -ks "$STAGE_DIR" | cut -f1)"
    debian_dir="$STAGE_DIR/DEBIAN"
    mkdir -p "$debian_dir"

    cat > "$debian_dir/control" <<EOF
Package: $PKG_NAME
Version: $version
Architecture: $arch
Maintainer: asus-linux-mint <andreas-glaser@users.noreply.github.com>
Installed-Size: $installed_size
Depends: $depends
Section: utils
Priority: optional
Homepage: $UPSTREAM_URL
Provides: asusctl
Conflicts: asusctl
Replaces: asusctl
Description: Laptop feature control for ASUS ROG and TUF laptops
 asusctl, asusd and rog-control-center built from the OpenGamingCollective
 asusctl release $upstream_version.
 .
 This package was built locally from source; it is not an official Debian or
 upstream package.
EOF

    # /etc/asusd is deliberately not shipped in the package: it holds user fan
    # curves, profiles and LED settings, and must survive upgrade and removal.
    cat > "$debian_dir/preinst" <<'EOF'
#!/bin/sh
set -e

# On first install, clear files left by older installers that this package does
# not ship. Paths the package owns are replaced and tracked by dpkg.
if [ "$1" = "install" ] && [ -z "$2" ]; then
    rm -f /usr/share/applications/rog-control-center.desktop
fi

exit 0
EOF

    cat > "$debian_dir/postinst" <<'EOF'
#!/bin/sh
set -e

if [ "$1" = "configure" ]; then
    # asusd.service uses ProtectSystem=strict with ReadWritePaths=/etc/asusd/.
    # systemd refuses to start the unit (exit 226/NAMESPACE) if it is missing.
    install -d -m 0755 /etc/asusd

    systemctl daemon-reload || true
    udevadm control --reload-rules || true
    gtk-update-icon-cache /usr/share/icons/hicolor/ 2>/dev/null || true

    # asusd.service is static and D-Bus activated. asus-shutdown.service must be
    # enabled explicitly, including when a previous removal disabled it.
    systemctl enable asus-shutdown.service || true

    # Match the plain installer's upgrade policy: never leave a running process
    # on the previous binary. The installer verifies both services afterwards.
    systemctl restart asusd.service || true
    systemctl restart asus-shutdown.service || true
fi

exit 0
EOF

    cat > "$debian_dir/prerm" <<'EOF'
#!/bin/sh
set -e

if [ "$1" = "remove" ]; then
    systemctl stop asusd.service || true
    systemctl stop asus-shutdown.service || true
    systemctl disable asus-shutdown.service || true
fi

exit 0
EOF

    cat > "$debian_dir/postrm" <<'EOF'
#!/bin/sh
set -e

if [ "$1" = "remove" ] || [ "$1" = "purge" ]; then
    systemctl daemon-reload || true
    udevadm control --reload-rules || true
fi

exit 0
EOF

    chmod 0755 "$debian_dir/preinst" "$debian_dir/postinst" \
        "$debian_dir/prerm" "$debian_dir/postrm"
}

# Build the .deb into the cache directory and echo its path. --root-owner-group
# lets an unprivileged user create a root-owned archive without sudo.
build_deb() {
    local version="$1"
    local arch deb_path

    arch="$(dpkg --print-architecture)"
    deb_path="$CACHE_DIR/${PKG_NAME}_${version}_${arch}.deb"

    install -d -m 0755 "$CACHE_DIR"
    print_status "Building package ${PKG_NAME}_${version}_${arch}.deb..." >&2
    if ! dpkg-deb --build --root-owner-group "$STAGE_DIR" "$deb_path" >&2; then
        rm -f -- "$deb_path"
        return 1
    fi

    printf '%s\n' "$deb_path"
}

install_deb() {
    local deb_path="$1"

    print_status "Installing $(basename "$deb_path")..."
    sudo apt-get install -y --reinstall "$deb_path"
}

# A GUI that was already running keeps executing the replaced binary: Linux
# holds the old inode open, and /proc/PID/exe then reads "... (deleted)".
warn_stale_gui() {
    local version="$1"
    local pids p

    mapfile -t pids < <(pgrep -f '[r]og-control-center' 2>/dev/null || true)
    [[ ${#pids[@]} -gt 0 ]] || return 0

    for p in "${pids[@]}"; do
        if [[ "$(readlink "/proc/$p/exe" 2>/dev/null)" == *"(deleted)"* ]]; then
            print_warning "rog-control-center (PID $p) is still running the previous binary."
            print_warning "Quit and relaunch it to use $version."
            return 0
        fi
    done
}
