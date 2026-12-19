# shellcheck shell=bash
# Live root staging, xpm installation, Kavrion overlay, cleanup and squashfs.

init_paths() {
    WORK_ROOT="$WORK_DIR/$ARCH/airootfs"
    BOOT_DIR="$WORK_DIR/$ARCH/boot"
    ISO_DIR="$WORK_DIR/iso"
    EFIBOOT_IMG="$WORK_DIR/efiboot.img"
    ESP_DIR="$WORK_DIR/esp"
}

prepare_work_dir() {
    if [[ -e "$WORK_DIR" ]]; then
        [[ -d "$WORK_DIR" ]] || die "work directory exists and is not a directory: $WORK_DIR"
        local stray=""
        stray="$(find "$WORK_DIR" -mindepth 1 -maxdepth 1 ! -name build_date -print -quit)"
        if [[ -n "$stray" ]]; then
            die "work directory is not empty: $WORK_DIR (remove it or choose another -w)"
        fi
    else
        mkdir -p -- "$WORK_DIR"
    fi
    WORK_CREATED=1

    export SOURCE_DATE_EPOCH
    printf '%s\n' "$SOURCE_DATE_EPOCH" >"$WORK_DIR/build_date"
    ISO_UUID="$(date -u -d "@$SOURCE_DATE_EPOCH" +%Y-%m-%d-%H-%M-%S-00)"
    SEARCH_FILENAME="/boot/${ISO_UUID}.uuid"

    init_paths
    mkdir -p -- "$WORK_DIR/tmp" "$WORK_DIR/xpm-cache" "$WORK_ROOT" "$ISO_DIR"
}

kavrion_enabled() {
    case "${kavrion_overlay:-yes}" in
        no|0|false|False|FALSE) return 1 ;;
        *) return 0 ;;
    esac
}

resolve_kavrion_repo() {
    local dir="$1"
    [[ -n "$dir" && -d "$dir" ]] || return 1
    if [[ -f "$dir/kavrion.db" && -f "$dir/kavrion.files" ]]; then
        realpath -e -- "$dir"
        return 0
    fi
    if [[ -f "$dir/repo/kavrion.db" && -f "$dir/repo/kavrion.files" ]]; then
        realpath -e -- "$dir/repo"
        return 0
    fi
    return 1
}

prepare_kavrion_repo() {
    if ! kavrion_enabled; then
        log_info "Kavrion live overlay disabled"
        return 0
    fi

    KAVRION_WORKSPACE="${KAVRION_WORKSPACE:-$(cd -- "$SCRIPT_DIR/.." && pwd)}"
    local pkg_dir="$KAVRION_WORKSPACE/repos/kernel-packaging"
    [[ -d "$pkg_dir" ]] || die "Kavrion workspace not found at $KAVRION_WORKSPACE (missing repos/kernel-packaging)"

    local repo_candidate=""
    if [[ -n "${CLI_KAVRION_REPO:-}" ]]; then
        repo_candidate="$CLI_KAVRION_REPO"
    elif [[ -n "${KAVRION_REPO_OUT:-}" ]]; then
        repo_candidate="$KAVRION_REPO_OUT"
    fi

    if [[ -n "$repo_candidate" ]]; then
        local repo_abs
        repo_abs="$(realpath -m -- "$repo_candidate")"
        KAVRION_REPO_DIR="$(resolve_kavrion_repo "$repo_abs")" || die "invalid Kavrion repo '$repo_candidate' (expected kavrion.db and kavrion.files)"
    elif (( CLI_BUILD_KAVRION )); then
        local build_dir="$WORK_DIR/kavrion-repo"
        local script="$pkg_dir/tools/build-packages.sh"
        [[ -f "$script" ]] || die "missing Kavrion package build script: $script"
        local efi="${KAVRION_KERNEL_EFI:-$KAVRION_WORKSPACE/target/x86_64-unknown-uefi/release/kernel-uefi.efi}"
        if [[ ! -f "$efi" ]]; then
            die "cannot build Kavrion repo: missing $efi (set KAVRION_KERNEL_EFI or use --kavrion-repo)"
        fi
        log_info "Building local Kavrion repo into $build_dir"
        if ! (
            export KAVRION_WORKSPACE
            export KAVRION_SKIP_BUILD="${KAVRION_SKIP_BUILD:-1}"
            if [[ -n "${KAVRION_KERNEL_EFI:-}" ]]; then
                export KAVRION_KERNEL_EFI
            fi
            run_cmd bash "$script" "$build_dir"
        ); then
            die "failed to build local Kavrion repo"
        fi
        KAVRION_REPO_DIR="$(resolve_kavrion_repo "$build_dir")" || die "build-packages.sh did not produce a usable kavrion repo under $build_dir"
    else
        local candidate
        KAVRION_REPO_DIR=""
        for candidate in \
            "${KAVRION_REPO_PATH:-}" \
            "$KAVRION_WORKSPACE/cache/kavrion-repo" \
            "$KAVRION_WORKSPACE/out/kavrion-iso/kavrion-repo"; do
            [[ -n "$candidate" && -d "$candidate" ]] || continue
            if KAVRION_REPO_DIR="$(resolve_kavrion_repo "$candidate")"; then
                break
            fi
            KAVRION_REPO_DIR=""
        done
        if [[ -z "${KAVRION_REPO_DIR:-}" ]]; then
            die "local Kavrion repo not found; run repos/kernel-packaging/tools/build-packages.sh, pass --kavrion-repo DIR, or use --no-kavrion"
        fi
    fi

    KAVRION_XPM_BIN=""
    if [[ -n "${XPM_BIN:-}" && -x "${XPM_BIN}" ]]; then
        KAVRION_XPM_BIN="$XPM_BIN"
    elif [[ -x "$KAVRION_WORKSPACE/repos/xpm/target/release/xpm" ]]; then
        KAVRION_XPM_BIN="$KAVRION_WORKSPACE/repos/xpm/target/release/xpm"
    elif command -v xpm >/dev/null 2>&1; then
        KAVRION_XPM_BIN="$(command -v xpm)"
    fi

    KAVRION_XPKG_BIN=""
    if [[ -n "${XPKG_BIN:-}" && -x "${XPKG_BIN}" ]]; then
        KAVRION_XPKG_BIN="$XPKG_BIN"
    elif [[ -x "$KAVRION_WORKSPACE/repos/xpkg/target/release/xpkg" ]]; then
        KAVRION_XPKG_BIN="$KAVRION_WORKSPACE/repos/xpkg/target/release/xpkg"
    elif [[ -x "$KAVRION_WORKSPACE/cache/xpm/bundle/bin/xpkg" ]]; then
        KAVRION_XPKG_BIN="$KAVRION_WORKSPACE/cache/xpm/bundle/bin/xpkg"
    elif command -v xpkg >/dev/null 2>&1; then
        KAVRION_XPKG_BIN="$(command -v xpkg)"
    fi

    if [[ -z "$KAVRION_XPM_BIN" || -z "$KAVRION_XPKG_BIN" ]]; then
        die "Kavrion overlay requires xpm and xpkg binaries (set XPM_BIN/XPKG_BIN, build repos/xpm and repos/xpkg, or use --no-kavrion)"
    fi
    log_debug "Kavrion repo: $KAVRION_REPO_DIR"
    log_debug "Kavrion xpm/xpkg: $KAVRION_XPM_BIN $KAVRION_XPKG_BIN"
}

generate_xpm_conf() {
    [[ -f "$XPM_CONF" ]] || die "xpm configuration file not found: $XPM_CONF"
    local out="$WORK_DIR/xpm.conf"
    local root_toml db_toml cache_toml log_toml
    root_toml="$(toml_escape "$WORK_ROOT")"
    db_toml="$(toml_escape "$WORK_ROOT/var/lib/xpm")"
    cache_toml="$(toml_escape "$WORK_DIR/xpm-cache")"
    log_toml="$(toml_escape "$WORK_DIR/xpm.log")"

    if grep -q '^[[:space:]]*\[options\]' "$XPM_CONF"; then
        awk \
            -v root="$root_toml" \
            -v db="$db_toml" \
            -v cache="$cache_toml" \
            -v logfile="$log_toml" '
            function emit_overrides() {
                print "root_dir = \"" root "\""
                print "db_path = \"" db "\""
                print "cache_dir = \"" cache "\""
                print "log_file = \"" logfile "\""
                print "shell_integration = false"
                print "alpm_hooks = false"
                print "color = false"
                print "architecture = \"x86_64\""
            }
            BEGIN { in_options = 0 }
            /^[[:space:]]*\[options\][[:space:]]*$/ {
                print
                emit_overrides()
                in_options = 1
                next
            }
            /^[[:space:]]*\[/ {
                in_options = 0
                print
                next
            }
            in_options && /^[[:space:]]*(root_dir|db_path|cache_dir|log_file|shell_integration|alpm_hooks|color|architecture)[[:space:]]*=/ {
                next
            }
            { print }
            ' "$XPM_CONF" >"$out"
    else
        {
            printf '[options]\n'
            printf 'root_dir = "%s"\n' "$root_toml"
            printf 'db_path = "%s"\n' "$db_toml"
            printf 'cache_dir = "%s"\n' "$cache_toml"
            printf 'log_file = "%s"\n' "$log_toml"
            printf 'shell_integration = false\n'
            printf 'alpm_hooks = false\n'
            printf 'color = false\n'
            printf 'architecture = "x86_64"\n'
            cat -- "$XPM_CONF"
        } >"$out"
    fi

    if [[ -n "${KAVRION_REPO_DIR:-}" ]] && ! grep -q '^[[:space:]]*name[[:space:]]*=[[:space:]]*"kavrion"' "$out"; then
        {
            printf '\n[[repo]]\n'
            printf 'name = "kavrion"\n'
            printf 'server = ["file://%s"]\n' "$(toml_escape "$KAVRION_REPO_DIR")"
            printf 'sig_level = "never"\n'
            printf 'database_sig_level = "never"\n'
        } >>"$out"
    fi
    log_debug "Generated xpm configuration: $out"
}

copy_prebuilt_root() {
    local src="$1"
    [[ -d "$src" ]] || die "prebuilt root is not a directory: $src"
    log_info "Copying prebuilt live root: $src"
    mkdir -p -- "$WORK_ROOT"
    cp -a --no-preserve=ownership -- "$src/." "$WORK_ROOT/"
}

stage_profile_overlay() {
    if [[ -d "$PROFILE_DIR/airootfs" ]]; then
        log_info "Staging profile airootfs overlay"
        cp -a --no-preserve=ownership,mode -- "$PROFILE_DIR/airootfs/." "$WORK_ROOT/"
    else
        log_debug "Profile has no airootfs directory"
    fi
}

resolve_xpm_bin() {
    if [[ -n "${XPM_BIN:-}" && -x "${XPM_BIN}" ]]; then
        printf '%s\n' "$XPM_BIN"
        return 0
    fi
    if command -v xpm >/dev/null 2>&1; then
        command -v xpm
        return 0
    fi
    die "xpm binary not found (set XPM_BIN or put xpm in PATH)"
}

finalize_live_root() {
    if (( EUID == 0 )); then
        local finalize_cmd='if command -v update-ca-trust >/dev/null 2>&1; then update-ca-trust; fi; if command -v ldconfig >/dev/null 2>&1; then ldconfig; fi; if command -v systemd-sysusers >/dev/null 2>&1; then systemd-sysusers; fi; if command -v systemd-tmpfiles >/dev/null 2>&1; then systemd-tmpfiles --create; fi'
        log_info "Running rootfs finalizers in chroot"
        if command -v arch-chroot >/dev/null 2>&1; then
            run_cmd arch-chroot "$WORK_ROOT" sh -c "$finalize_cmd"
        else
            run_cmd chroot "$WORK_ROOT" sh -c "$finalize_cmd"
        fi
    else
        log_warn "Rootless build: skipping chroot finalizers (ca-trust, ldconfig, sysusers, tmpfiles)"
    fi
}

install_packages_xpm() {
    local xpm_bin
    xpm_bin="$(resolve_xpm_bin)"
    local conf="$WORK_DIR/xpm.conf"
    [[ -f "$conf" ]] || die "internal error: missing generated xpm config $conf"
    mkdir -p -- "$WORK_DIR/xpm-cache" "$WORK_ROOT/var/lib/xpm"

    local -a scriptlet_args=()
    local scriptlet_mode="${XPM_SCRIPTLET_MODE:-auto}"
    if [[ "$scriptlet_mode" == "skip" ]] || { [[ "$scriptlet_mode" == "auto" ]] && (( EUID != 0 )); }; then
        scriptlet_args=(--noscriptlet)
        if (( EUID != 0 )); then
            log_info "Rootless build: xpm scriptlets are skipped"
        fi
    elif [[ "$scriptlet_mode" == "require" ]]; then
        scriptlet_args=(--scriptlets require)
    fi

    log_info "Synchronizing xpm package databases"
    if ! run_cmd "$xpm_bin" sync -c "$conf" --no-confirm; then
        die "xpm sync failed; check repositories in $XPM_CONF"
    fi

    log_info "Bootstrapping live root with xpm (filesystem, bash)"
    if ! run_cmd "$xpm_bin" install -c "$conf" -r "$WORK_ROOT" --no-confirm \
        --noscriptlet --no-alpm-hooks --needed --as-explicit filesystem bash; then
        die "xpm bootstrap phase failed"
    fi

    if (( ${#PACKAGE_LIST[@]} == 0 )); then
        log_warn "package list is empty; skipping main xpm installation"
    else
        log_info "Installing ${#PACKAGE_LIST[@]} package(s) with xpm"
        if ! run_cmd "$xpm_bin" install -c "$conf" -r "$WORK_ROOT" --no-confirm \
            --no-alpm-hooks --needed --as-explicit "${scriptlet_args[@]}" "${PACKAGE_LIST[@]}"; then
            die "xpm package installation failed"
        fi
    fi

    finalize_live_root
}

apply_kavrion_overlay() {
    if ! kavrion_enabled; then
        return 0
    fi
    [[ -n "${KAVRION_REPO_DIR:-}" ]] || die "internal error: Kavrion repo not prepared"
    local pkg_dir="$KAVRION_WORKSPACE/repos/kernel-packaging"
    local need
    for need in "$pkg_dir/scripts" "$pkg_dir/installer" "$pkg_dir/installer/kavrion-autoinstall.service"; do
        [[ -e "$need" ]] || die "missing Kavrion overlay source: $need"
    done

    log_info "Applying Kavrion live overlay"
    install -d -m0755 \
        "$WORK_ROOT/usr/bin" \
        "$WORK_ROOT/usr/share/kavrion" \
        "$WORK_ROOT/root/kavrion/repo" \
        "$WORK_ROOT/etc" \
        "$WORK_ROOT/etc/systemd/system/multi-user.target.wants"

    install -m0755 "$KAVRION_XPM_BIN" "$WORK_ROOT/usr/bin/xpm"
    install -m0755 "$KAVRION_XPKG_BIN" "$WORK_ROOT/usr/bin/xpkg"

    rm -rf -- "$WORK_ROOT/usr/share/kavrion/scripts" "$WORK_ROOT/usr/share/kavrion/installer"
    mkdir -p -- "$WORK_ROOT/usr/share/kavrion/scripts" "$WORK_ROOT/usr/share/kavrion/installer"
    cp -a --no-preserve=ownership,mode -- "$pkg_dir/scripts/." "$WORK_ROOT/usr/share/kavrion/scripts/"
    cp -a --no-preserve=ownership,mode -- "$pkg_dir/installer/." "$WORK_ROOT/usr/share/kavrion/installer/"
    find "$WORK_ROOT/usr/share/kavrion/scripts" "$WORK_ROOT/usr/share/kavrion/installer" \
        -type f \( -name '*.sh' -o -name 'x' -o -name 'xinstall' \) \
        -exec chmod 0755 {} +

    ln -sfn /usr/share/kavrion/scripts/bin/x "$WORK_ROOT/usr/bin/x"
    ln -sfn /usr/share/kavrion/installer/xinstall "$WORK_ROOT/usr/bin/xinstall"

    rm -rf -- "$WORK_ROOT/root/kavrion/repo"
    mkdir -p -- "$WORK_ROOT/root/kavrion/repo"
    cp -a --no-preserve=ownership -- "$KAVRION_REPO_DIR/." "$WORK_ROOT/root/kavrion/repo/"

    cat >"$WORK_ROOT/etc/xpm.conf" <<'EOF'
[options]
root_dir = "/"
db_path = "/var/lib/xpm"
cache_dir = "/var/cache/xpm/pkg"
log_file = "/var/log/xpm.log"
gpg_dir = "/etc/xpm/gnupg"
sig_level = "never"
database_sig_level = "never"
color = false
parallel_downloads = 5
shell_integration = false
alpm_hooks = false
architecture = "x86_64"
[[repo]]
name = "kavrion"
server = ["file:///root/kavrion/repo"]
sig_level = "never"
database_sig_level = "never"
[[repo]]
name = "core"
server = ["https://geo.mirror.pkgbuild.com/$repo/os/$arch"]
sig_level = "never"
database_sig_level = "never"
[[repo]]
name = "extra"
server = ["https://geo.mirror.pkgbuild.com/$repo/os/$arch"]
sig_level = "never"
database_sig_level = "never"
EOF

    install -Dm0644 "$pkg_dir/installer/kavrion-autoinstall.service" \
        "$WORK_ROOT/etc/systemd/system/kavrion-autoinstall.service"
    ln -sfn /etc/systemd/system/kavrion-autoinstall.service \
        "$WORK_ROOT/etc/systemd/system/multi-user.target.wants/kavrion-autoinstall.service"
    ln -sfn /usr/lib/systemd/system/NetworkManager.service \
        "$WORK_ROOT/etc/systemd/system/multi-user.target.wants/NetworkManager.service"
}

apply_users_skel() {
    local passwd_file="$WORK_ROOT/etc/passwd"
    [[ -f "$passwd_file" ]] || return 0
    log_info "Applying /etc/skel to live user homes"
    local user pass uid gid gecos home shell
    while IFS=: read -r user pass uid gid gecos home shell || [[ -n "${user:-}" ]]; do
        [[ "$uid" =~ ^[0-9]+$ ]] || continue
        (( uid >= 1000 && uid < 60000 )) || continue
        [[ -n "$home" && "$home" != "/" ]] || continue
        if ! validate_root_relative_path "$home"; then
            log_warn "Skipping user '$user' with unsafe home directory '$home'"
            continue
        fi
        local dest="$WORK_ROOT$home"
        if [[ ! -d "$dest" ]]; then
            mkdir -p -- "$dest"
            chmod 0750 -- "$dest"
        fi
        if [[ -d "$WORK_ROOT/etc/skel" ]]; then
            if ! cp -a --no-preserve=ownership --update=none -- "$WORK_ROOT/etc/skel/." "$dest/"; then
                log_warn "Failed to copy /etc/skel to $home"
            fi
        fi
        chmod 0750 -- "$dest"
        if (( EUID == 0 )); then
            chown -hR "$uid:$gid" -- "$dest"
        fi
    done <"$passwd_file"
}

apply_file_permissions() {
    if (( ${#file_permissions[@]} == 0 )); then
        return 0
    fi
    log_info "Applying file_permissions"
    local warned_chown=0
    local filename perms uid gid mode target recursive
    for filename in "${!file_permissions[@]}"; do
        perms="${file_permissions[$filename]}"
        IFS=':' read -r uid gid mode <<<"$perms"
        if ! validate_root_relative_path "$filename"; then
            die "unsafe file_permissions path: $filename"
        fi
        target="$WORK_ROOT$filename"
        if [[ ! -e "$target" && ! -L "$target" ]]; then
            log_warn "Cannot change permissions of '$target': file or directory does not exist"
            continue
        fi
        recursive=0
        if [[ "$filename" == */ ]]; then
            recursive=1
        fi
        if (( EUID == 0 )); then
            if (( recursive )); then
                chown -fhR -- "$uid:$gid" "$target"
            else
                chown -fh -- "$uid:$gid" "$target"
            fi
        elif (( ! warned_chown )); then
            log_warn "Non-root build: ownership changes from file_permissions are skipped (squashfs uses -all-root)"
            warned_chown=1
        fi
        if (( recursive )); then
            chmod -fR -- "$mode" "$target"
        elif [[ -L "$target" ]]; then
            chmod -fh -- "$mode" "$target" 2>/dev/null || true
        else
            chmod -f -- "$mode" "$target"
        fi
    done
}

check_initramfs_ucode() {
    NEED_EXTERNAL_UCODES=0
    if ! command -v bsdtar >/dev/null 2>&1; then
        log_warn "bsdtar not found; assuming initramfs does not embed microcode"
        NEED_EXTERNAL_UCODES=1
        return 0
    fi
    local initrd
    for initrd in "$WORK_ROOT"/boot/initramfs-*.img; do
        [[ -f "$initrd" ]] || continue
        if ! bsdtar -tf "$initrd" 'early_cpio' 'kernel/x86/microcode/*.bin' >/dev/null 2>&1; then
            NEED_EXTERNAL_UCODES=1
            log_debug "Initramfs lacks embedded microcode: $initrd"
            return 0
        fi
    done
    return 0
}

ensure_initramfs() {
    local boot="$WORK_ROOT/boot"
    mkdir -p -- "$boot"

    if [[ -n "${CLI_KERNEL:-}" ]]; then
        [[ -f "$CLI_KERNEL" ]] || die "kernel override does not exist: $CLI_KERNEL"
        install -Dm0644 -- "$CLI_KERNEL" "$boot/vmlinuz-linux"
    fi
    if [[ -n "${CLI_INITRAMFS:-}" ]]; then
        [[ -f "$CLI_INITRAMFS" ]] || die "initramfs override does not exist: $CLI_INITRAMFS"
        install -Dm0644 -- "$CLI_INITRAMFS" "$boot/initramfs-linux.img"
    fi

    if [[ ! -s "$boot/vmlinuz-linux" ]]; then
        die "live root is missing /boot/vmlinuz-linux; install the 'linux' package, provide --prebuilt-root with boot files, or pass --kernel FILE"
    fi
    if [[ ! -s "$boot/initramfs-linux.img" ]]; then
        if (( EUID == 0 )); then
            log_info "Building live initramfs in chroot with mkinitcpio -P"
            if command -v arch-chroot >/dev/null 2>&1; then
                if ! run_cmd arch-chroot "$WORK_ROOT" mkinitcpio -P; then
                    die "mkinitcpio -P failed in live root; check mkinitcpio-archiso or pass --initramfs FILE"
                fi
            else
                if ! run_cmd chroot "$WORK_ROOT" mkinitcpio -P; then
                    die "mkinitcpio -P failed in live root; check mkinitcpio-archiso or pass --initramfs FILE"
                fi
            fi
        else
            die "live root is missing /boot/initramfs-linux.img and rootless builds cannot run mkinitcpio in a chroot; pass --initramfs FILE or use --prebuilt-root with boot files"
        fi
    fi
    [[ -s "$boot/vmlinuz-linux" ]] || die "live kernel is missing or empty: $boot/vmlinuz-linux"
    [[ -s "$boot/initramfs-linux.img" ]] || die "live initramfs is missing or empty: $boot/initramfs-linux.img (pass --initramfs FILE if rootless)"
    check_initramfs_ucode
}

write_pkglist() {
    local out="$ISO_DIR/$INSTALL_DIR/pkglist.$ARCH.txt"
    mkdir -p -- "$(dirname -- "$out")"
    : >"$out"
    if [[ ! -d "$WORK_ROOT/var/lib/xpm/local" ]]; then
        log_debug "No xpm local database in live root; pkglist will be empty"
        return 0
    fi
    local xpm_bin=""
    xpm_bin="$(resolve_xpm_bin 2>/dev/null || true)"
    if [[ -z "$xpm_bin" ]]; then
        log_warn "xpm binary unavailable; pkglist will be empty"
        return 0
    fi
    local conf="$WORK_DIR/xpm.conf"
    if [[ ! -f "$conf" ]]; then
        conf="$WORK_DIR/xpm-query.conf"
        {
            printf '[options]\n'
            printf 'root_dir = "%s"\n' "$(toml_escape "$WORK_ROOT")"
            printf 'db_path = "%s"\n' "$(toml_escape "$WORK_ROOT/var/lib/xpm")"
            printf 'cache_dir = "%s"\n' "$(toml_escape "$WORK_DIR/xpm-cache")"
            printf 'log_file = "%s"\n' "$(toml_escape "$WORK_DIR/xpm.log")"
            printf 'gpg_dir = "/etc/xpm/gnupg"\n'
            printf 'sig_level = "never"\n'
            printf 'database_sig_level = "never"\n'
            printf 'color = false\n'
            printf 'shell_integration = false\n'
            printf 'alpm_hooks = false\n'
        } >"$conf"
    fi
    local tmp="$WORK_DIR/pkglist.tmp"
    if "$xpm_bin" query -c "$conf" -r "$WORK_ROOT" --no-confirm --no-color >"$tmp" 2>"$WORK_DIR/pkglist.err"; then
        mv -- "$tmp" "$out"
    else
        log_warn "xpm query failed; pkglist left empty (see $WORK_DIR/pkglist.err)"
        rm -f -- "$tmp"
        : >"$out"
    fi
}

update_os_release() {
    local osr="$WORK_ROOT/etc/os-release"
    if [[ -L "$osr" ]]; then
        local target
        target="$(readlink -- "$osr")"
        if [[ "$target" == /* ]]; then
            osr="$WORK_ROOT$target"
        else
            osr="$WORK_ROOT/etc/$target"
        fi
    elif [[ ! -e "$osr" ]]; then
        if [[ -e "$WORK_ROOT/usr/lib/os-release" || -L "$WORK_ROOT/usr/lib/os-release" ]]; then
            osr="$WORK_ROOT/usr/lib/os-release"
        fi
    fi
    local root_prefix osr_norm
    root_prefix="$(realpath -m -- "$WORK_ROOT")/"
    osr_norm="$(realpath -m -- "$osr")"
    if [[ "$osr_norm" != "$root_prefix"* ]]; then
        log_warn "os-release path is outside of the live root: $osr"
        return 0
    fi
    mkdir -p -- "$(dirname -- "$osr_norm")"
    if [[ -f "$osr_norm" ]]; then
        sed -i -- '/^IMAGE_ID=/d;/^IMAGE_VERSION=/d' "$osr_norm"
    fi
    printf 'IMAGE_ID=%s\nIMAGE_VERSION=%s\n' "$ISO_NAME" "$ISO_VERSION" >>"$osr_norm"
}

cleanup_rootfs() {
    log_info "Cleaning up live rootfs"
    rm -rf -- "$BOOT_DIR"
    mkdir -p -- "$BOOT_DIR"
    if [[ -d "$WORK_ROOT/boot" ]]; then
        cp -a --no-preserve=ownership -- "$WORK_ROOT/boot/." "$BOOT_DIR/"
        find "$WORK_ROOT/boot" -mindepth 1 -delete
    fi

    if [[ -d "$WORK_ROOT/var/lib/xpm/sync" ]]; then
        find "$WORK_ROOT/var/lib/xpm/sync" -mindepth 1 -delete
    fi
    if [[ -d "$WORK_ROOT/var/lib/xpm" ]]; then
        find "$WORK_ROOT/var/lib/xpm" -maxdepth 1 -type f -delete
    fi
    if [[ -d "$WORK_ROOT/var/lib/pacman" ]]; then
        find "$WORK_ROOT/var/lib/pacman" -maxdepth 1 -type f -delete
        if [[ -d "$WORK_ROOT/var/lib/pacman/sync" ]]; then
            find "$WORK_ROOT/var/lib/pacman/sync" -mindepth 1 -delete
        fi
    fi
    if [[ -d "$WORK_ROOT/var/cache/xpm/pkg" ]]; then
        find "$WORK_ROOT/var/cache/xpm/pkg" -mindepth 1 -delete
    fi
    if [[ -d "$WORK_ROOT/var/cache/pacman/pkg" ]]; then
        find "$WORK_ROOT/var/cache/pacman/pkg" -type f -delete
    fi
    if [[ -d "$WORK_ROOT/var/log" ]]; then
        find "$WORK_ROOT/var/log" -type f -delete
    fi
    if [[ -d "$WORK_ROOT/var/tmp" ]]; then
        find "$WORK_ROOT/var/tmp" -mindepth 1 -delete
        chmod 1777 -- "$WORK_ROOT/var/tmp" 2>/dev/null || true
    fi
    if [[ -d "$WORK_ROOT/tmp" ]]; then
        find "$WORK_ROOT/tmp" -mindepth 1 -delete
        chmod 1777 -- "$WORK_ROOT/tmp" 2>/dev/null || true
    fi
    find "$WORK_ROOT" \( -name '*.pacnew' -o -name '*.pacsave' -o -name '*.pacorig' \) -delete

    mkdir -p -- "$WORK_ROOT/etc"
    rm -f -- "$WORK_ROOT/etc/machine-id"
    printf 'uninitialized\n' | install -m 0444 /dev/stdin "$WORK_ROOT/etc/machine-id"

    rm -f -- "$WORK_ROOT/version"
    printf '%s\n' "$ISO_VERSION" | install -m 0644 /dev/stdin "$WORK_ROOT/version"

    update_os_release

    mkdir -p -- "$WORK_ROOT/usr/lib"
    touch -m -d "@$SOURCE_DATE_EPOCH" -- "$WORK_ROOT/usr/lib/clock-epoch"
}

build_squashfs() {
    local out_dir="$ISO_DIR/$INSTALL_DIR/$ARCH"
    local image="$out_dir/airootfs.sfs"
    mkdir -p -- "$out_dir"
    rm -f -- "$image"

    local -a opts=()
    local -a env_prefix=()
    if mksquashfs -help-section time 2>/dev/null | grep -q -- '-mkfs-time'; then
        opts+=(-mkfs-time "$SOURCE_DATE_EPOCH")
        env_prefix=(env -u SOURCE_DATE_EPOCH)
    fi
    if (( EUID != 0 )); then
        opts+=(-all-root)
    fi
    if (( VERBOSE == 0 )); then
        opts+=(-no-progress -quiet)
    fi

    log_info "Creating squashfs live image"
    run_cmd "${env_prefix[@]}" mksquashfs "$WORK_ROOT" "$image" -noappend \
        "${airootfs_image_tool_options[@]}" "${opts[@]}"
    [[ -s "$image" ]] || die "mksquashfs did not produce $image"

    log_info "Creating sha512 checksum for airootfs.sfs"
    (
        cd -- "$out_dir" || exit 1
        run_cmd sha512sum airootfs.sfs >airootfs.sha512
    )
}
