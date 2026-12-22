#!/usr/bin/env bash
# End-to-end tests: xpm/native repo flows, Kavrion overlay, signing and harness.

test_e2e_fake_xpm_live_and_bootstrap() {
    local fake
    fake="$(make_fake_tools)"
    local fake_log="$TMP_ROOT/fake-xpm.log"
    : >"$fake_log"

    local prof="$TMP_ROOT/fakeprof"
    make_profile_copy "$prof" >/dev/null
    sed -i "s/^bootmodes=.*/bootmodes=('uefi.systemd-boot')/" "$prof/profiledef.sh"
    {
        printf 'package_siglevel="never"\n'
        printf 'package_database_siglevel="never"\n'
        printf 'local_repo_sig_level="never"\n'
        printf 'local_repo_database_sig_level="never"\n'
        printf 'kavrion_repo_sig_level="never"\n'
        printf 'kavrion_repo_database_sig_level="never"\n'
        printf 'allow_unsigned_repos="yes"\n'
    } >>"$prof/profiledef.sh"
    cat >"$prof/packages.x86_64" <<'EOF'
filesystem
bash
linux
mkinitcpio-archiso
EOF
    mkdir -p "$TMP_ROOT/offline-live-repo"
    printf 'db\n' >"$TMP_ROOT/offline-live-repo/arch.db"
    printf 'files\n' >"$TMP_ROOT/offline-live-repo/arch.files"
    local work="$TMP_ROOT/fake-work" out="$TMP_ROOT/fake-out" cache="$TMP_ROOT/shared-cache"
    local log="$TMP_ROOT/fake.log"
    if ! SOURCE_DATE_EPOCH=$EPOCH FAKE_XPM_LOG="$fake_log" XPM_BIN="$fake/xpm" \
        "$MKXISO" --no-kavrion --offline-repo "$TMP_ROOT/offline-live-repo" \
        --cache-dir "$cache" -w "$work" -o "$out" "$prof" >"$log" 2>&1; then
        fail "fake xpm offline live build" "$(tail -n 6 "$log" | tr '\n' ' ')"
        return 0
    fi
    pass "fake xpm offline live build"
    assert_file_exists "fake xpm installed bootstrap package" "$work/x86_64/airootfs/usr/bin/filesystem"
    assert_file_exists "fake xpm installed main package" "$work/x86_64/airootfs/usr/bin/linux"
    assert_file_exists "fake xpm installed mkinitcpio package" "$work/x86_64/airootfs/usr/bin/mkinitcpio-archiso"
    assert_file_contains "fake xpm sync was invoked" "$fake_log" "sync"
    assert_file_contains "fake xpm bootstrap install skipped scriptlets" "$fake_log" "--noscriptlet"
    assert_file_contains "fake xpm install uses --needed" "$fake_log" "install --needed --as-explicit"
    assert_file_contains "fake xpm bootstrap installed filesystem and bash" "$fake_log" "filesystem bash"
    assert_file_contains "fake xpm main install requested linux" "$fake_log" "linux mkinitcpio-archiso"
    assert_file_contains "fake xpm query was invoked" "$fake_log" "query"
    local conf="$work/xpm.conf"
    assert_file_contains "generated xpm conf root dir" "$conf" "root_dir = \"$work/x86_64/airootfs\""
    assert_file_contains "generated xpm conf shared cache dir" "$conf" "cache_dir = \"$cache\""
    assert_file_contains "generated xpm conf offline repo file url" "$conf" "file://$TMP_ROOT/offline-live-repo"
    assert_file_not_contains "generated xpm conf offline has no remote servers" "$conf" "https://"
    assert_file_contains "generated xpm conf uses profile siglevel" "$conf" 'sig_level = "never"'
    assert_file_contains "generated xpm conf scriptlet mode" "$conf" 'scriptlet_mode = "skip"'
    assert_file_contains "generated xpm conf architecture" "$conf" 'architecture = "x86_64"'
    local pkglist="$work/iso/arch/pkglist.x86_64.txt"
    local expected_pkglist
    expected_pkglist="$(printf 'bash 1.0-1\nfilesystem 1.0-1\nlinux 1.0-1\nmkinitcpio-archiso 1.0-1\n')"
    assert_eq "xpm pkglist sorted and formatted" "$expected_pkglist" "$(cat "$pkglist")"
    if jq -e '.packages | length == 4' "$work/iso/arch/sbom.spdx.json" >/dev/null 2>&1; then
        pass "fake xpm SBOM lists packages"
    else
        fail "fake xpm SBOM lists packages" "unexpected package count"
    fi
    assert_eq "fake xpm sync cache cleaned" "" \
        "$(find "$work/x86_64/airootfs/var/lib/xpm/sync" -mindepth 1 -print 2>/dev/null)"
    assert_eq "fake xpm package cache cleaned" "" \
        "$(find "$work/x86_64/airootfs/var/cache/xpm/pkg" -mindepth 1 -print 2>/dev/null)"
    assert_dir_exists "shared cache directory created" "$cache"
    assert_file_contains "fake xpm build-info package count" \
        "$out/kavrion-2023.11.14-x86_64.build.json" '"package_count": 4'
    assert_file_contains "fake xpm build-info offline true" \
        "$out/kavrion-2023.11.14-x86_64.build.json" '"offline": true'

    # Bootstrap + ALA snapshot via fake xpm (fast, no ISO).
    local bprof="$TMP_ROOT/fake-boot-prof"
    make_profile_copy "$bprof" >/dev/null
    {
        printf 'package_siglevel="never"\n'
        printf 'package_database_siglevel="never"\n'
        printf 'local_repo_sig_level="never"\n'
        printf 'local_repo_database_sig_level="never"\n'
        printf 'kavrion_repo_sig_level="never"\n'
        printf 'kavrion_repo_database_sig_level="never"\n'
        printf 'allow_unsigned_repos="yes"\n'
    } >>"$bprof/profiledef.sh"
    local bfake_log="$TMP_ROOT/fake-bootstrap.log"
    : >"$bfake_log"
    local bw="$TMP_ROOT/fake-boot-work" bo="$TMP_ROOT/fake-boot-out"
    local blog="$TMP_ROOT/fake-boot.log"
    if ! SOURCE_DATE_EPOCH=$EPOCH FAKE_XPM_LOG="$bfake_log" XPM_BIN="$fake/xpm" \
        "$MKXISO" --no-kavrion -m bootstrap --ala 2024/01/01 \
        -w "$bw" -o "$bo" "$bprof" >"$blog" 2>&1; then
        fail "fake xpm bootstrap ALA build" "$(tail -n 5 "$blog" | tr '\n' ' ')"
        return 0
    fi
    pass "fake xpm bootstrap ALA build"
    assert_file_contains "bootstrap xpm conf has ALA server" "$bw/bootstrap-xpm.conf" \
        'https://archive.archlinux.org/repos/2024/01/01/$repo/os/$arch'
    assert_file_contains "bootstrap xpm conf has root" "$bw/bootstrap-xpm.conf" \
        "root_dir = \"$bw/x86_64/bootstrap/root.x86_64\""
    assert_file_contains "bootstrap fake xpm sync called" "$bfake_log" "sync"
    assert_file_contains "bootstrap fake xpm install called" "$bfake_log" \
        "install --needed --as-explicit filesystem bash coreutils"
    assert_file_contains "bootstrap fake xpm skipped scriptlets" "$bfake_log" "--noscriptlet"
    local btar="$bo/kavrion-bootstrap-2023.11.14-x86_64.tar.zst"
    assert_file_exists "bootstrap fake xpm tarball produced" "$btar"
    local blist="$TMP_ROOT/fake-boot-tar-list.txt"
    tar --zstd -tf "$btar" >"$blist" 2>/dev/null || true
    assert_file_contains "bootstrap tarball has fake bash" "$blist" "root.x86_64/usr/bin/bash"
    assert_file_contains "bootstrap tarball has fake coreutils" "$blist" "root.x86_64/usr/bin/coreutils"
    assert_file_contains "bootstrap tarball has fake filesystem" "$blist" "root.x86_64/usr/bin/filesystem"
    local bextract="$TMP_ROOT/fake-boot-extract"
    mkdir -p "$bextract"
    tar --zstd -xf "$btar" -C "$bextract" 2>/dev/null || true
    assert_eq "bootstrap pkglist from fake xpm sorted" \
        "$(printf 'bash 1.0-1\ncoreutils 1.0-1\nfilesystem 1.0-1\n')" \
        "$(cat "$bextract/pkglist.x86_64.txt" 2>/dev/null)"
    assert_file_contains "bootstrap build-info ALA date" \
        "$bo/kavrion-2023.11.14-x86_64.build.json" '"ala_date": "2024/01/01"'

    # Offline without local repo fails during validation.
    SOURCE_DATE_EPOCH=$EPOCH run_cli_expect_fail "offline dry-run rejects remote repo" \
        "offline build requested" --dry-run --offline --no-kavrion "$PROFILE"
}

test_e2e_kavrion_overlay() {
    local fake
    fake="$(make_fake_tools)"
    local ws="$TMP_ROOT/fake-ws"
    mkdir -p "$ws/repos/kernel-packaging/scripts/bin" "$ws/repos/kernel-packaging/installer"
    printf '#!/bin/sh\nexit 0\n' >"$ws/repos/kernel-packaging/scripts/bin/x"
    chmod +x "$ws/repos/kernel-packaging/scripts/bin/x"
    printf '#!/bin/sh\nexit 0\n' >"$ws/repos/kernel-packaging/installer/xinstall"
    printf '#!/bin/sh\nexit 0\n' >"$ws/repos/kernel-packaging/installer/install.sh"
    chmod +x "$ws/repos/kernel-packaging/installer/xinstall" "$ws/repos/kernel-packaging/installer/install.sh"
    cat >"$ws/repos/kernel-packaging/installer/kavrion-autoinstall.service" <<'EOF'
[Unit]
Description=Fake autoinstall
[Service]
Type=oneshot
ExecStart=/usr/bin/xinstall
EOF
    local repo="$TMP_ROOT/fake-kavrion-repo"
    mkdir -p "$repo"
    printf 'db\n' >"$repo/kavrion.db"
    printf 'files\n' >"$repo/kavrion.files"
    local prof="$TMP_ROOT/kav-prof"
    make_profile_copy "$prof" >/dev/null
    sed -i "s/^bootmodes=.*/bootmodes=('uefi.systemd-boot')/" "$prof/profiledef.sh"
    sed -i "s/^kavrion_overlay=.*/kavrion_overlay=\"yes\"/" "$prof/profiledef.sh"
    local work="$TMP_ROOT/kav-work" out="$TMP_ROOT/kav-out"
    local log="$TMP_ROOT/kav.log"
    if ! SOURCE_DATE_EPOCH=$EPOCH KAVRION_WORKSPACE="$ws" XPM_BIN="$fake/xpm" \
        "$MKXISO" --prebuilt-root "$SYNTH_ROOT" --kavrion-repo "$repo" \
        --xpkg-bin "$fake/xpkg" -w "$work" -o "$out" "$prof" >"$log" 2>&1; then
        fail "e2e Kavrion overlay build" "$(tail -n 6 "$log" | tr '\n' ' ')"
        return 0
    fi
    pass "e2e Kavrion overlay build"
    local target="$work/x86_64/airootfs"
    assert_cmd_ok "overlay installs xpm binary" test -x "$target/usr/bin/xpm"
    assert_cmd_ok "overlay installs xpkg binary" test -x "$target/usr/bin/xpkg"
    assert_symlink "overlay x symlink" "$target/usr/bin/x" "/usr/share/kavrion/scripts/bin/x"
    assert_symlink "overlay xinstall symlink" "$target/usr/bin/xinstall" "/usr/share/kavrion/installer/xinstall"
    assert_file_exists "overlay scripts copied" "$target/usr/share/kavrion/scripts/bin/x"
    assert_file_exists "overlay installer copied" "$target/usr/share/kavrion/installer/install.sh"
    assert_file_exists "overlay local repo copied" "$target/root/kavrion/repo/kavrion.db"
    assert_file_exists "overlay local repo files copied" "$target/root/kavrion/repo/kavrion.files"
    local liveconf="$target/etc/xpm.conf"
    assert_file_contains "overlay live xpm.conf repo path" "$liveconf" "file:///root/kavrion/repo"
    assert_file_contains "overlay live xpm.conf signed" "$liveconf" 'sig_level = "required"'
    assert_file_contains "overlay live xpm.conf database optional" "$liveconf" 'database_sig_level = "optional"'
    assert_file_not_contains "overlay live xpm.conf no never" "$liveconf" '"never"'
    local kdb
    kdb="$(awk '/name = "kavrion"/{f=1} f && /database_sig_level/{print; exit}' "$liveconf")"
    assert_eq "overlay live kavrion database sig required" 'database_sig_level = "required"' "$kdb"
    assert_file_exists "overlay autoinstall unit" "$target/etc/systemd/system/kavrion-autoinstall.service"
    assert_symlink "overlay autoinstall enabled" \
        "$target/etc/systemd/system/multi-user.target.wants/kavrion-autoinstall.service" \
        "/etc/systemd/system/kavrion-autoinstall.service"
    assert_symlink "overlay NetworkManager enabled" \
        "$target/etc/systemd/system/multi-user.target.wants/NetworkManager.service" \
        "/usr/lib/systemd/system/NetworkManager.service"
    assert_file_exists "overlay keyring service from profile" "$target/etc/systemd/system/x-keyring.service"
    assert_file_contains "overlay build-info flag" \
        "$out/kavrion-2023.11.14-x86_64.build.json" '"kavrion_overlay": true'

    if ! SOURCE_DATE_EPOCH=$EPOCH KAVRION_WORKSPACE="$ws" XPM_BIN="$fake/xpm" \
        "$MKXISO" --prebuilt-root "$SYNTH_ROOT" --xpkg-bin "$fake/xpkg" \
        -w "$TMP_ROOT/kav-none-work" -o "$TMP_ROOT/kav-none-out" "$prof" \
        >"$TMP_ROOT/kav-none.log" 2>&1; then
        if grep -Fq "local Kavrion repo not found" "$TMP_ROOT/kav-none.log"; then
            pass "missing Kavrion repo fails explicitly"
        else
            fail "missing Kavrion repo fails explicitly" "$(tail -n 2 "$TMP_ROOT/kav-none.log" | tr '\n' ' ')"
        fi
    else
        fail "missing Kavrion repo fails explicitly" "unexpected success"
    fi
}



test_e2e_kavrion_online_overlay() {
    local fake
    fake="$(make_fake_tools)"
    local ws="$TMP_ROOT/fake-online-ws"
    mkdir -p "$ws/repos/kernel-packaging/scripts/bin" "$ws/repos/kernel-packaging/scripts/config" \
        "$ws/repos/kernel-packaging/installer" "$ws/repos/kernel-packaging/policy" \
        "$ws/repos/kernel-packaging/initramfs"
    printf '#!/bin/sh\nexit 0\n' >"$ws/repos/kernel-packaging/scripts/bin/x"
    chmod +x "$ws/repos/kernel-packaging/scripts/bin/x"
    printf 'sample\n' >"$ws/repos/kernel-packaging/scripts/config/sample.conf"
    printf '#!/bin/sh\nexit 0\n' >"$ws/repos/kernel-packaging/installer/install.sh"
    printf '#!/bin/sh\nexit 0\n' >"$ws/repos/kernel-packaging/installer/xinstall"
    chmod +x "$ws/repos/kernel-packaging/installer/install.sh" "$ws/repos/kernel-packaging/installer/xinstall"
    printf 'name = "kavrion-kernel-policy"\n' >"$ws/repos/kernel-packaging/policy/policy.toml"
    printf '#!/bin/sh\nexit 0\n' >"$ws/repos/kernel-packaging/initramfs/build.sh"
    chmod +x "$ws/repos/kernel-packaging/initramfs/build.sh"
    cat >"$ws/repos/kernel-packaging/installer/kavrion-autoinstall.service" <<'EOF'
[Unit]
Description=Fake autoinstall
[Service]
Type=oneshot
ExecStart=/usr/bin/xinstall
EOF
    local kefi="$TMP_ROOT/online-kernel.efi"
    printf 'MZ fake kavrion kernel\n' >"$kefi"
    local initrd="$TMP_ROOT/online-initramfs.cpio"
    printf '070701fakecpio' >"$initrd"
    local prof="$TMP_ROOT/online-prof"
    make_profile_copy "$prof" >/dev/null
    sed -i "s/^bootmodes=.*/bootmodes=('uefi.systemd-boot')/" "$prof/profiledef.sh"
    local work="$TMP_ROOT/online-work" out="$TMP_ROOT/online-out"
    local work2="$TMP_ROOT/online-work2" out2="$TMP_ROOT/online-out2"
    local log="$TMP_ROOT/online.log"
    if ! SOURCE_DATE_EPOCH=$EPOCH KAVRION_WORKSPACE="$ws" XPM_BIN="$fake/xpm" \
        XPKG_BIN="$fake/xpkg" XPM_AUR_BIN="$fake/xpm" \
        KAVRION_KERNEL_EFI="$kefi" KAVRION_ONLINE_KERNEL_EFI="$kefi" \
        KAVRION_ONLINE_INITRAMFS="$initrd" KAVRION_ONLINE_VERSION="0.1.0" \
        "$MKXISO" --prebuilt-root "$SYNTH_ROOT" -w "$work" -o "$out" "$prof" >"$log" 2>&1; then
        fail "e2e online Kavrion overlay build" "$(tail -n 6 "$log" | tr '\n' ' ')"
        return 0
    fi
    pass "e2e online Kavrion overlay build"
    local target="$work/x86_64/airootfs"
    assert_cmd_ok "online overlay installs xpm binary" test -x "$target/usr/bin/xpm"
    assert_cmd_ok "online overlay installs xpkg binary" test -x "$target/usr/bin/xpkg"
    assert_cmd_ok "online overlay installs xpm-aur binary" test -x "$target/usr/bin/xpm-aur"
    assert_symlink "online overlay x symlink" "$target/usr/bin/x" "/usr/share/kavrion/scripts/bin/x"
    assert_symlink "online overlay xinstall symlink" "$target/usr/bin/xinstall" "/usr/share/kavrion/installer/xinstall"
    assert_file_exists "online overlay scripts copied" "$target/usr/share/kavrion/scripts/bin/x"
    assert_file_exists "online overlay installer copied" "$target/usr/share/kavrion/installer/install.sh"
    assert_file_exists "online overlay x config copied" "$target/usr/share/x/config/sample.conf"
    assert_file_exists "online overlay kernel efi copied" "$target/usr/share/kavrion/kernel/0.1.0-kavrion/kernel.efi"
    assert_file_exists "online overlay initramfs copied" "$target/usr/share/kavrion/kernel/0.1.0-kavrion/initramfs.cpio"
    assert_symlink "online overlay kernel current symlink" "$target/usr/share/kavrion/kernel/current" "0.1.0-kavrion"
    assert_file_exists "online overlay policy copied" "$target/usr/share/kavrion/kernel-policy/policy.toml"
    assert_path_absent "online overlay has no local Kavrion repo" "$target/root/kavrion/repo"
    local liveconf="$target/etc/xpm.conf"
    assert_file_contains "online live xpm.conf keeps core mirror" "$liveconf" 'name = "core"'
    assert_file_not_contains "online live xpm.conf has no local kavrion repo" "$liveconf" 'file:///root/kavrion/repo'
    assert_file_exists "online overlay autoinstall unit" "$target/etc/systemd/system/kavrion-autoinstall.service"
    assert_file_contains "online overlay build-info flag" \
        "$out/kavrion-2023.11.14-x86_64.build.json" '"kavrion_overlay": true'
    assert_file_contains "online overlay build-info not kavrion-live" \
        "$out/kavrion-2023.11.14-x86_64.build.json" '"kavrion_live": false'

    if ! SOURCE_DATE_EPOCH=$EPOCH KAVRION_WORKSPACE="$ws" XPM_BIN="$fake/xpm" \
        XPKG_BIN="$fake/xpkg" XPM_AUR_BIN="$fake/xpm" \
        KAVRION_KERNEL_EFI="$kefi" KAVRION_ONLINE_KERNEL_EFI="$kefi" \
        KAVRION_ONLINE_INITRAMFS="$initrd" KAVRION_ONLINE_VERSION="0.1.0" \
        "$MKXISO" --prebuilt-root "$SYNTH_ROOT" -w "$work2" -o "$out2" "$prof" \
        >"$TMP_ROOT/online2.log" 2>&1; then
        fail "e2e online Kavrion overlay double build" "$(tail -n 4 "$TMP_ROOT/online2.log" | tr '\n' ' ')"
    elif cmp -s "$out/kavrion-2023.11.14-x86_64.iso" "$out2/kavrion-2023.11.14-x86_64.iso"; then
        pass "online overlay double build is bit-identical"
    else
        fail "online overlay double build is bit-identical" "ISO hashes differ"
    fi
}

test_e2e_gpg_signing() {
    if ! setup_signing_material; then
        skip "e2e GPG signing" "gpg key generation failed"
        return 0
    fi
    local prof="$TMP_ROOT/gpg-prof"
    make_profile_copy "$prof" >/dev/null
    sed -i "s/^bootmodes=.*/bootmodes=('uefi.systemd-boot')/" "$prof/profiledef.sh"
    local work="$TMP_ROOT/gpg-work" out="$TMP_ROOT/gpg-out"
    local log="$TMP_ROOT/gpg.log"
    if ! SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" --prebuilt-root "$SYNTH_ROOT" --no-kavrion \
        -g "$GPG_SECRET" --sign-iso -w "$work" -o "$out" "$prof" >"$log" 2>&1; then
        fail "e2e GPG signing build" "$(tail -n 6 "$log" | tr '\n' ' ')"
        return 0
    fi
    pass "e2e GPG signing build"
    local iso="$out/kavrion-2023.11.14-x86_64.iso"
    assert_file_exists "GPG ISO signature produced" "$iso.sig"
    assert_file_exists "GPG rootfs signature produced" "$work/iso/arch/x86_64/airootfs.sfs.sig"
    assert_file_exists "GPG public key exported to work" "$work/pubkey.gpg"
    if [[ -s "$work/pubkey.gpg" ]] && gpg --batch --no-tty --show-keys "$work/pubkey.gpg" >/dev/null 2>&1; then
        pass "GPG public key is public material"
    else
        fail "GPG public key is public material" "gpg show-keys failed"
    fi
    assert_file_not_contains "GPG public key has no private block" "$work/pubkey.gpg" "PRIVATE KEY"
    assert_path_absent "temporary GPG signing homedir removed" "$work/tmp/gnupg-sign"
    local verify_home="$TMP_ROOT/gpg-verify"
    mkdir -p "$verify_home"
    chmod 700 "$verify_home"
    if GNUPGHOME="$verify_home" gpg --batch --import "$GPG_PUBLIC" >/dev/null 2>&1 \
        && GNUPGHOME="$verify_home" gpg --batch --verify "$iso.sig" "$iso" >/dev/null 2>&1; then
        pass "GPG ISO signature verifies"
    else
        fail "GPG ISO signature verifies" "gpg verify failed"
    fi
    if GNUPGHOME="$verify_home" gpg --batch --verify \
        "$work/iso/arch/x86_64/airootfs.sfs.sig" \
        "$work/iso/arch/x86_64/airootfs.sfs" >/dev/null 2>&1; then
        pass "GPG rootfs signature verifies"
    else
        fail "GPG rootfs signature verifies" "gpg verify failed"
    fi
    assert_file_contains "GPG build-info gpg_sign true" \
        "$out/kavrion-2023.11.14-x86_64.build.json" '"gpg_sign": true'
    if (cd "$out" && sha256sum -c kavrion-2023.11.14-x86_64.iso.sha256 >/dev/null 2>&1); then
        pass "GPG signed ISO checksum still verifies"
    else
        fail "GPG signed ISO checksum still verifies" "checksum mismatch"
    fi
    local iso_list="$TMP_ROOT/gpg-list.txt"
    xorriso -no_rc -indev "$iso" -find / -maxdepth 5 >"$iso_list" 2>/dev/null || true
    assert_file_contains "GPG rootfs signature embedded in ISO" "$iso_list" \
        "/arch/x86_64/airootfs.sfs.sig"
}

test_e2e_pe_secure_boot() {
    if ! setup_cms_material; then
        skip "e2e PE secure boot" "openssl certificate generation failed"
        return 0
    fi
    local fakebin="$TMP_ROOT/pebin"
    mkdir -p "$fakebin"
    cat >"$fakebin/sbsign" <<'EOF'
#!/usr/bin/env bash
out=""; in=""
while (( $# )); do
    case "$1" in
        --cert|--key) shift 2 ;;
        --output) out="$2"; shift 2 ;;
        *) in="$1"; shift ;;
    esac
done
[ -f "$in" ] || exit 1
printf 'SIGNED:%s\n' "$in" > "$out"
exit 0
EOF
    chmod +x "$fakebin/sbsign"
    printf 'MZ SHIM BINARY\n' >"$TMP_ROOT/shim.efi"
    local work="$TMP_ROOT/pe-work" out="$TMP_ROOT/pe-out"
    local log="$TMP_ROOT/pe.log"
    if ! PATH="$fakebin:$PATH" SOURCE_DATE_EPOCH=$EPOCH "$MKXISO" \
        --prebuilt-root "$SYNTH_ROOT" --no-kavrion --secure-boot \
        --sign-pe-cert "$CMS_CERT" --sign-pe-key "$CMS_KEY" --shim-efi "$TMP_ROOT/shim.efi" \
        -w "$work" -o "$out" "$BASE_PROFILE" >"$log" 2>&1; then
        fail "e2e PE secure boot build" "$(tail -n 6 "$log" | tr '\n' ' ')"
        return 0
    fi
    pass "e2e PE secure boot build"
    assert_file_exists "secure boot produces ISO" "$out/kavrion-2023.11.14-x86_64.iso"
    assert_eq "shim installed as BOOTx64.EFI" "MZ SHIM BINARY" \
        "$(tr -d '\n' <"$work/iso/EFI/BOOT/BOOTx64.EFI" 2>/dev/null)"
    assert_file_contains "GRUB standalone signed PE" "$work/iso/EFI/BOOT/grubx64.efi" "SIGNED:"
    local esp
    esp="$(mdir -i "$work/efiboot.img" ::/EFI/BOOT 2>/dev/null || true)"
    local esp_text
    esp_text="$(printf '%s\n' "$esp")"
    if printf '%s' "$esp_text" | grep -qi 'BOOTX64' && printf '%s' "$esp_text" | grep -qi 'GRUBX64'; then
        pass "secure boot ESP contains shim and grub"
    else
        fail "secure boot ESP contains shim and grub" "missing ESP files"
    fi
    assert_file_contains "secure boot build-info true" \
        "$out/kavrion-2023.11.14-x86_64.build.json" '"secure_boot": true'
    if ! command -v sbsign >/dev/null 2>&1; then
        run_cli_expect_fail "secure boot requires sbsign when missing" "sbsign" \
            --check --no-kavrion --secure-boot --sign-pe-cert "$CMS_CERT" --sign-pe-key "$CMS_KEY" \
            "$PROFILE"
    else
        skip "secure boot requires sbsign when missing" "host has sbsign"
    fi
}

test_harness_and_static_validator() {
    local iso="$TMP_ROOT/base-out/kavrion-2023.11.14-x86_64.iso"
    if [[ ! -s "$iso" ]]; then
        skip "static validator negative tests" "baseline ISO not available"
    else
        run_cmd_expect_fail_code "static validator rejects missing ISO" "does not exist" 1 \
            "$TESTS_DIR/validate-static.sh" "$TMP_ROOT/no-such.iso"
        run_cmd_expect_fail_code "static validator rejects missing arg" "usage:" 2 \
            "$TESTS_DIR/validate-static.sh"
        run_cmd_expect_fail_code "static validator rejects wrong install dir" "missing required path" 1 \
            "$TESTS_DIR/validate-static.sh" "$iso" --install-dir other
    fi

    local qh="$TESTS_DIR/qemu-harness.sh"
    local qiso="$TMP_ROOT/fake-qemu.iso"
    printf 'fake iso\n' >"$qiso"
    local out
    out="$("$qh" --help 2>&1)"
    if printf '%s' "$out" | grep -q 'usage: qemu-harness.sh'; then
        pass "qemu harness prints help"
    else
        fail "qemu harness prints help" "no usage"
    fi
    out="$("$qh" --iso "$qiso" --mode bios --dry-run 2>&1)"
    if printf '%s' "$out" | grep -q -- '-machine q35' && printf '%s' "$out" | grep -q -- '-cdrom'; then
        pass "qemu dry-run BIOS builds command"
    else
        fail "qemu dry-run BIOS builds command" "$out"
    fi
    if printf '%s' "$out" | grep -q 'pflash'; then
        fail "qemu BIOS dry-run has no pflash" "unexpected pflash"
    else
        pass "qemu BIOS dry-run has no pflash"
    fi
    out="$("$qh" --iso "$qiso" --mode uefi --dry-run 2>&1)"
    if printf '%s' "$out" | grep -q 'OVMF_CODE.4m.fd' && printf '%s' "$out" | grep -q 'OVMF_VARS.fd'; then
        pass "qemu UEFI dry-run uses OVMF pflash"
    else
        fail "qemu UEFI dry-run uses OVMF pflash" "$out"
    fi
    out="$("$qh" --iso "$qiso" --mode uefi-secure --dry-run 2>&1)"
    if printf '%s' "$out" | grep -q 'OVMF_CODE.secboot.4m.fd'; then
        pass "qemu secure-boot dry-run uses secboot OVMF"
    else
        fail "qemu secure-boot dry-run uses secboot OVMF" "$out"
    fi
    out="$("$qh" --iso "$qiso" --net none --no-kvm --memory 4096 --smp 4 --dry-run 2>&1)"
    if printf '%s' "$out" | grep -q -- '-nic none' && printf '%s' "$out" | grep -q -- '-accel tcg' \
        && printf '%s' "$out" | grep -q -- '-m 4096' && printf '%s' "$out" | grep -q -- '-smp 4'; then
        pass "qemu dry-run honors net/memory/smp/no-kvm"
    else
        fail "qemu dry-run honors net/memory/smp/no-kvm" "$out"
    fi
    printf 'dummy kernel\n' >"$TMP_ROOT/qemu-kernel"
    printf 'dummy initrd\n' >"$TMP_ROOT/qemu-initrd"
    out="$("$qh" --iso "$qiso" --kernel "$TMP_ROOT/qemu-kernel" --initrd "$TMP_ROOT/qemu-initrd" --append 'console=ttyS0' --dry-run 2>&1)"
    if printf '%s' "$out" | grep -q -- "-kernel $TMP_ROOT/qemu-kernel" && printf '%s' "$out" | grep -q -- "-initrd $TMP_ROOT/qemu-initrd" \
        && printf '%s' "$out" | grep -q -- '-append'; then
        pass "qemu dry-run supports direct kernel boot"
    else
        fail "qemu dry-run supports direct kernel boot" "$out"
    fi
    printf 'cidata\n' >"$TMP_ROOT/cidata.raw"
    out="$("$qh" --iso "$qiso" --cidata "$TMP_ROOT/cidata.raw" --autoinstall --dry-run 2>&1)"
    if printf '%s' "$out" | grep -q 'cidata.raw' && printf '%s' "$out" | grep -q 'expects=1'; then
        pass "qemu dry-run attaches cidata and autoinstall expectation"
    else
        fail "qemu dry-run attaches cidata and autoinstall expectation" "$out"
    fi
    cat >"$TMP_ROOT/qemu-hook.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "-smbios" "type=1,serial=mkxiso-test"
EOF
    out="$("$qh" --iso "$qiso" --hook "$TMP_ROOT/qemu-hook.sh" --dry-run 2>&1)"
    if printf '%s' "$out" | grep -q 'serial=mkxiso-test'; then
        pass "qemu dry-run appends hook arguments"
    else
        fail "qemu dry-run appends hook arguments" "$out"
    fi
    out="$("$qh" --iso "$qiso" --tpm --swtpm-bin /bin/true --dry-run 2>&1)"
    if printf '%s' "$out" | grep -q 'tpm-tis' && printf '%s' "$out" | grep -q 'swtpm.sock'; then
        pass "qemu dry-run configures TPM emulator"
    else
        fail "qemu dry-run configures TPM emulator" "$out"
    fi
    if [[ -n "$out" ]]; then pass "qemu TPM dry-run returns output"; else fail "qemu TPM dry-run returns output" ""; fi

    run_cmd_expect_fail_code "qemu rejects missing ISO" "ISO does not exist" 1 "$qh" --iso "$TMP_ROOT/no.iso"
    run_cmd_expect_fail_code "qemu rejects missing --iso" "--iso is required" 2 "$qh"
    run_cmd_expect_fail_code "qemu rejects invalid mode" "invalid --mode" 2 "$qh" --iso "$qiso" --mode magic
    run_cmd_expect_fail_code "qemu rejects invalid arch" "invalid --arch" 2 "$qh" --iso "$qiso" --arch mips
    run_cmd_expect_fail_code "qemu rejects invalid timeout" "--timeout must be an integer" 2 \
        "$qh" --iso "$qiso" --timeout nope
    run_cmd_expect_fail_code "qemu rejects missing hook" "hook script does not exist" 1 \
        "$qh" --iso "$qiso" --hook "$TMP_ROOT/no-hook.sh" --dry-run

    # Exercise the real run loop with a fake qemu binary.
    local fq="$TMP_ROOT/fake-qemu"
    cat >"$fq" <<'EOF'
#!/usr/bin/env bash
log=""
prev=""
for arg in "$@"; do
  if [[ "$prev" == "-serial" ]]; then log="${arg#file:}"; fi
  prev="$arg"
done
if [[ -n "$log" ]]; then printf 'READY_FOR_TEST\n' > "$log"; fi
exit 0
EOF
    chmod +x "$fq"
    if "$qh" --iso "$qiso" --qemu-bin "$fq" --expect 'READY_FOR_TEST' --timeout 5 \
        --serial-log "$TMP_ROOT/fake-serial.log" --no-kvm >/dev/null 2>&1; then
        pass "qemu harness real loop matches serial expectation"
    else
        fail "qemu harness real loop matches serial expectation" "harness failed"
    fi
    local rc=0
    "$qh" --iso "$qiso" --qemu-bin "$fq" --expect 'NEVER_PRESENT' --timeout 1 \
        --serial-log "$TMP_ROOT/fake-serial2.log" --no-kvm >/dev/null 2>&1 || rc=$?
    assert_eq "qemu harness returns 124 on missing expectation" "124" "$rc"
}
