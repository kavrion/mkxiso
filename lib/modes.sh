# shellcheck shell=bash
# Buildmodes bootstrap/netboot, manifests, checksums and build-info.json.

BUILD_OUTPUT_FILES=()

bootstrap_tarball_program_and_ext() {
    local program=""
    local -a args=()
    if (( ${#bootstrap_tarball_compression[@]} > 0 )); then
        program="${bootstrap_tarball_compression[0]}"
        local i
        for (( i=1; i<${#bootstrap_tarball_compression[@]}; i++ )); do
            args+=("${bootstrap_tarball_compression[$i]}")
        done
    else
        program="zstd"
        args=(-c -T1 -19)
    fi
    local ext=""
    case "$program" in
        zstd|pzstd|zstdmt) ext=".zst" ;;
        gzip) ext=".gz" ;;
        bzip2) ext=".bz2" ;;
        xz) ext=".xz" ;;
        lz4) ext=".lz4" ;;
        lzip) ext=".lz" ;;
        lrzip) ext=".lrz" ;;
        lzop) ext=".lzo" ;;
        cat) ext="" ;;
        *)
            die "unsupported bootstrap compression program: $program"
            ;;
    esac
    BOOTSTRAP_COMPRESS_PROGRAM="$program"
    BOOTSTRAP_COMPRESS_EXT="$ext"
    BOOTSTRAP_COMPRESS_ARGS=("${args[@]}")
}

cleanup_bootstrap_root() {
    local root="$1"
    if [[ -d "$root/boot" ]]; then
        find "$root/boot" -mindepth 1 -delete 2>/dev/null || true
    fi
    local dir
    for dir in "$root/var/lib/xpm/sync" "$root/var/cache/xpm" "$root/var/cache/pacman/pkg" \
        "$root/var/lib/pacman/sync" "$root/var/tmp" "$root/tmp"; do
        [[ -d "$dir" ]] || continue
        find "$dir" -mindepth 1 -delete 2>/dev/null || true
    done
    if [[ -d "$root/var/lib/xpm" ]]; then
        find "$root/var/lib/xpm" -mindepth 1 -maxdepth 1 -type d -name journal -exec rm -rf -- {} + 2>/dev/null || true
        find "$root/var/lib/xpm" -maxdepth 1 -type f -delete 2>/dev/null || true
    fi
    normalize_generated_state "$root"
    if [[ -d "$root/var/lib/pacman" ]]; then
        find "$root/var/lib/pacman" -maxdepth 1 -type f -delete 2>/dev/null || true
    fi
    if [[ -d "$root/var/log" ]]; then
        find "$root/var/log" -type f -delete 2>/dev/null || true
    fi
    find "$root" \( -name '*.pacnew' -o -name '*.pacsave' -o -name '*.pacorig' \) -delete 2>/dev/null || true
    mkdir -p -- "$root/etc" "$root/usr/lib" "$root/tmp" "$root/var/tmp" "$root/proc" "$root/sys" "$root/dev"
    chmod 1777 -- "$root/tmp" "$root/var/tmp" 2>/dev/null || true
    rm -f -- "$root/etc/machine-id"
    printf 'uninitialized\n' | install -m 0444 /dev/stdin "$root/etc/machine-id"
    rm -f -- "$root/version"
    printf '%s\n' "$ISO_VERSION" | install -m 0644 /dev/stdin "$root/version"
    local saved_root="$WORK_ROOT"
    WORK_ROOT="$root"
    update_os_release
    WORK_ROOT="$saved_root"
    mkdir -p -- "$root/usr/lib"
    touch -m -d "@$SOURCE_DATE_EPOCH" -- "$root/usr/lib/clock-epoch"
}

run_bootstrap_build() {
    set_stage bootstrap
    local bparent="$BOOTSTRAP_PARENT"
    local root="$BOOTSTRAP_ROOT"
    rm -rf -- "$bparent"
    mkdir -p -- "$root" "$bparent"
    local conf="$WORK_DIR/bootstrap-xpm.conf"
    local packages_required=1
    if (( SKIP_PACKAGES )) || [[ -n "${CLI_PREBUILT_ROOT:-}" ]]; then
        packages_required=0
    fi

    if [[ -n "${CLI_PREBUILT_ROOT:-}" ]]; then
        log_info "Using prebuilt root for bootstrap tarball"
        cp -a --no-preserve=ownership -- "$CLI_PREBUILT_ROOT/." "$root/"
    elif (( SKIP_PACKAGES )); then
        log_info "Skipping bootstrap package installation (--skip-packages)"
        prepare_root_dirs "$root"
    else
        local xpm_bin
        xpm_bin="$(resolve_xpm_bin)"
        prepare_root_dirs "$root"
        generate_xpm_conf_for "$root" "$conf"
        if [[ "${package_siglevel:-required}" != "never" || ${#keyring_keys[@]} -gt 0 ]]; then
            prepare_keyring "$root/etc/xpm/gnupg" "$root"
        fi
        log_info "Synchronizing xpm package databases (bootstrap)"
        if ! xpm_sync "$xpm_bin" "$conf"; then
            die "xpm sync failed for bootstrap mode; check repositories in $XPM_CONF"
        fi
        if (( ${#BOOTSTRAP_PACKAGE_LIST[@]} == 0 )); then
            die "bootstrap package list is empty"
        fi
        log_info "Installing ${#BOOTSTRAP_PACKAGE_LIST[@]} bootstrap package(s) with xpm"
        if ! xpm_install_into "$xpm_bin" "$conf" "$root" "skip" \
            "${BOOTSTRAP_PACKAGE_LIST[@]}"; then
            die "xpm bootstrap installation failed"
        fi
        if [[ "${package_siglevel:-required}" != "never" || ${#keyring_keys[@]} -gt 0 ]]; then
            prepare_keyring "$root/etc/xpm/gnupg" "$root"
        fi
    fi

    cleanup_bootstrap_root "$root"
    write_pkglist_for "$root" "$bparent/pkglist.$ARCH.txt" "$conf"
    printf '%s\n' "$ISO_VERSION" >"$bparent/version"
    if is_truthy "${sbom:-yes}"; then
        generate_sbom "$bparent/pkglist.$ARCH.txt" "$bparent/sbom.spdx.json"
    fi
    chmod 0644 -- "$bparent/pkglist.$ARCH.txt" "$bparent/version" 2>/dev/null || true

    bootstrap_tarball_program_and_ext
    local tar_name="${ISO_NAME}-bootstrap-${ISO_VERSION}-${ARCH}.tar${BOOTSTRAP_COMPRESS_EXT}"
    local final="$OUT_DIR/$tar_name"
    local tmp="$OUT_DIR/.${tar_name}.tmp"
    mkdir -p -- "$OUT_DIR"
    rm -f -- "$final" "$tmp" "$final.sha256" "$final.sha512"

    local -a tar_contents=("root.$ARCH" "pkglist.$ARCH.txt" "version")
    [[ -f "$bparent/sbom.spdx.json" ]] && tar_contents+=("sbom.spdx.json")
    local -a tar_opts=(--format=posix --sort=name "--mtime=@${SOURCE_DATE_EPOCH}"
        --owner=0 --group=0 --numeric-owner
        --pax-option=delete=atime,delete=ctime)
    log_info "Creating bootstrap tarball: $tar_name"
    (
        set -o pipefail
        tar "${tar_opts[@]}" -cf - -C "$bparent" "${tar_contents[@]}" \
            | "$BOOTSTRAP_COMPRESS_PROGRAM" "${BOOTSTRAP_COMPRESS_ARGS[@]}" >"$tmp"
    ) || die "failed to create bootstrap tarball"
    [[ -s "$tmp" ]] || die "bootstrap tarball is empty"
    mv -- "$tmp" "$final"
    if (( ${CLI_NO_CHECKSUMS:-0} == 0 )); then
        (
            cd -- "$OUT_DIR" || exit 1
            sha256sum "$tar_name" >"${tar_name}.sha256"
            sha512sum "$tar_name" >"${tar_name}.sha512"
        )
        chmod 0644 -- "$final.sha256" "$final.sha512"
    fi
    if (( ${SIGN_ISO_ENABLED:-0} )); then
        if [[ -n "${SIGN_GPG_KEY_EFFECTIVE:-}" ]]; then
            gpg_sign_file "$final" "${final}.sig"
        fi
        if (( ${CMS_ENABLED:-0} )); then
            cms_sign_file "$final" "${final}.cms.sig"
        fi
    fi
    BUILD_OUTPUT_FILES+=("$final")
    local bytes
    bytes="$(stat -c %s -- "$final")"
    log_info "Created bootstrap tarball: $final ($bytes bytes)"
    printf 'BOOTSTRAP: %s (%s bytes)\n' "$final" "$bytes"
}

generate_netboot_configs() {
    local netboot_dir="$1"
    local template_dir="$WORK_DIR/netboot-templates"
    rm -rf -- "$template_dir"
    mkdir -p -- "$template_dir" "$netboot_dir/pxelinux.cfg"
    cat >"$template_dir/pxelinux.cfg.default" <<'EOF'
DEFAULT kavrion
PROMPT 0
TIMEOUT 50
UI menu.c32
MENU TITLE X (Kavrion) netboot (%ARCHISO_LABEL%, %ARCH%)

LABEL kavrion
  MENU LABEL X (Kavrion) netboot (%ARCH%)
  KERNEL /%INSTALL_DIR%/boot/%ARCH%/vmlinuz-%KERNEL_PKG%
  INITRD /%INSTALL_DIR%/boot/%ARCH%/initramfs-%KERNEL_PKG%.img
  APPEND archisobasedir=%INSTALL_DIR% archiso_http_srv=%NETBOOT_SERVER% edd=off %KERNEL_PARAMS% %PERSISTENCE_PARAMS%

LABEL kavrion-auto
  MENU LABEL X (Kavrion) autoinstall (%ARCH%)
  KERNEL /%INSTALL_DIR%/boot/%ARCH%/vmlinuz-%KERNEL_PKG%
  INITRD /%INSTALL_DIR%/boot/%ARCH%/initramfs-%KERNEL_PKG%.img
  APPEND archisobasedir=%INSTALL_DIR% archiso_http_srv=%NETBOOT_SERVER% edd=off kavrion.auto=1 console=ttyS0 kavrion.poweroff=1 %KERNEL_PARAMS% %PERSISTENCE_PARAMS%
EOF
    cat >"$template_dir/netboot.ipxe" <<'EOF'
#!ipxe
set base %NETBOOT_SERVER%
kernel ${base}%INSTALL_DIR%/boot/%ARCH%/vmlinuz-%KERNEL_PKG% archisobasedir=%INSTALL_DIR% archiso_http_srv=${base} edd=off %KERNEL_PARAMS% %PERSISTENCE_PARAMS%
initrd ${base}%INSTALL_DIR%/boot/%ARCH%/initramfs-%KERNEL_PKG%.img
boot
EOF
    cat >"$template_dir/netboot-auto.ipxe" <<'EOF'
#!ipxe
set base %NETBOOT_SERVER%
kernel ${base}%INSTALL_DIR%/boot/%ARCH%/vmlinuz-%KERNEL_PKG% archisobasedir=%INSTALL_DIR% archiso_http_srv=${base} edd=off kavrion.auto=1 console=ttyS0 kavrion.poweroff=1 %KERNEL_PARAMS% %PERSISTENCE_PARAMS%
initrd ${base}%INSTALL_DIR%/boot/%ARCH%/initramfs-%KERNEL_PKG%.img
boot
EOF
    render_template "$template_dir/pxelinux.cfg.default" "$netboot_dir/pxelinux.cfg/default"
    render_template "$template_dir/netboot.ipxe" "$netboot_dir/netboot.ipxe"
    render_template "$template_dir/netboot-auto.ipxe" "$netboot_dir/netboot-auto.ipxe"
    chmod 0644 -- "$netboot_dir/pxelinux.cfg/default" "$netboot_dir/netboot.ipxe" "$netboot_dir/netboot-auto.ipxe"

    local sysdir=""
    if [[ -d "$WORK_ROOT/usr/lib/syslinux/bios" && -f "$WORK_ROOT/usr/lib/syslinux/bios/lpxelinux.0" ]]; then
        sysdir="$WORK_ROOT/usr/lib/syslinux/bios"
    elif [[ -d /usr/lib/syslinux/bios && -f /usr/lib/syslinux/bios/lpxelinux.0 ]]; then
        sysdir=/usr/lib/syslinux/bios
    fi
    if [[ -n "$sysdir" ]]; then
        local f
        for f in lpxelinux.0 pxelinux.0 ldlinux.c32 menu.c32 libutil.c32; do
            [[ -f "$sysdir/$f" ]] || continue
            install -m0644 -- "$sysdir/$f" "$netboot_dir/"
        done
    fi
}

build_netboot_output() {
    set_stage netboot
    local target_dir="$OUT_DIR/${ISO_NAME}-${ISO_VERSION}-${ARCH}-netboot"
    rm -rf -- "$target_dir"
    mkdir -p -- "$target_dir"
    log_info "Exporting netboot tree to $target_dir"
    cp -a --no-preserve=ownership "$ISO_DIR/." "$target_dir/"
    rm -f -- "$target_dir/$INSTALL_DIR/grubenv" "$target_dir/boot/grub/grubenv"
    rm -rf -- "$target_dir/boot/grub" "$target_dir/EFI" 2>/dev/null || true
    generate_netboot_configs "$target_dir"
    sign_netboot_artifacts "$target_dir"
    if (( ${CLI_NO_CHECKSUMS:-0} == 0 )); then
        (
            cd -- "$target_dir" || exit 1
            find . -type f ! -name 'SHA256SUMS' ! -name 'SHA512SUMS' \
                ! -name '*.sig' ! -name '*.ipxe.sig' -print0 \
                | LC_ALL=C sort -z | xargs -0 -r sha256sum | sed 's|  \./|  |' >SHA256SUMS
            find . -type f ! -name 'SHA256SUMS' ! -name 'SHA512SUMS' \
                ! -name '*.sig' ! -name '*.ipxe.sig' -print0 \
                | LC_ALL=C sort -z | xargs -0 -r sha512sum | sed 's|  \./|  |' >SHA512SUMS
        )
        chmod 0644 -- "$target_dir/SHA256SUMS" "$target_dir/SHA512SUMS"
    fi
    BUILD_OUTPUT_FILES+=("$target_dir")
    local bytes
    bytes="$(du -sb -- "$target_dir" | awk '{print $1}')"
    log_info "Created netboot output: $target_dir ($bytes bytes)"
    printf 'NETBOOT: %s (%s bytes)\n' "$target_dir" "$bytes"
}

tool_version_line() {
    local tool="$1"
    local path
    path="$(command -v "$tool" 2>/dev/null || true)"
    if [[ -z "$path" ]]; then
        printf '%s=missing' "$tool"
        return 0
    fi
    local ver
    ver="$("$tool" --version 2>&1 | head -n 1 | tr -d '\r' || true)"
    if [[ -z "$ver" ]]; then
        ver="$("$tool" -version 2>&1 | head -n 1 | tr -d '\r' || true)"
    fi
    printf '%s=%s' "$tool" "$(json_escape "${ver:-unknown}")"
}

write_build_info() {
    local out_file="$1"
    mkdir -p -- "$(dirname -- "$out_file")"
    local tmp="${out_file}.tmp"
    local created
    created="$(date -u -d "@$SOURCE_DATE_EPOCH" +%Y-%m-%dT%H:%M:%SZ)"
    local -a tools=(xorriso mksquashfs mkfs.fat mkfs.erofs mkfs.ext4 grub-mkstandalone gpg openssl veritysetup)
    local tools_json="" t
    for t in "${tools[@]}"; do
        [[ -n "$tools_json" ]] && tools_json+=", "
        tools_json+="\"$t\": \"$(tool_version_line "$t" | sed 's/^[^=]*=//')\""
    done
    local modes_json="" m
    for m in "${buildmodes[@]}"; do
        [[ -n "$modes_json" ]] && modes_json+=", "
        modes_json+="\"$(json_escape "$m")\""
    done
    local boot_json="" b
    for b in "${bootmodes[@]}"; do
        [[ -n "$boot_json" ]] && boot_json+=", "
        boot_json+="\"$(json_escape "$b")\""
    done
    local pkg_count=0
    local pkglist="$ISO_DIR/$INSTALL_DIR/pkglist.$ARCH.txt"
    if [[ ! -f "$pkglist" && -f "$BOOTSTRAP_PARENT/pkglist.$ARCH.txt" ]]; then
        pkglist="$BOOTSTRAP_PARENT/pkglist.$ARCH.txt"
    fi
    [[ -f "$pkglist" ]] && pkg_count="$(grep -cve '^[[:space:]]*$' "$pkglist" || true)"
    local artifacts_json="" artifact
    for artifact in "${BUILD_OUTPUT_FILES[@]}"; do
        [[ -e "$artifact" ]] || continue
        [[ -n "$artifacts_json" ]] && artifacts_json+=", "
        if [[ -d "$artifact" ]]; then
            local dir_bytes
            dir_bytes="$(du -sb -- "$artifact" | awk '{print $1}')"
            artifacts_json+="{\"path\": \"$(json_escape "${artifact##*/}")\", \"type\": \"directory\", \"bytes\": $dir_bytes}"
        else
            local rel="${artifact##*/}"
            local sha=""
            sha="$(file_sha256 "$artifact")"
            artifacts_json+="{\"path\": \"$(json_escape "$rel")\", \"type\": \"file\", \"bytes\": $(file_size "$artifact"), \"sha256\": \"$sha\"}"
        fi
    done
    local rootfs_sha="" image_name="${ROOTFS_IMAGE_NAME:-}"
    if [[ -n "${ROOTFS_IMAGE_PATH:-}" && -f "$ROOTFS_IMAGE_PATH" ]]; then
        rootfs_sha="$(file_sha256 "$ROOTFS_IMAGE_PATH")"
    fi
    local netboot_server_json
    netboot_server_json="$(json_escape "${NETBOOT_SERVER:-}")"
    {
        printf '{\n'
        printf '  "tool": "mkxiso",\n'
        printf '  "tool_version": "%s",\n' "$(json_escape "$MKXISO_VERSION")"
        printf '  "source_date_epoch": %s,\n' "$SOURCE_DATE_EPOCH"
        printf '  "created": "%s",\n' "$(json_escape "$created")"
        printf '  "iso_name": "%s",\n' "$(json_escape "$ISO_NAME")"
        printf '  "iso_version": "%s",\n' "$(json_escape "$ISO_VERSION")"
        printf '  "iso_file": "%s",\n' "$(json_escape "${ISO_FILE_NAME:-}")"
        printf '  "iso_uuid": "%s",\n' "$(json_escape "$ISO_UUID")"
        printf '  "search_filename": "%s",\n' "$(json_escape "$SEARCH_FILENAME")"
        printf '  "arch": "%s",\n' "$(json_escape "$ARCH")"
        printf '  "profile_digest": "%s",\n' "$(json_escape "${PROFILE_DIGEST:-}")"
        printf '  "root_strategy": "%s",\n' "$(json_escape "${ROOT_STRATEGY_EFFECTIVE:-}")"
        printf '  "image_type": "%s",\n' "$(json_escape "$airootfs_image_type")"
        printf '  "rootfs_image": "%s",\n' "$(json_escape "$image_name")"
        printf '  "rootfs_sha256": "%s",\n' "$(json_escape "$rootfs_sha")"
        printf '  "buildmodes": [%s],\n' "$modes_json"
        printf '  "bootmodes": [%s],\n' "$boot_json"
        printf '  "install_dir": "%s",\n' "$(json_escape "$INSTALL_DIR")"
        printf '  "package_count": %s,\n' "$pkg_count"
        printf '  "kavrion_overlay": %s,\n' "$(kavrion_enabled && echo true || echo false)"
        printf '  "kavrion_live": %s,\n' "$(kavrion_live_active && echo true || echo false)"
        local offline_bool=false
        if (( ${CLI_OFFLINE:-0} )) || [[ -n "${CLI_OFFLINE_REPO:-}" ]] || is_truthy "${MKXISO_OFFLINE:-0}"; then offline_bool=true; fi
        printf '  "offline": %s,\n' "$offline_bool"
        printf '  "ala_date": "%s",\n' "$(json_escape "${CLI_ALA_DATE:-${ala_date:-}}")"
        printf '  "mirror": "%s",\n' "$(json_escape "${CLI_MIRROR_URL:-${arch_mirror:-}}")"
        printf '  "netboot_server": "%s",\n' "$netboot_server_json"
        printf '  "persistence_label": "%s",\n' "$(json_escape "${PERSISTENCE_LABEL_EFFECTIVE:-}")"
        printf '  "gpg_sign": %s,\n' "$( [[ -n "${SIGN_GPG_KEY_EFFECTIVE:-}" ]] && echo true || echo false)"
        printf '  "cms_sign": %s,\n' "$( (( ${CMS_ENABLED:-0} )) && echo true || echo false)"
        printf '  "secure_boot": %s,\n' "$( (( ${SECURE_BOOT_ENABLED:-0} )) && echo true || echo false)"
        printf '  "verity": %s,\n' "$( (( ${VERITY_ENABLED:-0} )) && echo true || echo false)"
        printf '  "tools": {%s},\n' "$tools_json"
        printf '  "artifacts": [%s]\n' "$artifacts_json"
        printf '}\n'
    } >"$tmp"
    mv -- "$tmp" "$out_file"
    chmod 0644 -- "$out_file"
    log_info "Wrote build info: $out_file"
}
