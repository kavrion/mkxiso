# shellcheck shell=bash
# Artifact signing (GPG, CMS, PE), verification helpers and dm-verity.

SIGN_GPG_KEY_FILE=""
SIGN_GPG_KEY_EFFECTIVE=""
SIGN_GPG_HOMEDIR_EFFECTIVE=""
SIGN_GPG_SENDER_EFFECTIVE=""
SIGN_GPG_IMPORTED=0
SIGN_ROOTFS_ENABLED=0
SIGN_ISO_ENABLED=0
CMS_ENABLED=0
CMS_CERT_FILE=""
CMS_KEY_FILE=""
CMS_CA_FILE=""
SECURE_BOOT_ENABLED=0
SIGN_PE_CERT_FILE=""
SIGN_PE_KEY_FILE=""
SHIM_EFI_FILE=""
VERITY_ENABLED=0
SIGN_TEMP_HOMEDIR=""

sign_resolve_file() {
    local value="$1"
    local base="$2"
    local resolved
    if [[ "$value" == /* ]]; then
        resolved="$value"
    elif [[ -n "$base" && -e "$base/$value" ]]; then
        resolved="$base/$value"
    elif [[ -e "$value" ]]; then
        resolved="$(realpath -e -- "$value")"
        printf '%s' "$resolved"
        return 0
    else
        resolved="$base/$value"
    fi
    resolved="$(realpath -m -- "$resolved")"
    printf '%s' "$resolved"
}

resolve_signing_config() {
    local profile_sig_key="${iso_sign_gpg_key:-}"
    local key="${CLI_SIGN_GPG:-$profile_sig_key}"
    SIGN_GPG_KEY_FILE=""
    SIGN_GPG_KEY_EFFECTIVE=""
    SIGN_GPG_HOMEDIR_EFFECTIVE="${CLI_GPG_HOMEDIR:-}"
    SIGN_GPG_SENDER_EFFECTIVE="${CLI_GPG_SENDER:-${gpg_sender:-}}"
    if [[ -n "${CLI_GPG_HOMEDIR:-}" ]]; then
        local hd
        hd="$(realpath -m -- "$CLI_GPG_HOMEDIR")"
        [[ -d "$hd" ]] || die "gpg homedir does not exist: $CLI_GPG_HOMEDIR"
        SIGN_GPG_HOMEDIR_EFFECTIVE="$hd"
    fi
    if [[ -n "$key" ]]; then
        if [[ -f "$key" ]]; then
            SIGN_GPG_KEY_FILE="$(realpath -e -- "$key")"
            if ! gpg --batch --no-tty --list-packets "$SIGN_GPG_KEY_FILE" 2>/dev/null \
                | grep 'secret key' >/dev/null; then
                die "signing key file does not contain a secret key: $key"
            fi
            if [[ -n "${WORK_DIR:-}" && -d "${WORK_DIR:-}" ]]; then
                local sign_home="$WORK_DIR/tmp/gnupg-sign"
                mkdir -p -- "$sign_home"
                chmod 0700 -- "$sign_home"
                if [[ -z "${SIGN_GPG_HOMEDIR_EFFECTIVE:-}" ]]; then
                    SIGN_GPG_HOMEDIR_EFFECTIVE="$sign_home"
                    SIGN_TEMP_HOMEDIR="$sign_home"
                fi
                gpg --batch --yes --no-tty --homedir "$SIGN_GPG_HOMEDIR_EFFECTIVE" \
                    --import "$SIGN_GPG_KEY_FILE" >/dev/null 2>&1 \
                    || die "failed to import signing secret key into temporary homedir"
                local fpr
                fpr="$(gpg --batch --no-tty --homedir "$SIGN_GPG_HOMEDIR_EFFECTIVE" \
                    --with-colons --list-secret-keys 2>/dev/null \
                    | awk -F: '$1=="fpr"{print $10; exit}')"
                [[ -n "$fpr" ]] || die "no secret key found after importing $key"
                SIGN_GPG_KEY_EFFECTIVE="$fpr"
                SIGN_GPG_IMPORTED=1
            else
                SIGN_GPG_KEY_EFFECTIVE="deferred"
            fi
        else
            if [[ "$key" == */* ]]; then
                die "signing key file does not exist: $key"
            fi
            if [[ -n "$SIGN_GPG_HOMEDIR_EFFECTIVE" ]]; then
                gpg --batch --no-tty --homedir "$SIGN_GPG_HOMEDIR_EFFECTIVE" \
                    --list-secret-keys "$key" >/dev/null 2>&1 \
                    || die "GPG secret key not found in homedir: $key"
            else
                gpg --batch --no-tty --list-secret-keys "$key" >/dev/null 2>&1 \
                    || log_debug "GPG secret key '$key' not verified until signing"
            fi
            SIGN_GPG_KEY_EFFECTIVE="$key"
        fi
    fi

    # CMS configuration from CLI -c / --cms-cert-key-ca or profile cms_*.
    local -a cms_spec=()
    if (( ${#CLI_CMS_CERTS[@]} > 0 )); then
        cms_spec=("${CLI_CMS_CERTS[@]}")
    elif (( ${#CLI_CMS_CERT_LIST[@]} > 0 )) && [[ -n "${CLI_CMS_KEY:-}" ]]; then
        cms_spec=("${CLI_CMS_CERT_LIST[0]}" "$CLI_CMS_KEY")
        [[ -n "${CLI_CMS_CA:-}" ]] && cms_spec+=("$CLI_CMS_CA")
    elif (( ${#cms_certs[@]} > 0 )); then
        cms_spec=("${cms_certs[@]}")
    elif [[ -n "${CLI_CMS_CERT_LIST[0]:-}" || -n "${CLI_CMS_CERT:-}" ]]; then
        local cert="${CLI_CMS_CERT_LIST[0]:-${CLI_CMS_CERT:-}}"
        local cmskey="${CLI_CMS_KEY:-}"
        if [[ -n "$cmskey" ]]; then
            cms_spec=("$cert" "$cmskey")
            [[ -n "${CLI_CMS_CA:-}" ]] && cms_spec+=("$CLI_CMS_CA")
        fi
    elif [[ -n "${cms_cert:-}" && -n "${cms_key:-}" ]]; then
        cms_spec=("$cms_cert" "$cms_key")
        [[ -n "${cms_ca:-}" ]] && cms_spec+=("$cms_ca")
    fi
    CMS_ENABLED=0
    CMS_CERT_FILE=""
    CMS_KEY_FILE=""
    CMS_CA_FILE=""
    if (( ${#cms_spec[@]} > 0 )); then
        if (( ${#cms_spec[@]} < 2 || ${#cms_spec[@]} > 3 )); then
            die "CMS signing requires 'cert key [ca]'"
        fi
        local base="$PROFILE_DIR"
        if (( ${#CLI_CMS_CERTS[@]} > 0 || ${#CLI_CMS_CERT_LIST[@]} > 0 )); then
            base="$(pwd)"
        fi
        CMS_CERT_FILE="$(sign_resolve_file "${cms_spec[0]}" "$base")"
        CMS_KEY_FILE="$(sign_resolve_file "${cms_spec[1]}" "$base")"
        if (( ${#cms_spec[@]} == 3 )); then
            CMS_CA_FILE="$(sign_resolve_file "${cms_spec[2]}" "$base")"
        fi
        [[ -f "$CMS_CERT_FILE" ]] || die "CMS certificate does not exist: ${cms_spec[0]}"
        [[ -f "$CMS_KEY_FILE" ]] || die "CMS private key does not exist: ${cms_spec[1]}"
        if [[ -n "$CMS_CA_FILE" && ! -f "$CMS_CA_FILE" ]]; then
            die "CMS CA certificate does not exist: ${cms_spec[2]}"
        fi
        if grep -aq 'PRIVATE KEY' "$CMS_CERT_FILE"; then
            die "CMS certificate file appears to contain a private key: ${cms_spec[0]}"
        fi
        CMS_ENABLED=1
    fi

    local rootfs_sign="${CLI_SIGN_ROOTFS:-}"
    if [[ -z "$rootfs_sign" ]]; then
        if is_truthy "${sign_rootfs_pgp:-}" || [[ -n "$key" ]] || (( CMS_ENABLED )); then
            SIGN_ROOTFS_ENABLED=1
        fi
    elif is_truthy "$rootfs_sign"; then
        SIGN_ROOTFS_ENABLED=1
    else
        SIGN_ROOTFS_ENABLED=0
    fi
    if is_truthy "${sign_iso_pgp:-}"; then
        SIGN_ISO_ENABLED=1
    fi
    if (( ${CLI_SIGN_ISO:-0} )); then
        SIGN_ISO_ENABLED=1
    fi
    if [[ -n "$rootfs_sign" ]] && ! is_truthy "$rootfs_sign"; then
        SIGN_ROOTFS_ENABLED=0
    fi
    if (( SIGN_ROOTFS_ENABLED )) && [[ -z "$SIGN_GPG_KEY_EFFECTIVE" ]] && (( ! CMS_ENABLED )); then
        die "rootfs signing requested without a GPG key or CMS certificate/key"
    fi
    if (( SIGN_ISO_ENABLED )) && [[ -z "$SIGN_GPG_KEY_EFFECTIVE" ]] && (( ! CMS_ENABLED )); then
        die "ISO signing requested without a GPG key or CMS certificate/key"
    fi

    local pe_cert="${CLI_SIGN_PE_CERT:-${sign_pe_cert:-}}"
    local pe_key="${CLI_SIGN_PE_KEY:-${sign_pe_key:-}}"
    SIGN_PE_CERT_FILE=""
    SIGN_PE_KEY_FILE=""
    if [[ -n "$pe_cert" ]]; then
        SIGN_PE_CERT_FILE="$(sign_resolve_file "$pe_cert" "$(pwd)")"
        [[ -f "$SIGN_PE_CERT_FILE" ]] || die "PE signing certificate does not exist: $pe_cert"
    fi
    if [[ -n "$pe_key" ]]; then
        SIGN_PE_KEY_FILE="$(sign_resolve_file "$pe_key" "$(pwd)")"
        [[ -f "$SIGN_PE_KEY_FILE" ]] || die "PE signing private key does not exist: $pe_key"
    fi
    SHIM_EFI_FILE="${CLI_SHIM_EFI:-${shim_efi:-}}"
    if [[ -n "$SHIM_EFI_FILE" && ! -f "$SHIM_EFI_FILE" ]]; then
        die "shim EFI binary does not exist: $SHIM_EFI_FILE"
    fi
    SECURE_BOOT_ENABLED=0
    if (( ${CLI_SECURE_BOOT:-0} )) || is_truthy "${secure_boot:-no}" \
        || [[ -n "$SIGN_PE_CERT_FILE" || -n "$SIGN_PE_KEY_FILE" ]]; then
        SECURE_BOOT_ENABLED=1
    fi
    if (( SECURE_BOOT_ENABLED )); then
        if [[ -z "$SIGN_PE_CERT_FILE" || -z "$SIGN_PE_KEY_FILE" ]]; then
            die "secure boot requested but --sign-pe-cert/--sign-pe-key (or profile sign_pe_cert/sign_pe_key) are missing"
        fi
        command -v sbsign >/dev/null 2>&1 || die "secure boot PE signing requires sbsign"
    fi
    VERITY_ENABLED=0
    if (( ${CLI_VERITY:-0} )) || is_truthy "${verity:-no}"; then
        VERITY_ENABLED=1
    fi
}

ensure_gpg_signer_ready() {
    [[ -n "$SIGN_GPG_KEY_EFFECTIVE" ]] || die "no GPG signing key configured"
    if [[ "$SIGN_GPG_KEY_EFFECTIVE" == "deferred" ]]; then
        [[ -n "$SIGN_GPG_KEY_FILE" ]] || die "cannot resolve deferred GPG signing key"
        local sign_home="${WORK_DIR}/tmp/gnupg-sign"
        mkdir -p -- "$sign_home"
        chmod 0700 -- "$sign_home"
        SIGN_GPG_HOMEDIR_EFFECTIVE="${SIGN_GPG_HOMEDIR_EFFECTIVE:-$sign_home}"
        if [[ -z "${SIGN_TEMP_HOMEDIR:-}" && "$SIGN_GPG_HOMEDIR_EFFECTIVE" == "$sign_home" ]]; then
            SIGN_TEMP_HOMEDIR="$sign_home"
        fi
        gpg --batch --yes --no-tty --homedir "$SIGN_GPG_HOMEDIR_EFFECTIVE" \
            --import "$SIGN_GPG_KEY_FILE" >/dev/null 2>&1 \
            || die "failed to import GPG signing key"
        local fpr
        fpr="$(gpg --batch --no-tty --homedir "$SIGN_GPG_HOMEDIR_EFFECTIVE" \
            --with-colons --list-secret-keys 2>/dev/null \
            | awk -F: '$1=="fpr"{print $10; exit}')"
        [[ -n "$fpr" ]] || die "no secret key found in signing key file"
        SIGN_GPG_KEY_EFFECTIVE="$fpr"
        SIGN_GPG_IMPORTED=1
    fi
}

gpg_sign_file() {
    local file="$1"
    local out="$2"
    ensure_gpg_signer_ready
    local -a args=(--batch --yes --no-tty --no-armor --no-include-key-block
        --output "$out" --detach-sign --default-key "$SIGN_GPG_KEY_EFFECTIVE")
    if [[ -n "$SIGN_GPG_HOMEDIR_EFFECTIVE" ]]; then
        args+=(--homedir "$SIGN_GPG_HOMEDIR_EFFECTIVE")
    fi
    if [[ -n "$SIGN_GPG_SENDER_EFFECTIVE" ]]; then
        args+=(--sender "$SIGN_GPG_SENDER_EFFECTIVE")
    fi
    if [[ -n "${WORK_DIR:-}" && -d "${WORK_DIR:-}" && ! -f "$WORK_DIR/pubkey.gpg" ]]; then
        local -a export_args=(--batch --no-tty)
        if [[ -n "$SIGN_GPG_HOMEDIR_EFFECTIVE" ]]; then
            export_args+=(--homedir "$SIGN_GPG_HOMEDIR_EFFECTIVE")
        fi
        gpg "${export_args[@]}" --export "$SIGN_GPG_KEY_EFFECTIVE" \
            >"$WORK_DIR/pubkey.gpg" 2>/dev/null || true
        chmod 0644 -- "$WORK_DIR/pubkey.gpg" 2>/dev/null || true
    fi
    run_cmd gpg "${args[@]}" "$file"
    [[ -s "$out" ]] || die "gpg did not create signature: $out"
}

cms_sign_file() {
    local file="$1"
    local out="$2"
    (( CMS_ENABLED )) || return 0
    local -a args=(cms -sign -binary -nocerts -noattr -outform DER
        -in "$file" -signer "$CMS_CERT_FILE" -inkey "$CMS_KEY_FILE" -out "$out")
    if [[ -n "$CMS_CA_FILE" ]]; then
        args+=(-certfile "$CMS_CA_FILE")
    fi
    run_cmd openssl "${args[@]}"
    [[ -s "$out" ]] || die "openssl cms did not create signature: $out"
}

sign_rootfs_image() {
    local image="$1"
    if (( ! SIGN_ROOTFS_ENABLED )); then
        return 0
    fi
    if [[ -n "$SIGN_GPG_KEY_EFFECTIVE" ]]; then
        log_info "Signing rootfs image with GPG: $(basename -- "$image").sig"
        gpg_sign_file "$image" "${image}.sig"
    fi
    if (( CMS_ENABLED )); then
        log_info "Signing rootfs image with CMS: $(basename -- "$image").cms.sig"
        cms_sign_file "$image" "${image}.cms.sig"
    fi
}

sign_iso_image() {
    local iso="$1"
    if (( ! SIGN_ISO_ENABLED )); then
        return 0
    fi
    if [[ -n "$SIGN_GPG_KEY_EFFECTIVE" ]]; then
        log_info "Signing ISO with GPG: $(basename -- "$iso").sig"
        gpg_sign_file "$iso" "${iso}.sig"
    fi
    if (( CMS_ENABLED )); then
        log_info "Signing ISO with CMS: $(basename -- "$iso").cms.sig"
        cms_sign_file "$iso" "${iso}.cms.sig"
    fi
}

sign_netboot_artifacts() {
    local netboot_dir="$1"
    (( CMS_ENABLED )) && log_info "Signing netboot artifacts with CMS (.ipxe.sig)"
    local f
    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        if (( CMS_ENABLED )); then
            cms_sign_file "$f" "${f}.ipxe.sig"
        fi
        if [[ -n "$SIGN_GPG_KEY_EFFECTIVE" ]]; then
            gpg_sign_file "$f" "${f}.sig"
        fi
    done < <(find "$netboot_dir" -type f \( -name 'vmlinuz-*' -o -name 'initramfs-*.img' \
        -o -name '*uc*.img' -o -name 'early_ucode.cpio' -o -name 'microcode.cpio' \) \
        | LC_ALL=C sort)
}

sign_efi_file() {
    local file="$1"
    (( SECURE_BOOT_ENABLED )) || return 0
    command -v sbsign >/dev/null 2>&1 || die "secure boot PE signing requires sbsign"
    local tmp="${file}.sbsign"
    run_cmd sbsign --cert "$SIGN_PE_CERT_FILE" --key "$SIGN_PE_KEY_FILE" \
        --output "$tmp" "$file"
    [[ -s "$tmp" ]] || die "sbsign did not produce signed EFI image: $file"
    mv -- "$tmp" "$file"
}

sign_efi_tree() {
    local dir="$1"
    (( SECURE_BOOT_ENABLED )) || return 0
    local f
    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        sign_efi_file "$f"
    done < <(find "$dir" -type f \( -name '*.efi' -o -name '*.EFI' \) 2>/dev/null | LC_ALL=C sort)
}

verity_create_for_image() {
    local image="$1"
    (( VERITY_ENABLED )) || return 0
    command -v veritysetup >/dev/null 2>&1 || die "veritysetup is required for --verity"
    local hash_file="${image}.verity"
    local roothash_file="${image}.roothash"
    local salt
    salt="$(printf '%s %s' "${SOURCE_DATE_EPOCH:-0}" "$(basename -- "$image")" | sha256sum | awk '{print $1}')"
    rm -f -- "$hash_file" "$roothash_file"
    local out
    out="$(run_cmd veritysetup format --salt="$salt" "$image" "$hash_file" 2>&1)" \
        || die "veritysetup format failed for $image"
    local root_hash
    root_hash="$(printf '%s\n' "$out" | awk '/Root hash:/{print $3; exit}')"
    [[ -n "$root_hash" ]] || die "could not parse dm-verity root hash for $image"
    printf '%s\n' "$root_hash" >"$roothash_file"
    chmod 0644 -- "$roothash_file"
    if [[ -f "$hash_file" ]]; then
        chmod 0644 -- "$hash_file" 2>/dev/null || true
    fi
    run_cmd veritysetup verify "$image" "$hash_file" "$root_hash" >/dev/null 2>&1 \
        || die "dm-verity self-verification failed for $image"
    log_info "dm-verity root hash: $root_hash"
}
