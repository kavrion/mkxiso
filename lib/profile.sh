# shellcheck shell=bash
# Profile loading and validation.

declare -a buildmodes=()
declare -a bootmodes=()
declare -a airootfs_image_tool_options=()
declare -a bootstrap_tarball_compression=()
declare -a PROFILE_INLINE_PACKAGES=()
declare -a CLI_EXTRA_PACKAGES=()
declare -a PACKAGE_LIST=()
declare -A file_permissions=()

PROFILE_ERROR_COUNT=0

profile_validation_error() {
    log_error "$1"
    PROFILE_ERROR_COUNT=$((PROFILE_ERROR_COUNT + 1))
}

profile_reset() {
    iso_name=""
    iso_label=""
    iso_publisher=""
    iso_application=""
    iso_version=""
    install_dir=""
    buildmodes=()
    bootmodes=()
    packages_file=""
    packages=""
    bootstrap_packages=""
    arch=""
    xpm_conf=""
    pacman_conf=""
    airootfs_image_type=""
    airootfs_image_tool_options=()
    bootstrap_tarball_compression=()
    file_permissions=()
    kernel_params=""
    kavrion_overlay=""
    PROFILE_PACKAGES_FILE=""
    PROFILE_XPM_CONF=""
    PROFILE_INLINE_PACKAGES=()
    PACKAGE_LIST=()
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

    arch="${arch:-$(uname -m)}"
    iso_name="${iso_name:-mkxiso}"
    iso_label="${iso_label:-MKXISO}"
    iso_publisher="${iso_publisher:-mkxiso}"
    iso_application="${iso_application:-mkxiso iso}"
    iso_version="${iso_version:-$(date -u -d "@${SOURCE_DATE_EPOCH}" +%Y.%m.%d)}"
    install_dir="${install_dir:-mkxiso}"
    airootfs_image_type="${airootfs_image_type:-squashfs}"
    packages_file="${packages_file:-}"
    kavrion_overlay="${kavrion_overlay:-yes}"

    if (( ${#buildmodes[@]} == 0 )); then
        buildmodes=('iso')
    fi

    local packages_decl=""
    packages_decl="$(declare -p packages 2>/dev/null || true)"
    if [[ -n "$packages_file" ]]; then
        PROFILE_PACKAGES_FILE="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$packages_file")")"
    elif [[ "$packages_decl" == "declare -a packages"* ]]; then
        PROFILE_INLINE_PACKAGES=("${packages[@]}")
    elif [[ -n "${packages:-}" ]]; then
        local candidates_path
        candidates_path="$(abs_path "$PROFILE_DIR" "$packages")"
        if [[ "$packages" == *[[:space:]]* && ! -e "$candidates_path" && "$packages" != /* ]]; then
            local -a inline_words=()
            IFS=$' \t\n' read -r -a inline_words <<<"$packages" || true
            PROFILE_INLINE_PACKAGES=("${inline_words[@]}")
        else
            PROFILE_PACKAGES_FILE="$(realpath -m -- "$candidates_path")"
        fi
    elif [[ -e "$PROFILE_DIR/packages.$arch" ]]; then
        PROFILE_PACKAGES_FILE="$PROFILE_DIR/packages.$arch"
    elif [[ -e "$PROFILE_DIR/packages" ]]; then
        PROFILE_PACKAGES_FILE="$PROFILE_DIR/packages"
    else
        PROFILE_PACKAGES_FILE="$PROFILE_DIR/packages.$arch"
    fi

    if [[ -n "${xpm_conf:-}" ]]; then
        PROFILE_XPM_CONF="$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$xpm_conf")")"
    elif [[ -e "$PROFILE_DIR/xpm.conf" ]]; then
        PROFILE_XPM_CONF="$PROFILE_DIR/xpm.conf"
    else
        PROFILE_XPM_CONF="$PROFILE_DIR/xpm.conf"
    fi

    local kernel_params_var="kernel_params_${arch}"
    if declare -p "$kernel_params_var" >/dev/null 2>&1; then
        kernel_params="${!kernel_params_var}"
    else
        kernel_params=""
    fi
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

load_profile_packages() {
    local required="$1"
    local errors_start="$PROFILE_ERROR_COUNT"
    local -a combined=()
    local pkg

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

    PACKAGE_LIST=()
    local -A seen=()
    for pkg in "${combined[@]}"; do
        [[ -n "$pkg" ]] || continue
        if [[ "$pkg" == -* ]]; then
            profile_validation_error "invalid package name starting with '-': $pkg"
            continue
        fi
        if [[ "$pkg" == *[[:space:]]* ]]; then
            profile_validation_error "invalid package name containing whitespace: $pkg"
            continue
        fi
        if [[ -z "${seen[$pkg]:-}" ]]; then
            seen["$pkg"]=1
            PACKAGE_LIST+=("$pkg")
        fi
    done

    if (( PROFILE_ERROR_COUNT > errors_start )); then
        log_error "package list validation failed; aborting"
        exit 1
    fi
}

validate_profile() {
    local packages_required="$1"
    PROFILE_ERROR_COUNT=0

    if [[ "$arch" != "x86_64" ]]; then
        profile_validation_error "unsupported architecture '$arch' (prototype supports x86_64 only)"
    fi
    if [[ ! "$iso_name" =~ ^[A-Za-z0-9._+-]+$ ]]; then
        profile_validation_error "invalid iso_name '$iso_name'"
    fi
    if [[ -z "$iso_version" || ! "$iso_version" =~ ^[A-Za-z0-9._+-]+$ ]]; then
        profile_validation_error "invalid iso_version '$iso_version'"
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
    if [[ "$airootfs_image_type" != "squashfs" ]]; then
        profile_validation_error "unsupported airootfs_image_type '$airootfs_image_type' (only squashfs is implemented)"
    fi
    if (( ${#buildmodes[@]} == 0 )); then
        profile_validation_error "no buildmodes configured"
    else
        local mode
        for mode in "${buildmodes[@]}"; do
            if [[ "$mode" != "iso" ]]; then
                profile_validation_error "unsupported buildmode '$mode' (only iso is implemented)"
            fi
        done
    fi
    if (( ${#bootmodes[@]} == 0 )); then
        profile_validation_error "no bootmodes configured for iso"
    else
        local uefi_count=0
        local bootmode
        for bootmode in "${bootmodes[@]}"; do
            case "$bootmode" in
                bios.syslinux)
                    if [[ ! -f "$PROFILE_DIR/syslinux/syslinux.cfg" ]]; then
                        profile_validation_error "bootmode bios.syslinux requires profile file syslinux/syslinux.cfg"
                    fi
                    ;;
                uefi.grub)
                    uefi_count=$((uefi_count + 1))
                    if [[ ! -f "$PROFILE_DIR/grub/grub.cfg" ]]; then
                        profile_validation_error "bootmode uefi.grub requires profile file grub/grub.cfg"
                    fi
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
                    ;;
                *)
                    profile_validation_error "unsupported bootmode '$bootmode' (supported: bios.syslinux, uefi.grub, uefi.systemd-boot)"
                    ;;
            esac
        done
        if (( uefi_count > 1 )); then
            profile_validation_error "UEFI bootmodes are mutually exclusive"
        fi
    fi

    local filename perms uid gid perm_mode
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

    if (( packages_required )); then
        if [[ -z "$PROFILE_PACKAGES_FILE" || ! -f "$PROFILE_PACKAGES_FILE" ]]; then
            profile_validation_error "package file does not exist: ${PROFILE_PACKAGES_FILE:-<none>}"
        fi
        if [[ -z "$XPM_CONF" || ! -f "$XPM_CONF" ]]; then
            profile_validation_error "xpm configuration file does not exist: ${XPM_CONF:-<none>}"
        elif [[ ! -r "$XPM_CONF" || ! -s "$XPM_CONF" ]]; then
            profile_validation_error "xpm configuration file is not readable or empty: $XPM_CONF"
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

    for tool in realpath sed awk cp find du sha512sum mksquashfs xorriso mkfs.fat mmd mcopy; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            missing+=("$tool")
        fi
    done

    local bootmode
    for bootmode in "${bootmodes[@]}"; do
        case "$bootmode" in
            uefi.grub)
                if ! command -v grub-mkstandalone >/dev/null 2>&1; then
                    missing+=("grub-mkstandalone")
                fi
                if [[ ! -d /usr/lib/grub/x86_64-efi ]]; then
                    missing+=("/usr/lib/grub/x86_64-efi")
                fi
                if [[ ! -f "${GRUB_SBAT:-/usr/share/grub/sbat.csv}" ]]; then
                    missing+=("${GRUB_SBAT:-/usr/share/grub/sbat.csv}")
                fi
                ;;
            uefi.systemd-boot)
                if ! command -v mcopy >/dev/null 2>&1; then
                    missing+=("mcopy")
                fi
                ;;
            bios.syslinux)
                if ! command -v mcopy >/dev/null 2>&1; then
                    missing+=("mcopy")
                fi
                ;;
        esac
    done

    if (( packages_required )); then
        local xpm_bin=""
        if [[ -n "${XPM_BIN:-}" && -x "${XPM_BIN}" ]]; then
            xpm_bin="$XPM_BIN"
        elif command -v xpm >/dev/null 2>&1; then
            xpm_bin="$(command -v xpm)"
        fi
        if [[ -z "$xpm_bin" ]]; then
            missing+=("xpm")
        fi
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
