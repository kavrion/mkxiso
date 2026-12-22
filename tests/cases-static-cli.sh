#!/usr/bin/env bash
# Static, documentation, CLI and dry-run test cases (sourced by test.sh).

test_syntax_and_docs() {
    local f failed=0
    while IFS= read -r f; do
        if ! bash -n "$f" 2>"$TMP_ROOT/syntax.err"; then
            fail "bash -n $f" "$(cat "$TMP_ROOT/syntax.err")"
            failed=1
        fi
    done < <(find "$MKXISO_DIR" -type f \( -name 'mkxiso' -o -name '*.sh' \) \
        -not -path "$MKXISO_DIR/docs/*" -not -path '*/.git/*' | sort)
    if (( ! failed )); then
        pass "bash -n all scripts"
    fi

    assert_file_exists "CLI executable exists" "$MKXISO"
    assert_cmd_ok "CLI is executable" test -x "$MKXISO"
    assert_cmd_ok "test suite is executable" test -x "$TESTS_DIR/test.sh"
    assert_cmd_ok "static validator is executable" test -x "$TESTS_DIR/validate-static.sh"
    assert_cmd_ok "qemu harness is executable" test -x "$TESTS_DIR/qemu-harness.sh"

    local -a forbidden=()
    while IFS= read -r line; do
        [[ -n "$line" ]] && forbidden+=("$line")
    done < <(
        grep -rnE '(^|[;&|[:space:]])(mkarchiso|pacstrap)([[:space:]]|$)|(^|[;&|[:space:]])pacman([[:space:]]|$)' \
            "$MKXISO" "$MKXISO_DIR/lib" "$MKXISO_DIR/profile" "$MKXISO_DIR/profile-full" 2>/dev/null || true
    )
    assert_eq "no mkarchiso/pacman/pacstrap invocation in non-test code" "0" "${#forbidden[@]}"
    if grep -q 'package_backend="${package_backend:-xpm}"' "$MKXISO_DIR/lib/profile.sh"; then
        pass "default package backend is xpm"
    else
        fail "default package backend is xpm" "xpm default not found"
    fi

    assert_file_exists "README exists" "$MKXISO_DIR/README.md"
    assert_file_exists "SPEC exists" "$MKXISO_DIR/docs/SPEC.md"
    assert_file_exists "profile profiledef" "$PROFILE/profiledef.sh"
    assert_file_exists "profile signed xpm.conf" "$PROFILE/xpm.conf"
    assert_file_exists "profile bootstrap packages x86_64" "$PROFILE/bootstrap_packages.x86_64"
    assert_file_exists "profile packages aarch64" "$PROFILE/packages.aarch64"
    assert_file_exists "profile keyring service" "$PROFILE/airootfs/etc/systemd/system/x-keyring.service"
    assert_symlink "profile keyring service enabled" \
        "$PROFILE/airootfs/etc/systemd/system/multi-user.target.wants/x-keyring.service" \
        "/etc/systemd/system/x-keyring.service"
    assert_file_contains "profile xpm.conf uses required sig level" "$PROFILE/xpm.conf" 'sig_level = "required"'
    assert_file_not_contains "profile xpm.conf has no never sig level" "$PROFILE/xpm.conf" '"never"'
    assert_file_contains "profile grub config uses kernel pkg token" "$PROFILE/grub/grub.cfg" 'vmlinuz-%KERNEL_PKG%'
    assert_file_contains "profile grub config has persistence token" "$PROFILE/grub/grub.cfg" '%PERSISTENCE_PARAMS%'
    assert_file_contains "profile loopback mounted" "$PROFILE/grub/loopback.cfg" 'img_loop='
    assert_file_contains "profile syslinux uses kernel pkg token" "$PROFILE/syslinux/syslinux.cfg" 'vmlinuz-%KERNEL_PKG%'
    assert_file_contains "profile systemd-boot KBI entry" \
        "$PROFILE/efiboot/loader/entries/01-kavrion-live.conf" 'efi      /EFI/Linux/kavrion-live.efi'
    assert_file_contains "profile uses Kavrion live initramfs" \
        "$PROFILE/profiledef.sh" 'initramfs_mode="kavrion"'
    assert_file_contains "profile keyring README" "$PROFILE/airootfs/etc/xpm/keyring/README" 'public repository signing keys'
    assert_file_exists "profile-full profiledef" "$PROFILE_FULL/profiledef.sh"
    assert_file_exists "profile-full xpm.conf" "$PROFILE_FULL/xpm.conf"
    assert_file_contains "profile-full is Hyprland" "$PROFILE_FULL/packages.x86_64" 'hyprland'
    assert_file_contains "profile-full includes pipewire" "$PROFILE_FULL/packages.x86_64" 'pipewire'
    assert_file_contains "profile-full includes waybar" "$PROFILE_FULL/packages.x86_64" 'waybar'
    assert_file_exists "profile-full hyprland overlay" \
        "$PROFILE_FULL/overlays/hyprland/etc/skel/.config/hypr/hyprland.conf"
    assert_file_exists "profile-full kitty overlay" \
        "$PROFILE_FULL/overlays/hyprland/etc/skel/.config/kitty/kitty.conf"
    assert_file_contains "profile-full xpm.conf signed" "$PROFILE_FULL/xpm.conf" 'sig_level = "required"'
    assert_file_not_contains "profile-full xpm.conf no never" "$PROFILE_FULL/xpm.conf" '"never"'
    assert_file_contains "profile-full profiledef overlay" "$PROFILE_FULL/profiledef.sh" "profile_overlays=('overlays/hyprland')"
    assert_file_contains "README documents netboot mode" "$MKXISO_DIR/README.md" 'netboot'
    assert_file_contains "README documents bootstrap mode" "$MKXISO_DIR/README.md" 'bootstrap'
    assert_file_contains "README documents rootless" "$MKXISO_DIR/README.md" 'rootless'
    assert_file_contains "README documents reproducibility" "$MKXISO_DIR/README.md" 'SOURCE_DATE_EPOCH'
    assert_file_contains "README documents signing" "$MKXISO_DIR/README.md" 'sign'
    assert_file_contains "README documents verity" "$MKXISO_DIR/README.md" 'verity'
    assert_file_contains "README documents ALA" "$MKXISO_DIR/README.md" 'ALA'
    assert_file_exists "profile pins reproducible source-date-epoch" "$PROFILE/source-date-epoch"
    assert_file_contains "profile kernel cmdline is explicit" "$PROFILE/profiledef.sh" 'systemd.firstboot=off'
    assert_file_not_contains "profile kernel cmdline is not quiet" "$PROFILE/profiledef.sh" 'quiet'
    assert_file_not_contains "grub menu title has no Linux" "$PROFILE/grub/grub.cfg" 'X Linux'
    assert_file_not_contains "efiboot entry title has no Linux" \
        "$PROFILE/efiboot/loader/entries/02-kavrion-auto.conf" 'X Linux'
    assert_file_contains "branding hook writes X identity" \
        "$PROFILE/hooks/post_packages/10-x-branding.sh" 'NAME="X"'
    assert_file_contains "branding hook masks compatibility timer" \
        "$PROFILE/hooks/post_packages/10-x-branding.sh" 'archlinux-keyring-wkd-sync.timer'
    assert_file_contains "branding hook brands systemd udevd" \
        "$PROFILE/hooks/post_packages/10-x-branding.sh" 'systemd-udevd'
    assert_file_contains "live bash profile drops to shell after xinstall" \
        "$PROFILE/airootfs/root/.bash_profile" 'dropping to the autologged shell'
    assert_file_not_contains "live bash profile does not exec xinstall" \
        "$PROFILE/airootfs/root/.bash_profile" 'exec /usr/bin/xinstall'
    assert_file_not_contains "live bash profile does not exit the shell in no_tui mode" \
        "$PROFILE/airootfs/root/.bash_profile" 'exit 0'
    assert_file_contains "live motd advertises xpm and xpm-aur" \
        "$PROFILE/airootfs/etc/motd" 'xpm-aur'
    assert_file_contains "profile defaults to UEFI systemd-boot" \
        "$PROFILE/profiledef.sh" "bootmodes=('uefi.systemd-boot')"
    assert_file_contains "bootstrap zstd is single-threaded" "$PROFILE/profiledef.sh" "'-T1'"
    assert_file_contains "online build script pins source date epoch" \
        "$WORKSPACE/scripts/build-iso-online.sh" 'source-date-epoch'
    assert_file_contains "online build script remaps rust paths" \
        "$WORKSPACE/scripts/build-iso-online.sh" '--remap-path-prefix'
    assert_file_contains "online build script normalizes PE timestamps" \
        "$WORKSPACE/scripts/build-iso-online.sh" 'normalize_pe'
    assert_file_contains "online build script locks cargo" \
        "$WORKSPACE/scripts/build-iso-online.sh" '--locked'
}

test_cli() {
    if "$MKXISO" -h >"$TMP_ROOT/help.out" 2>&1 && grep -Fq 'usage: mkxiso' "$TMP_ROOT/help.out"; then
        pass "CLI -h prints usage"
    else
        fail "CLI -h prints usage" "missing usage text"
    fi
    local -a help_terms=(
        "iso, netboot, bootstrap" "bootstrap+iso" "--dry-run" "--check" "--resume"
        "--allow-rootless" "--sign-gpg" "--sign-iso" "--cms-cert" "--offline"
        "--offline-repo" "--ala" "--mirror" "--arch" "--kavrion-live" "--secure-boot"
        "--verity" "--persistence-label" "--root-mode" "--scriptlet-mode" "--cache-dir"
        "--no-checksums" "--no-sbom" "--keep-work" "--version" "--enable-shim-lock"
        "--initramfs-mode" "--live-kernel" "--source-date-epoch" "--repo"
    )
    local term
    for term in "${help_terms[@]}"; do
        if grep -Fq -- "$term" "$TMP_ROOT/help.out"; then
            pass "help documents $term"
        else
            fail "help documents $term" "term not found"
        fi
    done
    if "$MKXISO" --version >"$TMP_ROOT/version.out" 2>&1 && grep -Fq 'mkxiso 0.2.0' "$TMP_ROOT/version.out"; then
        pass "CLI --version prints version"
    else
        fail "CLI --version prints version" "$(cat "$TMP_ROOT/version.out" 2>/dev/null)"
    fi

    run_cli_expect_fail_code "unknown option exits 2" "unknown option" 2 --definitely-invalid
    run_cli_expect_fail_code "missing profile exits 2" "no profile directory" 2 --skip-packages --no-kavrion
    run_cli_expect_fail_code "missing profile with -w exits 2" "no profile directory specified" 2 \
        --skip-packages --no-kavrion -w "$TMP_ROOT/x"
    run_cli_expect_fail_code "extra positional arg rejected" "unexpected extra argument" 2 \
        --skip-packages --no-kavrion "$PROFILE" extra

    local opt
    for opt in -A -C -D -L -m -o -p -P -w -g -G -c --arch --repo --offline-repo --ala \
        --mirror --root-mode --scriptlet-mode --initramfs-mode --live-kernel --xpm-bin \
        --xpkg-bin --source-date-epoch --persistence-label --ext4-size --cache-dir \
        --sign-gpg --gpg-homedir --gpg-sender --cms-cert --cms-key --cms-ca \
        --sign-pe-cert --sign-pe-key --shim-efi --kavrion-kernel-efi --kavrion-initramfs; do
        run_cli_expect_fail_code "option $opt requires argument" "requires an argument" 2 "$opt"
    done

    run_cli_expect_fail_code "invalid build mode rejected" "unsupported build mode" 2 \
        -m bogus --skip-packages --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "invalid arch rejected" "unsupported architecture" 2 \
        --arch riscv64 --skip-packages --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "invalid root mode rejected" "invalid root mode" 2 \
        --root-mode magic --skip-packages --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "invalid scriptlet mode rejected" "invalid scriptlet mode" 2 \
        --scriptlet-mode magic --skip-packages --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "invalid initramfs mode rejected" "invalid initramfs mode" 2 \
        --initramfs-mode magic --skip-packages --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "invalid live kernel rejected" "invalid live kernel" 2 \
        --live-kernel magic --skip-packages --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "invalid ALA date rejected" "invalid --ala date" 2 \
        --ala 2024-01-01 --skip-packages --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "invalid source date epoch rejected" "must be a Unix timestamp" 2 \
        --source-date-epoch abc --skip-packages --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "invalid ext4 size rejected" "invalid --ext4-size" 2 \
        --ext4-size 12XB --skip-packages --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "invalid persistence label rejected" "invalid --persistence-label" 2 \
        --persistence-label 'bad label' --skip-packages --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "invalid --repo value rejected" "invalid --repo value" 2 \
        --repo "missing-equals" --skip-packages --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "invalid -c entry count rejected" "requires 'cert key [ca]'" 2 \
        -c "onlyone" --skip-packages --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "conflicting kavrion live options rejected" "conflicts with --live-kernel" 2 \
        --kavrion-live --live-kernel arch --skip-packages --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "missing prebuilt root rejected" "prebuilt root directory does not exist" 1 \
        --prebuilt-root "$TMP_ROOT/no-such-root" --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "missing initramfs override rejected" "initramfs override does not exist" 1 \
        --initramfs "$TMP_ROOT/no-initramfs" --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "missing kernel override rejected" "kernel override does not exist" 1 \
        --kernel "$TMP_ROOT/no-kernel" --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "missing xpm binary rejected" "xpm binary does not exist" 1 \
        --xpm-bin "$TMP_ROOT/no-xpm" --dry-run --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "missing xpkg binary rejected" "xpkg binary does not exist" 1 \
        --xpkg-bin "$TMP_ROOT/no-xpkg" --dry-run --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "missing offline repo directory rejected" "offline repository directory does not exist" 1 \
        --offline-repo "$TMP_ROOT/no-repo" --check --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "missing signing key rejected" "signing key file does not exist" 1 \
        --sign-gpg "$TMP_ROOT/no-key.gpg" --check --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "sign without key rejected" "signing requested without" 1 \
        --sign-iso --check --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "secure boot without cert/key rejected" "secure boot requested but" 1 \
        --secure-boot --check --no-kavrion "$PROFILE"
    run_cli_expect_fail_code "shim without cert/key rejected" "shim EFI binary does not exist" 1 \
        --shim-efi "$TMP_ROOT/no-shim.efi" --check --no-kavrion "$PROFILE"
}

test_dry_run() {
    local work="$TMP_ROOT/dry-work" out="$TMP_ROOT/dry-out"
    rm -rf -- "$work" "$out"
    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "dry-run profile succeeds" --dry-run --no-kavrion \
        -w "$work" -o "$out" "$PROFILE"
    local out_file="$LAST_OUT"
    assert_path_absent "dry-run does not create work dir" "$work"
    assert_path_absent "dry-run does not create out dir" "$out"
    local needle
    for needle in "plan (dry-run" "arch: x86_64" "buildmodes: iso" \
        "bootmodes: uefi.systemd-boot" "iso_name: kavrion" "install_dir: arch" \
        "image_type: squashfs" "xpm_config:" "siglevels: package=required database=optional" \
        "initramfs_mode: kavrion live_kernel: kavrion-kernel" "root_strategy: auto" \
        "expected outputs:" "dry-run complete"; do
        assert_file_contains "dry-run plan reports $needle" "$out_file" "$needle"
    done
    assert_file_contains "dry-run plan lists ISO path" "$out_file" "$out/kavrion-2023.11.14-x86_64.iso"
    SOURCE_DATE_EPOCH= run_cli_expect_ok "dry-run falls back to profile source-date-epoch" --dry-run --no-kavrion \
        -w "$TMP_ROOT/default-epoch-work" -o "$TMP_ROOT/default-epoch-out" "$PROFILE"
    assert_file_contains "profile epoch pins ISO version" "$LAST_OUT" "kavrion-2026.12.20-x86_64.iso"

    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "check profile succeeds" --check --no-kavrion "$PROFILE"
    assert_file_contains "check prints OK" "$LAST_OUT" "check OK"
    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "dry-run profile-full succeeds" --dry-run --no-kavrion "$PROFILE_FULL"
    assert_file_contains "profile-full plan name" "$LAST_OUT" "iso_name: kavrion-full"
    local full_pkg_count
    full_pkg_count="$(grep -cve '^[[:space:]]*$' -e '^[[:space:]]*#' "$PROFILE_FULL/packages.x86_64")"
    assert_file_contains "profile-full plan packages count" "$LAST_OUT" "packages: $full_pkg_count"

    local aarch_dir="$TMP_ROOT/arm-profile"
    make_profile_copy "$aarch_dir" >/dev/null
    sed -i "s/^bootmodes=.*/bootmodes=('uefi.systemd-boot')/" "$aarch_dir/profiledef.sh"
    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "dry-run aarch64 profile succeeds" \
        --dry-run --arch aarch64 --no-kavrion "$aarch_dir"
    assert_file_contains "dry-run aarch64 arch reported" "$LAST_OUT" "arch: aarch64"
    assert_file_contains "dry-run aarch64 ISO name" "$LAST_OUT" "kavrion-2023.11.14-aarch64.iso"

    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "dry-run netboot mode succeeds" \
        --dry-run --no-kavrion -m netboot -w "$work" -o "$out" "$PROFILE"
    assert_file_contains "dry-run netboot output path" "$LAST_OUT" "-netboot"
    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "dry-run bootstrap+iso mode succeeds" \
        --dry-run --no-kavrion -m bootstrap+iso -w "$work" -o "$out" "$PROFILE"
    assert_file_contains "dry-run bootstrap+iso plan has both modes" "$LAST_OUT" "buildmodes: bootstrap iso"
    assert_file_contains "dry-run bootstrap+iso bootstrap output" "$LAST_OUT" "-bootstrap-"
    assert_file_contains "dry-run bootstrap+iso ISO output" "$LAST_OUT" ".iso"

    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "dry-run with overrides succeeds" \
        --dry-run --no-kavrion -A "App X" -P "Pub Y" -L "LAB_OVR" -D "dirx" -p "extra1 extra2" \
        -w "$work" -o "$out" "$PROFILE"
    assert_file_contains "dry-run override label" "$LAST_OUT" "iso_label: LAB_OVR"
    assert_file_contains "dry-run override install_dir" "$LAST_OUT" "install_dir: dirx"
    local profile_pkg_count
    profile_pkg_count="$(grep -cve '^[[:space:]]*$' -e '^[[:space:]]*#' "$PROFILE/packages.x86_64")"
    assert_file_contains "dry-run override packages count" "$LAST_OUT" "packages: $((profile_pkg_count + 2))"

    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "dry-run persistence option succeeds" \
        --dry-run --no-kavrion --persistence-label persist9 -w "$work" -o "$out" "$PROFILE"
    assert_file_contains "dry-run persistence params" "$LAST_OUT" "cow_label=persist9"

    mkdir -p "$TMP_ROOT/offline-repo"
    printf 'db\n' >"$TMP_ROOT/offline-repo/arch.db"
    printf 'files\n' >"$TMP_ROOT/offline-repo/arch.files"
    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "dry-run ALA/mirror/repo options succeed" \
        --dry-run --no-kavrion --ala 2024/01/01 --mirror https://mirror.example \
        --repo "kavrion=https://repo.example/kavrion" -w "$work" -o "$out" "$PROFILE"
    assert_file_contains "dry-run ALA reported" "$LAST_OUT" "ala=2024/01/01"
    assert_file_contains "dry-run extra repo counted" "$LAST_OUT" "extra=1"
    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "dry-run offline-repo option succeeds" \
        --dry-run --no-kavrion --offline-repo "$TMP_ROOT/offline-repo" -w "$work" -o "$out" "$PROFILE"
    assert_file_contains "dry-run offline repo reported" "$LAST_OUT" "offline_repo=$TMP_ROOT/offline-repo"
    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "dry-run verity option succeeds" \
        --dry-run --no-kavrion --verity -w "$work" -o "$out" "$PROFILE"
    assert_file_contains "dry-run verity reported" "$LAST_OUT" "verity: 1"

    local nbprof="$TMP_ROOT/nbprof"
    make_profile_copy "$nbprof" >/dev/null
    sed -i "s/^bootmodes=.*/bootmodes=()/" "$nbprof/profiledef.sh"
    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "dry-run netboot without bootmodes succeeds" \
        --dry-run --no-kavrion -m netboot -w "$work" -o "$out" "$nbprof"
    assert_file_contains "dry-run netboot no bootmodes" "$LAST_OUT" "bootmodes: none"

    local custom_iso_prof="$TMP_ROOT/custom-iso-prof"
    make_profile_copy "$custom_iso_prof" >/dev/null
    sed -i 's/^iso_file=.*/iso_file="custom-iso-%ARCH%.iso"/' "$custom_iso_prof/profiledef.sh"
    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "dry-run custom iso_file succeeds" \
        --dry-run --no-kavrion -w "$work" -o "$out" "$custom_iso_prof"
    assert_file_contains "dry-run custom iso_file reported" "$LAST_OUT" "iso_file: custom-iso-x86_64.iso"
    assert_file_contains "dry-run custom iso_file output path" "$LAST_OUT" "$out/custom-iso-x86_64.iso"

    run_cli_expect_ok "dry-run explicit source-date-epoch succeeds" \
        --dry-run --no-kavrion --source-date-epoch 1600000000 -w "$work" -o "$out" "$PROFILE"
    assert_file_contains "dry-run explicit epoch reported" "$LAST_OUT" "source_date_epoch: 1600000000"

    if setup_signing_material && setup_cms_material; then
        SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "dry-run GPG and CMS options succeed" \
            --dry-run --no-kavrion --sign-gpg "$GPG_SECRET" --sign-iso \
            --cms-cert "$CMS_CERT" --cms-key "$CMS_KEY" -w "$work" -o "$out" "$PROFILE"
        assert_file_contains "dry-run reports GPG key" "$LAST_OUT" "$GPG_SECRET"
        assert_file_contains "dry-run reports CMS enabled" "$LAST_OUT" "cms=1"
        assert_file_contains "dry-run reports ISO signing" "$LAST_OUT" "sign_iso=1"
        SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "dry-run individual cms options succeed" \
            --dry-run --no-kavrion --cms-cert "$CMS_CERT" --cms-key "$CMS_KEY" \
            -w "$work" -o "$out" "$PROFILE"
        assert_file_contains "dry-run individual cms enables signing" "$LAST_OUT" "cms=1"
    else
        skip "dry-run signing options" "signing material generation failed"
    fi
}
