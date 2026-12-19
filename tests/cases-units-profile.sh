#!/usr/bin/env bash
# Unit tests for profile loading, schema defaults, templates and helpers.

test_units_profile() {
    APP_NAME="mkxiso"
    MKXISO_VERSION="0.2.0"
    VERBOSE=0
    SOURCE_DATE_EPOCH=$EPOCH
    export SOURCE_DATE_EPOCH
    set +u
    # shellcheck source=../lib/common.sh
    source "$MKXISO_DIR/lib/common.sh"
    # shellcheck source=../lib/cli.sh
    source "$MKXISO_DIR/lib/cli.sh"
    # shellcheck source=../lib/profile.sh
    source "$MKXISO_DIR/lib/profile.sh"
    # shellcheck source=../lib/config.sh
    source "$MKXISO_DIR/lib/config.sh"
    # shellcheck source=../lib/sign.sh
    source "$MKXISO_DIR/lib/sign.sh"
    # shellcheck source=../lib/rootfs.sh
    source "$MKXISO_DIR/lib/rootfs.sh"
    # shellcheck source=../lib/boot.sh
    source "$MKXISO_DIR/lib/boot.sh"
    # shellcheck source=../lib/iso.sh
    source "$MKXISO_DIR/lib/iso.sh"
    # shellcheck source=../lib/modes.sh
    source "$MKXISO_DIR/lib/modes.sh"
    set -u

    load_profile "$PROFILE"
    assert_eq "profile loads iso_name" "kavrion" "$iso_name"
    assert_eq "profile loads install_dir" "arch" "$install_dir"
    assert_eq "profile loads arch" "x86_64" "$arch"
    assert_eq "profile loads image type" "squashfs" "$airootfs_image_type"
    assert_eq "profile loads xpm config path" "$PROFILE/xpm.conf" "$PROFILE_XPM_CONF"
    assert_eq "profile resolves iso_file" "kavrion-2023.11.14-x86_64.iso" "$iso_file"
    assert_eq "profile package siglevel" "required" "$package_siglevel"
    assert_eq "profile database siglevel" "optional" "$package_database_siglevel"
    assert_eq "profile initramfs mode" "archiso-mkinitcpio" "$initramfs_mode"
    assert_eq "profile live kernel package" "linux" "$live_kernel_package"
    assert_eq "profile efi label" "ARCHISO_EFI" "$efi_label"
    assert_eq "profile sbom default" "yes" "$sbom"
    assert_eq "profile verity default" "no" "$verity"
    assert_eq "profile netboot server" "http://192.168.0.1" "$netboot_server"
    assert_eq "profile ext4 size" "32G" "$ext4_image_size"
    assert_eq "profile keyring packages" "archlinux-keyring" "${keyring_packages[0]:-}"
    if array_contains "uefi.grub" "${bootmodes[@]}" && array_contains "bios.syslinux" "${bootmodes[@]}"; then
        pass "profile loads bootmodes"
    else
        fail "profile loads bootmodes" "got ${bootmodes[*]}"
    fi
    if array_contains "iso" "${buildmodes[@]}"; then
        pass "profile loads buildmodes"
    else
        fail "profile loads buildmodes" "got ${buildmodes[*]}"
    fi
    assert_eq "profile file_permissions shadow" "0:0:400" "${file_permissions["/etc/shadow"]:-}"
    assert_eq "profile file_permissions xpm gnupg" "0:0:700" "${file_permissions["/etc/xpm/gnupg"]:-}"
    assert_eq "profile file_permissions root" "0:0:750" "${file_permissions["/root"]:-}"

    load_profile_packages 1
    if array_contains "base" "${PACKAGE_LIST[@]}" && array_contains "linux" "${PACKAGE_LIST[@]}" \
        && array_contains "mkinitcpio-archiso" "${PACKAGE_LIST[@]}" \
        && array_contains "intel-ucode" "${PACKAGE_LIST[@]}" \
        && array_contains "amd-ucode" "${PACKAGE_LIST[@]}" \
        && array_contains "zsh" "${PACKAGE_LIST[@]}"; then
        pass "profile package list parsed with microcode"
    else
        fail "profile package list parsed with microcode" "unexpected package list"
    fi
    if (( ${#PACKAGE_LIST[@]} >= 50 )); then
        pass "profile package list size"
    else
        fail "profile package list size" "got ${#PACKAGE_LIST[@]}"
    fi

    load_profile "$PROFILE_FULL"
    assert_eq "profile-full loads iso_name" "kavrion-full" "$iso_name"
    assert_eq "profile-full resolves iso_file" "kavrion-full-2023.11.14-x86_64.iso" "$iso_file"
    load_profile_packages 1
    if array_contains "hyprland" "${PACKAGE_LIST[@]}" && array_contains "pipewire" "${PACKAGE_LIST[@]}" \
        && array_contains "kitty" "${PACKAGE_LIST[@]}"; then
        pass "profile-full package list includes Hyprland stack"
    else
        fail "profile-full package list includes Hyprland stack" "missing packages"
    fi
    if (( ${#PACKAGE_LIST[@]} >= 100 )); then
        pass "profile-full package list size"
    else
        fail "profile-full package list size" "got ${#PACKAGE_LIST[@]}"
    fi
    assert_eq "profile-full overlay declared" "overlays/hyprland" "${profile_overlays[0]:-}"

    OVERRIDE_ARCH="aarch64"
    load_profile "$PROFILE"
    OVERRIDE_ARCH=""
    assert_eq "override arch selects packages.aarch64" "$PROFILE/packages.aarch64" "$PROFILE_PACKAGES_FILE"
    assert_eq "override arch resolves iso_file" "kavrion-2023.11.14-aarch64.iso" "$iso_file"

    # Minimal profile defaults.
    local mini="$TMP_ROOT/mini-profile"
    mkdir -p "$mini"
    cat >"$mini/profiledef.sh" <<'EOF'
iso_name="mini"
EOF
    load_profile "$mini"
    assert_eq "default iso_label" "MKXISO" "$iso_label"
    assert_eq "default iso_publisher" "mkxiso" "$iso_publisher"
    assert_eq "default iso_application" "mkxiso iso" "$iso_application"
    assert_eq "default iso_version from epoch" "2023.11.14" "$iso_version"
    assert_eq "default install_dir arch" "arch" "$install_dir"
    assert_eq "default image squashfs" "squashfs" "$airootfs_image_type"
    assert_eq "default buildmodes iso" "iso" "${buildmodes[0]:-}"
    assert_eq "default package backend xpm" "xpm" "$package_backend"
    assert_eq "default package siglevel required" "required" "$package_siglevel"
    assert_eq "default database siglevel optional" "optional" "$package_database_siglevel"
    assert_eq "default root strategy auto" "auto" "$root_strategy"
    assert_eq "default scriptlets skip" "skip" "$scriptlets"
    assert_eq "default kavrion overlay yes" "yes" "$kavrion_overlay"
    assert_eq "default target image dest" "/root/x-target.tar.zst" "$target_image_dest"
    assert_eq "default grub_ia32 yes" "yes" "$grub_ia32"
    assert_eq "default package bootstrap" "filesystem" "${package_bootstrap[0]:-}"
    assert_eq "default live kernel pkgbase" "linux" "$live_kernel_pkgbase"

    load_profile "$PROFILE"
    load_bootstrap_packages 1
    if array_contains "filesystem" "${BOOTSTRAP_PACKAGE_LIST[@]}" \
        && array_contains "bash" "${BOOTSTRAP_PACKAGE_LIST[@]}"; then
        pass "bootstrap package list parsed"
    else
        fail "bootstrap package list parsed" "got ${BOOTSTRAP_PACKAGE_LIST[*]}"
    fi

    # Template substitution including sed-special characters and new tokens.
    ISO_LABEL="LABEL_1"
    ISO_UUID="2023-11-14-22-13-20-00"
    INSTALL_DIR="arch"
    ARCH="x86_64"
    KERNEL_PARAMS="quiet console=ttyS0 & test|pipe"
    SEARCH_FILENAME="/boot/2023-11-14-22-13-20-00.uuid"
    LIVE_KERNEL_PKG="linux"
    PERSISTENCE_PARAMS="cow_label=p1"
    NETBOOT_SERVER="http://nb.example/"
    ISO_NAME="kavrion"
    ISO_VERSION="2023.11.14"
    local tpl="$TMP_ROOT/template.in" rendered="$TMP_ROOT/template.out"
    cat >"$tpl" <<'EOF'
label=%ARCHISO_LABEL% uuid=%ARCHISO_UUID% dir=%INSTALL_DIR%
arch=%ARCH% params=%KERNEL_PARAMS% search=%ARCHISO_SEARCH_FILENAME%
pkg=%KERNEL_PKG% persist=%PERSISTENCE_PARAMS% nb=%NETBOOT_SERVER%
name=%ISO_NAME% ver=%ISO_VERSION%
EOF
    render_template "$tpl" "$rendered"
    assert_file_contains "template substitutes label" "$rendered" "label=LABEL_1"
    assert_file_contains "template substitutes uuid" "$rendered" "uuid=2023-11-14-22-13-20-00"
    assert_file_contains "template substitutes install dir" "$rendered" "dir=arch"
    assert_file_contains "template substitutes arch" "$rendered" "arch=x86_64"
    assert_file_contains "template substitutes kernel params safely" "$rendered" "params=quiet console=ttyS0 & test|pipe"
    assert_file_contains "template substitutes search filename" "$rendered" "search=/boot/2023-11-14-22-13-20-00.uuid"
    assert_file_contains "template substitutes kernel pkg" "$rendered" "pkg=linux"
    assert_file_contains "template substitutes persistence" "$rendered" "persist=cow_label=p1"
    assert_file_contains "template substitutes netboot server" "$rendered" "nb=http://nb.example/"
    assert_file_contains "template substitutes iso name" "$rendered" "name=kavrion"
    assert_file_contains "template substitutes iso version" "$rendered" "ver=2023.11.14"
    assert_file_not_contains "template has no leftover placeholders" "$rendered" "%ARCH%"
    assert_file_not_contains "template has no leftover kernel token" "$rendered" "%KERNEL_PKG%"

    assert_cmd_ok "absolute path accepted" validate_root_relative_path "/etc/shadow"
    if ! validate_root_relative_path "/etc/../shadow"; then pass "path traversal rejected"; else fail "path traversal rejected" ""; fi
    if ! validate_root_relative_path "etc/shadow"; then pass "relative path rejected"; else fail "relative path rejected" ""; fi
    if path_within "/a/b" "/a/b/c"; then pass "path_within accepts nested path"; else fail "path_within accepts nested path" ""; fi
    if ! path_within "/a/b" "/a/bc"; then pass "path_within rejects sibling prefix"; else fail "path_within rejects sibling prefix" ""; fi

    local pkgfile="$TMP_ROOT/packages.test"
    cat >"$pkgfile" <<'EOF'
# comment line

filesystem
bash   # inline comment
linux bash
EOF
    read_packages_file "$pkgfile"
    assert_eq "packages file multi-word line count" "4" "${#PACKAGE_LIST[@]}"
    PROFILE_INLINE_PACKAGES=()
    PROFILE_PACKAGES_FILE="$pkgfile"
    CLI_EXTRA_PACKAGES=("extra" "bash")
    PACKAGE_LIST=()
    load_profile_packages 1
    assert_eq "package list de-duplicates" "4" "${#PACKAGE_LIST[@]}"
    if array_contains "extra" "${PACKAGE_LIST[@]}"; then
        pass "extra packages appended"
    else
        fail "extra packages appended" "got ${PACKAGE_LIST[*]}"
    fi
    CLI_EXTRA_PACKAGES=("-bad")
    if ! ( load_profile_packages 1 ) >/dev/null 2>&1; then
        pass "package name starting with dash rejected"
    else
        fail "package name starting with dash rejected" "unexpected success"
    fi
    CLI_EXTRA_PACKAGES=()

    local inline_prof="$TMP_ROOT/inline-prof"
    mkdir -p "$inline_prof"
    cat >"$inline_prof/profiledef.sh" <<'EOF'
iso_name="inline"
packages=('filesystem' 'bash' 'linux')
EOF
    load_profile "$inline_prof"
    load_profile_packages 1
    assert_eq "inline packages array loaded" "3" "${#PACKAGE_LIST[@]}"
    cat >"$inline_prof/profiledef.sh" <<'EOF'
iso_name="inline"
packages="filesystem bash linux"
EOF
    load_profile "$inline_prof"
    load_profile_packages 1
    assert_eq "inline packages string loaded" "3" "${#PACKAGE_LIST[@]}"
    cat >"$inline_prof/profiledef.sh" <<'EOF'
iso_name="inline"
packages_file="packages.list"
EOF
    printf 'filesystem\nbash\n' >"$inline_prof/packages.list"
    load_profile "$inline_prof"
    load_profile_packages 1
    assert_eq "packages_file alias loaded" "2" "${#PACKAGE_LIST[@]}"

    ISO_NAME="kavrion"
    ISO_VERSION="2026.12.16"
    ISO_LABEL="KAVRION_TEST"
    INSTALL_DIR="arch"
    ARCH="x86_64"
    SEARCH_FILENAME="/boot/test.uuid"
    local grubenv="$TMP_ROOT/grubenv"
    write_grubenv_full "$grubenv"
    assert_eq "grubenv full is 1024 bytes" "1024" "$(wc -c <"$grubenv" | tr -d ' ')"
    assert_file_contains "grubenv full has NAME" "$grubenv" "NAME=kavrion"
    assert_file_contains "grubenv full has VERSION" "$grubenv" "VERSION=2026.12.16"
    assert_file_contains "grubenv full has label" "$grubenv" "ARCHISO_LABEL=KAVRION_TEST"
    assert_file_contains "grubenv full has search" "$grubenv" "ARCHISO_SEARCH_FILENAME=/boot/test.uuid"
    write_grubenv_limited "$grubenv.limited"
    assert_eq "grubenv limited is 1024 bytes" "1024" "$(wc -c <"$grubenv.limited" | tr -d ' ')"
    assert_file_contains "grubenv limited has NAME" "$grubenv.limited" "NAME=kavrion"

    assert_eq "deterministic hex32 length" "8" "$(deterministic_hex32 seed | wc -c | awk '{print $1-1}')"
    local a b
    a="$(deterministic_hex32 seed)"
    b="$(deterministic_hex32 seed)"
    assert_eq "deterministic hex32 stable" "$a" "$b"
    local seed1 seed2
    seed1="$(ext4_hash_seed 1700000000)"
    seed2="$(ext4_hash_seed 1700000000)"
    assert_eq "ext4 hash seed deterministic" "$seed1" "$seed2"
    if [[ "$seed1" =~ ^[0-9a-f-]{36}$ ]]; then pass "ext4 hash seed looks like UUID"; else fail "ext4 hash seed looks like UUID" "$seed1"; fi
    assert_eq "iso date stamp format" "2023111422132000" "$(iso_date_stamp 1700000000)"
    assert_eq "json escape quotes" 'a\"b' "$(json_escape 'a"b')"
    assert_eq "toml escape quotes" 'a\"b' "$(toml_escape 'a"b')"

    CLI_DISABLE_SHIM_LOCK=""
    grub_disable_shim_lock=""
    SHIM_EFI_FILE=""
    assert_eq "grub shim lock default disabled" "1" "$(grub_disable_shim_lock_effective)"
    CLI_DISABLE_SHIM_LOCK=0
    assert_eq "grub shim lock CLI enable" "0" "$(grub_disable_shim_lock_effective)"
    CLI_DISABLE_SHIM_LOCK=""
    SHIM_EFI_FILE="/some/shim.efi"
    assert_eq "grub shim lock enabled with shim" "0" "$(grub_disable_shim_lock_effective)"
    SHIM_EFI_FILE=""
    grub_disable_shim_lock="no"
    assert_eq "grub shim lock profile enable" "0" "$(grub_disable_shim_lock_effective)"
    grub_disable_shim_lock=""

    # Rootless read-only strategy skips customize_airootfs.sh with a warning.
    local cust_root="$TMP_ROOT/cust-root"
    mkdir -p "$cust_root/root"
    printf '#!/bin/sh\nexit 0\n' >"$cust_root/root/customize_airootfs.sh"
    WORK_ROOT="$cust_root"
    ROOT_STRATEGY_EFFECTIVE="none"
    USERNS_CHROOT_AVAILABLE=0
    finalizers=(customize_airootfs)
    local cust_out
    cust_out="$(run_finalizers 2>&1)"
    if printf '%s' "$cust_out" | grep -Fq "skipping deprecated customize_airootfs.sh"; then
        pass "rootless customize_airootfs finalizer warns and skips"
    else
        fail "rootless customize_airootfs finalizer warns and skips" "$cust_out"
    fi
    assert_file_exists "rootless customize_airootfs left untouched" "$cust_root/root/customize_airootfs.sh"
}
