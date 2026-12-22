#!/usr/bin/env bash
# End-to-end tests: baseline ISO, reproducibility, resume, bootstrap and netboot.

test_e2e_baseline() {
    local work="$TMP_ROOT/base-work" out="$TMP_ROOT/base-out"
    local log="$TMP_ROOT/base.log"
    if ! SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" --prebuilt-root "$SYNTH_ROOT" --no-kavrion \
        -w "$work" -o "$out" "$BASE_PROFILE" >"$log" 2>&1; then
        fail "e2e prebuilt build" "$(tail -n 6 "$log" | tr '\n' ' ')"
        return 0
    fi
    pass "e2e prebuilt build"

    local iso=""
    iso="$(find "$out" -maxdepth 1 -name '*.iso' -print -quit)"
    if [[ -n "$iso" && -s "$iso" ]]; then
        pass "e2e ISO produced"
    else
        fail "e2e ISO produced" "no non-empty ISO in $out"
        return 0
    fi
    assert_eq "e2e ISO naming" "$out/kavrion-2023.11.14-x86_64.iso" "$iso"

    local iso_list="$TMP_ROOT/iso-list.txt"
    xorriso -no_rc -indev "$iso" -find / -maxdepth 5 >"$iso_list" 2>/dev/null
    local needle
    for needle in "/arch/x86_64/airootfs.sfs" "/arch/x86_64/airootfs.sha512" \
        "/arch/x86_64/airootfs.sha256" "/arch/boot/x86_64/vmlinuz-linux" \
        "/arch/boot/x86_64/initramfs-linux.img" "/arch/pkglist.x86_64.txt" \
        "/arch/sbom.spdx.json" "/arch/version" "/arch/grubenv" \
        "/boot/grub/grub.cfg" "/boot/grub/grubenv" "/boot/grub/loopback.cfg" \
        "/boot/syslinux/syslinux.cfg" "/EFI/BOOT/BOOTx64.EFI" \
        "/boot/2023-11-14-22-13-20-00.uuid"; do
        assert_file_contains "ISO contains $needle" "$iso_list" "$needle"
    done
    if [[ -d /usr/lib/grub/i386-efi ]]; then
        assert_file_contains "ISO contains IA32 EFI boot binary" "$iso_list" "/EFI/BOOT/BOOTIA32.EFI"
    fi
    assert_file_contains "ISO contains syslinux isolinux.bin" "$iso_list" "/boot/syslinux/isolinux.bin"
    assert_file_contains "ISO contains lpxelinux" "$iso_list" "/boot/syslinux/lpxelinux.0"

    assert_file_contains "grub config rendered kernel path" "$work/iso/boot/grub/grub.cfg" \
        "/arch/boot/x86_64/vmlinuz-linux"
    assert_file_contains "grub config rendered search uuid" "$work/iso/boot/grub/grub.cfg" \
        "archisosearchuuid=2023-11-14-22-13-20-00"
    assert_file_not_contains "grub config has no template left" "$work/iso/boot/grub/grub.cfg" "%ARCH%"
    assert_file_not_contains "grub config has no persistence placeholder" \
        "$work/iso/boot/grub/grub.cfg" "%PERSISTENCE_PARAMS%"
    assert_file_contains "loopback config rendered" "$work/iso/boot/grub/loopback.cfg" "img_loop="
    assert_file_contains "syslinux config rendered" "$work/iso/boot/syslinux/syslinux.cfg" "archisobasedir=arch"
    assert_file_contains "syslinux config uses search uuid" "$work/iso/boot/syslinux/syslinux.cfg" \
        "archisosearchuuid=2023-11-14-22-13-20-00"

    assert_eq "grubenv full size" "1024" "$(wc -c <"$work/iso/boot/grub/grubenv" | tr -d ' ')"
    assert_file_contains "grubenv full label" "$work/iso/boot/grub/grubenv" "ARCHISO_LABEL=KAVRION_"
    assert_file_contains "grubenv full install dir" "$work/iso/boot/grub/grubenv" "INSTALL_DIR=arch"
    assert_eq "grubenv limited size" "1024" "$(wc -c <"$work/iso/arch/grubenv" | tr -d ' ')"
    assert_eq "version file content" "2023.11.14" "$(tr -d '\n' <"$work/iso/arch/version")"
    assert_eq "search uuid file exists" "" "$(cat "$work/iso/boot/2023-11-14-22-13-20-00.uuid")"

    assert_file_contains "os-release has IMAGE_ID" "$work/x86_64/airootfs/etc/os-release" "IMAGE_ID=kavrion"
    assert_file_contains "os-release has IMAGE_VERSION" "$work/x86_64/airootfs/etc/os-release" "IMAGE_VERSION=2023.11.14"
    assert_eq "machine-id is uninitialized" "uninitialized" "$(tr -d '\n' <"$work/x86_64/airootfs/etc/machine-id")"
    assert_eq "root/boot is empty after cleanup" "" "$(find "$work/x86_64/airootfs/boot" -mindepth 1 -print 2>/dev/null)"
    assert_eq "root permissions from file_permissions" "750" "$(stat -c '%a' "$work/x86_64/airootfs/root")"
    assert_eq "shadow permissions from file_permissions" "400" "$(stat -c '%a' "$work/x86_64/airootfs/etc/shadow")"
    assert_eq "shadow last-change day normalized to build epoch" "$((EPOCH / 86400))" \
        "$(awk -F: 'NR==1 {print $3}' "$work/x86_64/airootfs/etc/shadow")"
    assert_path_absent "xpm journal removed from rootfs" "$work/x86_64/airootfs/var/lib/xpm/journal"
    assert_eq "xpm build keyring removed from rootfs" "" \
        "$(find "$work/x86_64/airootfs/etc/xpm/gnupg" -mindepth 1 -print 2>/dev/null)"
    assert_eq "xpm keyring dir mode preserved" "700" "$(stat -c '%a' "$work/x86_64/airootfs/etc/xpm/gnupg")"
    assert_path_absent "ldconfig aux-cache removed" "$work/x86_64/airootfs/var/cache/ldconfig/aux-cache"
    assert_path_absent "sysusers passwd backup removed" "$work/x86_64/airootfs/etc/passwd-"
    assert_path_absent "sysusers shadow backup removed" "$work/x86_64/airootfs/etc/shadow-"
    assert_path_absent "sysusers lock removed" "$work/x86_64/airootfs/etc/.pwd.lock"
    assert_file_contains "live os-release uses X identity" "$work/x86_64/airootfs/usr/lib/os-release" 'NAME="X"'
    assert_file_not_contains "live os-release has no X Linux" "$work/x86_64/airootfs/usr/lib/os-release" 'X Linux'
    assert_file_contains "live issue uses X (Kavrion)" "$work/x86_64/airootfs/etc/issue" 'X (Kavrion)'
    assert_file_contains "live motd branded X" "$work/x86_64/airootfs/etc/motd" 'X live medium (Kavrion kernel)'
    assert_file_not_contains "live motd has no X Linux" "$work/x86_64/airootfs/etc/motd" 'X Linux'
    assert_path_absent "live arch-release removed" "$work/x86_64/airootfs/etc/arch-release"
    assert_symlink "live keyring timer masked" \
        "$work/x86_64/airootfs/etc/systemd/system/archlinux-keyring-wkd-sync.timer" "/dev/null"
    assert_file_contains "grub menu title has X (Kavrion)" "$work/iso/boot/grub/grub.cfg" "X (Kavrion) install medium"
    if grep -Eq '^(menuentry|MENU LABEL|MENU TITLE|title)[[:space:]].*(Linux|Arch)' \
        "$work/iso/boot/grub/grub.cfg" "$work/iso/boot/grub/loopback.cfg" \
        "$work/iso/boot/syslinux/syslinux.cfg" 2>/dev/null; then
        fail "rendered boot menu titles have no Linux/Arch" "forbidden brand in boot title"
    else
        pass "rendered boot menu titles have no Linux/Arch"
    fi
    assert_eq "script permissions from file_permissions" "755" "$(stat -c '%a' "$work/x86_64/airootfs/root/.zlogin")"
    assert_eq "machine-id permissions" "444" "$(stat -c '%a' "$work/x86_64/airootfs/etc/machine-id")"
    assert_eq "clock-epoch timestamp is deterministic" "$EPOCH" \
        "$(stat -c '%Y' "$work/x86_64/airootfs/usr/lib/clock-epoch")"
    assert_file_exists "rootfs version file" "$work/x86_64/airootfs/version"
    assert_eq "skel copied to user home" "welcome" "$(tr -d '\n' <"$work/x86_64/airootfs/home/x/welcome")"
    assert_eq "user home mode normalized" "750" "$(stat -c '%a' "$work/x86_64/airootfs/home/x")"
    assert_file_exists "keyring service installed" "$work/x86_64/airootfs/etc/systemd/system/x-keyring.service"
    assert_symlink "keyring service enabled in rootfs" \
        "$work/x86_64/airootfs/etc/systemd/system/multi-user.target.wants/x-keyring.service" \
        "/etc/systemd/system/x-keyring.service"
    assert_file_exists "keyring README installed" "$work/x86_64/airootfs/etc/xpm/keyring/README"

    if (cd "$work/iso/arch/x86_64" && sha512sum -c airootfs.sha512 >/dev/null 2>&1); then
        pass "airootfs.sha512 verifies"
    else
        fail "airootfs.sha512 verifies" "checksum mismatch"
    fi
    if (cd "$work/iso/arch/x86_64" && sha256sum -c airootfs.sha256 >/dev/null 2>&1); then
        pass "airootfs.sha256 verifies"
    else
        fail "airootfs.sha256 verifies" "checksum mismatch"
    fi
    if (cd "$out" && sha256sum -c "kavrion-2023.11.14-x86_64.iso.sha256" >/dev/null 2>&1); then
        pass "ISO sha256 sidecar verifies"
    else
        fail "ISO sha256 sidecar verifies" "checksum mismatch"
    fi
    if (cd "$out" && sha512sum -c "kavrion-2023.11.14-x86_64.iso.sha512" >/dev/null 2>&1); then
        pass "ISO sha512 sidecar verifies"
    else
        fail "ISO sha512 sidecar verifies" "checksum mismatch"
    fi

    if mdir -i "$work/efiboot.img" ::/EFI/BOOT >"$TMP_ROOT/esp.txt" 2>/dev/null \
        && grep -q 'BOOTX64' "$TMP_ROOT/esp.txt"; then
        pass "FAT ESP contains BOOTX64.EFI"
    else
        fail "FAT ESP contains BOOTX64.EFI" "mdir failed"
    fi
    if command -v blkid >/dev/null 2>&1; then
        assert_eq "ESP FAT label" "ARCHISO_EFI" "$(blkid -o value -s LABEL "$work/efiboot.img" 2>/dev/null)"
    fi

    local pvd="$TMP_ROOT/pvd.txt"
    xorriso -no_rc -indev "$iso" -pvd_info >"$pvd" 2>/dev/null
    assert_file_contains "ISO volume label set" "$pvd" "KAVRION_202311"
    assert_file_contains "ISO publisher set" "$pvd" "XSCRIPTOR"
    assert_file_contains "ISO application set" "$pvd" "LIVE INSTALLER"

    local xorriso_boot="$TMP_ROOT/boot-info.txt"
    xorriso -no_rc -indev "$iso" -report_el_torito plain >"$xorriso_boot" 2>/dev/null
    if grep -qi 'El Torito' "$xorriso_boot" || grep -qi 'El-Torito' "$xorriso_boot"; then
        pass "ISO has El Torito boot record"
    else
        fail "ISO has El Torito boot record" "no El Torito info"
    fi
    if grep -qi 'isolinux' "$xorriso_boot"; then
        pass "El Torito references isolinux"
    else
        fail "El Torito references isolinux" "isolinux not in report"
    fi
    local sysarea="$TMP_ROOT/sysarea.txt"
    xorriso -no_rc -indev "$iso" -report_system_area plain >"$sysarea" 2>/dev/null
    if grep -q 'GPT' "$sysarea" && grep -qi 'isohybrid' "$sysarea"; then
        pass "ISO hybrid GPT/MBR layout present"
    else
        fail "ISO hybrid GPT/MBR layout present" "missing GPT or isohybrid"
    fi
    if grep -qi '28732ac11ff8d211ba4b00a0c93ec93b' "$sysarea"; then
        pass "ISO appended ESP partition present"
    else
        fail "ISO appended ESP partition present" "missing EFI partition"
    fi

    local bi="$out/kavrion-2023.11.14-x86_64.build.json"
    assert_file_contains "build-info tool name" "$bi" '"tool": "mkxiso"'
    assert_file_contains "build-info version" "$bi" '"tool_version": "0.2.0"'
    assert_file_contains "build-info epoch" "$bi" '"source_date_epoch": 1700000000'
    assert_file_contains "build-info uuid" "$bi" '"iso_uuid": "2023-11-14-22-13-20-00"'
    assert_file_contains "build-info search filename" "$bi" '"search_filename": "/boot/2023-11-14-22-13-20-00.uuid"'
    assert_file_contains "build-info arch" "$bi" '"arch": "x86_64"'
    assert_file_contains "build-info image type" "$bi" '"image_type": "squashfs"'
    assert_file_contains "build-info rootfs image" "$bi" '"rootfs_image": "airootfs.sfs"'
    assert_file_contains "build-info modes" "$bi" '"buildmodes": ["iso"]'
    assert_file_contains "build-info bootmodes" "$bi" '"bios.syslinux"'
    assert_file_contains "build-info gpg false" "$bi" '"gpg_sign": false'
    assert_file_contains "build-info cms false" "$bi" '"cms_sign": false'
    assert_file_contains "build-info secure boot false" "$bi" '"secure_boot": false'
    assert_file_contains "build-info verity false" "$bi" '"verity": false'
    if jq -e '.artifacts | map(.path) | index("kavrion-2023.11.14-x86_64.iso") != null' "$bi" >/dev/null 2>&1; then
        pass "build-info lists ISO artifact"
    else
        fail "build-info lists ISO artifact" "ISO not in artifacts"
    fi
    local actual_rootfs_sha
    actual_rootfs_sha="$(sha256sum "$work/iso/arch/x86_64/airootfs.sfs" | awk '{print $1}')"
    assert_file_contains "build-info rootfs sha matches" "$bi" "\"rootfs_sha256\": \"$actual_rootfs_sha\""
    assert_file_contains "build-info tools recorded" "$bi" '"xorriso":'

    if jq -e '.spdxVersion == "SPDX-2.3" and (.packages | type == "array")' \
        "$work/iso/arch/sbom.spdx.json" >/dev/null 2>&1; then
        pass "SBOM is valid SPDX JSON"
    else
        fail "SBOM is valid SPDX JSON" "invalid JSON/schema"
    fi

    local vout="$TMP_ROOT/validate-static.out"
    if "$TESTS_DIR/validate-static.sh" "$iso" --install-dir arch --arch x86_64 >"$vout" 2>&1; then
        pass "static validator accepts baseline ISO"
    else
        fail "static validator accepts baseline ISO" "$(tail -n 3 "$vout" | tr '\n' ' ')"
    fi
    assert_file_contains "static validator reports OK" "$vout" "validate-static: OK"
    local vcount
    vcount="$(grep -c '^ok ' "$vout" || true)"
    if (( vcount >= 10 )); then
        pass "static validator ran multiple checks"
    else
        fail "static validator ran multiple checks" "only $vcount checks"
    fi

    local work2="$TMP_ROOT/base-work2" out2="$TMP_ROOT/base-out2"
    SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" --prebuilt-root "$SYNTH_ROOT" --no-kavrion \
        -w "$work2" -o "$out2" "$BASE_PROFILE" >"$TMP_ROOT/base2.log" 2>&1 || true
    local iso2="$out2/kavrion-2023.11.14-x86_64.iso"
    if [[ -s "$iso2" ]] && [[ "$(sha256sum "$iso" | awk '{print $1}')" == "$(sha256sum "$iso2" | awk '{print $1}')" ]]; then
        pass "double build ISO is bit-identical"
    else
        fail "double build ISO is bit-identical" "hashes differ"
    fi
    assert_cmd_ok "double build airootfs.sfs is bit-identical" \
        cmp "$work/iso/arch/x86_64/airootfs.sfs" "$work2/iso/arch/x86_64/airootfs.sfs"
    assert_cmd_ok "double build ESP image is bit-identical" \
        cmp "$work/efiboot.img" "$work2/efiboot.img"
    assert_cmd_ok "double build EFI boot binary is bit-identical" \
        cmp "$work/iso/EFI/BOOT/BOOTx64.EFI" "$work2/iso/EFI/BOOT/BOOTx64.EFI"
    assert_cmd_ok "double build grub env is bit-identical" \
        cmp "$work/iso/boot/grub/grubenv" "$work2/iso/boot/grub/grubenv"
    assert_cmd_ok "double build ISO checksum sidecar identical" \
        cmp "$out/kavrion-2023.11.14-x86_64.iso.sha256" "$out2/kavrion-2023.11.14-x86_64.iso.sha256"
    assert_cmd_ok "double build build-info identical" \
        cmp "$bi" "$out2/kavrion-2023.11.14-x86_64.build.json"

    rm -f "$iso" "$out/kavrion-2023.11.14-x86_64.iso.sha256" "$out/kavrion-2023.11.14-x86_64.iso.sha512"
    run_cli_expect_fail "non-resume rejects non-empty work dir" "work directory is not empty" \
        --prebuilt-root "$SYNTH_ROOT" --no-kavrion -w "$work" -o "$out" "$BASE_PROFILE"

    local resume_log="$TMP_ROOT/resume.log"
    SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" --resume --prebuilt-root "$SYNTH_ROOT" --no-kavrion \
        -w "$work" -o "$out" "$BASE_PROFILE" >"$resume_log" 2>&1 || true
    assert_file_contains "resume reuses prepared rootfs" "$resume_log" "Resuming: reusing prepared live rootfs"
    assert_file_contains "resume reuses rootfs image" "$resume_log" "Resuming: reusing rootfs image"
    if [[ -s "$iso" ]] && [[ "$(sha256sum "$iso" | awk '{print $1}')" == "$(sha256sum "$iso2" | awk '{print $1}')" ]]; then
        pass "resumed ISO matches clean build"
    else
        fail "resumed ISO matches clean build" "missing or different ISO"
    fi
    assert_file_exists "resume recreates checksum sidecar" "$out/kavrion-2023.11.14-x86_64.iso.sha256"

    printf 'extra\n' >>"$BASE_PROFILE/extra-file"
    run_cli_expect_fail "resume rejects changed profile" "cannot resume: profile changed" \
        --resume --prebuilt-root "$SYNTH_ROOT" --no-kavrion -w "$work" -o "$out" "$BASE_PROFILE"
    rm -f "$BASE_PROFILE/extra-file"
}

test_e2e_remove_work_and_root_modes() {
    local work="$TMP_ROOT/rm-work" out="$TMP_ROOT/rm-out"
    SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" -m bootstrap -r --prebuilt-root "$SYNTH_ROOT" \
        --no-kavrion -w "$work" -o "$out" "$PROFILE" >"$TMP_ROOT/rm.log" 2>&1 || true
    assert_path_absent "mode bootstrap -r removes work dir" "$work"
    if find "$out" -maxdepth 1 -name '*-bootstrap-*.tar.*' -size +0c | grep -q .; then
        pass "mode bootstrap -r still produces tarball"
    else
        fail "mode bootstrap -r still produces tarball" "no tarball"
    fi
    local work2="$TMP_ROOT/keep-work" out2="$TMP_ROOT/keep-out"
    SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" -m bootstrap -r --keep-work --prebuilt-root "$SYNTH_ROOT" \
        --no-kavrion -w "$work2" -o "$out2" "$PROFILE" >"$TMP_ROOT/keep.log" 2>&1 || true
    assert_dir_exists "--keep-work preserves work dir with -r" "$work2"
    if find "$out2" -maxdepth 1 -name '*-bootstrap-*.tar.*' -size +0c | grep -q .; then
        pass "--keep-work still produces tarball"
    else
        fail "--keep-work still produces tarball" "no tarball"
    fi
    run_cli_expect_fail_code "root root-mode fails as non-root with exit 3" "requires EUID 0" 3 \
        -m bootstrap --prebuilt-root "$SYNTH_ROOT" --no-kavrion --root-mode root \
        -w "$TMP_ROOT/rootmode-work" -o "$TMP_ROOT/rootmode-out" "$PROFILE"
    run_cli_expect_fail_code "strict root-mode fails as non-root with exit 3" "requires EUID 0" 3 \
        -m bootstrap --prebuilt-root "$SYNTH_ROOT" --no-kavrion --root-mode strict \
        -w "$TMP_ROOT/strictmode-work" -o "$TMP_ROOT/strictmode-out" "$PROFILE"
    run_cli_expect_fail_code "require scriptlets fails without chroot with exit 3" "scriptlets=require" 3 \
        -m bootstrap --prebuilt-root "$SYNTH_ROOT" --no-kavrion --root-mode none --scriptlet-mode require \
        -w "$TMP_ROOT/scriptreq-work" -o "$TMP_ROOT/scriptreq-out" "$PROFILE"
    run_cli_expect_fail_code "alpm hooks fail without chroot with exit 3" "ALPM hooks require" 3 \
        -m bootstrap --prebuilt-root "$SYNTH_ROOT" --no-kavrion --root-mode none --alpm-hooks \
        -w "$TMP_ROOT/hooksreq-work" -o "$TMP_ROOT/hooksreq-out" "$PROFILE"
    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_ok "allow-rootless overrides root strategy" \
        -m bootstrap --prebuilt-root "$SYNTH_ROOT" --no-kavrion --root-mode root --allow-rootless \
        -w "$TMP_ROOT/allowrl-work" -o "$TMP_ROOT/allowrl-out" "$PROFILE"
    assert_file_contains "allow-rootless emits degradation warning" "$LAST_OUT" "rootless"
}

test_e2e_bootstrap() {
    local work="$TMP_ROOT/boot-work" out="$TMP_ROOT/boot-out"
    local log="$TMP_ROOT/boot.log"
    SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" --prebuilt-root "$SYNTH_ROOT" --no-kavrion \
        -m bootstrap -w "$work" -o "$out" "$PROFILE" >"$log" 2>&1 || true
    local tar="$out/kavrion-bootstrap-2023.11.14-x86_64.tar.zst"
    if [[ -s "$tar" ]]; then
        pass "bootstrap tarball produced"
    else
        fail "bootstrap tarball produced" "$(tail -n 4 "$log" | tr '\n' ' ')"
        return 0
    fi
    local listing="$TMP_ROOT/boot-tar-list.txt"
    tar --zstd -tf "$tar" >"$listing" 2>/dev/null || true
    assert_file_contains "bootstrap tar contains root dir" "$listing" "root.x86_64/"
    assert_file_contains "bootstrap tar contains machine-id" "$listing" "root.x86_64/etc/machine-id"
    assert_file_contains "bootstrap tar contains version" "$listing" "root.x86_64/version"
    assert_file_contains "bootstrap tar contains clock-epoch" "$listing" "root.x86_64/usr/lib/clock-epoch"
    assert_file_contains "bootstrap tar contains pkglist" "$listing" "pkglist.x86_64.txt"
    assert_file_contains "bootstrap tar contains top version" "$listing" "version"
    assert_file_not_contains "bootstrap tar has no boot kernel" "$listing" "root.x86_64/boot/vmlinuz"
    local extract="$TMP_ROOT/boot-extract"
    mkdir -p "$extract"
    tar --zstd -xf "$tar" -C "$extract" 2>/dev/null || true
    assert_eq "bootstrap version content" "2023.11.14" "$(tr -d '\n' <"$extract/version" 2>/dev/null)"
    assert_eq "bootstrap root machine-id" "uninitialized" \
        "$(tr -d '\n' <"$extract/root.x86_64/etc/machine-id" 2>/dev/null)"
    if (cd "$out" && sha256sum -c "kavrion-bootstrap-2023.11.14-x86_64.tar.zst.sha256" >/dev/null 2>&1); then
        pass "bootstrap sha256 verifies"
    else
        fail "bootstrap sha256 verifies" "checksum mismatch"
    fi
    if (cd "$out" && sha512sum -c "kavrion-bootstrap-2023.11.14-x86_64.tar.zst.sha512" >/dev/null 2>&1); then
        pass "bootstrap sha512 verifies"
    else
        fail "bootstrap sha512 verifies" "checksum mismatch"
    fi
    assert_file_contains "bootstrap build-info lists tar" \
        "$out/kavrion-2023.11.14-x86_64.build.json" "kavrion-bootstrap-2023.11.14-x86_64.tar.zst"

    local gzprof="$TMP_ROOT/gz-prof"
    make_profile_copy "$gzprof" >/dev/null
    sed -i "s/^bootstrap_tarball_compression=.*/bootstrap_tarball_compression=('gzip' '-c')/" "$gzprof/profiledef.sh"
    local gw="$TMP_ROOT/boot-gz-work" go="$TMP_ROOT/boot-gz-out"
    SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" --prebuilt-root "$SYNTH_ROOT" --no-kavrion \
        -m bootstrap -w "$gw" -o "$go" "$gzprof" >"$TMP_ROOT/boot-gz.log" 2>&1 || true
    local gztar="$go/kavrion-bootstrap-2023.11.14-x86_64.tar.gz"
    if [[ -s "$gztar" ]]; then
        pass "bootstrap gzip tarball produced"
    else
        fail "bootstrap gzip tarball produced" "$(tail -n 3 "$TMP_ROOT/boot-gz.log" | tr '\n' ' ')"
    fi
    if tar -tzf "$gztar" 2>/dev/null | grep -q 'root.x86_64/etc/machine-id'; then
        pass "bootstrap gzip tarball readable"
    else
        fail "bootstrap gzip tarball readable" "tar listing failed"
    fi
    if [[ -f "$gztar.sha256" ]] && (cd "$go" && sha256sum -c "$(basename "$gztar").sha256" >/dev/null 2>&1); then
        pass "bootstrap gzip checksum verifies"
    else
        fail "bootstrap gzip checksum verifies" "bad checksum"
    fi

    local ciw="$TMP_ROOT/ci-work" cio="$TMP_ROOT/ci-out"
    local ciprof="$TMP_ROOT/ci-prof"
    make_profile_copy "$ciprof" >/dev/null
    SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" --prebuilt-root "$SYNTH_ROOT" --no-kavrion \
        -m bootstrap+iso -w "$ciw" -o "$cio" "$ciprof" >"$TMP_ROOT/ci.log" 2>&1 || true
    assert_file_exists "bootstrap+iso produces ISO" "$cio/kavrion-2023.11.14-x86_64.iso"
    assert_file_exists "bootstrap+iso produces tarball" "$cio/kavrion-bootstrap-2023.11.14-x86_64.tar.zst"
    if jq -e '.buildmodes | index("bootstrap") != null and index("iso") != null' \
        "$cio/kavrion-2023.11.14-x86_64.build.json" >/dev/null 2>&1; then
        pass "bootstrap+iso build-info records both modes"
    else
        fail "bootstrap+iso build-info records both modes" "modes missing"
    fi
    if jq -e '.artifacts | length >= 2' "$cio/kavrion-2023.11.14-x86_64.build.json" >/dev/null 2>&1; then
        pass "bootstrap+iso build-info lists multiple artifacts"
    else
        fail "bootstrap+iso build-info lists multiple artifacts" "artifacts missing"
    fi
}

test_e2e_netboot() {
    if ! setup_cms_material; then
        skip "e2e netboot build" "openssl certificate generation failed"
        return 0
    fi
    local work="$TMP_ROOT/nb-work" out="$TMP_ROOT/nb-out"
    local log="$TMP_ROOT/nb.log"
    local nbprof="$TMP_ROOT/nb-prof"
    make_profile_copy "$nbprof" >/dev/null
    SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" --prebuilt-root "$SYNTH_ROOT" --no-kavrion \
        -m netboot -c "$CMS_CERT $CMS_KEY" -w "$work" -o "$out" "$nbprof" >"$log" 2>&1 || true
    local nb="$out/kavrion-2023.11.14-x86_64-netboot"
    if [[ -d "$nb" ]]; then
        pass "netboot tree produced"
    else
        fail "netboot tree produced" "$(tail -n 4 "$log" | tr '\n' ' ')"
        return 0
    fi
    assert_path_absent "netboot mode produces no ISO" "$out/kavrion-2023.11.14-x86_64.iso"
    assert_file_exists "netboot tree has version" "$nb/arch/version"
    assert_file_exists "netboot tree has pkglist" "$nb/arch/pkglist.x86_64.txt"
    assert_file_exists "netboot tree has SBOM" "$nb/arch/sbom.spdx.json"
    assert_file_exists "netboot tree has rootfs image" "$nb/arch/x86_64/airootfs.sfs"
    assert_file_exists "netboot tree has rootfs checksum" "$nb/arch/x86_64/airootfs.sha512"
    assert_file_exists "netboot tree has kernel" "$nb/arch/boot/x86_64/vmlinuz-linux"
    assert_file_exists "netboot tree has initramfs" "$nb/arch/boot/x86_64/initramfs-linux.img"
    assert_path_absent "netboot tree removes grubenv" "$nb/arch/grubenv"
    assert_path_absent "netboot tree removes grub dir" "$nb/boot/grub"
    assert_file_exists "netboot pxelinux config" "$nb/pxelinux.cfg/default"
    assert_file_exists "netboot iPXE script" "$nb/netboot.ipxe"
    assert_file_exists "netboot autoinstall iPXE script" "$nb/netboot-auto.ipxe"
    assert_file_contains "netboot pxelinux uses HTTP server" "$nb/pxelinux.cfg/default" \
        "archiso_http_srv=http://192.168.0.1/"
    assert_file_contains "netboot pxelinux has autoinstall label" "$nb/pxelinux.cfg/default" "kavrion-auto"
    assert_file_not_contains "netboot pxelinux fully rendered" "$nb/pxelinux.cfg/default" "%ARCH%"
    assert_file_contains "netboot iPXE has shebang" "$nb/netboot.ipxe" "#!ipxe"
    assert_file_contains "netboot iPXE base server" "$nb/netboot.ipxe" "set base http://192.168.0.1/"
    assert_file_contains "netboot iPXE kernel URL" "$nb/netboot.ipxe" \
        '${base}arch/boot/x86_64/vmlinuz-linux'
    assert_file_contains "netboot iPXE initrd URL" "$nb/netboot.ipxe" \
        '${base}arch/boot/x86_64/initramfs-linux.img'
    assert_file_contains "netboot iPXE cmdline http srv" "$nb/netboot.ipxe" "archiso_http_srv="
    assert_file_exists "netboot checksum manifest sha256" "$nb/SHA256SUMS"
    assert_file_exists "netboot checksum manifest sha512" "$nb/SHA512SUMS"
    if (cd "$nb" && sha256sum -c SHA256SUMS >/dev/null 2>&1); then
        pass "netboot SHA256SUMS verifies"
    else
        fail "netboot SHA256SUMS verifies" "checksum mismatch"
    fi
    if (cd "$nb" && sha512sum -c SHA512SUMS >/dev/null 2>&1); then
        pass "netboot SHA512SUMS verifies"
    else
        fail "netboot SHA512SUMS verifies" "checksum mismatch"
    fi
    local ipxe_sig="$nb/arch/boot/x86_64/initramfs-linux.img.ipxe.sig"
    if [[ -s "$ipxe_sig" ]] && verify_cms_file "$ipxe_sig" "$nb/arch/boot/x86_64/initramfs-linux.img" "$CMS_CERT"; then
        pass "netboot ipxe signature verifies"
    else
        fail "netboot ipxe signature verifies" "missing or invalid signature"
    fi
    assert_file_exists "netboot kernel ipxe signature" "$nb/arch/boot/x86_64/vmlinuz-linux.ipxe.sig"
    assert_file_exists "netboot rootfs cms signature" "$nb/arch/x86_64/airootfs.sfs.cms.sig"
    assert_file_contains "netboot build-info cms true" \
        "$out/kavrion-2023.11.14-x86_64.build.json" '"cms_sign": true'
    if jq -e '.artifacts | map(.type) | index("directory") != null' \
        "$out/kavrion-2023.11.14-x86_64.build.json" >/dev/null 2>&1; then
        pass "netboot build-info lists directory artifact"
    else
        fail "netboot build-info lists directory artifact" "missing directory artifact"
    fi
}
