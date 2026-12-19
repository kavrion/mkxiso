# shellcheck shell=bash
# Boot payload, boot loader configuration, EFI system partition and ISO metadata.

GRUB_MODULES="all_video at_keyboard boot btrfs cat chain configfile echo efifwsetup efinet exfat ext2 f2fs fat font gfxmenu gfxterm gzio halt hfsplus iso9660 jpeg keylayouts linux loadenv loopback lsefi lsefimmap minicmd normal ntfs ntfscomp part_apple part_gpt part_msdos png read reboot regexp search search_fs_file search_fs_uuid search_label serial sleep tpm udf usb usbserial_common usbserial_ftdi usbserial_pl2303 usbserial_usbdebug video xfs zstd"

write_grubenv_full() {
    local path="$1"
    local pad
    pad="$(printf '#%.0s' {1..1024})"
    printf '%.1024s' "$(printf '# GRUB Environment Block\nNAME=%s\nVERSION=%s\nARCHISO_LABEL=%s\nINSTALL_DIR=%s\nARCH=%s\nARCHISO_SEARCH_FILENAME=%s\n%s' \
        "$ISO_NAME" "$ISO_VERSION" "$ISO_LABEL" "$INSTALL_DIR" "$ARCH" "$SEARCH_FILENAME" "$pad")" >"$path"
}

write_grubenv_limited() {
    local path="$1"
    local pad
    pad="$(printf '#%.0s' {1..1024})"
    printf '%.1024s' "$(printf '# GRUB Environment Block\nNAME=%s\nVERSION=%s\n%s' \
        "$ISO_NAME" "$ISO_VERSION" "$pad")" >"$path"
}

make_iso_metadata() {
    mkdir -p -- "$ISO_DIR/$INSTALL_DIR" "$ISO_DIR/boot"
    printf '%s\n' "$ISO_VERSION" >"$ISO_DIR/$INSTALL_DIR/version"
    write_grubenv_limited "$ISO_DIR/$INSTALL_DIR/grubenv"
    : >"$ISO_DIR$SEARCH_FILENAME"
}

copy_boot_to_iso() {
    local dest="$ISO_DIR/$INSTALL_DIR/boot/$ARCH"
    install -d -m0755 -- "$dest"
    local f
    for f in "$BOOT_DIR"/vmlinuz-* "$BOOT_DIR"/initramfs-*.img; do
        [[ -f "$f" ]] || continue
        install -m0644 -- "$f" "$dest/"
    done
    [[ -f "$dest/vmlinuz-linux" ]] || die "vmlinuz-linux is missing from $BOOT_DIR"
    [[ -f "$dest/initramfs-linux.img" ]] || die "initramfs-linux.img is missing from $BOOT_DIR"

    if (( NEED_EXTERNAL_UCODES )); then
        local ucode license_dir
        for ucode in intel-uc.img intel-ucode.img amd-uc.img amd-ucode.img early_ucode.cpio microcode.cpio; do
            [[ -f "$BOOT_DIR/$ucode" ]] || continue
            install -m0644 -- "$BOOT_DIR/$ucode" "$ISO_DIR/$INSTALL_DIR/boot/"
            license_dir="$WORK_ROOT/usr/share/licenses/${ucode%.*}"
            if [[ -d "$license_dir" ]]; then
                install -d -m0755 -- "$ISO_DIR/$INSTALL_DIR/boot/licenses/${ucode%.*}"
                cp -a --no-preserve=ownership -- "$license_dir/." "$ISO_DIR/$INSTALL_DIR/boot/licenses/${ucode%.*}/"
            fi
        done
    fi
}

copy_extra_boot_artifacts() {
    local has_uefi=0 has_bios=0 mode
    for mode in "${bootmodes[@]}"; do
        case "$mode" in
            uefi.*) has_uefi=1 ;;
            bios.*) has_bios=1 ;;
        esac
    done
    local license="$WORK_ROOT/usr/share/licenses/spdx/GPL-2.0-only.txt"
    local f
    if (( has_uefi )); then
        for f in "$BOOT_DIR/memtest86+/memtest86x64.efi" "$BOOT_DIR/memtest86+/memtest86ia32.efi"; do
            [[ -f "$f" ]] || continue
            install -d -m0755 -- "$ISO_DIR/boot/memtest86+"
            install -m0644 -- "$f" "$ISO_DIR/boot/memtest86+/"
            [[ -f "$license" ]] && install -m0644 -- "$license" "$ISO_DIR/boot/memtest86+/LICENSE" || true
        done
        if [[ -f "$WORK_ROOT/usr/share/edk2-shell/x64/Shell_Full.efi" ]]; then
            install -m0644 -- "$WORK_ROOT/usr/share/edk2-shell/x64/Shell_Full.efi" "$ISO_DIR/shellx64.efi"
        fi
        if [[ -f "$WORK_ROOT/usr/share/edk2-shell/ia32/Shell_Full.efi" ]]; then
            install -m0644 -- "$WORK_ROOT/usr/share/edk2-shell/ia32/Shell_Full.efi" "$ISO_DIR/shellia32.efi"
        fi
    fi
    if (( has_bios )); then
        if [[ -f "$BOOT_DIR/memtest86+/memtest.bin" ]]; then
            install -d -m0755 -- "$ISO_DIR/boot/memtest86+"
            install -m0644 -- "$BOOT_DIR/memtest86+/memtest.bin" "$ISO_DIR/boot/memtest86+/memtest"
            [[ -f "$license" ]] && install -m0644 -- "$license" "$ISO_DIR/boot/memtest86+/LICENSE" || true
        fi
    fi
}

create_efiboot_image() {
    [[ -d "$ESP_DIR" ]] || die "internal error: ESP staging directory not found: $ESP_DIR"
    local -a entries=()
    local entry
    for entry in "$ESP_DIR"/*; do
        [[ -e "$entry" ]] || continue
        entries+=("$entry")
    done
    (( ${#entries[@]} > 0 )) || die "ESP staging directory is empty: $ESP_DIR"
    local bytes size_kib
    bytes="$(du -bcs -- "$ESP_DIR" | awk 'END {print $1}')"
    [[ "$bytes" =~ ^[0-9]+$ ]] || die "failed to calculate ESP payload size"
    size_kib="$(awk -v bytes="$bytes" '
        function ceil(x) { return int(x) + (x > int(x)) }
        BEGIN { print int(ceil((bytes / 1024 + 8192) / 1024) * 1024) }
    ')"
    (( size_kib >= 1024 )) || size_kib=1024
    local -a mkfs_opts=(-C -n ARCHISO_EFI)
    if (( size_kib >= 36864 )); then
        mkfs_opts+=(-F 32)
    fi
    rm -f -- "$EFIBOOT_IMG"
    log_info "Creating FAT ESP image (${size_kib} KiB)"
    run_cmd mkfs.fat "${mkfs_opts[@]}" "$EFIBOOT_IMG" "$size_kib" >/dev/null
    run_cmd mcopy -s -i "$EFIBOOT_IMG" "${entries[@]}" '::/'
    [[ -s "$EFIBOOT_IMG" ]] || die "failed to create FAT ESP image: $EFIBOOT_IMG"
}

setup_bootmode_uefi_grub() {
    log_info "Setting up GRUB for UEFI booting"
    mkdir -p -- "$WORK_DIR/grub" "$ISO_DIR/boot/grub"
    local cfg
    for cfg in "$PROFILE_DIR/grub"/*.cfg; do
        [[ -f "$cfg" ]] || continue
        render_template "$cfg" "$WORK_DIR/grub/$(basename -- "$cfg")"
    done
    [[ -f "$WORK_DIR/grub/grub.cfg" ]] || die "missing grub.cfg for bootmode uefi.grub"
    write_grubenv_full "$WORK_DIR/grub/grubenv"
    cp -a --no-preserve=ownership,mode -- "$WORK_DIR/grub/." "$ISO_DIR/boot/grub/"
    local extra
    for extra in "$PROFILE_DIR/grub"/*; do
        [[ -e "$extra" ]] || continue
        [[ "$extra" == *.cfg ]] && continue
        cp -a --no-preserve=ownership,mode -- "$extra" "$ISO_DIR/boot/grub/"
    done

    cat >"$WORK_DIR/grub-embed.cfg" <<'EOF'
if ! [ -d "$cmdpath" ]; then
    if regexp --set=1:archiso_bootdevice '^\(([^)]+)\)\/?[Ee][Ff][Ii]\/[Bb][Oo][Oo][Tt]\/?$' "${cmdpath}"; then
        set cmdpath="(${archiso_bootdevice})/EFI/BOOT"
        set ARCHISO_HINT="${archiso_bootdevice}"
    fi
fi

if [ -z "${ARCHISO_HINT}" ]; then
    regexp --set=1:ARCHISO_HINT '^\(([^)]+)\)' "${cmdpath}"
fi

if search --no-floppy --set=archiso_device --file '%ARCHISO_SEARCH_FILENAME%' --hint "${ARCHISO_HINT}"; then
    set ARCHISO_HINT="${archiso_device}"
    if probe --set ARCHISO_UUID --fs-uuid "${ARCHISO_HINT}"; then
        export ARCHISO_UUID
    fi
else
    echo "Could not find a volume with a '%ARCHISO_SEARCH_FILENAME%' file on it!"
fi

if [ "${ARCHISO_HINT}" == 'memdisk' -o -z "${ARCHISO_HINT}" ]; then
    echo 'Could not find the ISO volume!'
elif [ -e "(${ARCHISO_HINT})/boot/grub/grub.cfg" ]; then
    export ARCHISO_HINT
    set root="${ARCHISO_HINT}"
    configfile "(${ARCHISO_HINT})/boot/grub/grub.cfg"
else
    echo "File '(${ARCHISO_HINT})/boot/grub/grub.cfg' not found!"
fi
EOF
    sed -i "s|%ARCHISO_SEARCH_FILENAME%|$(sed_escape "$SEARCH_FILENAME")|g" "$WORK_DIR/grub-embed.cfg"

    local sbat="${GRUB_SBAT:-/usr/share/grub/sbat.csv}"
    [[ -f "$sbat" ]] || die "GRUB SBAT metadata file not found: $sbat"
    install -d -m0755 -- "$ISO_DIR/EFI/BOOT"
    run_cmd grub-mkstandalone -O x86_64-efi \
        --modules="$GRUB_MODULES" \
        --locales="en@quot" \
        --themes="" \
        --sbat="$sbat" \
        --disable-shim-lock \
        -o "$ISO_DIR/EFI/BOOT/BOOTx64.EFI" \
        "boot/grub/grub.cfg=$WORK_DIR/grub-embed.cfg"

    if [[ -d /usr/lib/grub/i386-efi ]]; then
        log_info "Setting up GRUB for mixed-mode IA32 UEFI booting"
        run_cmd grub-mkstandalone -O i386-efi \
            --modules="$GRUB_MODULES" \
            --locales="en@quot" \
            --themes="" \
            --sbat="$sbat" \
            --disable-shim-lock \
            -o "$ISO_DIR/EFI/BOOT/BOOTIA32.EFI" \
            "boot/grub/grub.cfg=$WORK_DIR/grub-embed.cfg"
    fi

    rm -rf -- "$ESP_DIR"
    mkdir -p -- "$ESP_DIR"
    cp -a --no-preserve=ownership,mode -- "$ISO_DIR/EFI" "$ESP_DIR/"
    local f
    for f in "$ISO_DIR"/shell*.efi; do
        [[ -f "$f" ]] || continue
        cp -a --no-preserve=ownership,mode -- "$f" "$ESP_DIR/"
    done
    create_efiboot_image
}

setup_bootmode_bios_syslinux() {
    log_info "Setting up SYSLINUX for BIOS booting"
    install -d -m0755 -- "$ISO_DIR/boot/syslinux"
    local cfg
    for cfg in "$PROFILE_DIR/syslinux"/*.cfg; do
        [[ -f "$cfg" ]] || continue
        render_template "$cfg" "$ISO_DIR/boot/syslinux/$(basename -- "$cfg")"
    done
    [[ -f "$ISO_DIR/boot/syslinux/syslinux.cfg" ]] || die "missing syslinux.cfg for bootmode bios.syslinux"
    if [[ -f "$PROFILE_DIR/syslinux/splash.png" ]]; then
        install -m0644 -- "$PROFILE_DIR/syslinux/splash.png" "$ISO_DIR/boot/syslinux/"
    fi

    local sysdir=""
    if [[ -d "$WORK_ROOT/usr/lib/syslinux/bios" && -f "$WORK_ROOT/usr/lib/syslinux/bios/isolinux.bin" ]]; then
        sysdir="$WORK_ROOT/usr/lib/syslinux/bios"
    elif [[ -d /usr/lib/syslinux/bios && -f /usr/lib/syslinux/bios/isolinux.bin ]]; then
        sysdir=/usr/lib/syslinux/bios
        log_warn "syslinux files not found in live root; using host /usr/lib/syslinux/bios"
    else
        die "syslinux boot files not found in live root or host (/usr/lib/syslinux/bios); add the syslinux package or disable bios.syslinux"
    fi

    local f
    for f in "$sysdir"/*.c32 "$sysdir/lpxelinux.0" "$sysdir/memdisk" "$sysdir/isolinux.bin" "$sysdir/isohdpfx.bin"; do
        [[ -f "$f" ]] || continue
        install -m0644 -- "$f" "$ISO_DIR/boot/syslinux/"
    done
    [[ -f "$ISO_DIR/boot/syslinux/isolinux.bin" ]] || die "isolinux.bin is missing from $ISO_DIR/boot/syslinux"
    [[ -f "$ISO_DIR/boot/syslinux/isohdpfx.bin" ]] || die "isohdpfx.bin is missing from $ISO_DIR/boot/syslinux"
}

setup_bootmode_uefi_systemd_boot() {
    log_info "Setting up systemd-boot for UEFI booting"
    rm -rf -- "$WORK_DIR/loader"
    mkdir -p -- "$WORK_DIR/loader/entries" "$ISO_DIR/loader/entries"
    [[ -f "$PROFILE_DIR/efiboot/loader/loader.conf" ]] || die "missing efiboot/loader/loader.conf"
    render_template "$PROFILE_DIR/efiboot/loader/loader.conf" "$WORK_DIR/loader/loader.conf"

    local entry arch_value upper
    for entry in "$PROFILE_DIR/efiboot/loader/entries"/*.conf; do
        [[ -f "$entry" ]] || continue
        arch_value="$(grep -E '^[[:space:]]*architecture[[:space:]]+' "$entry" | awk '{print $2}' | head -n 1 || true)"
        if [[ -n "$arch_value" ]]; then
            upper="$(printf '%s' "$arch_value" | tr '[:lower:]' '[:upper:]')"
            if [[ "$upper" != "X64" && "$upper" != "IA32" ]]; then
                continue
            fi
        fi
        render_template "$entry" "$WORK_DIR/loader/entries/$(basename -- "$entry")"
    done
    local count=0
    local f
    for f in "$WORK_DIR/loader/entries"/*.conf; do
        [[ -f "$f" ]] && count=$((count + 1))
    done
    (( count > 0 )) || die "no usable systemd-boot entries found"
    cp -a --no-preserve=ownership,mode -- "$WORK_DIR/loader/." "$ISO_DIR/loader/"

    local bootdir=""
    if [[ -f "$WORK_ROOT/usr/lib/systemd/boot/efi/systemd-bootx64.efi" ]]; then
        bootdir="$WORK_ROOT/usr/lib/systemd/boot/efi"
    elif [[ -f /usr/lib/systemd/boot/efi/systemd-bootx64.efi ]]; then
        bootdir=/usr/lib/systemd/boot/efi
        log_warn "systemd-bootx64.efi not found in live root; using host /usr/lib/systemd/boot/efi"
    else
        die "systemd-bootx64.efi not found in live root or host"
    fi
    install -d -m0755 -- "$ISO_DIR/EFI/BOOT"
    install -m0644 -- "$bootdir/systemd-bootx64.efi" "$ISO_DIR/EFI/BOOT/BOOTx64.EFI"
    if [[ -f "$bootdir/systemd-bootia32.efi" ]]; then
        install -m0644 -- "$bootdir/systemd-bootia32.efi" "$ISO_DIR/EFI/BOOT/BOOTIA32.EFI"
    fi

    rm -rf -- "$ESP_DIR"
    mkdir -p -- "$ESP_DIR"
    cp -a --no-preserve=ownership,mode -- "$ISO_DIR/EFI" "$ESP_DIR/"
    cp -a --no-preserve=ownership,mode -- "$ISO_DIR/loader" "$ESP_DIR/"
    for f in "$ISO_DIR"/shell*.efi; do
        [[ -f "$f" ]] || continue
        cp -a --no-preserve=ownership,mode -- "$f" "$ESP_DIR/"
    done
    if [[ -d "$ISO_DIR/boot/memtest86+" ]]; then
        mkdir -p -- "$ESP_DIR/boot/memtest86+"
        for f in "$ISO_DIR"/boot/memtest86+/memtest*.efi "$ISO_DIR"/boot/memtest86+/LICENSE; do
            [[ -f "$f" ]] || continue
            cp -a --no-preserve=ownership,mode -- "$f" "$ESP_DIR/boot/memtest86+/"
        done
    fi
    install -d -m0755 -- "$ESP_DIR/$INSTALL_DIR/boot/$ARCH"
    for f in "$BOOT_DIR"/vmlinuz-* "$BOOT_DIR"/initramfs-*.img; do
        [[ -f "$f" ]] || continue
        install -m0644 -- "$f" "$ESP_DIR/$INSTALL_DIR/boot/$ARCH/"
    done
    if (( NEED_EXTERNAL_UCODES )); then
        local ucode
        for ucode in intel-uc.img intel-ucode.img amd-uc.img amd-ucode.img early_ucode.cpio microcode.cpio; do
            [[ -f "$BOOT_DIR/$ucode" ]] || continue
            install -m0644 -- "$BOOT_DIR/$ucode" "$ESP_DIR/$INSTALL_DIR/boot/"
        done
    fi
    create_efiboot_image
}

setup_bootmodes() {
    local mode
    for mode in "${bootmodes[@]}"; do
        case "$mode" in
            uefi.grub) setup_bootmode_uefi_grub ;;
            bios.syslinux) setup_bootmode_bios_syslinux ;;
            uefi.systemd-boot) setup_bootmode_uefi_systemd_boot ;;
            *) die "unsupported bootmode: $mode" ;;
        esac
    done
}
