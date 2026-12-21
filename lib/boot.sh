# shellcheck shell=bash
# Boot payload, boot loader configuration, EFI system partition and ISO metadata.

GRUB_MODULES="all_video at_keyboard boot btrfs cat chain configfile echo efifwsetup efinet exfat ext2 f2fs fat font gfxmenu gfxterm gzio halt hfsplus iso9660 jpeg keylayouts linux loadenv loopback lsefi lsefimmap minicmd normal ntfs ntfscomp part_apple part_gpt part_msdos png read reboot regexp search search_fs_file search_fs_uuid search_label serial sleep tpm udf usb usbserial_common usbserial_ftdi usbserial_pl2303 usbserial_usbdebug video xfs zstd"
MKFS_FAT_INVARIANT_CACHED=""

kavrion_live_active() {
    (( ${CLI_KAVRION_LIVE:-0} )) || [[ "${live_kernel_package:-linux}" == "kavrion-kernel" ]]
}

write_grubenv_full() {
    local path="$1"
    local content
    content="$(printf '# GRUB Environment Block\nNAME=%s\nVERSION=%s\nARCHISO_LABEL=%s\nINSTALL_DIR=%s\nARCH=%s\nARCHISO_SEARCH_FILENAME=%s\n' \
        "$ISO_NAME" "$ISO_VERSION" "$ISO_LABEL" "$INSTALL_DIR" "$ARCH" "$SEARCH_FILENAME")"
    {
        printf '%s' "$content"
        local len=${#content}
        local rem=$((1024 - len))
        if (( rem > 0 )); then
            printf '#%.0s' $(seq 1 "$rem")
        fi
    } | head -c 1024 >"$path"
    chmod 0644 -- "$path"
}

write_grubenv_limited() {
    local path="$1"
    local content
    content="$(printf '# GRUB Environment Block\nNAME=%s\nVERSION=%s\n' "$ISO_NAME" "$ISO_VERSION")"
    {
        printf '%s' "$content"
        local len=${#content}
        local rem=$((1024 - len))
        if (( rem > 0 )); then
            printf '#%.0s' $(seq 1 "$rem")
        fi
    } | head -c 1024 >"$path"
    chmod 0644 -- "$path"
}

make_iso_metadata() {
    mkdir -p -- "$ISO_DIR/$INSTALL_DIR" "$ISO_DIR/boot" "$ISO_DIR/.disk"
    printf '%s\n' "$ISO_VERSION" >"$ISO_DIR/$INSTALL_DIR/version"
    write_grubenv_limited "$ISO_DIR/$INSTALL_DIR/grubenv"
    : >"$ISO_DIR$SEARCH_FILENAME"
    chmod 0644 -- "$ISO_DIR$SEARCH_FILENAME" "$ISO_DIR/$INSTALL_DIR/version" "$ISO_DIR/$INSTALL_DIR/grubenv"
    printf '%s %s (%s) %s\n' "$ISO_NAME" "$ISO_VERSION" "$ARCH" "$ISO_LABEL" >"$ISO_DIR/.disk/info"
    chmod 0644 -- "$ISO_DIR/.disk/info"
}

copy_boot_to_iso() {
    local dest="$ISO_DIR/$INSTALL_DIR/boot/$ARCH"
    install -d -m0755 -- "$dest"
    local f
    for f in "$BOOT_DIR"/vmlinuz-* "$BOOT_DIR"/initramfs-*.img; do
        [[ -f "$f" ]] || continue
        install -m0644 -- "$f" "$dest/"
    done
    if [[ "$initramfs_mode" != "none" && "$initramfs_mode" != "kavrion" ]]; then
        [[ -f "$dest/$KERNEL_IMAGE_NAME" ]] || die "$KERNEL_IMAGE_NAME is missing from $BOOT_DIR"
        [[ -f "$dest/$INITRAMFS_IMAGE_NAME" ]] || die "$INITRAMFS_IMAGE_NAME is missing from $BOOT_DIR"
    fi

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
        if [[ "$ARCH" == "aarch64" && -f "$BOOT_DIR/memtest86+/memtestaa64.efi" ]]; then
            install -d -m0755 -- "$ISO_DIR/boot/memtest86+"
            install -m0644 -- "$BOOT_DIR/memtest86+/memtestaa64.efi" "$ISO_DIR/boot/memtest86+/"
            [[ -f "$license" ]] && install -m0644 -- "$license" "$ISO_DIR/boot/memtest86+/LICENSE" || true
        fi
        if [[ -f "$WORK_ROOT/usr/share/edk2-shell/x64/Shell_Full.efi" ]]; then
            install -m0644 -- "$WORK_ROOT/usr/share/edk2-shell/x64/Shell_Full.efi" "$ISO_DIR/shellx64.efi"
        fi
        if [[ -f "$WORK_ROOT/usr/share/edk2-shell/ia32/Shell_Full.efi" ]]; then
            install -m0644 -- "$WORK_ROOT/usr/share/edk2-shell/ia32/Shell_Full.efi" "$ISO_DIR/shellia32.efi"
        fi
        if [[ -f "$WORK_ROOT/usr/share/edk2-shell/aarch64/Shell_Full.efi" ]]; then
            install -m0644 -- "$WORK_ROOT/usr/share/edk2-shell/aarch64/Shell_Full.efi" "$ISO_DIR/shellaa64.efi"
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

mkfs_fat_supports_invariant() {
    if [[ -z "$MKFS_FAT_INVARIANT_CACHED" ]]; then
        if mkfs.fat --help 2>&1 | grep -- '--invariant' >/dev/null; then
            MKFS_FAT_INVARIANT_CACHED=1
        else
            MKFS_FAT_INVARIANT_CACHED=0
        fi
    fi
    [[ "$MKFS_FAT_INVARIANT_CACHED" == "1" ]]
}

create_efiboot_image() {
    [[ -d "$ESP_DIR" ]] || die "internal error: ESP staging directory not found: $ESP_DIR"
    local -a entries=()
    local entry
    while IFS= read -r entry; do
        [[ -n "$entry" ]] || continue
        entries+=("$entry")
    done < <(find "$ESP_DIR" -mindepth 1 -maxdepth 1 | LC_ALL=C sort)
    (( ${#entries[@]} > 0 )) || die "ESP staging directory is empty: $ESP_DIR"
    local bytes size_kib
    bytes="$(du -bcs -- "$ESP_DIR" | awk 'END {print $1}')"
    [[ "$bytes" =~ ^[0-9]+$ ]] || die "failed to calculate ESP payload size"
    size_kib="$(awk -v bytes="$bytes" '
        function ceil(x) { return int(x) + (x > int(x)) }
        BEGIN { print int(ceil((bytes / 1024 + 8192) / 1024) * 1024) }
    ')"
    (( size_kib >= 1024 )) || size_kib=1024
    local -a mkfs_opts=(-C -n "$efi_label")
    local volid
    volid="$(deterministic_hex32 "${SOURCE_DATE_EPOCH}-${ISO_NAME}-${efi_label}")"
    if mkfs_fat_supports_invariant; then
        mkfs_opts+=(--invariant -i "$volid")
    else
        log_warn "mkfs.fat lacks --invariant; ESP image may not be bit-reproducible"
    fi
    if (( size_kib >= 36864 )); then
        mkfs_opts+=(-F 32)
    fi
    rm -f -- "$EFIBOOT_IMG"
    log_info "Creating FAT ESP image (${size_kib} KiB, label $efi_label)"
    run_cmd mkfs.fat "${mkfs_opts[@]}" "$EFIBOOT_IMG" "$size_kib" >/dev/null
    run_cmd mcopy -s -i "$EFIBOOT_IMG" "${entries[@]}" '::/'
    [[ -s "$EFIBOOT_IMG" ]] || die "failed to create FAT ESP image: $EFIBOOT_IMG"
    if ! mdir -i "$EFIBOOT_IMG" ::/EFI/BOOT >/dev/null 2>&1; then
        die "FAT ESP verification failed: EFI/BOOT missing in $EFIBOOT_IMG"
    fi
}

grub_disable_shim_lock_effective() {
    if [[ -n "${CLI_DISABLE_SHIM_LOCK:-}" ]]; then
        if is_truthy "$CLI_DISABLE_SHIM_LOCK"; then echo "1"; else echo "0"; fi
        return 0
    fi
    if [[ -n "${grub_disable_shim_lock:-}" ]]; then
        if is_truthy "$grub_disable_shim_lock"; then echo "1"; else echo "0"; fi
        return 0
    fi
    if [[ -n "${SHIM_EFI_FILE:-}" ]]; then
        echo "0"
        return 0
    fi
    echo "1"
}

stage_kavrion_live_iso_artifacts() {
    kavrion_live_active || return 0
    [[ -n "${KAVRION_LIVE_EFI_SRC:-}" && -n "${KAVRION_LIVE_INITRAMFS_SRC:-}" ]] \
        || die "internal error: Kavrion live artifacts were not validated"
    install -d -m0755 -- "$ISO_DIR/EFI/Linux" "$ISO_DIR/$INSTALL_DIR/boot/$ARCH"
    install -m0644 -- "$KAVRION_LIVE_EFI_SRC" "$ISO_DIR/EFI/Linux/kavrion-live.efi"
    install -m0644 -- "$KAVRION_LIVE_INITRAMFS_SRC" "$ISO_DIR/$INSTALL_DIR/boot/$ARCH/initramfs-kavrion.img"
    log_info "Staged Kavrion live entry (KBI + initramfs)"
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
    if kavrion_live_active; then
        local iso_grub="$ISO_DIR/boot/grub/grub.cfg"
        if ! grep -q 'kavrion-live.efi' "$iso_grub"; then
            cat >>"$iso_grub" <<EOF

menuentry 'Kavrion live (experimental KBI)' --hotkey=k {
  chainloader /EFI/Linux/kavrion-live.efi
}
EOF
        fi
    fi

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
    local grub_root="${GRUB_LIB_DIR:-/usr/lib/grub}"
    local target outname outfile
    local -a targets=()
    if [[ "$ARCH" == "aarch64" ]]; then
        targets=(arm64-efi)
        outname="BOOTAA64.EFI"
    else
        targets=(x86_64-efi)
        outname="BOOTx64.EFI"
    fi
    install -d -m0755 -- "$ISO_DIR/EFI/BOOT"
    local disable_shim
    disable_shim="$(grub_disable_shim_lock_effective)"
    local -a mk_args=()
    if [[ "$disable_shim" == "1" ]]; then
        mk_args+=(--disable-shim-lock)
    fi
    local use_shim=0
    local shim_target=""
    if [[ -n "${SHIM_EFI_FILE:-}" ]]; then
        use_shim=1
    fi
    local first=1
    for target in "${targets[@]}"; do
        [[ -d "$grub_root/$target" ]] || die "GRUB module directory not found: $grub_root/$target"
        local target_out
        if [[ "$ARCH" == "aarch64" ]]; then
            target_out="$ISO_DIR/EFI/BOOT/BOOTAA64.EFI"
            shim_target="BOOTAA64.EFI"
        else
            target_out="$ISO_DIR/EFI/BOOT/BOOTx64.EFI"
            shim_target="BOOTx64.EFI"
        fi
        if (( use_shim )); then
            if [[ "$ARCH" == "aarch64" ]]; then
                target_out="$ISO_DIR/EFI/BOOT/grubaa64.efi"
            else
                target_out="$ISO_DIR/EFI/BOOT/grubx64.efi"
            fi
        fi
        run_cmd grub-mkstandalone -O "$target" \
            --modules="$GRUB_MODULES" \
            --locales="en@quot" \
            --themes="" \
            --sbat="$sbat" \
            "${mk_args[@]}" \
            -o "$target_out" \
            "boot/grub/grub.cfg=$WORK_DIR/grub-embed.cfg"
        sign_efi_file "$target_out"
        first=0
        if [[ "$ARCH" != "aarch64" && "$first" == "0" ]] \
            && is_truthy "${grub_ia32:-yes}" && [[ -d "$grub_root/i386-efi" ]]; then
            log_info "Setting up GRUB for mixed-mode IA32 UEFI booting"
            local ia32_out
            if (( use_shim )); then
                ia32_out="$ISO_DIR/EFI/BOOT/grubia32.efi"
            else
                ia32_out="$ISO_DIR/EFI/BOOT/BOOTIA32.EFI"
            fi
            run_cmd grub-mkstandalone -O i386-efi \
                --modules="$GRUB_MODULES" \
                --locales="en@quot" \
                --themes="" \
                --sbat="$sbat" \
                "${mk_args[@]}" \
                -o "$ia32_out" \
                "boot/grub/grub.cfg=$WORK_DIR/grub-embed.cfg"
            sign_efi_file "$ia32_out"
        fi
    done
    if (( use_shim )); then
        install -m0644 -- "$SHIM_EFI_FILE" "$ISO_DIR/EFI/BOOT/$shim_target"
    fi
    if kavrion_live_active; then
        install -d -m0755 -- "$ISO_DIR/EFI/Linux" "$ISO_DIR/$INSTALL_DIR/boot/$ARCH"
        install -m0644 -- "$KAVRION_LIVE_EFI_SRC" "$ISO_DIR/EFI/Linux/kavrion-live.efi"
        install -m0644 -- "$KAVRION_LIVE_INITRAMFS_SRC" "$ISO_DIR/$INSTALL_DIR/boot/$ARCH/initramfs-kavrion.img"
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
    if [[ "$ARCH" != "x86_64" ]]; then
        die "bios.syslinux is only supported on x86_64"
    fi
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
    for f in "$sysdir"/*.c32 "$sysdir/lpxelinux.0" "$sysdir/pxelinux.0" "$sysdir/memdisk" \
        "$sysdir/isolinux.bin" "$sysdir/isohdpfx.bin"; do
        [[ -f "$f" ]] || continue
        install -m0644 -- "$f" "$ISO_DIR/boot/syslinux/"
    done
    if [[ -f "$sysdir/hdt.c32" ]]; then
        install -m0644 -- "$sysdir/hdt.c32" "$ISO_DIR/boot/syslinux/"
        for f in "$WORK_ROOT/usr/share/hwdata/pci.ids" "$WORK_ROOT/usr/share/misc/pci.ids" \
            "$WORK_ROOT/usr/share/hwdata/pci.ids.gz" "$WORK_ROOT/usr/share/hwdata/modalias.gz" \
            /usr/share/hwdata/pci.ids /usr/share/hwdata/pci.ids.gz /usr/share/hwdata/modalias.gz; do
            [[ -f "$f" ]] || continue
            case "$f" in
                *pci.ids.gz) install -m0644 -- "$f" "$ISO_DIR/boot/syslinux/pciids.gz"; break ;;
                *modalias.gz) install -m0644 -- "$f" "$ISO_DIR/boot/syslinux/modalias.gz"; break ;;
                *pci.ids) gzip -c -- "$f" >"$ISO_DIR/boot/syslinux/pciids.gz"; break ;;
            esac
        done
    fi
    [[ -f "$ISO_DIR/boot/syslinux/isolinux.bin" ]] || die "isolinux.bin is missing from $ISO_DIR/boot/syslinux"
    [[ -f "$ISO_DIR/boot/syslinux/isohdpfx.bin" ]] || die "isohdpfx.bin is missing from $ISO_DIR/boot/syslinux"
}

systemd_boot_entry_matches_arch() {
    local entry="$1"
    local arch_value token upper
    arch_value="$(grep -E '^[[:space:]]*architecture[[:space:]]+' "$entry" | awk '{print $2}' | head -n 1 || true)"
    if [[ -z "$arch_value" ]]; then
        return 0
    fi
    upper="$(printf '%s' "$arch_value" | tr '[:lower:]' '[:upper:]')"
    if [[ "$ARCH" == "aarch64" ]]; then
        case "$upper" in AA64|ARM64|AARCH64) return 0 ;; *) return 1 ;; esac
    else
        case "$upper" in X64|IA32|X86-64|AMD64) return 0 ;; *) return 1 ;; esac
    fi
}

setup_bootmode_uefi_systemd_boot() {
    log_info "Setting up systemd-boot for UEFI booting"
    rm -rf -- "$WORK_DIR/loader"
    mkdir -p -- "$WORK_DIR/loader/entries" "$ISO_DIR/loader/entries"
    [[ -f "$PROFILE_DIR/efiboot/loader/loader.conf" ]] || die "missing efiboot/loader/loader.conf"
    render_template "$PROFILE_DIR/efiboot/loader/loader.conf" "$WORK_DIR/loader/loader.conf"

    local entry
    for entry in "$PROFILE_DIR/efiboot/loader/entries"/*.conf; do
        [[ -f "$entry" ]] || continue
        if systemd_boot_entry_matches_arch "$entry"; then
            render_template "$entry" "$WORK_DIR/loader/entries/$(basename -- "$entry")"
        fi
    done
    if kavrion_live_active && ! grep -qs 'EFI/Linux/kavrion-live.efi' "$WORK_DIR"/loader/entries/*.conf; then
        cat >"$WORK_DIR/loader/entries/03-kavrion-live.conf" <<EOF
title    X (Kavrion) live
sort-key 03
efi      /EFI/Linux/kavrion-live.efi
options  kavrion.live=1 archisobasedir=${INSTALL_DIR} %KERNEL_PARAMS%
EOF
        render_template "$WORK_DIR/loader/entries/03-kavrion-live.conf" "$WORK_DIR/loader/entries/03-kavrion-live.conf.rendered"
        mv -- "$WORK_DIR/loader/entries/03-kavrion-live.conf.rendered" "$WORK_DIR/loader/entries/03-kavrion-live.conf"
    fi
    local count=0
    local f
    for f in "$WORK_DIR/loader/entries"/*.conf; do
        [[ -f "$f" ]] && count=$((count + 1))
    done
    (( count > 0 )) || die "no usable systemd-boot entries found"
    cp -a --no-preserve=ownership,mode -- "$WORK_DIR/loader/." "$ISO_DIR/loader/"

    local bootdir="" bootbin="" outbin=""
    if [[ "$ARCH" == "aarch64" ]]; then
        bootbin="systemd-bootaa64.efi"
        outbin="BOOTAA64.EFI"
    else
        bootbin="systemd-bootx64.efi"
        outbin="BOOTx64.EFI"
    fi
    if [[ -f "$WORK_ROOT/usr/lib/systemd/boot/efi/$bootbin" ]]; then
        bootdir="$WORK_ROOT/usr/lib/systemd/boot/efi"
    elif [[ -f "/usr/lib/systemd/boot/efi/$bootbin" ]]; then
        bootdir="/usr/lib/systemd/boot/efi"
        log_warn "$bootbin not found in live root; using host /usr/lib/systemd/boot/efi"
    elif [[ -n "${SYSTEMD_BOOT_EFI_DIR:-}" && -f "$SYSTEMD_BOOT_EFI_DIR/$bootbin" ]]; then
        bootdir="$SYSTEMD_BOOT_EFI_DIR"
    else
        die "$bootbin not found in live root or host"
    fi
    install -d -m0755 -- "$ISO_DIR/EFI/BOOT"
    install -m0644 -- "$bootdir/$bootbin" "$ISO_DIR/EFI/BOOT/$outbin"
    sign_efi_file "$ISO_DIR/EFI/BOOT/$outbin"
    if [[ "$ARCH" != "aarch64" && -f "$bootdir/systemd-bootia32.efi" ]]; then
        install -m0644 -- "$bootdir/systemd-bootia32.efi" "$ISO_DIR/EFI/BOOT/BOOTIA32.EFI"
        sign_efi_file "$ISO_DIR/EFI/BOOT/BOOTIA32.EFI"
    fi
    if kavrion_live_active; then
        install -d -m0755 -- "$ISO_DIR/EFI/Linux" "$ISO_DIR/$INSTALL_DIR/boot/$ARCH"
        install -m0644 -- "$KAVRION_LIVE_EFI_SRC" "$ISO_DIR/EFI/Linux/kavrion-live.efi"
        install -m0644 -- "$KAVRION_LIVE_INITRAMFS_SRC" "$ISO_DIR/$INSTALL_DIR/boot/$ARCH/initramfs-kavrion.img"
        sign_efi_file "$ISO_DIR/EFI/Linux/kavrion-live.efi"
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

setup_common_grub_metadata() {
    install -d -m0755 -- "$ISO_DIR/boot/grub"
    if [[ ! -f "$ISO_DIR/boot/grub/grubenv" ]]; then
        write_grubenv_full "$ISO_DIR/boot/grub/grubenv"
    fi
    if [[ -f "$PROFILE_DIR/grub/loopback.cfg" ]]; then
        render_template "$PROFILE_DIR/grub/loopback.cfg" "$ISO_DIR/boot/grub/loopback.cfg"
        chmod 0644 -- "$ISO_DIR/boot/grub/loopback.cfg"
    fi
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
    setup_common_grub_metadata
}
