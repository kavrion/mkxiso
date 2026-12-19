# shellcheck shell=bash
# ISO 9660 image creation with xorriso.

build_iso_image() {
    local image_name="${ISO_NAME}-${ISO_VERSION}-${ARCH}.iso"
    local final="$OUT_DIR/$image_name"
    local tmp="$OUT_DIR/.${image_name}.tmp"
    mkdir -p -- "$OUT_DIR"
    rm -f -- "$final" "$tmp"

    local has_bios=0 has_uefi=0 mode
    for mode in "${bootmodes[@]}"; do
        case "$mode" in
            bios.syslinux) has_bios=1 ;;
            uefi.*) has_uefi=1 ;;
        esac
    done

    local -a boot_opts=()
    if (( has_bios )); then
        [[ -f "$ISO_DIR/boot/syslinux/isolinux.bin" ]] || die "missing isolinux.bin for bios.syslinux"
        [[ -f "$ISO_DIR/boot/syslinux/isohdpfx.bin" ]] || die "missing isohdpfx.bin for bios.syslinux"
        boot_opts+=(
            -eltorito-boot boot/syslinux/isolinux.bin
            -eltorito-catalog boot/syslinux/boot.cat
            -no-emul-boot
            -boot-load-size 4
            -boot-info-table
            -isohybrid-mbr "$ISO_DIR/boot/syslinux/isohdpfx.bin"
            --mbr-force-bootable
            -partition_offset 16
        )
    fi
    if (( has_uefi )); then
        [[ -s "${EFIBOOT_IMG:-}" ]] || die "missing FAT ESP image for UEFI bootmode"
        if (( ! has_bios )); then
            boot_opts+=(-partition_offset 16)
        fi
        boot_opts+=(
            -append_partition 2 C12A7328-F81F-11D2-BA4B-00A0C93EC93B "$EFIBOOT_IMG"
        )
        if (( has_bios )); then
            boot_opts+=(-isohybrid-gpt-basdat)
        else
            boot_opts+=(-appended_part_as_gpt)
        fi
        boot_opts+=(
            -eltorito-alt-boot
            -e --interval:appended_partition_2:all::
            -no-emul-boot
        )
        if (( ! has_bios )); then
            boot_opts+=(-eltorito-catalog EFI/boot.cat)
        fi
    fi

    local size_mib
    size_mib="$(du -s --apparent-size -B1M -- "$ISO_DIR" | awk '{print $1}')"
    [[ "$size_mib" =~ ^[0-9]+$ ]] || size_mib=0
    if (( size_mib > 900 )); then
        log_debug "ISO tree is ${size_mib} MiB; adding -no-pad"
        boot_opts+=(-no-pad)
    fi

    local -a xorriso_opts=(-no_rc)
    if (( VERBOSE == 0 )); then
        xorriso_opts+=(-report_about SORRY)
    fi

    local -a mkisofs_opts=(
        -iso-level 3
        -full-iso9660-filenames
        -joliet
        -joliet-long
        -rational-rock
        -volid "$ISO_LABEL"
        -appid "$ISO_APPLICATION"
        -publisher "$ISO_PUBLISHER"
        -preparer "prepared by $APP_NAME"
    )
    mkisofs_opts+=("${boot_opts[@]}")

    export SOURCE_DATE_EPOCH
    ISO_TMP_PATH="$tmp"
    log_info "Creating ISO image: $image_name"
    run_cmd xorriso "${xorriso_opts[@]}" -as mkisofs \
        "${mkisofs_opts[@]}" \
        -output "$tmp" \
        "$ISO_DIR/"

    [[ -s "$tmp" ]] || die "xorriso did not produce an ISO image"
    mv -- "$tmp" "$final"
    ISO_TMP_PATH=""

    local bytes
    bytes="$(stat -c %s -- "$final")"
    log_info "Created ISO: $final ($bytes bytes)"
    printf 'ISO: %s (%s bytes)\n' "$final" "$bytes"
}
