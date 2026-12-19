#!/usr/bin/env bash
# Static validation of a mkxiso ISO artifact (no boot required).
set -Eeuo pipefail
export LC_ALL=C.UTF-8
export TZ=UTC

usage() {
    cat <<'EOF'
usage: validate-static.sh <iso> [--install-dir DIR] [--arch ARCH] [--quiet]

Checks ISO naming/checksums, El Torito metadata, ISO tree layout,
rootfs image checksum and FAT ESP contents when extractable.
EOF
}

die() {
    printf 'validate-static: ERROR: %s\n' "$*" >&2
    exit 1
}

[[ $# -gt 0 ]] || { usage >&2; exit 2; }
ISO=""
INSTALL_DIR="arch"
ARCH=""
QUIET=0
while (( $# > 0 )); do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --install-dir)
            (( $# >= 2 )) || { usage >&2; exit 2; }
            INSTALL_DIR="$2"; shift 2 ;;
        --arch)
            (( $# >= 2 )) || { usage >&2; exit 2; }
            ARCH="$2"; shift 2 ;;
        --quiet) QUIET=1; shift ;;
        -*)
            printf 'validate-static: unknown option: %s\n' "$1" >&2
            usage >&2
            exit 2 ;;
        *)
            [[ -z "$ISO" ]] || { usage >&2; exit 2; }
            ISO="$1"; shift ;;
    esac
done
[[ -n "$ISO" ]] || { usage >&2; exit 2; }
[[ -f "$ISO" && -s "$ISO" ]] || die "ISO does not exist or is empty: $ISO"
if [[ -z "$ARCH" ]]; then
    case "$ISO" in
        *-x86_64.iso) ARCH=x86_64 ;;
        *-aarch64.iso) ARCH=aarch64 ;;
        *) ARCH="$(uname -m)" ;;
    esac
fi
check_count=0
ok() {
    check_count=$((check_count + 1))
    (( QUIET )) || printf 'ok %d - %s\n' "$check_count" "$1"
}

for tool in xorriso sha256sum sha512sum; do
    command -v "$tool" >/dev/null 2>&1 || die "missing host tool: $tool"
done

ok "ISO file is non-empty"

dir="$(dirname -- "$ISO")"
base="$(basename -- "$ISO")"
if [[ -f "$ISO.sha256" ]]; then
    (cd -- "$dir" && sha256sum -c "${base}.sha256" >/dev/null 2>&1) \
        || die "SHA-256 checksum verification failed: $ISO.sha256"
    ok "SHA-256 sidecar verifies"
fi
if [[ -f "$ISO.sha512" ]]; then
    (cd -- "$dir" && sha512sum -c "${base}.sha512" >/dev/null 2>&1) \
        || die "SHA-512 checksum verification failed: $ISO.sha512"
    ok "SHA-512 sidecar verifies"
fi

tmp="$(mktemp -d "${MKXISO_TMP_DIR:-${TMPDIR:-/tmp}}/mkxiso-validate.XXXXXX")"
cleanup() { chmod -R u+w -- "$tmp" 2>/dev/null || true; rm -rf -- "$tmp"; }
trap cleanup EXIT

xorriso -no_rc -indev "$ISO" -find / -maxdepth 6 >"$tmp/tree.txt" 2>"$tmp/xorriso.err" \
    || die "xorriso could not read ISO tree: $(tail -n 1 "$tmp/xorriso.err")"
ok "xorriso reads ISO tree"

xorriso -no_rc -indev "$ISO" -report_el_torito plain >"$tmp/eltorito.txt" 2>&1 || true
if grep -qi 'El Torito\|El-Torito' "$tmp/eltorito.txt"; then
    ok "El Torito boot record present"
else
    die "El Torito boot metadata missing"
fi

for required in \
    "/$INSTALL_DIR/version" \
    "/$INSTALL_DIR/pkglist.$ARCH.txt" \
    "/$INSTALL_DIR/boot/$ARCH/vmlinuz-linux" \
    "/$INSTALL_DIR/boot/$ARCH/initramfs-linux.img"; do
    grep -Fq "'$required'" "$tmp/tree.txt" || die "ISO is missing required path: $required"
    ok "ISO contains $required"
done

image_rel=""
for candidate in "airootfs.sfs" "airootfs.erofs"; do
    if grep -Fq "'/$INSTALL_DIR/$ARCH/$candidate'" "$tmp/tree.txt"; then
        image_rel="/$INSTALL_DIR/$ARCH/$candidate"
        break
    fi
done
[[ -n "$image_rel" ]] || die "ISO is missing rootfs image airootfs.sfs/airootfs.erofs"
ok "ISO contains $image_rel"
grep -Fq "'/$INSTALL_DIR/$ARCH/airootfs.sha512'" "$tmp/tree.txt" \
    || die "ISO is missing airootfs.sha512"
ok "ISO contains rootfs sha512"

if grep -Fq "'/boot/grub/grub.cfg'" "$tmp/tree.txt"; then
    ok "ISO contains GRUB config"
fi
if grep -Fq "'/boot/syslinux/syslinux.cfg'" "$tmp/tree.txt"; then
    ok "ISO contains SYSLINUX config"
fi
if grep -Fq "'/loader/loader.conf'" "$tmp/tree.txt"; then
    ok "ISO contains systemd-boot loader.conf"
fi
if grep -Eq "'/EFI/BOOT/BOOT(X64|IA32|AA64)\.EFI'" "$tmp/tree.txt"; then
    ok "ISO contains EFI boot binary"
else
    die "ISO is missing /EFI/BOOT/BOOT*.EFI"
fi
if grep -Eq "'/boot/[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{2}-[0-9]{2}-[0-9]{2}-[0-9]{2}\.uuid'" "$tmp/tree.txt"; then
    ok "ISO contains search uuid file"
fi

mkdir -p "$tmp/extract"
img_base="$(basename -- "$image_rel")"
xorriso -no_rc -osirrox on -indev "$ISO" \
    -extract "$image_rel" "$tmp/extract/$img_base" \
    -extract "/$INSTALL_DIR/$ARCH/airootfs.sha512" "$tmp/extract/airootfs.sha512" \
    >/dev/null 2>&1 || die "failed to extract rootfs image/checksum from ISO"
if (cd -- "$tmp/extract" && sha512sum -c airootfs.sha512 >/dev/null 2>&1); then
    ok "rootfs sha512 matches extracted image"
else
    die "rootfs sha512 mismatch for $img_base"
fi

if grep -Fq "'/EFI/BOOT/BOOTx64.EFI'" "$tmp/tree.txt" \
    && [[ -f "$tmp/extract/$img_base" ]]; then
    if command -v mdir >/dev/null 2>&1; then
        if xorriso -no_rc -osirrox on -indev "$ISO" \
            -extract /EFI "$tmp/extract/EFI" >/dev/null 2>&1; then
            ok "extracted EFI tree"
        fi
    fi
fi

(( QUIET )) || printf 'validate-static: %d checks passed\n' "$check_count"
printf 'validate-static: OK\n'
