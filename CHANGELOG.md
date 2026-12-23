# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project follows Linux Mint release versioning with patch numbers.

## [Unreleased]

### Added
- Installer: add optional `--dpkg` mode, building the pinned asusctl release as `asusctl-ogc` with a Debian package revision so dpkg tracks the installed files.
- Uninstaller: detect `asusctl-ogc` and remove it through apt before cleaning legacy and optional files.

### Fixed
- Installer: check for `make-dpkg.sh` before dependencies or builds, and refuse plain installation over an apt-managed install.
- Packaging: exclude the discontinued `asusd-user`, include compiled GUI translations, normalize staged systemd units, and stop `asus-shutdown` cleanly on package removal.

## [27.0.0] - 2026-12-23

**Not yet tested on a laptop.** This release builds, installs, and uninstalls cleanly in Ubuntu 24.04 and 26.04 containers, but the ASUS services have not been run on real hardware with asusctl 6.5.0 or Linux Mint 27. Linux Mint 22.3 users who prefer the hardware-tested version can stay on 22.3.3. Please report your laptop model and result in issue #15.

### Added
- Support Linux Mint 27 and its Ubuntu 26.04 base alongside Linux Mint 22.3 and Ubuntu 24.04.
- Installer: install the ROG Control Center translations, and remove them on uninstall.
- Installer: warn when `power-profiles-daemon` is running, with both ways to resolve the conflict described in the README.
- CI: build the pinned asusctl release on Ubuntu 24.04 and 26.04 with the installer's own steps.

### Changed
- Update asusctl to stable release 6.5.0 (`ec09e762`).
- README: download the scripts from the latest release instead of the `main` branch. Releases now include both scripts and their checksums.
- Installer: install `gettext`, which asusctl needs to build since 6.4.0.
- Keep the upstream systemd hardening unchanged on systemd 258 and newer.

### Removed
- Stop building and installing `asusd-user`. Upstream no longer develops it. Upgrades remove the copy installed by earlier releases, and the uninstaller still cleans it up.

### Fixed
- Installer: check for conflicting packages and supergfxctl groups without a pipe that could fail at random.
- CI: make the forbidden-pattern security checks fail the job when they find a match.

### Security
- Update dependencies with RustSec advisories in both Cargo locks, including `pulldown-cmark`, `serde_json`, and `url` for asusctl and `serde_json` for supergfxctl.

### Thanks
- Thanks to @1-Archit-1 for the asusctl update and power profile report in PR #13 and the `asusd-user` removal in PR #14.
- Thanks to @RicardoG1981 for requesting Linux Mint 27 support in issue #15.

## [22.3.3] - 2026-08-09

### Added
- Installer: install and enable `asus-shutdown` from asusctl 6.3.11 so queued GPU firmware changes are applied during shutdown.
- Installer: add `ASUS_INSTALL_SUPERGFXCTL=1` for specialised VFIO, eGPU, dGPU suspend, and monitoring workflows; supergfxctl is disabled by default.
- Installer: add opt-in firmware updates through `ASUS_UPDATE_FIRMWARE=1`.
- Supply hash-verified Cargo dependency locks for the pinned asusctl and optional supergfxctl sources.
- Accept Ubuntu 24.04 as a narrowly versioned secondary compatibility target while keeping Mint 22.3 primary.

### Changed
- Pin asusctl to stable release 6.3.11 (`4d8a45b3`) and optional supergfxctl to stable release 5.2.7 (`a86383e1`) instead of building moving `main` branches.
- Treat Linux 6.19 as the minimum for `asus-armoury` TDP/PPT support and leave kernel management to Mint's signed HWE stack instead of installing kernels from this project.
- Preserve existing supergfxctl installations when the default asusctl-only path is selected.
- Use versioned source directories so a future stable upgrade cannot collide with an older release's dependency lock.
- Firmware flashing is now opt-in rather than part of every installation.
- Bootstrap rustup from the authenticated Mint/Ubuntu package repository, then select the latest stable Rust toolchain.
- Pin CI and release actions to the exact commits behind their latest stable releases.
- Refuse unvalidated distributions and releases instead of continuing with incompatible package and service assumptions.
- Verify the ASUS system vendor through DMI before making package or service changes.

### Fixed
- Install the current ROG Control Center desktop filename and AppStream metainfo file used by asusctl 6.3.11.
- Compare Mint and kernel versions with version-aware ordering instead of decimal arithmetic.
- Read interactive confirmations from the terminal so prompts remain usable when standard input is redirected.
- Retain legacy supergfxctl cleanup in the uninstaller for users upgrading from earlier releases.
- Normalize two asusctl unit directives for Mint's systemd 255 so unsupported settings are not silently ignored.
- Invoke binaries from the selected stable toolchain directly, avoiding Ubuntu rustup proxy failures in a clean environment.
- Restart already-running ASUS daemons after replacing their binaries so upgrades cannot leave an older process active.
- Use `apt-get`'s stable scripting interface for dependency installation.

### Security
- Constrain build directories to the invoking account's real home, reject symlinks, and refuse to overwrite source changes other than the exact installer-supplied lock on a rerun.
- Fetch and verify exact upstream commit IDs without trusting checkout-configured remotes.
- Stop unconditionally blacklisting Nouveau, purging distro Rust packages, running `apt autoremove`, or offering to remove shared group membership.
- Remove a legacy Nouveau blacklist only when it exactly matches content written by older releases.
- Remove documentation and installer guidance that executed downloaded Rust or kernel scripts through a shell pipeline.
- Remove mainline-kernel installation guidance now that Mint's signed HWE stack provides a sufficiently recent kernel.
- Stop installing the unrelated `linux-firmware` package as a build dependency.

### Thanks
- Thanks to @farfalk for proposing the supergfxctl default removal in PR #8.
- Thanks to @1-Archit-1 for identifying the current asusctl integration changes in PR #11.

## [22.3.2] - 2026-06-20

### Changed
- Installer: clone `asusctl` from its new home at `https://github.com/OpenGamingCollective/asusctl` (the project migrated from GitLab to the OpenGamingCollective on GitHub, where future development happens). `supergfxctl` remains on GitLab.
- README: point asusctl source and issue links to the OGC GitHub repository.
- CI: validate the asusctl source URL against its new GitHub home.

### Thanks
- Thanks to @farfalk for reporting the asusctl OGC migration in issue #6.

## [22.3.1] - 2026-05-20

### Added
- README: add troubleshooting guidance for Cinnamon/X11 screen brightness issues on hybrid AMD/NVIDIA ASUS laptops.
- Uninstaller: prompt to remove `/etc/asusd` runtime configuration directory (preserves user-customised fan curves, profiles, and LED settings by default).

### Fixed
- Installer: create `/etc/asusd` before starting `asusd.service` to prevent `status=226/NAMESPACE` failures on fresh installs. The upstream unit declares `ProtectSystem=strict` with `ReadWritePaths=/etc/asusd/`, so systemd refuses to set up the unit's mount namespace if the directory is missing.

### Thanks
- Thanks to @cyntalan for reporting the `asusd.service` start failure and tracking down the workaround in issue #5.

## [22.3.0] - 2026-01-15

### Added
- Target Linux Mint 22.3 (Zena) only.

### Changed
- Scripts: set minimum supported Mint to 22.3.
- README: update requirements and kernel section for Mint 22.3.

### Fixed
- Installer: post-install messages now correctly reflect whether `rog-control-center` GUI was installed.

## [22.2.2] - 2025-12-17

### Fixed
- Prevent `rog-control-center` build failures on fresh Mint installs by installing the required GUI dependencies (e.g. `libfontconfig1-dev`).
- Prevent `rog-control-center` panics on X11 sessions by building with X11 support enabled.
- Install `asusd.service` more reliably and improve service discovery when enabling units.

### Changed
- Installer: add core build deps `cmake` and `libssl-dev`.
- Installer: install `rog-control-center` by default; set `ASUS_INSTALL_ROG_GUI=0` to opt out.
in 
### Thanks
- Thanks to @NoonyaBeeznus for the detailed report and logs in issue #2.

## [22.2.1] - 2025-10-19

### Fixed
- Prevent the install script from re-running `cargo build` as root, avoiding git fetch failures for `slint` when network access is restricted.
- Limit privilege escalation to file installation so builds reuse the user environment and finish reliably.

## [22.2.0] - 2025-09-06

### Added
- Target Linux Mint 22.2 (Zara) only.

### Changed
- README: simplify kernel section to reflect Mint 22.2's default HWE kernel 6.14; keep optional mainline instructions.
- Scripts: set minimum supported Mint to 22.2; align kernel guidance to 6.14; correct HWE meta-packages to `linux-generic`/`linux-headers-generic`.
- CI: update release requirements text to "Linux Mint 22.2 (Zara)".

### Fixed
- Uninstall script header label and version alignment.

## [22.1.3] - 2025-07-16

### Added
- **Accurate kernel version guidance** distinguishing between HWE and mainline kernels
- **Mainline kernel installation instructions** for optimal ASUS support (6.12+)
- **Multi-tier kernel support documentation** (Basic 6.1+, Good 6.8+, Optimal 6.12+)
- **Helper functions** for HWE kernel installation and mainline kernel guidance
- **Comprehensive kernel installation options** with safety warnings

### Enhanced
- **Corrected kernel availability information** - HWE provides up to ~6.8, not 6.12+
- **Improved kernel detection logic** with realistic expectations for standard repositories
- **Better user guidance** on when to use HWE vs mainline kernels
- **Enhanced README structure** with expandable mainline installation section
- **More accurate installation prompts** based on what's actually available

### Fixed
- **Critical correction**: Kernel 6.12+ requires mainline installation, not available via HWE
- **Misleading kernel recommendations** that suggested 6.12+ was available through standard repos
- **Installation script promises** that couldn't be fulfilled with standard package managers

### Technical Improvements
- **ASUS WMI driver enhancements**: Better thermal profile initialization (6.12+ mainline)
- **Intel Lunar Lake performance**: ~22% improvement on ASUS laptops (6.12+ mainline)
- **ROG Ally support**: Enhanced suspend/resume functionality (6.12+ mainline)
- **Mini-LED support**: 2024 ROG laptop compatibility (6.12+ mainline)
- **GPU MUX switching**: Improved Vivobook series support (6.12+ mainline)
- **Realistic HWE benefits**: Up to kernel 6.8 through standard repositories

## [22.1.2] - 2025-01-28

### Added
- **System firmware updates** via fwupd for optimal hardware compatibility
- **Kernel compatibility checking** with automatic upgrade options for ASUS hardware support
- **NVIDIA driver preparation** with nouveau blacklist creation (`/etc/modprobe.d/blacklist-nouveau.conf`)
- **Enhanced dependency management** including linux-firmware package
- **Dynamic kernel version support** with configurable minimum and recommended versions
- **Improved uninstall process** with nouveau blacklist removal option
- **Comprehensive firmware update flow** with error handling and user feedback
- **Hardware Enablement (HWE) kernel installation** for better ASUS laptop support

### Enhanced
- Installation process now includes firmware updates for BIOS, EC, and device compatibility
- Better kernel version management with automatic upgrade suggestions
- Improved error handling for firmware update scenarios
- Enhanced documentation with troubleshooting sections
- Updated README with comprehensive feature list and usage examples

### Fixed
- Added missing essential dependencies for optimal hardware support
- Improved service configuration reliability
- Better handling of edge cases in firmware update process

## [22.1.1] - 2025-01-28

### Added
- GitHub Actions CI/CD workflows for automated testing and releases
- Shell script linting with ShellCheck
- Multi-distribution testing (Ubuntu 22.04, 24.04, Debian 12)  
- External dependency validation
- Security scanning for potential vulnerabilities
- Documentation validation
- Automated release creation with checksums

## [22.1.0] - 2025-01-28

### Added
- Initial release for Linux Mint 22.1 "Xia"
- Complete installation script for asusctl and supergfxctl
- Comprehensive uninstall script for clean removal
- Professional error handling and user feedback
- System compatibility checks and verification 
