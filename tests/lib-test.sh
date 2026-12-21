#!/usr/bin/env bash
# Shared helpers and fixtures for the mkxiso test suite (sourced by test.sh).

TESTS_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd)"
MKXISO_DIR="$(cd -- "$TESTS_DIR/.." && pwd)"
MKXISO="$MKXISO_DIR/mkxiso"
PROFILE="$MKXISO_DIR/profile"
PROFILE_FULL="$MKXISO_DIR/profile-full"
WORKSPACE="$(cd -- "$MKXISO_DIR/.." && pwd)"
TMP_BASE="${MKXISO_TEST_TMP:-$WORKSPACE/.local/tmp/mkxiso}"
mkdir -p -- "$TMP_BASE"
TMP_ROOT="$(mktemp -d "$TMP_BASE/mkxiso-tests.XXXXXX")"
mkdir -p -- "$TMP_ROOT/tmp"
export TMPDIR="$TMP_ROOT/tmp"
export MKXISO_TMP_DIR="$TMP_ROOT/tmp"
export MKXISO_QEMU_TMP="$TMP_ROOT/tmp"

CASE_ID=0
PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0
LAST_OUT=""
GPG_READY=0
CMS_READY=0
GPG_SECRET="$TMP_ROOT/sign/secret.gpg"
GPG_PUBLIC="$TMP_ROOT/sign/public.gpg"
CMS_CERT="$TMP_ROOT/sign/cms-cert.pem"
CMS_KEY="$TMP_ROOT/sign/cms-key.pem"
CMS_CSR="$TMP_ROOT/sign/cms.csr"
SYNTH_ROOT="$TMP_ROOT/synth-root"
BASE_PROFILE="$TMP_ROOT/profile-base"
MAKE_PROFILE_BASE_DONE=0
EPOCH=1700000000

cleanup_tests() {
    chmod -R u+w -- "$TMP_ROOT" 2>/dev/null || true
    rm -rf -- "$TMP_ROOT"
}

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

assert_file_exists() {
    local name="$1" path="$2"
    if [[ -e "$path" ]]; then
        pass "$name"
    else
        fail "$name" "missing $path"
    fi
}

assert_path_absent() {
    local name="$1" path="$2"
    if [[ ! -e "$path" && ! -L "$path" ]]; then
        pass "$name"
    else
        fail "$name" "unexpected path $path"
    fi
}

assert_dir_exists() {
    local name="$1" path="$2"
    if [[ -d "$path" ]]; then
        pass "$name"
    else
        fail "$name" "missing directory $path"
    fi
}

assert_cmd_ok() {
    local name="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        pass "$name"
    else
        fail "$name" "command failed: $*"
    fi
}

assert_symlink() {
    local name="$1" path="$2" target="${3:-}"
    if [[ ! -L "$path" ]]; then
        fail "$name" "not a symlink: $path"
    elif [[ -n "$target" && "$(readlink -- "$path")" != "$target" ]]; then
        fail "$name" "symlink target is $(readlink -- "$path"), expected $target"
    else
        pass "$name"
    fi
}

run_cli_expect_fail() {
    local name="$1" pattern="$2"
    shift 2
    CASE_ID=$((CASE_ID + 1))
    local out="$TMP_ROOT/case-$CASE_ID.out"
    LAST_OUT="$out"
    if "$MKXISO" "$@" >"$out" 2>&1; then
        fail "$name" "unexpected success"
        return 0
    fi
    if grep -Fq -- "$pattern" "$out"; then
        pass "$name"
    else
        fail "$name" "missing error '$pattern' in output: $(head -n 3 "$out" | tr '\n' ' ')"
    fi
}

run_cli_expect_fail_code() {
    local name="$1" pattern="$2" code="$3"
    shift 3
    CASE_ID=$((CASE_ID + 1))
    local out="$TMP_ROOT/case-$CASE_ID.out"
    LAST_OUT="$out"
    local rc=0
    "$MKXISO" "$@" >"$out" 2>&1 || rc=$?
    if (( rc == 0 )); then
        fail "$name" "unexpected success"
        return 0
    fi
    if (( rc != code )); then
        fail "$name" "expected exit $code, got $rc: $(tail -n 2 "$out" | tr '\n' ' ')"
        return 0
    fi
    if grep -Fq -- "$pattern" "$out"; then
        pass "$name"
    else
        fail "$name" "missing error '$pattern' in output: $(head -n 3 "$out" | tr '\n' ' ')"
    fi
}

run_cmd_expect_fail_code() {
    local name="$1" pattern="$2" code="$3"
    shift 3
    CASE_ID=$((CASE_ID + 1))
    local out="$TMP_ROOT/case-$CASE_ID.out"
    LAST_OUT="$out"
    local rc=0
    "$@" >"$out" 2>&1 || rc=$?
    if (( rc == 0 )); then
        fail "$name" "unexpected success"
        return 0
    fi
    if (( rc != code )); then
        fail "$name" "expected exit $code, got $rc: $(tail -n 2 "$out" | tr '\n' ' ')"
        return 0
    fi
    if grep -Fq -- "$pattern" "$out"; then
        pass "$name"
    else
        fail "$name" "missing error '$pattern' in output: $(head -n 3 "$out" | tr '\n' ' ')"
    fi
}

run_cli_expect_ok() {
    local name="$1"
    shift
    CASE_ID=$((CASE_ID + 1))
    local out="$TMP_ROOT/case-$CASE_ID.out"
    LAST_OUT="$out"
    if "$MKXISO" "$@" >"$out" 2>&1; then
        pass "$name"
    else
        fail "$name" "$(tail -n 4 "$out" | tr '\n' ' ')"
    fi
}

# Copy a profile and adapt it to the legacy archiso-mkinitcpio/linux fixture
# shape used by the generic mkxiso validation, E2E and negative tests. The
# production profiles default to the Kavrion live KBI, which requires real
# kernel/initramfs artifacts; the unit/dry-run tests exercise the production
# profile directly while these fixture copies keep the generic paths covered.
make_profile_from() {
    local src="$1" dest="$2"
    rm -rf -- "$dest"
    cp -a "$src" "$dest"
    sed -i \
        -e "s/^bootmodes=.*/bootmodes=('bios.syslinux' 'uefi.grub')/" \
        -e 's/^initramfs_mode=.*/initramfs_mode="archiso-mkinitcpio"/' \
        -e 's/^live_kernel_package=.*/live_kernel_package="linux"/' \
        -e 's/^live_kernel_pkgbase=.*/live_kernel_pkgbase="linux"/' \
        -e 's#^live_initramfs_config=.*#live_initramfs_config="/etc/mkinitcpio.conf.d/archiso.conf"#' \
        -e 's/^kernel_params_x86_64=.*/kernel_params_x86_64="systemd.firstboot=off console=ttyS0 quiet"/' \
        -e 's/^kernel_params_aarch64=.*/kernel_params_aarch64="systemd.firstboot=off quiet"/' \
        "$dest/profiledef.sh"
    mkdir -p "$dest/airootfs/etc/mkinitcpio.conf.d" "$dest/efiboot/loader/entries"
    cat >"$dest/airootfs/etc/mkinitcpio.conf.d/archiso.conf" <<'EOF'
HOOKS=(base udev microcode modconf kms memdisk archiso archiso_loop_mnt archiso_pxe_common archiso_pxe_nbd archiso_pxe_http archiso_pxe_nfs block filesystems keyboard)
COMPRESSION="zstd"
COMPRESSION_OPTIONS=(-T1 -19)
EOF
    cat >"$dest/efiboot/loader/entries/01-kavrion-linux.conf" <<'EOF'
title    X (Kavrion) install medium (%ARCH%, UEFI)
sort-key 01
linux    /%INSTALL_DIR%/boot/%ARCH%/vmlinuz-%KERNEL_PKG%
initrd   /%INSTALL_DIR%/boot/%ARCH%/initramfs-%KERNEL_PKG%.img
options  archisobasedir=%INSTALL_DIR% archisosearchuuid=%ARCHISO_UUID% %KERNEL_PARAMS% %PERSISTENCE_PARAMS%
EOF
    rm -f "$dest/efiboot/loader/entries/01-kavrion-live.conf" \
        "$dest/efiboot/loader/entries/02-kavrion-auto.conf"
    printf 'timeout 10\ndefault 01-kavrion-linux.conf\n' >"$dest/efiboot/loader/loader.conf"
    local pkgfile
    for pkgfile in "$dest/packages.x86_64" "$dest/packages.aarch64"; do
        [[ -f "$pkgfile" ]] || continue
        if [[ "$pkgfile" == *aarch64 ]]; then
            local pkg
            for pkg in linux-aarch64 mkinitcpio-archiso; do
                grep -qx "$pkg" "$pkgfile" || printf '%s\n' "$pkg" >>"$pkgfile"
            done
        else
            local pkg
            for pkg in linux mkinitcpio-archiso; do
                grep -qx "$pkg" "$pkgfile" || printf '%s\n' "$pkg" >>"$pkgfile"
            done
        fi
    done
    echo "$dest"
}

make_profile_copy() {
    make_profile_from "$PROFILE" "$1"
}

make_base_profile() {
    if (( ! MAKE_PROFILE_BASE_DONE )); then
        make_profile_copy "$BASE_PROFILE" >/dev/null
        MAKE_PROFILE_BASE_DONE=1
    fi
    rm -rf -- "$TMP_ROOT/profile-work"
    cp -a "$BASE_PROFILE" "$TMP_ROOT/profile-work"
    echo "$TMP_ROOT/profile-work"
}

make_synthetic_root() {
    local root="${1:-$SYNTH_ROOT}"
    rm -rf -- "$root"
    mkdir -p "$root/boot" "$root/etc/systemd/system" "$root/usr/lib" "$root/usr/bin" \
        "$root/root" "$root/home/x" "$root/etc/skel" "$root/opt/secret" \
        "$root/var/cache/xpm/pkg" "$root/var/lib/xpm/local" "$root/var/log" \
        "$root/var/tmp" "$root/tmp" "$root/usr/share/kavrion" \
        "$root/usr/lib/systemd/boot/efi" "$root/usr/lib/syslinux/bios"
    printf 'dummy kernel\n' >"$root/boot/vmlinuz-linux"
    printf 'dummy initramfs\n' >"$root/boot/initramfs-linux.img"
    printf 'NAME="Kavrion"\nID=kavrion\nPRETTY_NAME="X"\n' >"$root/usr/lib/os-release"
    ln -s ../usr/lib/os-release "$root/etc/os-release"
    printf 'root:x:0:0:root:/root:/bin/bash\nx:x:1000:1000:Kavrion User:/home/x:/bin/sh\n' >"$root/etc/passwd"
    printf 'root:*:19000:0:99999:7:::\n' >"$root/etc/shadow"
    # Build-time generated state that must be normalized/removed reproducibly.
    mkdir -p "$root/var/lib/xpm/journal" "$root/etc/xpm/gnupg" "$root/var/cache/ldconfig"
    printf '{}\n' >"$root/var/lib/xpm/journal/1700000000-123.json"
    printf 'keybox\n' >"$root/etc/xpm/gnupg/pubring.kbx"
    printf 'trust\n' >"$root/etc/xpm/gnupg/trustdb.gpg"
    printf 'marker\n' >"$root/etc/xpm/gnupg/.mkxiso-keyring"
    printf 'aux\n' >"$root/var/cache/ldconfig/aux-cache"
    printf 'old-passwd\n' >"$root/etc/passwd-"
    printf 'old-shadow\n' >"$root/etc/shadow-"
    printf 'lock\n' >"$root/etc/.pwd.lock"
    printf 'kavrion\n' >"$root/etc/hostname"
    printf 'welcome\n' >"$root/etc/skel/welcome"
    printf 'OLD PROFILE\n' >"$root/root/.bash_profile"
    printf 'secret\n' >"$root/opt/secret/file"
    chmod 0600 "$root/opt/secret/file"
    printf 'keep\n' >"$root/var/cache/keep-me"
    printf 'remove\n' >"$root/var/cache/remove-me"
    printf 'MZ fake systemd-boot aa64\n' >"$root/usr/lib/systemd/boot/efi/systemd-bootaa64.efi"
}

setup_fixtures() {
    make_synthetic_root "$SYNTH_ROOT"
    make_base_profile >/dev/null
}

setup_signing_material() {
    if (( GPG_READY )); then return 0; fi
    mkdir -p "$TMP_ROOT/sign" "$TMP_ROOT/sign/gnupg"
    chmod 700 "$TMP_ROOT/sign/gnupg"
    if GNUPGHOME="$TMP_ROOT/sign/gnupg" gpg --batch --passphrase '' \
        --quick-generate-key "mkxiso Test <test@mkxiso.invalid>" default default 1 \
        >/dev/null 2>&1 \
        && GNUPGHOME="$TMP_ROOT/sign/gnupg" gpg --batch --export-secret-keys >"$GPG_SECRET" 2>/dev/null \
        && GNUPGHOME="$TMP_ROOT/sign/gnupg" gpg --batch --export >"$GPG_PUBLIC" 2>/dev/null; then
        GPG_READY=1
        return 0
    fi
    GPG_READY=0
    return 1
}

setup_cms_material() {
    if (( CMS_READY )); then return 0; fi
    mkdir -p "$TMP_ROOT/sign"
    if openssl req -x509 -newkey rsa:2048 -keyout "$CMS_KEY" -out "$CMS_CERT" \
        -days 1 -nodes -subj '/CN=mkxiso-test' >/dev/null 2>&1; then
        CMS_READY=1
        return 0
    fi
    CMS_READY=0
    return 1
}

make_fake_tools() {
    local dir="$TMP_ROOT/fakebin"
    mkdir -p "$dir"
    cat >"$dir/xpm" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
log="${FAKE_XPM_LOG:-/dev/null}"
printf '%s\n' "$*" >> "$log"
conf=""
root=""
sub=""
n=0
args=("$@")
while (( n < ${#args[@]} )); do
  a="${args[$n]}"
  case "$a" in
    --config|-c) conf="${args[$((n+1))]}"; n=$((n+2));;
    --root|-r|--dbpath|-b|--cachedir|--scriptlets) n=$((n+2));;
    --no-confirm|--no-color|--no-shell-integration|--no-alpm-hooks|--noscriptlet|--needed|--as-explicit|--as-deps|--alpm-hooks) n=$((n+1));;
    sync|install|query) sub="$a"; n=$((n+1)); break;;
    *) n=$((n+1));;
  esac
done
for (( i=0; i<${#args[@]}; i++ )); do
  if [[ "${args[$i]}" == "--root" || "${args[$i]}" == "-r" ]]; then root="${args[$((i+1))]}"; fi
  if [[ "${args[$i]}" == "--config" || "${args[$i]}" == "-c" ]]; then conf="${args[$((i+1))]}"; fi
done
if [[ -z "$root" && -n "$conf" && -f "$conf" ]]; then
  root="$(sed -n 's/^root_dir = "\(.*\)"/\1/p' "$conf" | head -n 1)"
fi
pkgs=("${args[@]:$n}")
case "$sub" in
  sync)
    [[ -n "$conf" ]] || exit 1
    if [[ "${FAKE_XPM_REQUIRE_OFFLINE:-0}" == "1" ]] && grep -Eq 'https?://' "$conf"; then
      echo "offline violation" >&2; exit 1
    fi
    mkdir -p "$root/var/lib/xpm/sync"
    printf 'sync\n' > "$root/var/lib/xpm/sync/marker"
    ;;
  install)
    mkdir -p "$root/var/lib/xpm/local" "$root/usr/bin" "$root/etc" "$root/usr/lib" \
      "$root/var/cache/xpm/pkg" "$root/var/log" "$root/boot"
    for p in "${pkgs[@]}"; do
      case "$p" in -*) continue;; esac
      mkdir -p "$root/var/lib/xpm/local/$p" "$root/usr/bin"
      printf '%%NAME%%\n%s\n\n%%VERSION%%\n1.0-1\n' "$p" > "$root/var/lib/xpm/local/$p/desc"
      printf '#!/bin/sh\nexit 0\n' > "$root/usr/bin/$p"
      chmod 0755 "$root/usr/bin/$p"
    done
    if [[ ! -f "$root/etc/passwd" ]]; then
      printf 'root:x:0:0:root:/root:/bin/bash\n' > "$root/etc/passwd"
    fi
    if [[ ! -f "$root/etc/os-release" ]]; then
      printf 'NAME="Kavrion"\nID=kavrion\n' > "$root/usr/lib/os-release"
      ln -sf ../usr/lib/os-release "$root/etc/os-release"
    fi
    if [[ ! -f "$root/boot/vmlinuz-linux" ]]; then
      printf 'fake kernel %s\n' "$(basename -- "$root")" > "$root/boot/vmlinuz-linux"
      printf 'fake initramfs\n' > "$root/boot/initramfs-linux.img"
    fi
    ;;
  query)
    if [[ -d "$root/var/lib/xpm/local" ]]; then
      for d in "$root"/var/lib/xpm/local/*; do
        [[ -d "$d" ]] || continue
        name="$(awk '/^%NAME%$/{getline; print; exit}' "$d/desc")"
        ver="$(awk '/^%VERSION%$/{getline; print; exit}' "$d/desc")"
        [[ -n "$name" ]] && printf '%s %s\n' "$name" "$ver"
      done
    fi
    ;;
  *) exit 1;;
esac
EOF
    chmod +x "$dir/xpm"
    cp "$dir/xpm" "$dir/xpkg"
    echo "$dir"
}

verify_cms_file() {
    local sig="$1" content="$2" cert="$3"
    openssl cms -verify -binary -inform DER -in "$sig" -content "$content" \
        -certfile "$cert" -CAfile "$cert" -purpose any -out /dev/null >/dev/null 2>&1
}
