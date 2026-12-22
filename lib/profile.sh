# shellcheck shell=bash
# Profile loading and validation.

declare -a buildmodes=()
declare -a bootmodes=()
declare -a airootfs_image_tool_options=()
declare -a bootstrap_tarball_compression=()
declare -a PROFILE_INLINE_PACKAGES=()
declare -a PROFILE_INLINE_BOOTSTRAP_PACKAGES=()
declare -a CLI_EXTRA_PACKAGES=()
declare -a PACKAGE_LIST=()
declare -a BOOTSTRAP_PACKAGE_LIST=()
declare -a package_bootstrap=()
declare -a package_repos=()
declare -a local_repo_paths=()
declare -a local_repo_names=()
declare -a keyring_keys=()
declare -a keyring_packages=()
declare -a finalizers=()
declare -a cleanup_extra=()
declare -a squashfs_uncompressed_paths=()
declare -a cms_certs=()
declare -a profile_overlays=()
declare -a profile_overlays_after=()
declare -a hooks_pre_build=()
declare -a hooks_post_overlay=()
declare -a hooks_post_packages=()
declare -a hooks_post_rootfs=()
declare -a hooks_pre_image=()
declare -a hooks_post_image=()
declare -a hooks_post_build=()
declare -a arch_mirrors=()
declare -A file_permissions=()

PROFILE_ERROR_COUNT=0
PROFILE_DIGEST=""
PERSISTENCE_PARAMS=""

KNOWN_FINALIZERS=(
    ldconfig sysusers tmpfiles ca-trust hwdb journal-catalog locale
    depmod customize_airootfs schemas desktop-db icon-cache fontconfig
)

profile_validation_error() {
    log_error "$1"
    PROFILE_ERROR_COUNT=$((PROFILE_ERROR_COUNT + 1))
}

profile_reset() {
    unset packages bootstrap_packages packages_file bootstrap_packages_file 2>/dev/null || true
    iso_name=""
    iso_label=""
    iso_publisher=""
    iso_application=""
    iso_version=""
    iso_file=""
    install_dir=""
    buildmodes=()
    bootmodes=()
    packages_file=""
    packages=""
    bootstrap_packages=""
    bootstrap_packages_file=""
    arch=""
    xpm_conf=""
    pacman_conf=""
    airootfs_image_type=""
    airootfs_image_tool_options=()
    bootstrap_tarball_compression=()
    file_permissions=()
    kernel_params=""
    kavrion_overlay=""
    package_backend=""
    package_bootstrap=()
    package_repos=()
    local_repo_paths=()
    local_repo_names=()
    package_siglevel=""
    package_database_siglevel=""
    local_repo_sig_level=""
    local_repo_database_sig_level=""
    kavrion_repo_sig_level=""
    kavrion_repo_database_sig_level=""
    xpm_gpg_dir=""
    keyring_keys=()
    keyring_packages=()
    keyring_trust_x=""
    initramfs_mode=""
    live_kernel_package=""
    live_kernel_pkgbase=""
    live_kernel_image=""
    live_initramfs_image=""
    live_initramfs_config=""
    live_initramfs_prebuilt=""
    live_kernel_prebuilt=""
    live_initramfs_preset=""
    root_strategy=""
    scriptlets=""
    alpm_hooks=""
    finalizers=()
    cleanup_extra=()
    target_image=""
    target_image_dest=""
    squashfs_uncompressed_paths=()
    grub_ia32=""
    efi_label=""
    sign_rootfs_pgp=""
    sign_iso_pgp=""
    iso_sign_gpg_key=""
    gpg_sender=""
    cms_certs=()
    cms_cert=""
    cms_key=""
    cms_ca=""
    sign_pe_cert=""
    sign_pe_key=""
    shim_efi=""
    secure_boot=""
    grub_disable_shim_lock=""
    iso_uuid_override=""
    profile_overlays=()
    profile_overlays_after=()
    hooks_pre_build=()
    hooks_post_overlay=()
    hooks_post_packages=()
    hooks_post_rootfs=()
    hooks_pre_image=()
    hooks_post_image=()
    hooks_post_build=()
    ext4_image_size=""
    verity=""
    sbom=""
    persistence_label=""
    netboot_server=""
    allow_unsigned_repos=""
    arch_repositories=""
    arch_mirror=""
    arch_mirrors=()
    ala_date=""
    kavrion_live_kernel=""
    kavrion_live_initramfs=""
    PROFILE_PACKAGES_FILE=""
    PROFILE_BOOTSTRAP_PACKAGES_FILE=""
    PROFILE_XPM_CONF=""
    PROFILE_INLINE_PACKAGES=()
    PROFILE_INLINE_BOOTSTRAP_PACKAGES=()
    PACKAGE_LIST=()
    BOOTSTRAP_PACKAGE_LIST=()
    PROFILE_SCRIPTLETS_DECLARED=""
    PROFILE_ROOT_STRATEGY_DECLARED=""
    PROFILE_ALPM_HOOKS_DECLARED=""
    PERSISTENCE_PARAMS=""
}

profile_stage_array() {
    local stage_name="$1"
    local out_var="$2"
    local -a collected=()
    local dir="$PROFILE_DIR/hooks/$stage_name"
    local -a var_hooks=()
    local var_name="hooks_${stage_name}"
    if declare -p "$var_name" >/dev/null 2>&1; then
        local -n ref="$var_name"
        var_hooks=("${ref[@]}")
        unset -n ref
    fi
    local item
    for item in "${var_hooks[@]}"; do
        [[ -n "$item" ]] || continue
        collected+=("$(abs_path "$PROFILE_DIR" "$item")")
    done
    if [[ -d "$dir" ]]; then
        local f
        while IFS= read -r f; do
            [[ -n "$f" ]] || continue
            collected+=("$f")
        done < <(find "$dir" -mindepth 1 -maxdepth 1 -type f -name '*.sh' | LC_ALL=C sort)
    fi
    local -n _out="$out_var"
    _out=("${collected[@]}")
    unset -n _out
}

load_profile() {
    local profile_arg="$1"
    PROFILE_DIR="$(realpath -e -- "$profile_arg" 2>/dev/null)" || die "profile directory does not exist: $profile_arg"
    PROFILE_DEF="$PROFILE_DIR/profiledef.sh"
    require_file "$PROFILE_DEF" "profile definition"

    profile_reset

    local restore_nounset=0
    if [[ $- == *u* ]]; then
        restore_nounset=1
        set +u
    fi
    pushd "$PROFILE_DIR" >/dev/null || die "cannot enter profile directory: $PROFILE_DIR"
    # shellcheck disable=SC1090
    if ! source "$PROFILE_DEF"; then
        popd >/dev/null || true
        if (( restore_nounset )); then set -u; fi
        die "failed to source profile definition: $PROFILE_DEF"
    fi
    popd >/dev/null || true
    if (( restore_nounset )); then
        set -u
    fi

    PROFILE_SCRIPTLETS_DECLARED="${scriptlets:-}"
    PROFILE_ROOT_STRATEGY_DECLARED="${root_strategy:-}"
    PROFILE_ALPM_HOOKS_DECLARED="${alpm_hooks:-}"
    PROFILE_SIGN_GPG_KEY="${iso_sign_gpg_key:-}"

    if [[ -n "${OVERRIDE_ARCH:-}" ]]; then
        arch="$OVERRIDE_ARCH"
    fi
    arch="${arch:-$(uname -m)}"
    iso_name="${iso_name:-mkxiso}"
    iso_label="${iso_label:-MKXISO}"
    iso_publisher="${iso_publisher:-mkxiso}"
    iso_application="${iso_application:-mkxiso iso}"
    iso_version="${iso_version:-$(date -u -d "@${SOURCE_DATE_EPOCH}" +%Y.%m.%d)}"
    install_dir="${install_dir:-arch}"
    iso_file="${iso_file:-${iso_name}-${iso_version}-${arch}.iso}"
    iso_file="${iso_file//%ISO_NAME%/$iso_name}"
    iso_file="${iso_file//%ISO_VERSION%/$iso_version}"
    iso_file="${iso_file//%ARCH%/$arch}"
    airootfs_image_type="${airootfs_image_type:-squashfs}"
    kavrion_overlay="${kavrion_overlay:-yes}"
    package_backend="${package_backend:-xpm}"
    if (( ${#package_bootstrap[@]} == 0 )); then
        package_bootstrap=('filesystem' 'bash')
    fi
    package_siglevel="${package_siglevel:-required}"
    package_database_siglevel="${package_database_siglevel:-optional}"
    local_repo_sig_level="${local_repo_sig_level:-$package_siglevel}"
    local_repo_database_sig_level="${local_repo_database_sig_level:-$package_database_siglevel}"
    kavrion_repo_sig_level="${kavrion_repo_sig_level:-$package_siglevel}"
    kavrion_repo_database_sig_level="${kavrion_repo_database_sig_level:-$package_siglevel}"
    initramfs_mode="${initramfs_mode:-archiso-mkinitcpio}"
    live_kernel_package="${live_kernel_package:-linux}"
    live_kernel_pkgbase="${live_kernel_pkgbase:-$live_kernel_package}"
    live_kernel_image="${live_kernel_image:-/boot/vmlinuz-${live_kernel_pkgbase}}"
    live_initramfs_image="${live_initramfs_image:-/boot/initramfs-${live_kernel_pkgbase}.img}"
    live_initramfs_config="${live_initramfs_config:-/etc/mkinitcpio.conf.d/archiso.conf}"
    root_strategy="${root_strategy:-auto}"
    scriptlets="${scriptlets:-skip}"
    alpm_hooks="${alpm_hooks:-0}"
    target_image_dest="${target_image_dest:-/root/x-target.tar.zst}"
    grub_ia32="${grub_ia32:-yes}"
    efi_label="${efi_label:-ARCHISO_EFI}"
    ext4_image_size="${ext4_image_size:-32G}"
    verity="${verity:-no}"
    sbom="${sbom:-yes}"
    netboot_server="${netboot_server:-http://192.168.0.1}"
    allow_unsigned_repos="${allow_unsigned_repos:-no}"
    persistence_label="${persistence_label:-}"

    if [[ -n "$persistence_label" ]]; then
        PERSISTENCE_PARAMS="cow_label=${persistence_label}"
    else
        PERSISTENCE_PARAMS=""
    fi

    if (( ${#buildmodes[@]} == 0 )); then
        buildmodes=('iso')
    fi
    local -a normalized_modes=()
    local bmode
    for bmode in "${buildmodes[@]}"; do
        case "$bmode" in
            bootstrap+iso|iso+bootstrap)
                normalized_modes+=("bootstrap" "iso")
                ;;
            *)
                normalized_modes+=("$bmode")
                ;;
        esac
    done
    buildmodes=("${normalized_modes[@]}")
    array_unique buildmodes buildmodes 2>/dev/null || true

    local kernel_params_var="kernel_params_${arch}"
    if declare -p "$kernel_params_var" >/dev/null 2>&1; then
        kernel_params="${!kernel_params_var}"
    elif declare -p kernel_params >/dev/null 2>&1; then
        kernel_params="${kernel_params}"
    else
        kernel_params=""
    fi

    # Packages resolution: explicit packages > packages_file alias > packages.<arch> > packages.
    local packages_decl=""
    packages_decl="$(declare -p packages 2>/dev/null || true)"
    if [[ "$packages_decl" == "declare -a packages"* ]]; then
        PROFILE_INLINE_PACKAGES=("${packages[@]}")
    elif [[ -n "$packages_file" ]]; then
        PROFILE_PACKAGES_FILE="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$packages_file")")"
    elif [[ -n "${packages:-}" ]]; then
        if [[ "$packages" == *[[:space:]]* ]]; then
            local -a inline_words=()
            IFS=$' \t\n' read -r -a inline_words <<<"$packages" || true
            PROFILE_INLINE_PACKAGES=("${inline_words[@]}")
        else
            PROFILE_PACKAGES_FILE="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$packages")")"
        fi
    elif [[ -e "$PROFILE_DIR/packages.$arch" ]]; then
        PROFILE_PACKAGES_FILE="$PROFILE_DIR/packages.$arch"
    else
        PROFILE_PACKAGES_FILE="$PROFILE_DIR/packages.$arch"
    fi
    if [[ -n "$packages_file" && -z "${packages:-}" ]]; then
        log_debug "profile uses deprecated packages_file alias; prefer packages"
    fi

    # Bootstrap packages resolution (archiso bootstrap_packages / alias).
    local bp_decl=""
    bp_decl="$(declare -p bootstrap_packages 2>/dev/null || true)"
    if [[ "$bp_decl" == "declare -a bootstrap_packages"* ]]; then
        PROFILE_INLINE_BOOTSTRAP_PACKAGES=("${bootstrap_packages[@]}")
    elif [[ -n "$bootstrap_packages_file" ]]; then
        PROFILE_BOOTSTRAP_PACKAGES_FILE="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$bootstrap_packages_file")")"
    elif [[ -n "${bootstrap_packages:-}" ]]; then
        if [[ "$bootstrap_packages" == *[[:space:]]* ]]; then
            local -a bp_words=()
            IFS=$' \t\n' read -r -a bp_words <<<"$bootstrap_packages" || true
            PROFILE_INLINE_BOOTSTRAP_PACKAGES=("${bp_words[@]}")
        else
            PROFILE_BOOTSTRAP_PACKAGES_FILE="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$bootstrap_packages")")"
        fi
    elif [[ -e "$PROFILE_DIR/bootstrap_packages.$arch" ]]; then
        PROFILE_BOOTSTRAP_PACKAGES_FILE="$PROFILE_DIR/bootstrap_packages.$arch"
    else
        PROFILE_BOOTSTRAP_PACKAGES_FILE="$PROFILE_DIR/bootstrap_packages.$arch"
    fi

    if [[ -n "${xpm_conf:-}" ]]; then
        PROFILE_XPM_CONF="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$xpm_conf")")"
    elif [[ -n "${pacman_conf:-}" ]]; then
        PROFILE_XPM_CONF="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$pacman_conf")")"
    elif [[ -e "$PROFILE_DIR/xpm.conf" ]]; then
        PROFILE_XPM_CONF="$PROFILE_DIR/xpm.conf"
    elif [[ -e "$PROFILE_DIR/pacman.conf" ]]; then
        PROFILE_XPM_CONF="$PROFILE_DIR/pacman.conf"
    else
        PROFILE_XPM_CONF="$PROFILE_DIR/xpm.conf"
    fi

    local stage
    for stage in pre_build post_overlay post_packages post_rootfs pre_image post_image post_build; do
        profile_stage_array "$stage" "hooks_$stage"
    done
}

read_packages_file() {
    local file="$1"
    local -a result=()
    local line word
    local -a words=()
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%%#*}"
        line="$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
        [[ -n "$line" ]] || continue
        words=()
        IFS=$' \t' read -r -a words <<<"$line" || true
        for word in "${words[@]}"; do
            [[ -n "$word" ]] || continue
            result+=("$word")
        done
    done <"$file"
    PACKAGE_LIST=("${result[@]}")
}

validate_package_names() {
    local what="$1"
    shift
    local pkg
    local -a seen=()
    local -A seen_map=()
    for pkg in "$@"; do
        [[ -n "$pkg" ]] || continue
        if [[ "$pkg" == -* ]]; then
            profile_validation_error "invalid $what name starting with '-': $pkg"
            continue
        fi
        if [[ "$pkg" == *[[:space:]]* ]]; then
            profile_validation_error "invalid $what name containing whitespace: $pkg"
            continue
        fi
        if [[ -z "${seen_map[$pkg]:-}" ]]; then
            seen_map["$pkg"]=1
            seen+=("$pkg")
        fi
    done
    PACKAGE_LIST=("${seen[@]}")
}

load_profile_packages() {
    local required="$1"
    local errors_start="$PROFILE_ERROR_COUNT"
    local -a combined=()

    if (( ${#PROFILE_INLINE_PACKAGES[@]} > 0 )); then
        combined=("${PROFILE_INLINE_PACKAGES[@]}")
    elif [[ -n "$PROFILE_PACKAGES_FILE" && -f "$PROFILE_PACKAGES_FILE" ]]; then
        read_packages_file "$PROFILE_PACKAGES_FILE"
        combined=("${PACKAGE_LIST[@]}")
    elif (( required )); then
        profile_validation_error "package file does not exist: ${PROFILE_PACKAGES_FILE:-<none>}"
    fi

    if (( required )); then
        combined+=("${CLI_EXTRA_PACKAGES[@]}")
    elif (( ${#CLI_EXTRA_PACKAGES[@]} > 0 )); then
        log_warn "ignoring -p packages because package installation is disabled"
    fi

    validate_package_names "package" "${combined[@]}"
    if (( PROFILE_ERROR_COUNT > errors_start )); then
        log_error "package list validation failed; aborting"
        exit 1
    fi
}

load_bootstrap_packages() {
    local required="$1"
    local errors_start="$PROFILE_ERROR_COUNT"
    local -a combined=()
    local -a saved_packages=("${PACKAGE_LIST[@]}")
    if (( ${#PROFILE_INLINE_BOOTSTRAP_PACKAGES[@]} > 0 )); then
        combined=("${PROFILE_INLINE_BOOTSTRAP_PACKAGES[@]}")
    elif [[ -n "$PROFILE_BOOTSTRAP_PACKAGES_FILE" && -f "$PROFILE_BOOTSTRAP_PACKAGES_FILE" ]]; then
        read_packages_file "$PROFILE_BOOTSTRAP_PACKAGES_FILE"
        combined=("${PACKAGE_LIST[@]}")
    elif (( required )); then
        profile_validation_error "bootstrap package file does not exist: ${PROFILE_BOOTSTRAP_PACKAGES_FILE:-<none>}"
    fi
    validate_package_names "bootstrap package" "${combined[@]}"
    BOOTSTRAP_PACKAGE_LIST=("${PACKAGE_LIST[@]}")
    PACKAGE_LIST=("${saved_packages[@]}")
    if (( PROFILE_ERROR_COUNT > errors_start )); then
        log_error "bootstrap package list validation failed; aborting"
        exit 1
    fi
}

profile_has_realpath_conflict() {
    local path="$1"
    local base_real path_real
    base_real="$(realpath -m -- "$WORK_ROOT")"
    path_real="$(realpath -m -- "$path")"
    [[ "$path_real" == "$base_real"* ]]
}

validate_xpm_conf_signatures() {
    local file="$1"
    local allow="$2"
    local has_never=0
    if grep -Eqi '^[[:space:]]*(sig_level|SigLevel|database_sig_level)[[:space:]]*=[[:space:]]*"?never"?[[:space:]]*$' "$file"; then
        has_never=1
    fi
    if grep -Eqi '^[[:space:]]*SigLevel[[:space:]]*=.*\bNever\b' "$file"; then
        has_never=1
    fi
    if (( has_never )); then
        if (( allow )); then
            log_warn "allowing sig_level=never in $file (explicit --allow-unsigned-repos/allow_unsigned_repos=yes)"
        else
            profile_validation_error "signature verification disabled (sig_level=never) in $file; configure a keyring or pass --allow-unsigned-repos explicitly"
        fi
    fi
}

validate_profile() {
    local packages_required="$1"
    PROFILE_ERROR_COUNT=0

    case "$arch" in
        x86_64|aarch64) ;;
        *) profile_validation_error "unsupported architecture '$arch' (supported: x86_64, aarch64)" ;;
    esac
    if [[ ! "$iso_name" =~ ^[A-Za-z0-9._+-]+$ ]]; then
        profile_validation_error "invalid iso_name '$iso_name'"
    fi
    if [[ -z "$iso_version" || ! "$iso_version" =~ ^[A-Za-z0-9._+-]+$ ]]; then
        profile_validation_error "invalid iso_version '$iso_version'"
    fi
    if [[ ! "$iso_file" =~ ^[A-Za-z0-9._+%-]+\.iso$ || "$iso_file" == */* || "$iso_file" == *..* ]]; then
        profile_validation_error "invalid iso_file '$iso_file' (basename ending in .iso required)"
    fi
    if [[ -z "$iso_label" || ${#iso_label} -gt 32 || "$iso_label" == *[![:print:]]* ]]; then
        profile_validation_error "invalid iso_label '$iso_label' (1..32 printable characters required)"
    fi
    if [[ -z "$iso_publisher" || "$iso_publisher" == *[![:print:]]* ]]; then
        profile_validation_error "invalid iso_publisher '$iso_publisher'"
    fi
    if [[ -z "$iso_application" || "$iso_application" == *[![:print:]]* ]]; then
        profile_validation_error "invalid iso_application '$iso_application'"
    fi
    if [[ ! "$install_dir" =~ ^[a-z0-9]+$ ]]; then
        profile_validation_error "invalid install_dir '$install_dir' (lowercase letters and digits only)"
    elif (( ${#install_dir} > 30 )); then
        profile_validation_error "install_dir '$install_dir' is longer than 30 characters"
    fi
    case "$airootfs_image_type" in
        squashfs|erofs|ext4+squashfs) ;;
        ext4)
            log_warn "airootfs_image_type 'ext4' mapped to 'ext4+squashfs'"
            airootfs_image_type="ext4+squashfs"
            ;;
        *)
            profile_validation_error "unsupported airootfs_image_type '$airootfs_image_type' (supported: squashfs, erofs, ext4+squashfs)"
            ;;
    esac
    if [[ "$package_backend" != "xpm" ]]; then
        profile_validation_error "unsupported package_backend '$package_backend' (only xpm is supported)"
    fi
    case "$kavrion_overlay" in
        yes|no|online|0|1|true|false|True|False|TRUE|FALSE) ;;
        *) profile_validation_error "invalid kavrion_overlay '$kavrion_overlay' (expected yes, no or online)" ;;
    esac
    case "$package_siglevel" in
        required|optional) ;;
        never)
            if (( ${CLI_ALLOW_UNSIGNED:-0} )) || is_truthy "${allow_unsigned_repos:-no}"; then
                log_warn "allowing package_siglevel=never explicitly"
            else
                profile_validation_error "package_siglevel=never is not allowed; use required/optional or --allow-unsigned-repos"
            fi
            ;;
        *) profile_validation_error "invalid package_siglevel '$package_siglevel' (required|optional|never)" ;;
    esac
    case "$package_database_siglevel" in
        required|optional) ;;
        never)
            if (( ${CLI_ALLOW_UNSIGNED:-0} )) || is_truthy "${allow_unsigned_repos:-no}"; then
                log_warn "allowing package_database_siglevel=never explicitly"
            else
                profile_validation_error "package_database_siglevel=never is not allowed; use required/optional or --allow-unsigned-repos"
            fi
            ;;
        *) profile_validation_error "invalid package_database_siglevel '$package_database_siglevel'" ;;
    esac
    if (( ${#buildmodes[@]} == 0 )); then
        profile_validation_error "no buildmodes configured"
    else
        local mode
        for mode in "${buildmodes[@]}"; do
            case "$mode" in
                iso|netboot|bootstrap) ;;
                *) profile_validation_error "unsupported buildmode '$mode' (supported: iso, netboot, bootstrap, bootstrap+iso)" ;;
            esac
        done
    fi

    local want_iso=0 want_netboot=0 want_bootstrap=0
    array_contains iso "${buildmodes[@]}" && want_iso=1
    array_contains netboot "${buildmodes[@]}" && want_netboot=1
    array_contains bootstrap "${buildmodes[@]}" && want_bootstrap=1

    local -a mapped_bootmodes=()
    local bootmode
    for bootmode in "${bootmodes[@]}"; do
        case "$bootmode" in
            bios.syslinux.mbr|bios.syslinux.eltorito)
                log_warn "deprecated bootmode '$bootmode' mapped to bios.syslinux"
                bootmode="bios.syslinux"
                ;;
            bios.syslinux) ;;
            uefi-x64.grub.esp|uefi-x64.grub.eltorito|uefi-x64.grub)
                log_warn "deprecated bootmode '$bootmode' mapped to uefi.grub"
                bootmode="uefi.grub"
                ;;
            uefi.grub) ;;
            uefi-x64.systemd-boot.esp|uefi-x64.systemd-boot.eltorito|\
            uefi.systemd-boot.esp|uefi.systemd-boot.eltorito)
                log_warn "deprecated bootmode '$bootmode' mapped to uefi.systemd-boot"
                bootmode="uefi.systemd-boot"
                ;;
            uefi.systemd-boot) ;;
            *)
                profile_validation_error "unsupported bootmode '$bootmode' (supported: bios.syslinux, uefi.grub, uefi.systemd-boot)"
                continue
                ;;
        esac
        if ! array_contains "$bootmode" "${mapped_bootmodes[@]}"; then
            mapped_bootmodes+=("$bootmode")
        fi
    done
    bootmodes=("${mapped_bootmodes[@]}")

    if (( want_iso || want_netboot )); then
        if (( want_iso )) && (( ${#bootmodes[@]} == 0 )); then
            profile_validation_error "no bootmodes configured for iso"
        fi
        local uefi_count=0
        local effective_bootmodes=()
        for bootmode in "${bootmodes[@]}"; do
            case "$bootmode" in
                bios.syslinux)
                    if [[ "$arch" != "x86_64" ]]; then
                        log_warn "bios.syslinux is only supported on x86_64; ignoring for $arch"
                        continue
                    fi
                    if [[ ! -f "$PROFILE_DIR/syslinux/syslinux.cfg" ]]; then
                        profile_validation_error "bootmode bios.syslinux requires profile file syslinux/syslinux.cfg"
                    fi
                    effective_bootmodes+=("$bootmode")
                    ;;
                uefi.grub)
                    uefi_count=$((uefi_count + 1))
                    if [[ ! -f "$PROFILE_DIR/grub/grub.cfg" ]]; then
                        profile_validation_error "bootmode uefi.grub requires profile file grub/grub.cfg"
                    fi
                    effective_bootmodes+=("$bootmode")
                    ;;
                uefi.systemd-boot)
                    uefi_count=$((uefi_count + 1))
                    if [[ ! -f "$PROFILE_DIR/efiboot/loader/loader.conf" ]]; then
                        profile_validation_error "bootmode uefi.systemd-boot requires profile file efiboot/loader/loader.conf"
                    fi
                    local entries=("$PROFILE_DIR/efiboot/loader/entries"/*.conf)
                    if [[ ! -e "${entries[0]}" ]]; then
                        profile_validation_error "bootmode uefi.systemd-boot requires at least one entry under efiboot/loader/entries/"
                    fi
                    effective_bootmodes+=("$bootmode")
                    ;;
            esac
        done
        bootmodes=("${effective_bootmodes[@]}")
        if (( uefi_count > 1 )); then
            profile_validation_error "UEFI bootmodes are mutually exclusive"
        fi
        if (( want_iso )) && (( ${#bootmodes[@]} == 0 )); then
            profile_validation_error "no usable bootmodes remain for architecture $arch"
        fi
        if (( ${CLI_KAVRION_LIVE:-0} )) || [[ "$live_kernel_package" == "kavrion-kernel" ]]; then
            for bootmode in "${bootmodes[@]}"; do
                if [[ "$bootmode" == bios.* ]]; then
                    profile_validation_error "--kavrion-live requires UEFI bootmodes (Kavrion kernel is UEFI only)"
                fi
            done
        fi
    fi

    local filename perms uid gid perm_mode i repo path
    for filename in "${!file_permissions[@]}"; do
        perms="${file_permissions[$filename]}"
        if ! validate_root_relative_path "$filename"; then
            profile_validation_error "unsafe file_permissions path '$filename'"
            continue
        fi
        if [[ ! "$perms" =~ ^[A-Za-z0-9_.-]+:[A-Za-z0-9_.-]+:[0-7]{3,4}$ ]]; then
            profile_validation_error "invalid file_permissions value for '$filename': '$perms' (expected uid:gid:mode)"
        else
            IFS=':' read -r uid gid perm_mode <<<"$perms"
            if [[ -z "$uid" || -z "$gid" || -z "$perm_mode" ]]; then
                profile_validation_error "incomplete file_permissions value for '$filename'"
            fi
        fi
    done

    if [[ -n "$iso_uuid_override" && ! "$iso_uuid_override" =~ ^[A-Za-z0-9._-]+$ ]]; then
        profile_validation_error "invalid iso_uuid_override '$iso_uuid_override'"
    fi
    if [[ -n "$efi_label" && ( ${#efi_label} -gt 11 || "$efi_label" == *[!A-Za-z0-9_-]* ) ]]; then
        profile_validation_error "invalid efi_label '$efi_label' (FAT label max 11 chars)"
    fi
    if [[ ! "$ext4_image_size" =~ ^[0-9]+[KMGTP]?$ ]]; then
        profile_validation_error "invalid ext4_image_size '$ext4_image_size'"
    fi
    if [[ -n "$persistence_label" && ! "$persistence_label" =~ ^[A-Za-z0-9_.-]+$ ]]; then
        profile_validation_error "invalid persistence_label '$persistence_label'"
    fi
    if [[ -n "$netboot_server" && ! "$netboot_server" =~ ^https?://[^[:space:]]+$ ]]; then
        profile_validation_error "invalid netboot_server '$netboot_server' (http(s) URL required)"
    fi
    if (( ${#bootstrap_tarball_compression[@]} > 0 )); then
        case "${bootstrap_tarball_compression[0]}" in
            zstd|pzstd|zstdmt|gzip|bzip2|xz|lz4|lzip|lrzip|lzop|cat) ;;
            *) profile_validation_error "unsupported bootstrap_tarball_compression program '${bootstrap_tarball_compression[0]}'" ;;
        esac
    fi
    if [[ -n "${ala_date:-}" && ! "$ala_date" =~ ^[0-9]{4}/[0-9]{2}/[0-9]{2}$ ]]; then
        profile_validation_error "invalid ala_date '$ala_date' (expected YYYY/MM/DD)"
    fi

    case "$initramfs_mode" in
        auto)
            if [[ -n "${CLI_INITRAMFS:-}" || -n "${CLI_KERNEL:-}" ]]; then
                initramfs_mode="prebuilt"
            fi
            ;;
        archiso-mkinitcpio|prebuilt|none|kavrion) ;;
        *) profile_validation_error "invalid initramfs_mode '$initramfs_mode' (archiso-mkinitcpio|kavrion|prebuilt|none|auto)" ;;
    esac
    if [[ -n "${CLI_INITRAMFS_MODE:-}" && "$CLI_INITRAMFS_MODE" != "auto" ]]; then
        initramfs_mode="$CLI_INITRAMFS_MODE"
    fi
    if [[ -n "${CLI_KERNEL:-}" || -n "${CLI_INITRAMFS:-}" ]]; then
        if [[ "$initramfs_mode" == "auto" ]]; then
            initramfs_mode="prebuilt"
        fi
    fi
    if [[ -n "${CLI_LIVE_KERNEL:-}" ]]; then
        if [[ "$CLI_LIVE_KERNEL" == "kavrion" ]]; then
            live_kernel_package="kavrion-kernel"
            live_kernel_pkgbase="kavrion-kernel"
            live_kernel_image="/boot/vmlinuz-kavrion-kernel"
            live_initramfs_image="/boot/initramfs-kavrion-kernel.img"
        fi
    fi
    if [[ "$initramfs_mode" == "archiso-mkinitcpio" ]]; then
        local archiso_conf="$PROFILE_DIR/airootfs/etc/mkinitcpio.conf.d/archiso.conf"
        if [[ -n "${CLI_KERNEL:-}" && -n "${CLI_INITRAMFS:-}" ]]; then
            initramfs_mode="prebuilt"
        elif [[ ! -f "$archiso_conf" ]]; then
            profile_validation_error "initramfs_mode=archiso-mkinitcpio requires $archiso_conf (with HOOKS containing archiso)"
        elif ! grep -Eq '^[[:space:]]*HOOKS=.*\barchiso\b' "$archiso_conf"; then
            profile_validation_error "mkinitcpio config $archiso_conf must include the archiso hook"
        fi
    fi
    if [[ "$initramfs_mode" == "kavrion" && "$live_kernel_package" != "kavrion-kernel" ]]; then
        profile_validation_error "initramfs_mode=kavrion requires live_kernel_package=kavrion-kernel"
    fi
    if [[ "$live_kernel_package" == "kavrion-kernel" ]]; then
        initramfs_mode="kavrion"
    fi
    if [[ "$initramfs_mode" == "prebuilt" ]]; then
        local prebuilt_init="${live_initramfs_prebuilt:-}"
        local prebuilt_kern="${live_kernel_prebuilt:-}"
        if [[ -n "$prebuilt_init" ]]; then
            local p_init
            p_init="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$prebuilt_init")")"
            [[ -r "$p_init" ]] || profile_validation_error "live_initramfs_prebuilt does not exist: $p_init"
        elif [[ -z "${CLI_INITRAMFS:-}" && -z "${CLI_PREBUILT_ROOT:-}" && "$packages_required" == "1" ]]; then
            profile_validation_error "initramfs_mode=prebuilt requires live_initramfs_prebuilt, --initramfs, or --prebuilt-root"
        fi
        if [[ -n "$prebuilt_kern" ]]; then
            local p_kern
            p_kern="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$prebuilt_kern")")"
            [[ -r "$p_kern" ]] || profile_validation_error "live_kernel_prebuilt does not exist: $p_kern"
        elif [[ -z "${CLI_KERNEL:-}" && -z "${CLI_PREBUILT_ROOT:-}" && "$packages_required" == "1" ]]; then
            profile_validation_error "initramfs_mode=prebuilt requires live_kernel_prebuilt, --kernel, or --prebuilt-root"
        fi
    fi

    case "$root_strategy" in
        auto|root|fakeroot|userns|none|strict) ;;
        *) profile_validation_error "invalid root_strategy '$root_strategy'" ;;
    esac
    case "$scriptlets" in
        skip|auto|require) ;;
        *) profile_validation_error "invalid scriptlets policy '$scriptlets' (skip|auto|require)" ;;
    esac

    if (( ${#finalizers[@]} > 0 )); then
        local fin
        for fin in "${finalizers[@]}"; do
            if [[ "$fin" == "default" || "$fin" == "none" ]]; then
                continue
            fi
            if ! array_contains "$fin" "${KNOWN_FINALIZERS[@]}"; then
                profile_validation_error "unknown finalizer '$fin'"
            fi
        done
    fi
    if (( ${#cleanup_extra[@]} > 0 )); then
        local extra
        for extra in "${cleanup_extra[@]}"; do
            if ! validate_root_relative_path "$extra"; then
                profile_validation_error "unsafe cleanup_extra path '$extra'"
            fi
        done
    fi
    if (( ${#squashfs_uncompressed_paths[@]} > 0 )); then
        local sub
        for sub in "${squashfs_uncompressed_paths[@]}"; do
            if [[ "$sub" == *..* || "$sub" == /* ]]; then
                profile_validation_error "unsafe squashfs_uncompressed_paths entry '$sub'"
            fi
        done
    fi
    if [[ -n "$target_image" ]]; then
        local ti
        ti="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$target_image")")"
        if [[ ! -f "$ti" ]]; then
            profile_validation_error "target_image does not exist: $ti"
        fi
    fi
    if ! validate_root_relative_path "$target_image_dest"; then
        profile_validation_error "unsafe target_image_dest '$target_image_dest'"
    fi

    if (( ${#local_repo_paths[@]} > 0 )); then
        for (( i=0; i<${#local_repo_paths[@]}; i++ )); do
            repo="${local_repo_paths[$i]}"
            if [[ "$repo" == *=* && ! -d "$repo" ]]; then
                path="${repo#*=}"
            else
                path="$repo"
            fi
            path="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$path")")"
            local_repo_paths["$i"]="$path"
            if [[ ! -d "$path" ]]; then
                profile_validation_error "local_repo_paths entry does not exist: $path"
                continue
            fi
            local db
            db="$(find "$path" -maxdepth 1 -type f -name '*.db' ! -name '*.files*' -print -quit 2>/dev/null || true)"
            if [[ -z "$db" ]]; then
                profile_validation_error "local_repo_paths entry has no .db database: $path"
            fi
        done
    fi
    local repo_entry rname rurl
    for repo_entry in "${package_repos[@]}"; do
        if [[ "$repo_entry" == *=* ]]; then
            rname="${repo_entry%%=*}"
            rurl="${repo_entry#*=}"
        elif [[ "$repo_entry" == *"|"* ]]; then
            rname="${repo_entry%%|*}"
            rurl="${repo_entry#*|}"
        else
            profile_validation_error "invalid package_repos entry '$repo_entry' (expected name=url)"
            continue
        fi
        [[ -n "$rname" ]] || profile_validation_error "empty repository name in package_repos"
        if [[ "$rurl" != *://* ]]; then
            rurl="file://$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$rurl")")"
        fi
        case "$rurl" in
            file://*|http://*|https://*) ;;
            *) profile_validation_error "unsupported repository URL in package_repos: $rurl" ;;
        esac
    done

    if (( ${#keyring_keys[@]} > 0 )); then
        local i kkey
        for (( i=0; i<${#keyring_keys[@]}; i++ )); do
            kkey="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "${keyring_keys[$i]}")")"
            keyring_keys["$i"]="$kkey"
            if [[ ! -f "$kkey" ]]; then
                profile_validation_error "keyring_keys file does not exist: $kkey"
                continue
            fi
            if grep -aqE 'PRIVATE KEY|PGP PRIVATE KEY BLOCK' "$kkey"; then
                profile_validation_error "keyring_keys must only contain public key material: $kkey"
            fi
        done
    fi

    if [[ -n "$target_image" && -f "$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$target_image")")" ]]; then
        target_image="$(realpath -e -- "$(abs_path "$PROFILE_DIR" "$target_image")")"
    fi
    if [[ -n "$shim_efi" ]]; then
        local shim_abs
        shim_abs="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$shim_efi")")"
        [[ -f "$shim_abs" ]] || profile_validation_error "shim_efi does not exist: $shim_abs"
        shim_efi="$shim_abs"
    fi
    if [[ -n "$sign_pe_cert" ]]; then
        sign_pe_cert="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$sign_pe_cert")")"
        [[ -f "$sign_pe_cert" ]] || profile_validation_error "sign_pe_cert does not exist: $sign_pe_cert"
    fi
    if [[ -n "$sign_pe_key" ]]; then
        sign_pe_key="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$sign_pe_key")")"
        [[ -f "$sign_pe_key" ]] || profile_validation_error "sign_pe_key does not exist: $sign_pe_key"
    fi

    local stage ov
    for stage in profile_overlays profile_overlays_after; do
        local -n _overlay_ref="$stage"
        for (( i=0; i<${#_overlay_ref[@]}; i++ )); do
            ov="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "${_overlay_ref[$i]}")")"
            _overlay_ref["$i"]="$ov"
            if [[ ! -d "$ov" ]]; then
                profile_validation_error "$stage directory does not exist: $ov"
            elif ! path_within "$PROFILE_DIR" "$ov"; then
                profile_validation_error "$stage entry escapes the profile directory: $ov"
            fi
        done
        unset -n _overlay_ref
    done
    local stage_name hfile
    for stage_name in pre_build post_overlay post_packages post_rootfs pre_image post_image post_build; do
        local hv="hooks_${stage_name}"
        local -n _hooks_ref="$hv"
        for hfile in "${_hooks_ref[@]}"; do
            [[ -n "$hfile" ]] || continue
            if [[ ! -f "$hfile" ]]; then
                profile_validation_error "hook file does not exist: $hfile"
            elif [[ "$hfile" != "$PROFILE_DIR"/* ]]; then
                profile_validation_error "hook escapes the profile directory: $hfile"
            fi
        done
        unset -n _hooks_ref
    done

    if (( ${#cms_certs[@]} > 0 && (${#cms_certs[@]} < 2 || ${#cms_certs[@]} > 3) )); then
        profile_validation_error "cms_certs requires 2 or 3 entries (cert key [ca])"
    fi

    if (( packages_required )); then
        if [[ -z "$PROFILE_PACKAGES_FILE" || ! -f "$PROFILE_PACKAGES_FILE" ]] \
            && (( ${#PROFILE_INLINE_PACKAGES[@]} == 0 )); then
            profile_validation_error "package file does not exist: ${PROFILE_PACKAGES_FILE:-<none>}"
        fi
        if [[ -n "${XPM_CONF:-}" ]]; then
            if [[ ! -f "$XPM_CONF" ]]; then
                profile_validation_error "xpm configuration file does not exist: $XPM_CONF"
            elif [[ ! -r "$XPM_CONF" || ! -s "$XPM_CONF" ]]; then
                profile_validation_error "xpm configuration file is not readable or empty: $XPM_CONF"
            else
                local allow_unsigned=0
                if (( ${CLI_ALLOW_UNSIGNED:-0} )) || is_truthy "${allow_unsigned_repos:-no}"; then
                    allow_unsigned=1
                fi
                validate_xpm_conf_signatures "$XPM_CONF" "$allow_unsigned"
            fi
        else
            profile_validation_error "xpm configuration file does not exist: <none>"
        fi
        if (( ${#PACKAGE_LIST[@]} == 0 )); then
            profile_validation_error "package list must not be empty"
        fi
        if [[ "$initramfs_mode" == "archiso-mkinitcpio" ]] \
            && ! array_contains "mkinitcpio-archiso" "${PACKAGE_LIST[@]}"; then
            profile_validation_error "initramfs_mode=archiso-mkinitcpio requires mkinitcpio-archiso in the package list"
        fi
        if [[ "$package_backend" == "xpm" && -n "${XPM_CONF:-}" && -f "$XPM_CONF" ]]; then
            :
        fi
    fi
    if (( want_bootstrap )); then
        if (( packages_required )); then
            if [[ -z "$PROFILE_BOOTSTRAP_PACKAGES_FILE" || ! -f "$PROFILE_BOOTSTRAP_PACKAGES_FILE" ]] \
                && (( ${#PROFILE_INLINE_BOOTSTRAP_PACKAGES[@]} == 0 )); then
                profile_validation_error "bootstrap_packages list is required for buildmode bootstrap"
            fi
            if (( ${#BOOTSTRAP_PACKAGE_LIST[@]} == 0 )); then
                profile_validation_error "bootstrap package list must not be empty"
            fi
        fi
    fi

    if [[ -n "${CLI_OFFLINE_REPO:-}" ]]; then
        local odir
        odir="$(realpath -m -- "$CLI_OFFLINE_REPO")"
        if [[ ! -d "$odir" ]]; then
            profile_validation_error "offline repository directory does not exist: $CLI_OFFLINE_REPO"
        else
            local odb
            odb="$(find "$odir" -maxdepth 1 -type f -name '*.db' ! -name '*.files*' -print -quit 2>/dev/null || true)"
            [[ -n "$odb" ]] || profile_validation_error "offline repository has no .db database: $odir"
        fi
    fi

    if (( PROFILE_ERROR_COUNT > 0 )); then
        log_error "${PROFILE_ERROR_COUNT} profile validation error(s); aborting"
        exit 1
    fi
}

validate_host_tools() {
    local packages_required="$1"
    local -a missing=()
    local tool

    for tool in realpath sed awk cp find du tar sha256sum sha512sum; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            missing+=("$tool")
        fi
    done

    local want_iso=0 want_netboot=0 want_bootstrap=0
    array_contains iso "${buildmodes[@]}" && want_iso=1
    array_contains netboot "${buildmodes[@]}" && want_netboot=1
    array_contains bootstrap "${buildmodes[@]}" && want_bootstrap=1

    if (( want_iso || want_netboot )); then
        for tool in xorriso; do
            if (( want_iso )) && ! command -v "$tool" >/dev/null 2>&1; then
                missing+=("$tool")
            fi
        done
        case "$airootfs_image_type" in
            squashfs|ext4+squashfs)
                command -v mksquashfs >/dev/null 2>&1 || missing+=("mksquashfs")
                ;;
        esac
        if [[ "$airootfs_image_type" == "erofs" ]]; then
            command -v mkfs.erofs >/dev/null 2>&1 || missing+=("mkfs.erofs")
        fi
        if [[ "$airootfs_image_type" == "ext4+squashfs" ]]; then
            command -v mkfs.ext4 >/dev/null 2>&1 || missing+=("mkfs.ext4")
        fi
        for tool in mkfs.fat mmd mcopy; do
            if ! command -v "$tool" >/dev/null 2>&1; then
                missing+=("$tool")
            fi
        done
        if (( ${CLI_KAVRION_LIVE:-0} )) || [[ "$live_kernel_package" == "kavrion-kernel" ]]; then
            command -v file >/dev/null 2>&1 || true
        fi
    fi

    if (( want_bootstrap )); then
        command -v tar >/dev/null 2>&1 || missing+=("tar")
        if (( ${#bootstrap_tarball_compression[@]} > 0 )); then
            local comp="${bootstrap_tarball_compression[0]}"
            case "$comp" in
                pzstd) comp="zstd" ;;
                zstdmt) comp="zstd" ;;
            esac
            case "$comp" in
                cat|"") ;;
                *)
                    if ! command -v "$comp" >/dev/null 2>&1; then
                        missing+=("$comp")
                    fi
                    ;;
            esac
        fi
    fi

    local bootmode
    for bootmode in "${bootmodes[@]}"; do
        case "$bootmode" in
            uefi.grub)
                if ! command -v grub-mkstandalone >/dev/null 2>&1; then
                    missing+=("grub-mkstandalone")
                fi
                local grub_targets=()
                if [[ "$arch" == "aarch64" ]]; then
                    grub_targets=("arm64-efi")
                else
                    grub_targets=("x86_64-efi")
                fi
                local gtarget gdir found_grub=0
                for gtarget in "${grub_targets[@]}"; do
                    if [[ -n "${GRUB_LIB_DIR:-}" ]]; then
                        gdir="$GRUB_LIB_DIR/$gtarget"
                    else
                        gdir="/usr/lib/grub/$gtarget"
                    fi
                    if [[ -d "$gdir" ]]; then found_grub=1; fi
                done
                if (( ! found_grub )); then
                    missing+=("/usr/lib/grub/${grub_targets[0]}")
                fi
                if [[ ! -f "${GRUB_SBAT:-/usr/share/grub/sbat.csv}" ]]; then
                    missing+=("${GRUB_SBAT:-/usr/share/grub/sbat.csv}")
                fi
                ;;
            uefi.systemd-boot|bios.syslinux)
                command -v mcopy >/dev/null 2>&1 || missing+=("mcopy")
                ;;
        esac
    done

    if (( packages_required )); then
        local xpm_bin=""
        if [[ -n "${CLI_XPM_BIN:-}" && -x "${CLI_XPM_BIN}" ]]; then
            xpm_bin="$CLI_XPM_BIN"
        elif [[ -n "${XPM_BIN:-}" && -x "${XPM_BIN}" ]]; then
            xpm_bin="$XPM_BIN"
        elif command -v xpm >/dev/null 2>&1; then
            xpm_bin="$(command -v xpm)"
        fi
        if [[ -z "$xpm_bin" ]]; then
            missing+=("xpm")
        fi
        if [[ "$package_siglevel" != "never" || ${#keyring_keys[@]} -gt 0 || ${#keyring_packages[@]} -gt 0 ]]; then
            if ! command -v gpg >/dev/null 2>&1; then
                missing+=("gpg")
            fi
        fi
    fi

    if (( ${#cms_certs[@]} > 0 || ${#CLI_CMS_CERTS[@]} > 0 || ${#CLI_CMS_CERT_LIST[@]} > 0 )) \
        || [[ -n "${CLI_CMS_KEY:-}" ]]; then
        command -v openssl >/dev/null 2>&1 || missing+=("openssl")
    fi
    if [[ -n "${CLI_SIGN_GPG:-}" || -n "${PROFILE_SIGN_GPG_KEY:-}" ]] \
        || is_truthy "${sign_rootfs_pgp:-}" || is_truthy "${sign_iso_pgp:-}"; then
        command -v gpg >/dev/null 2>&1 || missing+=("gpg")
    fi
    if (( ${CLI_SECURE_BOOT:-0} )) || is_truthy "${secure_boot:-no}" \
        || [[ -n "${CLI_SIGN_PE_CERT:-}" || -n "${sign_pe_cert:-}" ]]; then
        if [[ -n "${CLI_SIGN_PE_CERT:-}${sign_pe_cert:-}" || -n "${CLI_SIGN_PE_KEY:-}${sign_pe_key:-}" ]]; then
            command -v sbsign >/dev/null 2>&1 || missing+=("sbsign")
        fi
    fi
    if (( ${CLI_VERITY:-0} )) || is_truthy "${verity:-no}"; then
        command -v veritysetup >/dev/null 2>&1 || missing+=("veritysetup")
    fi
    if (( ${#missing[@]} > 0 )); then
        log_error "required host tools or data files are missing:"
        for tool in "${missing[@]}"; do
            log_error "  - $tool"
        done
        log_error "install the missing host packages or adjust the profile bootmodes"
        exit 1
    fi
}
