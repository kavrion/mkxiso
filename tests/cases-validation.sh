#!/usr/bin/env bash
# Negative profile validation tests.

validate_sed_fail() {
    local name="$1" pattern="$2" expr="$3"
    shift 3
    local dir="$TMP_ROOT/neg-prof-$(printf '%s' "$name" | tr ' /' '__')"
    make_profile_copy "$dir" >/dev/null
    sed -i "$expr" "$dir/profiledef.sh"
    run_cli_expect_fail "$name" "$pattern" --check --no-kavrion "$@" "$dir"
}

validate_append_fail() {
    local name="$1" pattern="$2" line="$3"
    shift 3
    local dir="$TMP_ROOT/neg-prof-$(printf '%s' "$name" | tr ' /' '__')"
    make_profile_copy "$dir" >/dev/null
    printf '%s\n' "$line" >>"$dir/profiledef.sh"
    run_cli_expect_fail "$name" "$pattern" --check --no-kavrion "$@" "$dir"
}

test_profile_validation() {
    SOURCE_DATE_EPOCH=$EPOCH
    validate_sed_fail "reject invalid iso_name" "invalid iso_name" 's/^iso_name=.*/iso_name="bad name"/'
    validate_sed_fail "reject invalid iso_version" "invalid iso_version" 's/^iso_version=.*/iso_version="bad version"/'
    validate_sed_fail "reject long iso label" "invalid iso_label" 's/^iso_label=.*/iso_label="ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456"/'
    validate_sed_fail "reject non-printable publisher" "invalid iso_publisher" $'s/^iso_publisher=.*/iso_publisher="Bad\tPub"/'
    validate_sed_fail "reject non-printable application" "invalid iso_application" $'s/^iso_application=.*/iso_application="Bad\tApp"/'
    validate_sed_fail "reject invalid install_dir chars" "invalid install_dir" 's/^install_dir=.*/install_dir="Bad\/Dir"/'
    validate_sed_fail "reject uppercase install_dir" "invalid install_dir" 's/^install_dir=.*/install_dir="Arch"/'
    validate_sed_fail "reject long install_dir" "longer than 30" 's/^install_dir=.*/install_dir="0123456789012345678901234567890"/'
    validate_sed_fail "reject iso_file with path" "invalid iso_file" 's/^iso_file=.*/iso_file="sub\/bad.iso"/'
    validate_sed_fail "reject iso_file without .iso" "invalid iso_file" 's/^iso_file=.*/iso_file="bad.txt"/'
    validate_sed_fail "reject unsupported image type" "unsupported airootfs_image_type" 's/^airootfs_image_type=.*/airootfs_image_type="zip"/'
    validate_sed_fail "reject unsupported bootmode" "unsupported bootmode" "s/^bootmodes=.*/bootmodes=('uefi.unknown')/"
    validate_sed_fail "reject both UEFI bootmodes" "mutually exclusive" \
        "s/^bootmodes=.*/bootmodes=('uefi.grub' 'uefi.systemd-boot')/"
    validate_sed_fail "reject unsupported buildmode in profile" "unsupported buildmode" \
        "s/^buildmodes=.*/buildmodes=('flash')/"
    validate_sed_fail "reject unsupported profile arch" "unsupported architecture" 's/^arch=.*/arch="riscv64"/'
    validate_sed_fail "reject pacman package backend" "unsupported package_backend" \
        's/^package_backend=.*/package_backend="pacman"/'
    validate_sed_fail "reject package siglevel never" "package_siglevel=never is not allowed" \
        's/^package_siglevel=.*/package_siglevel="never"/'
    validate_sed_fail "reject database siglevel never" "package_database_siglevel=never is not allowed" \
        's/^package_database_siglevel=.*/package_database_siglevel="never"/'
    validate_sed_fail "reject invalid package siglevel" "invalid package_siglevel" \
        's/^package_siglevel=.*/package_siglevel="sometimes"/'
    validate_sed_fail "reject unsafe file_permissions path" "unsafe file_permissions path" \
        's#\["/etc/shadow"\]#["/etc/../shadow"]#'
    validate_sed_fail "reject invalid file_permissions value" "invalid file_permissions value" \
        's#\["/etc/shadow"\]="0:0:400"#["/etc/shadow"]="root:bad"#'
    validate_sed_fail "reject invalid file_permissions mode" "invalid file_permissions value" \
        's#\["/etc/shadow"\]="0:0:400"#["/etc/shadow"]="0:0:9999"#'
    validate_sed_fail "reject unsafe cleanup_extra" "unsafe cleanup_extra" \
        "s/^cleanup_extra=.*/cleanup_extra=('\\/etc\\/..\\/x')/"
    validate_sed_fail "reject unsafe squashfs path" "unsafe squashfs_uncompressed_paths" \
        "s/^squashfs_uncompressed_paths=.*/squashfs_uncompressed_paths=('..\\/escape')/"
    validate_sed_fail "reject missing target_image" "target_image does not exist" \
        's/^target_image=.*/target_image="missing.tar"/'
    validate_append_fail "reject unsafe target_image_dest" "unsafe target_image_dest" \
        'target_image_dest="/root/../etc"'
    validate_append_fail "reject nonexistent local_repo_paths" "local_repo_paths entry does not exist" \
        "local_repo_paths=(\"$TMP_ROOT/no-repo-dir\")"
    mkdir -p "$TMP_ROOT/emptydir"
    validate_append_fail "reject local repo without db" "has no .db database" \
        "local_repo_paths=(\"$TMP_ROOT/emptydir\")"
    validate_append_fail "reject missing keyring key" "keyring_keys file does not exist" \
        "keyring_keys=(\"$TMP_ROOT/no-key.pub\")"
    printf -- '-----BEGIN PGP PRIVATE KEY BLOCK-----\nsecret\n' >"$TMP_ROOT/private.key"
    validate_append_fail "reject private key material in keyring_keys" "public key material" \
        "keyring_keys=(\"$TMP_ROOT/private.key\")"
    validate_append_fail "reject malformed package_repos" "invalid package_repos entry" \
        "package_repos=('bogus')"
    validate_append_fail "reject unsupported repo URL scheme" "unsupported repository URL" \
        "package_repos=('x=ftp://host/repo')"
    local outside="$TMP_ROOT/outside-overlay"
    mkdir -p "$outside"
    validate_append_fail "reject overlay outside profile" "escapes the profile directory" \
        "profile_overlays=(\"$outside\")"
    printf '#!/bin/sh\necho hi\n' >"$outside/hook.sh"
    validate_append_fail "reject hook outside profile" "escapes the profile directory" \
        "hooks_pre_build=(\"$outside/hook.sh\")"
    validate_sed_fail "reject unknown finalizer" "unknown finalizer" "s/^finalizers=.*/finalizers=('bogus')/"
    validate_sed_fail "reject invalid efi label" "invalid efi_label" 's/^efi_label=.*/efi_label="TOO_LONG_EFI_LABEL"/'
    validate_sed_fail "reject invalid ext4 size" "invalid ext4_image_size" 's/^ext4_image_size=.*/ext4_image_size="huge"/'
    validate_append_fail "reject invalid persistence label" "invalid persistence_label" \
        'persistence_label="bad label"'
    validate_sed_fail "reject invalid netboot server" "invalid netboot_server" \
        's/^netboot_server=.*/netboot_server="ftp:\/\/bad"/'
    validate_sed_fail "reject invalid initramfs mode" "invalid initramfs_mode" \
        's/^initramfs_mode=.*/initramfs_mode="bogus"/'
    validate_append_fail "reject invalid iso_uuid_override" "invalid iso_uuid_override" \
        'iso_uuid_override="bad/uuid"'
    validate_sed_fail "reject invalid root strategy" "invalid root_strategy" \
        's/^root_strategy=.*/root_strategy="superroot"/'
    validate_sed_fail "reject invalid scriptlets policy" "invalid scriptlets policy" \
        's/^scriptlets=.*/scriptlets="sometimes"/'
    validate_sed_fail "reject unsupported bootstrap compression" "unsupported bootstrap_tarball_compression" \
        "s/^bootstrap_tarball_compression=.*/bootstrap_tarball_compression=('rar' '-c')/"

    local dir
    dir="$TMP_ROOT/neg-missing-grub"
    make_profile_copy "$dir" >/dev/null
    rm -f "$dir/grub/grub.cfg"
    run_cli_expect_fail "reject missing grub.cfg" "requires profile file grub/grub.cfg" --check --no-kavrion "$dir"
    dir="$TMP_ROOT/neg-missing-syslinux"
    make_profile_copy "$dir" >/dev/null
    rm -f "$dir/syslinux/syslinux.cfg"
    run_cli_expect_fail "reject missing syslinux.cfg" "requires profile file syslinux/syslinux.cfg" --check --no-kavrion "$dir"
    dir="$TMP_ROOT/neg-missing-sdb"
    make_profile_copy "$dir" >/dev/null
    sed -i "s/^bootmodes=.*/bootmodes=('uefi.systemd-boot')/" "$dir/profiledef.sh"
    rm -f "$dir/efiboot/loader/loader.conf"
    run_cli_expect_fail "reject missing loader.conf" "requires profile file efiboot/loader/loader.conf" \
        --check --no-kavrion "$dir"
    dir="$TMP_ROOT/neg-missing-entry"
    make_profile_copy "$dir" >/dev/null
    sed -i "s/^bootmodes=.*/bootmodes=('uefi.systemd-boot')/" "$dir/profiledef.sh"
    rm -f "$dir"/efiboot/loader/entries/*.conf
    run_cli_expect_fail "reject missing systemd-boot entries" "at least one entry" --check --no-kavrion "$dir"
    dir="$TMP_ROOT/neg-no-bootmodes"
    make_profile_copy "$dir" >/dev/null
    sed -i "s/^bootmodes=.*/bootmodes=()/" "$dir/profiledef.sh"
    run_cli_expect_fail "reject no bootmodes for iso" "no bootmodes configured" --check --no-kavrion "$dir"
    dir="$TMP_ROOT/neg-aarch-bios"
    make_profile_copy "$dir" >/dev/null
    sed -i 's/^arch=.*/arch="aarch64"/; s/^bootmodes=.*/bootmodes=('"'bios.syslinux'"')/' "$dir/profiledef.sh"
    run_cli_expect_fail "reject aarch64 without usable bootmodes" "no usable bootmodes remain" \
        --check --no-kavrion "$dir"
    dir="$TMP_ROOT/neg-no-packages"
    make_profile_copy "$dir" >/dev/null
    rm -f "$dir/packages.x86_64"
    run_cli_expect_fail "reject missing package file" "package file does not exist" --check --no-kavrion "$dir"
    dir="$TMP_ROOT/neg-empty-packages"
    make_profile_copy "$dir" >/dev/null
    : >"$dir/packages.x86_64"
    run_cli_expect_fail "reject empty package list" "package list must not be empty" --check --no-kavrion "$dir"
    dir="$TMP_ROOT/neg-no-xpmconf"
    make_profile_copy "$dir" >/dev/null
    rm -f "$dir/xpm.conf"
    run_cli_expect_fail "reject missing xpm config" "xpm configuration file does not exist" --check --no-kavrion "$dir"
    run_cli_expect_fail "reject missing xpm config via -C" "xpm configuration file does not exist" \
        --check --no-kavrion -C "$TMP_ROOT/no-such-xpm.conf" "$PROFILE"
    dir="$TMP_ROOT/neg-missing-archiso"
    make_profile_copy "$dir" >/dev/null
    rm -f "$dir/airootfs/etc/mkinitcpio.conf.d/archiso.conf"
    run_cli_expect_fail "reject missing archiso mkinitcpio config" "requires" --check --no-kavrion "$dir"
    dir="$TMP_ROOT/neg-no-archiso-hook"
    make_profile_copy "$dir" >/dev/null
    sed -i 's/HOOKS=.*/HOOKS=(base udev modconf block filesystems keyboard)/' \
        "$dir/airootfs/etc/mkinitcpio.conf.d/archiso.conf"
    run_cli_expect_fail "reject mkinitcpio without archiso hook" "must include the archiso hook" \
        --check --no-kavrion "$dir"
    dir="$TMP_ROOT/neg-no-mkinitcpio-pkg"
    make_profile_copy "$dir" >/dev/null
    sed -i '/^mkinitcpio-archiso$/d' "$dir/packages.x86_64"
    run_cli_expect_fail "reject missing mkinitcpio-archiso package" "requires mkinitcpio-archiso" \
        --check --no-kavrion "$dir"
    dir="$TMP_ROOT/neg-missing-bootstrap-pkgs"
    make_profile_copy "$dir" >/dev/null
    rm -f "$dir/bootstrap_packages.x86_64"
    run_cli_expect_fail "reject bootstrap mode without bootstrap packages" "bootstrap package file does not exist" \
        --check --no-kavrion -m bootstrap "$dir"
    dir="$TMP_ROOT/neg-kavrion-live-pkg"
    make_profile_copy "$dir" >/dev/null
    sed -i 's/^initramfs_mode=.*/initramfs_mode="kavrion"/' "$dir/profiledef.sh"
    run_cli_expect_fail "reject kavrion initramfs with non-kavrion kernel" \
        "initramfs_mode=kavrion requires live_kernel_package=kavrion-kernel" \
        --check --no-kavrion "$dir"

    # xpm.conf with sig_level=never.
    dir="$TMP_ROOT/neg-xpm-never"
    make_profile_copy "$dir" >/dev/null
    sed -i 's/sig_level = "required"/sig_level = "never"/' "$dir/xpm.conf"
    run_cli_expect_fail "reject sig_level never in xpm.conf" "signature verification disabled" \
        --check --no-kavrion "$dir"
    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "allow-unsigned-repos accepts explicit never" \
        --check --no-kavrion --allow-unsigned-repos "$dir"

    # Deprecated bootmode alias accepted with mapping.
    dir="$TMP_ROOT/deprecated-bootmode"
    make_profile_copy "$dir" >/dev/null
    sed -i "s/^bootmodes=.*/bootmodes=('bios.syslinux.mbr' 'uefi.grub')/" "$dir/profiledef.sh"
    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "deprecated bootmode alias accepted" --check --no-kavrion "$dir"
    assert_file_contains "deprecated bootmode emits warning" "$LAST_OUT" "deprecated bootmode"

    dir="$TMP_ROOT/pos-target"
    make_profile_copy "$dir" >/dev/null
    printf 'target payload\n' >"$dir/target.bin"
    sed -i 's/^target_image=.*/target_image="target.bin"/' "$dir/profiledef.sh"
    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "target_image validation succeeds" --check --no-kavrion "$dir"

    mkdir -p "$TMP_ROOT/localrepo"
    printf 'db\n' >"$TMP_ROOT/localrepo/myrepo.db"
    printf 'files\n' >"$TMP_ROOT/localrepo/myrepo.files"
    dir="$TMP_ROOT/pos-localrepo"
    make_profile_copy "$dir" >/dev/null
    printf 'local_repo_paths=("%s")\n' "$TMP_ROOT/localrepo" >>"$dir/profiledef.sh"
    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "local_repo_paths validation succeeds" --check --no-kavrion "$dir"
}
