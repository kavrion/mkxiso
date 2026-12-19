#!/usr/bin/env bash
# User-runnable test suite for the mkxiso prototype.
set -uo pipefail

TESTS_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd)"
MKXISO_DIR="$(cd -- "$TESTS_DIR/.." && pwd)"
MKXISO="$MKXISO_DIR/mkxiso"
PROFILE="$MKXISO_DIR/profile"
WORKSPACE="$(cd -- "$MKXISO_DIR/.." && pwd)"
TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/mkxiso-tests.XXXXXX")"
CASE_ID=0
PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0

cleanup() {
    rm -rf -- "$TMP_ROOT"
}
trap cleanup EXIT

pass() {
    PASS_COUNT=$((PASS_COUNT + 1))
    printf 'ok %d - %s\n' "$((PASS_COUNT + FAIL_COUNT))" "$1"
}

fail() {
    FAIL_COUNT=$((FAIL_COUNT + 1))
    printf 'not ok %d - %s: %s\n' "$((PASS_COUNT + FAIL_COUNT))" "$1" "${2:-}" >&2
}

skip() {
    SKIP_COUNT=$((SKIP_COUNT + 1))
    printf 'skip - %s: %s\n' "$1" "${2:-}"
}

assert_eq() {
    local name="$1" expected="$2" actual="$3"
    if [[ "$expected" == "$actual" ]]; then
        pass "$name"
    else
        fail "$name" "expected '$expected', got '$actual'"
    fi
}

assert_file_contains() {
    local name="$1" file="$2" needle="$3"
    if [[ -f "$file" ]] && grep -Fq -- "$needle" "$file"; then
        pass "$name"
    else
        fail "$name" "missing '$needle' in $file"
    fi
}

assert_file_not_contains() {
    local name="$1" file="$2" needle="$3"
    if [[ -f "$file" ]] && ! grep -Fq -- "$needle" "$file"; then
        pass "$name"
    else
        fail "$name" "unexpected '$needle' in $file"
    fi
}

run_cli_expect_fail() {
    local name="$1" pattern="$2"
    shift 2
    CASE_ID=$((CASE_ID + 1))
    local out="$TMP_ROOT/case-$CASE_ID.out"
    if "$MKXISO" "$@" >"$out" 2>&1; then
        fail "$name" "unexpected success"
        return
    fi
    if grep -Fq -- "$pattern" "$out"; then
        pass "$name"
    else
        fail "$name" "missing error '$pattern' in output: $(head -n 3 "$out" | tr '\n' ' ')"
    fi
}

# ---------------------------------------------------------------------------
# Syntax checks
# ---------------------------------------------------------------------------
test_syntax() {
    local f failed=0
    while IFS= read -r f; do
        if bash -n "$f" 2>"$TMP_ROOT/syntax.err"; then
            :
        else
            fail "bash -n $f" "$(cat "$TMP_ROOT/syntax.err")"
            failed=1
        fi
    done < <(find "$MKXISO_DIR" -type f \( -name 'mkxiso' -o -name '*.sh' \) \
        -not -path "$MKXISO_DIR/docs/*" | sort)
    if (( ! failed )); then
        pass "bash -n all scripts"
    fi
}

# ---------------------------------------------------------------------------
# CLI checks
# ---------------------------------------------------------------------------
test_cli() {
    if "$MKXISO" -h >"$TMP_ROOT/help.out" 2>&1 && grep -Fq 'usage: mkxiso' "$TMP_ROOT/help.out"; then
        pass "CLI -h prints usage"
    else
        fail "CLI -h prints usage" "missing usage text"
    fi
    run_cli_expect_fail "CLI unknown option is rejected" "unknown option" --definitely-invalid
    run_cli_expect_fail "CLI missing profile is rejected" "no profile directory" --skip-packages --no-kavrion
    run_cli_expect_fail "CLI missing profile argument" "no profile directory specified" --skip-packages --no-kavrion -w "$TMP_ROOT/x"

    local out="$TMP_ROOT/bad-mode.out"
    "$MKXISO" -m netboot --skip-packages --no-kavrion -w "$TMP_ROOT/mode-work" -o "$TMP_ROOT/mode-out" "$PROFILE" >"$out" 2>&1
    if grep -Fq "unsupported buildmode 'netboot'" "$out"; then
        pass "CLI validates build mode"
    else
        fail "CLI validates build mode" "$(head -n 3 "$out" | tr '\n' ' ')"
    fi
}

# ---------------------------------------------------------------------------
# Unit-style library tests
# ---------------------------------------------------------------------------
test_units() {
    APP_NAME="mkxiso"
    VERBOSE=0
    SOURCE_DATE_EPOCH=1700000000
    export SOURCE_DATE_EPOCH

    # shellcheck source=../lib/common.sh
    source "$MKXISO_DIR/lib/common.sh"
    # shellcheck source=../lib/cli.sh
    source "$MKXISO_DIR/lib/cli.sh"
    # shellcheck source=../lib/profile.sh
    source "$MKXISO_DIR/lib/profile.sh"
    # shellcheck source=../lib/rootfs.sh
    source "$MKXISO_DIR/lib/rootfs.sh"
    # shellcheck source=../lib/boot.sh
    source "$MKXISO_DIR/lib/boot.sh"

    load_profile "$PROFILE"
    assert_eq "profile loads iso_name" "kavrion" "$iso_name"
    assert_eq "profile loads install_dir" "arch" "$install_dir"
    assert_eq "profile loads arch" "x86_64" "$arch"
    assert_eq "profile loads image type" "squashfs" "$airootfs_image_type"
    assert_eq "profile loads xpm config path" "$PROFILE/xpm.conf" "$PROFILE_XPM_CONF"
    if array_contains "uefi.grub" "${bootmodes[@]}" && array_contains "bios.syslinux" "${bootmodes[@]}"; then
        pass "profile loads bootmodes"
    else
        fail "profile loads bootmodes" "got ${bootmodes[*]}"
    fi
    assert_eq "profile file_permissions shadow" "0:0:400" "${file_permissions["/etc/shadow"]:-}"

    load_profile_packages 1
    if array_contains "base" "${PACKAGE_LIST[@]}" && array_contains "linux" "${PACKAGE_LIST[@]}" \
        && array_contains "mkinitcpio-archiso" "${PACKAGE_LIST[@]}" && array_contains "zsh" "${PACKAGE_LIST[@]}"; then
        pass "profile package list parsed"
    else
        fail "profile package list parsed" "unexpected package list"
    fi

    # Template substitution including sed-special characters.
    ISO_LABEL="LABEL_1"
    ISO_UUID="2023-11-14-22-13-20-00"
    INSTALL_DIR="arch"
    ARCH="x86_64"
    KERNEL_PARAMS="quiet console=ttyS0 & test|pipe"
    SEARCH_FILENAME="/boot/2023-11-14-22-13-20-00.uuid"
    local tpl="$TMP_ROOT/template.in" rendered="$TMP_ROOT/template.out"
    cat >"$tpl" <<'EOF'
label=%ARCHISO_LABEL% uuid=%ARCHISO_UUID% dir=%INSTALL_DIR%
arch=%ARCH% params=%KERNEL_PARAMS% search=%ARCHISO_SEARCH_FILENAME%
EOF
    render_template "$tpl" "$rendered"
    assert_file_contains "template substitutes label" "$rendered" "label=LABEL_1"
    assert_file_contains "template substitutes uuid" "$rendered" "uuid=2023-11-14-22-13-20-00"
    assert_file_contains "template substitutes install dir" "$rendered" "dir=arch"
    assert_file_contains "template substitutes arch" "$rendered" "arch=x86_64"
    assert_file_contains "template substitutes kernel params safely" "$rendered" "params=quiet console=ttyS0 & test|pipe"
    assert_file_contains "template substitutes search filename" "$rendered" "search=/boot/2023-11-14-22-13-20-00.uuid"
    assert_file_not_contains "template has no leftover placeholders" "$rendered" "%ARCH%"

    # Path validation.
    if validate_root_relative_path "/etc/shadow"; then
        pass "absolute path accepted"
    else
        fail "absolute path accepted" ""
    fi
    if ! validate_root_relative_path "/etc/../shadow"; then
        pass "path traversal rejected"
    else
        fail "path traversal rejected" ""
    fi
    if ! validate_root_relative_path "etc/shadow"; then
        pass "relative path rejected"
    else
        fail "relative path rejected" ""
    fi

    # Package file parsing, inline extras and de-duplication.
    local pkgfile="$TMP_ROOT/packages.test"
    cat >"$pkgfile" <<'EOF'
# comment line

filesystem
bash   # inline comment
EOF
    read_packages_file "$pkgfile"
    assert_eq "packages file line count" "2" "${#PACKAGE_LIST[@]}"
    PROFILE_INLINE_PACKAGES=()
    PROFILE_PACKAGES_FILE="$pkgfile"
    CLI_EXTRA_PACKAGES=("extra" "bash")
    PACKAGE_LIST=()
    load_profile_packages 1
    assert_eq "package list de-duplicates" "3" "${#PACKAGE_LIST[@]}"
    if array_contains "extra" "${PACKAGE_LIST[@]}"; then
        pass "extra packages appended"
    else
        fail "extra packages appended" "got ${PACKAGE_LIST[*]}"
    fi

    # grubenv length and content.
    ISO_NAME="kavrion"
    ISO_VERSION="2026.12.16"
    local grubenv="$TMP_ROOT/grubenv"
    write_grubenv_full "$grubenv"
    assert_eq "grubenv is 1024 bytes" "1024" "$(wc -c <"$grubenv" | tr -d ' ')"

    # Validation error cases using copied profiles.
    local dir
    dir="$TMP_ROOT/prof-bad-install"
    cp -a "$PROFILE" "$dir"
    sed -i 's/^install_dir=.*/install_dir="Bad\/Dir"/' "$dir/profiledef.sh"
    run_cli_expect_fail "validate rejects invalid install_dir" "invalid install_dir" \
        --skip-packages --no-kavrion -w "$TMP_ROOT/v1-work" -o "$TMP_ROOT/v1-out" "$dir"

    dir="$TMP_ROOT/prof-bad-bootmode"
    cp -a "$PROFILE" "$dir"
    sed -i "s/^bootmodes=.*/bootmodes=('uefi.unknown')/" "$dir/profiledef.sh"
    run_cli_expect_fail "validate rejects unsupported bootmode" "unsupported bootmode" \
        --skip-packages --no-kavrion -w "$TMP_ROOT/v2-work" -o "$TMP_ROOT/v2-out" "$dir"

    dir="$TMP_ROOT/prof-bad-image"
    cp -a "$PROFILE" "$dir"
    sed -i 's/^airootfs_image_type=.*/airootfs_image_type="erofs"/' "$dir/profiledef.sh"
    run_cli_expect_fail "validate rejects unsupported image type" "unsupported airootfs_image_type" \
        --skip-packages --no-kavrion -w "$TMP_ROOT/v3-work" -o "$TMP_ROOT/v3-out" "$dir"

    dir="$TMP_ROOT/prof-missing-grub"
    cp -a "$PROFILE" "$dir"
    rm -f "$dir/grub/grub.cfg"
    run_cli_expect_fail "validate rejects missing grub.cfg" "requires profile file grub/grub.cfg" \
        --skip-packages --no-kavrion -w "$TMP_ROOT/v4-work" -o "$TMP_ROOT/v4-out" "$dir"

    dir="$TMP_ROOT/prof-bad-perms"
    cp -a "$PROFILE" "$dir"
    sed -i 's#\["/etc/shadow"\]#["/etc/../shadow"]#' "$dir/profiledef.sh"
    run_cli_expect_fail "validate rejects unsafe file_permissions path" "unsafe file_permissions path" \
        --skip-packages --no-kavrion -w "$TMP_ROOT/v5-work" -o "$TMP_ROOT/v5-out" "$dir"

    run_cli_expect_fail "validate rejects long ISO label" "invalid iso_label" \
        --skip-packages --no-kavrion -L "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456" \
        -w "$TMP_ROOT/v6-work" -o "$TMP_ROOT/v6-out" "$PROFILE"

    run_cli_expect_fail "validate rejects missing xpm config" "xpm configuration file does not exist" \
        --no-kavrion -C "$TMP_ROOT/no-such-xpm.conf" -w "$TMP_ROOT/v7-work" -o "$TMP_ROOT/v7-out" "$PROFILE"
}

# ---------------------------------------------------------------------------
# End-to-end tests
# ---------------------------------------------------------------------------
make_synthetic_root() {
    local root="$1"
    rm -rf -- "$root"
    mkdir -p "$root/boot" "$root/etc" "$root/usr/lib" "$root/root"
    printf 'dummy kernel\n' >"$root/boot/vmlinuz-linux"
    printf 'dummy initramfs\n' >"$root/boot/initramfs-linux.img"
    printf 'NAME="Kavrion"\nID=kavrion\n' >"$root/usr/lib/os-release"
    ln -s ../usr/lib/os-release "$root/etc/os-release"
    printf 'root:x:0:0:root:/root:/bin/bash\n' >"$root/etc/passwd"
    printf 'test\n' >"$root/etc/hostname"
}

test_e2e_prebuilt() {
    local root="$TMP_ROOT/synth-root"
    local work="$TMP_ROOT/e2e-work"
    local out="$TMP_ROOT/e2e-out"
    local log="$TMP_ROOT/e2e.log"
    make_synthetic_root "$root"

    if ! "$MKXISO" --prebuilt-root "$root" --no-kavrion -w "$work" -o "$out" "$PROFILE" >"$log" 2>&1; then
        fail "e2e prebuilt build" "$(tail -n 5 "$log" | tr '\n' ' ')"
        return
    fi
    pass "e2e prebuilt build"

    local iso=""
    iso="$(find "$out" -maxdepth 1 -name '*.iso' -print -quit)"
    if [[ -n "$iso" && -s "$iso" ]]; then
        pass "e2e ISO produced"
    else
        fail "e2e ISO produced" "no non-empty ISO in $out"
        return
    fi
    case "$iso" in
        */kavrion-*-x86_64.iso) pass "e2e ISO naming" ;;
        *) fail "e2e ISO naming" "unexpected name $iso" ;;
    esac

    local iso_list="$TMP_ROOT/iso-list.txt"
    xorriso -indev "$iso" -find / -maxdepth 5 >"$iso_list" 2>/dev/null
    assert_file_contains "ISO contains squashfs image" "$iso_list" "/arch/x86_64/airootfs.sfs"
    assert_file_contains "ISO contains squashfs sha512" "$iso_list" "/arch/x86_64/airootfs.sha512"
    assert_file_contains "ISO contains kernel" "$iso_list" "/arch/boot/x86_64/vmlinuz-linux"
    assert_file_contains "ISO contains initramfs" "$iso_list" "/arch/boot/x86_64/initramfs-linux.img"
    assert_file_contains "ISO contains pkglist" "$iso_list" "/arch/pkglist.x86_64.txt"
    assert_file_contains "ISO contains grub.cfg" "$iso_list" "/boot/grub/grub.cfg"
    assert_file_contains "ISO contains syslinux.cfg" "$iso_list" "/boot/syslinux/syslinux.cfg"
    assert_file_contains "ISO contains EFI boot binary" "$iso_list" "/EFI/BOOT/BOOTx64.EFI"

    local uuid_file
    uuid_file="$(find "$work/iso/boot" -maxdepth 1 -name '*.uuid' -print -quit 2>/dev/null)"
    if [[ -n "$uuid_file" ]]; then
        pass "search uuid file created"
        local uuid_basename
        uuid_basename="$(basename -- "$uuid_file")"
        assert_file_contains "search uuid file present in ISO" "$iso_list" "/boot/$uuid_basename"
    else
        fail "search uuid file created" "no /boot/*.uuid file"
    fi

    assert_file_contains "grub config rendered install dir" "$work/iso/boot/grub/grub.cfg" "/arch/boot/x86_64/vmlinuz-linux"
    assert_file_not_contains "grub config has no template left" "$work/iso/boot/grub/grub.cfg" "%ARCH%"
    assert_file_contains "syslinux config rendered" "$work/iso/boot/syslinux/syslinux.cfg" "archisobasedir=arch"
    assert_file_contains "os-release has IMAGE_ID" "$work/x86_64/airootfs/etc/os-release" "IMAGE_ID=kavrion"
    assert_file_contains "os-release has IMAGE_VERSION" "$work/x86_64/airootfs/etc/os-release" "IMAGE_VERSION="
    assert_eq "machine-id is uninitialized" "uninitialized" "$(tr -d '\n' <"$work/x86_64/airootfs/etc/machine-id")"
    assert_eq "root/boot is empty after cleanup" "" "$(find "$work/x86_64/airootfs/boot" -mindepth 1 -print 2>/dev/null)"
    assert_eq "root permissions from file_permissions" "750" "$(stat -c '%a' "$work/x86_64/airootfs/root")"
    assert_eq "script permissions from file_permissions" "755" "$(stat -c '%a' "$work/x86_64/airootfs/root/.zlogin")"
    assert_eq "machine-id permissions" "444" "$(stat -c '%a' "$work/x86_64/airootfs/etc/machine-id")"

    if (cd "$work/iso/arch/x86_64" && sha512sum -c airootfs.sha512 >/dev/null 2>&1); then
        pass "airootfs.sha512 verifies"
    else
        fail "airootfs.sha512 verifies" "checksum mismatch"
    fi

    if mdir -i "$work/efiboot.img" ::/EFI/BOOT >"$TMP_ROOT/esp.txt" 2>/dev/null \
        && grep -q 'BOOTX64' "$TMP_ROOT/esp.txt"; then
        pass "FAT ESP contains BOOTx64.EFI"
    else
        fail "FAT ESP contains BOOTx64.EFI" "mdir failed"
    fi

    local pvd="$TMP_ROOT/pvd.txt"
    xorriso -indev "$iso" -pvd_info >"$pvd" 2>/dev/null
    assert_file_contains "ISO volume label set" "$pvd" "KAVRION_"

    local xorriso_boot="$TMP_ROOT/boot-info.txt"
    xorriso -indev "$iso" -report_el_torito plain >"$xorriso_boot" 2>/dev/null
    if grep -qi 'El Torito' "$xorriso_boot" || grep -qi 'El-Torito' "$xorriso_boot"; then
        pass "ISO has El Torito boot record"
    else
        fail "ISO has El Torito boot record" "no El Torito info"
    fi
}

test_e2e_kavrion_overlay() {
    local repo="$WORKSPACE/cache/kavrion-repo/repo"
    local xpm_bin="$WORKSPACE/repos/xpm/target/release/xpm"
    local xpkg_bin="$WORKSPACE/repos/xpkg/target/release/xpkg"
    if [[ ! -f "$repo/kavrion.db" || ! -x "$xpm_bin" || ! -x "$xpkg_bin" ]]; then
        skip "e2e Kavrion overlay" "workspace Kavrion repo or xpm/xpkg binaries not present"
        return
    fi
    local root="$TMP_ROOT/synth-root"
    local work="$TMP_ROOT/kav-work"
    local out="$TMP_ROOT/kav-out"
    local log="$TMP_ROOT/kav.log"
    make_synthetic_root "$root"
    if ! "$MKXISO" --prebuilt-root "$root" -w "$work" -o "$out" "$PROFILE" >"$log" 2>&1; then
        fail "e2e Kavrion overlay build" "$(tail -n 5 "$log" | tr '\n' ' ')"
        return
    fi
    pass "e2e Kavrion overlay build"
    local target="$work/x86_64/airootfs"
    [[ -x "$target/usr/bin/xpm" ]] && pass "overlay installs xpm binary" || fail "overlay installs xpm binary" ""
    [[ -x "$target/usr/bin/xpkg" ]] && pass "overlay installs xpkg binary" || fail "overlay installs xpkg binary" ""
    [[ -L "$target/usr/bin/x" && -x "$target/usr/share/kavrion/scripts/bin/x" ]] \
        && pass "overlay x symlink" || fail "overlay x symlink" ""
    [[ -L "$target/usr/bin/xinstall" && -x "$target/usr/share/kavrion/installer/xinstall" ]] \
        && pass "overlay xinstall symlink" || fail "overlay xinstall symlink" ""
    [[ -f "$target/usr/share/kavrion/scripts/bin/x" ]] && pass "overlay scripts copied" || fail "overlay scripts copied" ""
    [[ -f "$target/usr/share/kavrion/installer/install.sh" ]] && pass "overlay installer copied" || fail "overlay installer copied" ""
    [[ -f "$target/root/kavrion/repo/kavrion.db" ]] && pass "overlay local repo copied" || fail "overlay local repo copied" ""
    assert_file_contains "overlay live xpm.conf" "$target/etc/xpm.conf" "file:///root/kavrion/repo"
    [[ -f "$target/etc/systemd/system/kavrion-autoinstall.service" ]] && pass "overlay autoinstall unit" || fail "overlay autoinstall unit" ""
    [[ -L "$target/etc/systemd/system/multi-user.target.wants/kavrion-autoinstall.service" ]] \
        && pass "overlay autoinstall enabled" || fail "overlay autoinstall enabled" ""
    [[ -L "$target/etc/systemd/system/multi-user.target.wants/NetworkManager.service" ]] \
        && pass "overlay NetworkManager enabled" || fail "overlay NetworkManager enabled" ""
}

test_e2e_xpm_offline() {
    local offline="$WORKSPACE/cache/offline-repo"
    if [[ ! -f "$offline/arch.db" ]] || ! command -v xpm >/dev/null 2>&1; then
        skip "e2e xpm offline install" "cache/offline-repo or xpm not available"
        return
    fi
    local profile="$TMP_ROOT/xpm-profile"
    cp -a "$PROFILE" "$profile"
    cat >"$profile/packages.x86_64" <<'EOF'
filesystem
bash
EOF
    cat >"$profile/xpm.conf" <<EOF
[options]
root_dir = "/"
db_path = "/var/lib/xpm"
cache_dir = "/var/cache/xpm/pkg"
log_file = "/var/log/xpm.log"
gpg_dir = "/etc/xpm/gnupg"
sig_level = "never"
database_sig_level = "never"
color = false
parallel_downloads = 2
shell_integration = false
alpm_hooks = false
architecture = "x86_64"

[[repo]]
name = "arch"
server = ["file://$offline"]
sig_level = "never"
database_sig_level = "never"
EOF
    local initrd="$TMP_ROOT/dummy-initramfs.img"
    local kernel="$TMP_ROOT/dummy-vmlinuz"
    printf 'dummy initramfs\n' >"$initrd"
    printf 'dummy kernel\n' >"$kernel"
    local work="$TMP_ROOT/xpm-work"
    local out="$TMP_ROOT/xpm-out"
    local log="$TMP_ROOT/xpm.log"
    if ! "$MKXISO" --no-kavrion --initramfs "$initrd" --kernel "$kernel" \
        -w "$work" -o "$out" "$profile" >"$log" 2>&1; then
        fail "e2e xpm offline build" "$(tail -n 5 "$log" | tr '\n' ' ')"
        return
    fi
    pass "e2e xpm offline build"
    local root="$work/x86_64/airootfs"
    [[ -x "$root/usr/bin/bash" && -d "$root/var/lib/xpm/local" ]] \
        && pass "xpm installed filesystem and bash" || fail "xpm installed filesystem and bash" ""
    assert_eq "xpm root boot is empty after cleanup" "" "$(find "$root/boot" -mindepth 1 -print 2>/dev/null)"
    assert_eq "xpm root boot archive has kernel" "dummy kernel" "$(tr -d '\n' <"$work/x86_64/boot/vmlinuz-linux")"
    local pkglist="$work/iso/arch/pkglist.x86_64.txt"
    if [[ -s "$pkglist" ]] && grep -q '^bash ' "$pkglist"; then
        pass "xpm pkglist generated"
    else
        fail "xpm pkglist generated" "missing or empty $pkglist"
    fi
    if [[ -d "$root/var/lib/xpm/sync" ]] && [[ -z "$(find "$root/var/lib/xpm/sync" -mindepth 1 -print -quit)" ]]; then
        pass "xpm sync cache cleaned"
    else
        fail "xpm sync cache cleaned" "sync dir not empty or missing"
    fi
    assert_eq "xpm package cache cleaned" "" "$(find "$root/var/cache/xpm/pkg" -mindepth 1 -print 2>/dev/null)"
}

test_e2e_systemd_boot() {
    local profile="$TMP_ROOT/sdb-profile"
    cp -a "$PROFILE" "$profile"
    cat >"$profile/profiledef.sh" <<'EOF'
#!/usr/bin/env bash
# shellcheck disable=SC2034
iso_name="kavrion-sdb"
iso_label="KAVRION_SDB"
iso_publisher="Kavrion"
iso_application="Kavrion systemd-boot test"
iso_version="2026.12.16"
install_dir="arch"
buildmodes=('iso')
bootmodes=('uefi.systemd-boot')
packages_file="packages.x86_64"
arch="x86_64"
xpm_conf="xpm.conf"
airootfs_image_type="squashfs"
airootfs_image_tool_options=('-comp' 'gzip')
kavrion_overlay="no"
file_permissions=(["/etc/shadow"]="0:0:400")
EOF
    local root="$TMP_ROOT/synth-root"
    local work="$TMP_ROOT/sdb-work"
    local out="$TMP_ROOT/sdb-out"
    local log="$TMP_ROOT/sdb.log"
    make_synthetic_root "$root"
    if ! "$MKXISO" --prebuilt-root "$root" -w "$work" -o "$out" "$profile" >"$log" 2>&1; then
        fail "e2e systemd-boot build" "$(tail -n 5 "$log" | tr '\n' ' ')"
        return
    fi
    pass "e2e systemd-boot build"
    assert_file_contains "systemd-boot entry rendered" "$work/iso/loader/entries/01-kavrion-linux.conf" "/arch/boot/x86_64/vmlinuz-linux"
    if mdir -/ -i "$work/efiboot.img" ::/ >"$TMP_ROOT/sdb-esp.txt" 2>/dev/null \
        && grep -q 'BOOTX64' "$TMP_ROOT/sdb-esp.txt" \
        && grep -q 'VMLINU' "$TMP_ROOT/sdb-esp.txt"; then
        pass "systemd-boot ESP has loader, kernel and initramfs"
    else
        fail "systemd-boot ESP has loader, kernel and initramfs" "missing ESP entries"
    fi
    if find "$out" -maxdepth 1 -name 'kavrion-sdb-*.iso' -size +0c >/dev/null 2>&1; then
        pass "systemd-boot ISO produced"
    else
        fail "systemd-boot ISO produced" "no ISO"
    fi
}

test_e2e_remove_work() {
    local root="$TMP_ROOT/synth-root"
    local work="$TMP_ROOT/rm-work"
    local out="$TMP_ROOT/rm-out"
    local log="$TMP_ROOT/rm.log"
    make_synthetic_root "$root"
    if ! "$MKXISO" -r --prebuilt-root "$root" --no-kavrion -w "$work" -o "$out" "$PROFILE" >"$log" 2>&1; then
        fail "e2e -r build" "$(tail -n 5 "$log" | tr '\n' ' ')"
        return
    fi
    if [[ ! -e "$work" ]]; then
        pass "e2e -r removes working directory"
    else
        fail "e2e -r removes working directory" "$work still exists"
    fi
    if find "$out" -maxdepth 1 -name '*.iso' -size +0c >/dev/null 2>&1; then
        pass "e2e -r still produces ISO"
    else
        fail "e2e -r still produces ISO" "no ISO"
    fi
}

printf '== syntax ==\n'
test_syntax
printf '== CLI ==\n'
test_cli
printf '== unit ==\n'
test_units
printf '== end-to-end ==\n'
test_e2e_prebuilt
test_e2e_kavrion_overlay
test_e2e_xpm_offline
test_e2e_systemd_boot
test_e2e_remove_work

printf '\n%d passed, %d failed, %d skipped\n' "$PASS_COUNT" "$FAIL_COUNT" "$SKIP_COUNT"
if (( FAIL_COUNT > 0 )); then
    exit 1
fi
exit 0
