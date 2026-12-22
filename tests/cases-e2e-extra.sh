#!/usr/bin/env bash
# End-to-end tests for image types, profile hooks/overlays, full profile and aarch64.

test_e2e_images() {
    local prof="$TMP_ROOT/erofs-prof"
    make_profile_copy "$prof" >/dev/null
    sed -i 's/^airootfs_image_type=.*/airootfs_image_type="erofs"/' "$prof/profiledef.sh"
    sed -i "s/^airootfs_image_tool_options=.*/airootfs_image_tool_options=('-z' 'zstd')/" "$prof/profiledef.sh"
    local work="$TMP_ROOT/erofs-work" out="$TMP_ROOT/erofs-out"
    SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" --prebuilt-root "$SYNTH_ROOT" --no-kavrion \
        -w "$work" -o "$out" "$prof" >"$TMP_ROOT/erofs.log" 2>&1 || true
    local erofs="$work/iso/arch/x86_64/airootfs.erofs"
    if [[ -s "$erofs" ]]; then
        pass "erofs image produced"
    else
        fail "erofs image produced" "$(tail -n 4 "$TMP_ROOT/erofs.log" | tr '\n' ' ')"
    fi
    if file "$erofs" 2>/dev/null | grep -q 'EROFS filesystem'; then
        pass "erofs image identified by file"
    else
        fail "erofs image identified by file" "$(file "$erofs" 2>/dev/null)"
    fi
    assert_path_absent "erofs build does not produce sfs" "$work/iso/arch/x86_64/airootfs.sfs"
    assert_file_exists "erofs sha512 present" "$work/iso/arch/x86_64/airootfs.sha512"
    if (cd "$work/iso/arch/x86_64" && sha512sum -c airootfs.sha512 >/dev/null 2>&1); then
        pass "erofs sha512 verifies"
    else
        fail "erofs sha512 verifies" "checksum mismatch"
    fi
    assert_file_contains "erofs build-info image type" \
        "$out/kavrion-2023.11.14-x86_64.build.json" '"image_type": "erofs"'
    local iso_list="$TMP_ROOT/erofs-list.txt"
    xorriso -no_rc -indev "$out/kavrion-2023.11.14-x86_64.iso" -find / -maxdepth 5 >"$iso_list" 2>/dev/null
    assert_file_contains "erofs ISO contains image" "$iso_list" "/arch/x86_64/airootfs.erofs"

    # ext4+squashfs plus dm-verity.
    local extprof="$TMP_ROOT/ext4-prof"
    make_profile_copy "$extprof" >/dev/null
    sed -i 's/^airootfs_image_type=.*/airootfs_image_type="ext4+squashfs"/' "$extprof/profiledef.sh"
    printf 'ext4_image_size="16M"\n' >>"$extprof/profiledef.sh"
    local ew="$TMP_ROOT/ext4-work" eo="$TMP_ROOT/ext4-out"
    SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" --prebuilt-root "$SYNTH_ROOT" --no-kavrion --verity \
        -w "$ew" -o "$eo" "$extprof" >"$TMP_ROOT/ext4.log" 2>&1 || true
    local sfs="$ew/iso/arch/x86_64/airootfs.sfs"
    if [[ -s "$sfs" ]]; then
        pass "ext4+squashfs image produced"
    else
        fail "ext4+squashfs image produced" "$(tail -n 4 "$TMP_ROOT/ext4.log" | tr '\n' ' ')"
    fi
    assert_path_absent "ext4 temporary image removed" "$ew/iso/arch/x86_64/airootfs.ext4"
    if unsquashfs -ll "$sfs" 2>/dev/null | grep -q 'airootfs.ext4'; then
        pass "ext4+squashfs wraps ext4 image"
    else
        fail "ext4+squashfs wraps ext4 image" "airootfs.ext4 not inside sfs"
    fi
    if (cd "$ew/iso/arch/x86_64" && sha512sum -c airootfs.sha512 >/dev/null 2>&1); then
        pass "ext4+squashfs sha512 verifies"
    else
        fail "ext4+squashfs sha512 verifies" "checksum mismatch"
    fi
    local roothash_file="$sfs.roothash"
    local hash_file="$sfs.verity"
    assert_file_exists "verity roothash produced" "$roothash_file"
    assert_file_exists "verity hash tree produced" "$hash_file"
    if [[ -s "$roothash_file" && -s "$hash_file" ]] \
        && veritysetup verify "$sfs" "$hash_file" "$(tr -d '\n' <"$roothash_file")" >/dev/null 2>&1; then
        pass "dm-verity root hash verifies"
    else
        fail "dm-verity root hash verifies" "verification failed"
    fi
    assert_file_contains "verity build-info true" \
        "$eo/kavrion-2023.11.14-x86_64.build.json" '"verity": true'
    assert_file_contains "ext4 image type build-info" \
        "$eo/kavrion-2023.11.14-x86_64.build.json" '"image_type": "ext4+squashfs"'
}

test_e2e_custom_hooks_and_overlays() {
    local prof="$TMP_ROOT/custom-prof"
    make_profile_copy "$prof" >/dev/null
    mkdir -p "$prof/overlays/pre/etc" "$prof/overlays/post/etc" \
        "$prof/hooks/pre_build" "$prof/hooks/post_rootfs" "$prof/hooks/post_build"
    printf 'pre-overlay\n' >"$prof/overlays/pre/etc/custom-pre.conf"
    printf 'post-overlay\n' >"$prof/overlays/post/etc/custom-post.conf"
    printf 'target payload\n' >"$prof/target.bin"
    cat >"$prof/hooks/pre_build/10-pre.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s:%s\n' "$MKXISO_STAGE" "$MKXISO_ARCH" >> "$MKXISO_OUT_DIR/hooks.log"
EOF
    cat >"$prof/hooks/post_rootfs/20-rootfs.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$MKXISO_STAGE" >> "$MKXISO_OUT_DIR/hooks.log"
EOF
    cat >"$prof/hooks/post_build/30-post.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$MKXISO_STAGE" >> "$MKXISO_OUT_DIR/hooks.log"
EOF
    chmod +x "$prof"/hooks/*/*.sh
    {
        printf "profile_overlays=('overlays/pre')\n"
        printf "profile_overlays_after=('overlays/post')\n"
        printf "file_permissions+=(['/opt/secret/']='0:0:700')\n"
    } >>"$prof/profiledef.sh"
    sed -i 's/^target_image=.*/target_image="target.bin"/' "$prof/profiledef.sh"
    sed -i "s/^cleanup_extra=.*/cleanup_extra=('\\/var\\/cache\\/remove-me')/" "$prof/profiledef.sh"

    local work="$TMP_ROOT/custom-work" out="$TMP_ROOT/custom-out"
    local log="$TMP_ROOT/custom.log"
    if ! SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" --prebuilt-root "$SYNTH_ROOT" --no-kavrion \
        -D custom -L TEST_LABEL -P "Test Publisher" -A "Test App" \
        --persistence-label persist1 --no-checksums --no-sbom \
        -w "$work" -o "$out" "$prof" >"$log" 2>&1; then
        fail "custom hooks profile build" "$(tail -n 6 "$log" | tr '\n' ' ')"
        return 0
    fi
    pass "custom hooks profile build"
    local iso="$out/kavrion-2023.11.14-x86_64.iso"
    assert_file_exists "custom build ISO produced" "$iso"
    assert_path_absent "no-checksums omits ISO sha256" "$iso.sha256"
    assert_path_absent "no-checksums omits ISO sha512" "$iso.sha512"
    local iso_list="$TMP_ROOT/custom-list.txt"
    xorriso -no_rc -indev "$iso" -find / -maxdepth 5 >"$iso_list" 2>/dev/null
    assert_file_contains "custom install dir version" "$iso_list" "/custom/version"
    assert_file_contains "custom install dir rootfs" "$iso_list" "/custom/x86_64/airootfs.sfs"
    assert_file_contains "custom install dir kernel" "$iso_list" "/custom/boot/x86_64/vmlinuz-linux"
    assert_path_absent "custom install dir replaces arch" "$work/iso/arch/version"
    assert_path_absent "no-sbom omits SBOM from ISO tree" "$work/iso/custom/sbom.spdx.json"
    assert_file_contains "custon grub cfg install dir" "$work/iso/boot/grub/grub.cfg" "archisobasedir=custom"
    assert_file_contains "custom grub cfg persistence" "$work/iso/boot/grub/grub.cfg" "cow_label=persist1"
    assert_file_not_contains "custom grub cfg no persistence placeholder" \
        "$work/iso/boot/grub/grub.cfg" "%PERSISTENCE_PARAMS%"
    assert_file_contains "custom syslinux cfg install dir" "$work/iso/boot/syslinux/syslinux.cfg" \
        "archisobasedir=custom"
    assert_file_contains "custom syslinux cfg persistence" "$work/iso/boot/syslinux/syslinux.cfg" \
        "cow_label=persist1"
    assert_file_exists "custom rootfs sha512 still produced" "$work/iso/custom/x86_64/airootfs.sha512"

    local pvd="$TMP_ROOT/custom-pvd.txt"
    xorriso -no_rc -indev "$iso" -pvd_info >"$pvd" 2>/dev/null
    assert_file_contains "CLI label override applied" "$pvd" "TEST_LABEL"
    assert_file_contains "CLI publisher override applied" "$pvd" "TEST PUBLISHER"
    assert_file_contains "CLI application override applied" "$pvd" "TEST APP"

    local root="$work/x86_64/airootfs"
    assert_file_contains "pre overlay applied" "$root/etc/custom-pre.conf" "pre-overlay"
    assert_file_contains "post overlay applied" "$root/etc/custom-post.conf" "post-overlay"
    assert_file_contains "target image staged" "$root/root/x-target.tar.zst" "target payload"
    assert_path_absent "cleanup_extra removed cache" "$root/var/cache/remove-me"
    assert_file_contains "non-cleanup cache preserved" "$root/var/cache/keep-me" "keep"
    assert_file_not_contains "second airootfs overlay overrides prebuilt file" \
        "$root/root/.bash_profile" "OLD PROFILE"
    assert_file_contains "profile bash_profile present" "$root/root/.bash_profile" "X installer"
    assert_eq "recursive file_permissions directory mode" "700" "$(stat -c '%a' "$root/opt/secret")"
    assert_eq "recursive file_permissions file mode" "700" "$(stat -c '%a' "$root/opt/secret/file")"
    assert_file_contains "pre_build hook ran" "$out/hooks.log" "pre_build:x86_64"
    assert_file_contains "post_rootfs hook ran" "$out/hooks.log" "post_rootfs"
    assert_file_contains "post_build hook ran" "$out/hooks.log" "post_build"
    assert_file_contains "custom build-info install_dir" \
        "$out/kavrion-2023.11.14-x86_64.build.json" '"install_dir": "custom"'
    assert_file_contains "custom build-info persistence" \
        "$out/kavrion-2023.11.14-x86_64.build.json" '"persistence_label": "persist1"'
}

test_e2e_profile_full_and_aarch64() {
    local fullprof="$TMP_ROOT/full-prof"
    make_profile_from "$PROFILE_FULL" "$fullprof" >/dev/null
    local work="$TMP_ROOT/full-work" out="$TMP_ROOT/full-out"
    local log="$TMP_ROOT/full.log"
    SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" --prebuilt-root "$SYNTH_ROOT" --no-kavrion \
        -w "$work" -o "$out" "$fullprof" >"$log" 2>&1 || true
    if [[ -s "$out/kavrion-full-2023.11.14-x86_64.iso" ]]; then
        pass "profile-full ISO produced"
    else
        fail "profile-full ISO produced" "$(tail -n 4 "$log" | tr '\n' ' ')"
    fi
    local root="$work/x86_64/airootfs"
    assert_file_exists "profile-full copies hyprland overlay" \
        "$root/etc/skel/.config/hypr/hyprland.conf"
    assert_file_contains "profile-full hyprland overlay content" \
        "$root/etc/skel/.config/hypr/hyprland.conf" "monitor="
    assert_file_exists "profile-full copies kitty overlay" "$root/etc/skel/.config/kitty/kitty.conf"
    assert_file_exists "profile-full copies waybar overlay" "$root/etc/skel/.config/waybar/config"
    assert_file_exists "profile-full installs keyring service" \
        "$root/etc/systemd/system/x-keyring.service"
    assert_file_contains "profile-full build-info name" \
        "$out/kavrion-full-2023.11.14-x86_64.build.json" '"iso_name": "kavrion-full"'
    assert_file_contains "profile-full build-info image" \
        "$out/kavrion-full-2023.11.14-x86_64.build.json" '"rootfs_image": "airootfs.sfs"'

    # AArch64 ISO with systemd-boot (using the prebuilt aa64 EFI binary in the root).
    local armprof="$TMP_ROOT/arm-build-prof"
    make_profile_copy "$armprof" >/dev/null
    sed -i "s/^bootmodes=.*/bootmodes=('uefi.systemd-boot')/" "$armprof/profiledef.sh"
    local aw="$TMP_ROOT/arm-work" ao="$TMP_ROOT/arm-out"
    SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" --arch aarch64 --prebuilt-root "$SYNTH_ROOT" --no-kavrion \
        -w "$aw" -o "$ao" "$armprof" >"$TMP_ROOT/arm.log" 2>&1 || true
    local armiso="$ao/kavrion-2023.11.14-aarch64.iso"
    if [[ -s "$armiso" ]]; then
        pass "aarch64 ISO produced"
    else
        fail "aarch64 ISO produced" "$(tail -n 4 "$TMP_ROOT/arm.log" | tr '\n' ' ')"
    fi
    local arm_list="$TMP_ROOT/arm-list.txt"
    xorriso -no_rc -indev "$armiso" -find / -maxdepth 5 >"$arm_list" 2>/dev/null || true
    assert_file_contains "aarch64 ISO EFI binary" "$arm_list" "/EFI/BOOT/BOOTAA64.EFI"
    assert_path_absent "aarch64 ISO has no x64 EFI binary" "$aw/iso/EFI/BOOT/BOOTx64.EFI"
    assert_file_contains "aarch64 ISO rootfs path" "$arm_list" "/arch/aarch64/airootfs.sfs"
    assert_file_contains "aarch64 ISO kernel path" "$arm_list" "/arch/boot/aarch64/vmlinuz-linux"
    assert_file_contains "aarch64 ISO loader entry" "$arm_list" "/loader/entries/01-kavrion-linux.conf"
    assert_file_contains "aarch64 loader entry rendered" "$arm_list" "/loader/loader.conf"
    assert_file_contains "aarch64 entry points to aarch64 kernel" \
        "$aw/iso/loader/entries/01-kavrion-linux.conf" "/arch/boot/aarch64/vmlinuz-linux"
    assert_file_contains "aarch64 build-info arch" \
        "$ao/kavrion-2023.11.14-aarch64.build.json" '"arch": "aarch64"'
    assert_file_contains "aarch64 build-info iso filename" \
        "$ao/kavrion-2023.11.14-aarch64.build.json" '"iso_file": "kavrion-2023.11.14-aarch64.iso"'
}

test_e2e_kavrion_live() {
    local prof="$TMP_ROOT/kl-prof"
    make_profile_copy "$prof" >/dev/null
    sed -i "s/^bootmodes=.*/bootmodes=('uefi.systemd-boot')/" "$prof/profiledef.sh"
    printf 'MZ fake kavrion kbi\n' >"$TMP_ROOT/kbi.efi"
    printf '070701fakecpio' >"$TMP_ROOT/initramfs.cpio"
    local work="$TMP_ROOT/kl-work" out="$TMP_ROOT/kl-out"
    local log="$TMP_ROOT/kl.log"
    SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" --prebuilt-root "$SYNTH_ROOT" --no-kavrion --kavrion-live \
        --kavrion-kernel-efi "$TMP_ROOT/kbi.efi" --kavrion-initramfs "$TMP_ROOT/initramfs.cpio" \
        -w "$work" -o "$out" "$prof" >"$log" 2>&1 || true
    local iso="$out/kavrion-2023.11.14-x86_64.iso"
    if [[ -s "$iso" ]]; then
        pass "kavrion-live ISO produced"
    else
        fail "kavrion-live ISO produced" "$(tail -n 4 "$log" | tr '\n' ' ')"
    fi
    local iso_list="$TMP_ROOT/kl-list.txt"
    xorriso -no_rc -indev "$iso" -find / -maxdepth 5 >"$iso_list" 2>/dev/null || true
    assert_file_contains "kavrion-live ISO has KBI" "$iso_list" "/EFI/Linux/kavrion-live.efi"
    assert_file_contains "kavrion-live ISO has initramfs" "$iso_list" "/arch/boot/x86_64/initramfs-kavrion.img"
    assert_file_exists "kavrion-live loader entry created" "$work/iso/loader/entries/03-kavrion-live.conf"
    assert_file_contains "kavrion-live loader entry points to KBI" \
        "$work/iso/loader/entries/03-kavrion-live.conf" "efi      /EFI/Linux/kavrion-live.efi"
    assert_file_contains "kavrion-live build-info flag" \
        "$out/kavrion-2023.11.14-x86_64.build.json" '"kavrion_live": true'

    run_cli_expect_fail "kavrion-live rejects missing KBI" "requires a Kavrion KBI/EFI image" \
        --prebuilt-root "$SYNTH_ROOT" --no-kavrion --kavrion-live \
        --kavrion-kernel-efi "$TMP_ROOT/missing-kbi.efi" --kavrion-initramfs "$TMP_ROOT/initramfs.cpio" \
        -w "$TMP_ROOT/kl-bad1" -o "$TMP_ROOT/kl-out1" "$prof"
    printf 'not a PE image\n' >"$TMP_ROOT/bad-kbi.efi"
    run_cli_expect_fail "kavrion-live rejects non-PE kernel" "not a PE/EFI image" \
        --prebuilt-root "$SYNTH_ROOT" --no-kavrion --kavrion-live \
        --kavrion-kernel-efi "$TMP_ROOT/bad-kbi.efi" --kavrion-initramfs "$TMP_ROOT/initramfs.cpio" \
        -w "$TMP_ROOT/kl-bad2" -o "$TMP_ROOT/kl-out2" "$prof"
    printf 'plain text initramfs\n' >"$TMP_ROOT/bad-initramfs.cpio"
    run_cli_expect_fail "kavrion-live rejects invalid initramfs" "does not look like cpio" \
        --prebuilt-root "$SYNTH_ROOT" --no-kavrion --kavrion-live \
        --kavrion-kernel-efi "$TMP_ROOT/kbi.efi" --kavrion-initramfs "$TMP_ROOT/bad-initramfs.cpio" \
        -w "$TMP_ROOT/kl-bad3" -o "$TMP_ROOT/kl-out3" "$prof"
    local biosprof="$TMP_ROOT/kl-bios-prof"
    make_profile_copy "$biosprof" >/dev/null
    sed -i -e "s/^bootmodes=.*/bootmodes=('bios.syslinux')/" \
        -e 's/^live_kernel_package=.*/live_kernel_package="kavrion-kernel"/' \
        -e 's/^live_kernel_pkgbase=.*/live_kernel_pkgbase="kavrion-kernel"/' \
        "$biosprof/profiledef.sh"
    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_fail "kavrion-live rejects BIOS bootmode" "requires UEFI bootmodes" \
        --check --no-kavrion --kavrion-live "$biosprof"
}
