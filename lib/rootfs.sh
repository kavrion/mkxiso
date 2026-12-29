# shellcheck shell=bash
# Live root staging, xpm installation, Kavrion overlay, finalizers, cleanup and images.

ROOT_STRATEGY_EFFECTIVE="auto"
USERNS_CHROOT_AVAILABLE=0
FAKEROOT_AVAILABLE=0
ROOT_OWNERSHIP_STATE=""
ROOTLESS_OWNERSHIP_ACTIVE=0
EFFECTIVE_SCRIPTLETS="skip"
EFFECTIVE_ALPM_HOOKS=0
PKG_CACHE_DIR=""
KERNEL_IMAGE_NAME="vmlinuz-linux"
INITRAMFS_IMAGE_NAME="initramfs-linux.img"
KAVRION_LIVE_EFI_SRC=""
KAVRION_LIVE_INITRAMFS_SRC=""
KAVRION_OVERLAY_ONLINE_ACTIVE=0

init_paths() {
    WORK_ROOT="$WORK_DIR/$ARCH/airootfs"
    BOOT_DIR="$WORK_DIR/$ARCH/boot"
    BOOTSTRAP_PARENT="$WORK_DIR/$ARCH/bootstrap"
    BOOTSTRAP_ROOT="$BOOTSTRAP_PARENT/root.$ARCH"
    ISO_DIR="$WORK_DIR/iso"
    EFIBOOT_IMG="$WORK_DIR/efiboot.img"
    ESP_DIR="$WORK_DIR/esp"
    WORK_DONE_DIR="$WORK_DIR/run-once"
}

prepare_work_dir() {
    local profile_hash
    profile_hash="$(profile_digest "$PROFILE_DIR")"
    PROFILE_DIGEST="$profile_hash"

    if [[ -e "$WORK_DIR" ]]; then
        [[ -d "$WORK_DIR" ]] || die "work directory exists and is not a directory: $WORK_DIR"
        if (( ${RESUME:-0} > 0 )); then
            if [[ -f "$WORK_DIR/profile.sha256" ]]; then
                local old_hash
                old_hash="$(cat -- "$WORK_DIR/profile.sha256")"
                if [[ "$old_hash" != "$profile_hash" ]]; then
                    die "cannot resume: profile changed since the previous build (remove the work directory or start a new one)"
                fi
            elif [[ -f "$WORK_DIR/build_date" ]]; then
                log_warn "resuming work directory without a profile digest; continuing"
            fi
        else
            local stray=""
            stray="$(find "$WORK_DIR" -mindepth 1 -maxdepth 1 ! -name build_date -print -quit)"
            if [[ -n "$stray" ]]; then
                die "work directory is not empty: $WORK_DIR (use --resume or choose another -w)"
            fi
        fi
    else
        mkdir -p -- "$WORK_DIR"
    fi
    WORK_CREATED=1

    export SOURCE_DATE_EPOCH
    if [[ -f "$WORK_DIR/build_date" ]]; then
        local old_epoch
        old_epoch="$(tr -d '[:space:]' <"$WORK_DIR/build_date")"
        if [[ -n "${SOURCE_DATE_EPOCH_EXPLICIT:-}" && "$old_epoch" != "$SOURCE_DATE_EPOCH" ]]; then
            if (( ${RESUME:-0} > 0 )); then
                die "cannot resume: SOURCE_DATE_EPOCH differs from work/build_date ($old_epoch != $SOURCE_DATE_EPOCH)"
            fi
        fi
    fi
    printf '%s\n' "$SOURCE_DATE_EPOCH" >"$WORK_DIR/build_date"
    printf '%s\n' "$profile_hash" >"$WORK_DIR/profile.sha256"
    ISO_UUID="${iso_uuid_override:-$(date -u -d "@$SOURCE_DATE_EPOCH" +%Y-%m-%d-%H-%M-%S-00)}"
    SEARCH_FILENAME="/boot/${ISO_UUID}.uuid"

    init_paths
    mkdir -p -- "$WORK_DIR/tmp" "$WORK_DIR/logs" "$WORK_DIR/run-once" \
        "$WORK_DIR/xpm-cache" "$WORK_ROOT" "$ISO_DIR" "$OUT_DIR"
    EVENTS_LOG_FILE="$WORK_DIR/logs/events.jsonl"
    COMMAND_LOG="$WORK_DIR/logs/commands.log"
    : >"$EVENTS_LOG_FILE"
    : >"$COMMAND_LOG"
    if [[ -n "${CLI_CACHE_DIR:-}" ]]; then
        PKG_CACHE_DIR="$(realpath -m -- "$CLI_CACHE_DIR")"
    else
        PKG_CACHE_DIR="$WORK_DIR/xpm-cache"
    fi
    mkdir -p -- "$PKG_CACHE_DIR"
    mkdir -p -- "$ISO_DIR/$INSTALL_DIR" "$ISO_DIR/boot"
}

resolve_root_strategy() {
    local requested="${CLI_ROOT_MODE:-${root_strategy:-auto}}"
    if [[ -n "${MKXISO_ROOT_MODE:-}" && -z "${CLI_ROOT_MODE:-}" ]]; then
        requested="$MKXISO_ROOT_MODE"
    fi
    case "$requested" in
        auto|root|fakeroot|userns|none|strict) ;;
        *) die "invalid root mode: $requested" ;;
    esac
    if (( CLI_ALLOW_ROOTLESS )); then
        if [[ "$requested" == "root" || "$requested" == "strict" ]]; then
            log_warn "--allow-rootless overrides requested root strategy '$requested'"
            requested="none"
        fi
    fi
    if command -v fakeroot >/dev/null 2>&1; then
        FAKEROOT_AVAILABLE=1
    fi
    USERNS_CHROOT_AVAILABLE=0
    if (( EUID != 0 )) && command -v unshare >/dev/null 2>&1; then
        local probe_dir="$WORK_DIR/tmp/userns-probe"
        mkdir -p -- "$probe_dir"
        if unshare -Ur -m bash -c '
            set -e
            d="$1"
            mount -t tmpfs tmpfs "$d" >/dev/null 2>&1
            chroot "$d" /nonexistent >/dev/null 2>&1 || rc=$?
            rc="${rc:-0}"
            [[ "$rc" == "0" || "$rc" == "127" ]]
        ' _ "$probe_dir" >/dev/null 2>&1; then
            USERNS_CHROOT_AVAILABLE=1
        fi
        rmdir -- "$probe_dir" 2>/dev/null || true
    fi
    if (( EUID == 0 )); then
        ROOT_STRATEGY_EFFECTIVE="root"
        return 0
    fi
    case "$requested" in
        strict|root)
            if (( CLI_ALLOW_ROOTLESS )); then
                ROOT_STRATEGY_EFFECTIVE="none"
                log_warn "rootless build explicitly allowed (--allow-rootless); privileged stages are degraded"
            else
                die_precondition "root mode '$requested' requires EUID 0; rerun as root or pass --allow-rootless"
            fi
            ;;
        userns)
            if (( USERNS_CHROOT_AVAILABLE )); then
                ROOT_STRATEGY_EFFECTIVE="userns"
            elif (( CLI_ALLOW_ROOTLESS )); then
                ROOT_STRATEGY_EFFECTIVE="fakeroot"
                log_warn "user namespaces unavailable; falling back to fakeroot/none due to --allow-rootless"
                (( FAKEROOT_AVAILABLE )) || ROOT_STRATEGY_EFFECTIVE="none"
            else
                die_precondition "user namespace chroot is unavailable; use --root-mode=fakeroot/none or --allow-rootless"
            fi
            ;;
        fakeroot)
            if (( FAKEROOT_AVAILABLE )); then
                ROOT_STRATEGY_EFFECTIVE="fakeroot"
            elif (( CLI_ALLOW_ROOTLESS )); then
                ROOT_STRATEGY_EFFECTIVE="none"
            else
                die_precondition "fakeroot not found; install fakeroot or pass --allow-rootless"
            fi
            ;;
        none)
            ROOT_STRATEGY_EFFECTIVE="none"
            ;;
        auto)
            if (( USERNS_CHROOT_AVAILABLE )); then
                ROOT_STRATEGY_EFFECTIVE="userns"
            elif (( FAKEROOT_AVAILABLE )); then
                ROOT_STRATEGY_EFFECTIVE="fakeroot"
            else
                ROOT_STRATEGY_EFFECTIVE="none"
            fi
            ;;
    esac
    if (( EUID != 0 )) && [[ "$ROOT_STRATEGY_EFFECTIVE" != "fakeroot" && "$ROOT_STRATEGY_EFFECTIVE" != "userns" ]]; then
        log_warn "building without root in degraded mode ($ROOT_STRATEGY_EFFECTIVE); ownership/scriptlets are limited"
    fi
}

resolve_effective_policies() {
    local sc="${CLI_SCRIPTLET_MODE:-}"
    if [[ -z "$sc" ]]; then
        if [[ -n "${XPM_SCRIPTLET_MODE:-}" ]]; then
            sc="$XPM_SCRIPTLET_MODE"
        elif [[ -n "${PROFILE_SCRIPTLETS_DECLARED:-}" ]]; then
            sc="$PROFILE_SCRIPTLETS_DECLARED"
        else
            sc="skip"
        fi
    fi
    EFFECTIVE_SCRIPTLETS="$sc"
    local hooks="${CLI_ALPM_HOOKS:-}"
    if [[ -z "$hooks" ]]; then
        if [[ -n "${PROFILE_ALPM_HOOKS_DECLARED:-}" ]]; then
            hooks="$PROFILE_ALPM_HOOKS_DECLARED"
        else
            hooks="0"
        fi
    fi
    if is_truthy "$hooks"; then EFFECTIVE_ALPM_HOOKS=1; else EFFECTIVE_ALPM_HOOKS=0; fi
    if [[ "$EFFECTIVE_ALPM_HOOKS" == "1" ]] && ! root_can_chroot; then
        if (( CLI_ALLOW_ROOTLESS )); then
            log_warn "ALPM hooks requested but no chroot is available; skipping"
            EFFECTIVE_ALPM_HOOKS=0
        else
            die_precondition "ALPM hooks require root or user namespace chroot (pass --no-alpm-hooks or --allow-rootless)"
        fi
    fi
    if [[ "$EFFECTIVE_SCRIPTLETS" == "require" ]] && ! root_can_chroot; then
        if (( CLI_ALLOW_ROOTLESS )); then
            die_precondition "scriptlets=require cannot be degraded with --allow-rootless; use --scriptlet-mode skip"
        fi
        die_precondition "scriptlets=require needs a root or user namespace chroot (use --scriptlet-mode skip or run as root)"
    fi
}

root_can_chroot() {
    (( EUID == 0 )) && return 0
    (( USERNS_CHROOT_AVAILABLE )) || return 1
    case "$ROOT_STRATEGY_EFFECTIVE" in
        userns) return 0 ;;
        auto) return 0 ;;
        *) return 1 ;;
    esac
}

run_in_chroot() {
    local root="$1"
    shift
    local cmd="$*"
    if (( EUID == 0 )); then
        if command -v arch-chroot >/dev/null 2>&1; then
            arch-chroot "$root" sh -c "$cmd"
            return $?
        fi
        chroot "$root" /bin/sh -c "$cmd"
        return $?
    fi
    (( USERNS_CHROOT_AVAILABLE )) || return 125
    unshare -Ur -m -p -f bash -c '
        root="$1"
        cmd="$2"
        mkdir -p "$root/proc" "$root/sys" "$root/dev" "$root/run" "$root/tmp" 2>/dev/null || true
        mount -t proc proc "$root/proc" 2>/dev/null || true
        mount -t sysfs sys "$root/sys" 2>/dev/null || true
        mount --rbind /dev "$root/dev" 2>/dev/null || true
        mount -t tmpfs tmpfs "$root/run" 2>/dev/null || true
        mount -t tmpfs tmpfs "$root/tmp" 2>/dev/null || true
        chroot "$root" /bin/sh -c "$cmd"
    ' _ "$root" "$cmd"
}

kavrion_overlay_mode() {
    case "${kavrion_overlay:-yes}" in
        no|0|false|False|FALSE) printf 'no\n' ;;
        online|online-only|direct) printf 'online\n' ;;
        *) printf 'local\n' ;;
    esac
}

kavrion_enabled() {
    [[ "$(kavrion_overlay_mode)" != "no" ]]
}

kavrion_online_enabled() {
    [[ "$(kavrion_overlay_mode)" == "online" ]]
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

resolve_online_tool() {
    local env_name="$1" cli_name="$2" candidate
    local -a candidates=()
    if [[ -n "$cli_name" ]]; then
        case "$cli_name" in
            CLI_XPM_BIN) [[ -n "${CLI_XPM_BIN:-}" ]] && candidates+=("$CLI_XPM_BIN") ;;
            CLI_XPKG_BIN) [[ -n "${CLI_XPKG_BIN:-}" ]] && candidates+=("$CLI_XPKG_BIN") ;;
        esac
    fi
    if [[ -n "$env_name" && -n "${!env_name:-}" ]]; then
        candidates+=("${!env_name}")
    fi
    case "$env_name" in
        XPM_BIN)
            candidates+=(
                "$KAVRION_WORKSPACE/.local/target-packaging/release/xpm"
                "$KAVRION_WORKSPACE/target/release/xpm"
                "$KAVRION_WORKSPACE/repos/xpm/target/release/xpm"
            )
            ;;
        XPKG_BIN)
            candidates+=(
                "$KAVRION_WORKSPACE/.local/target-packaging/release/xpkg"
                "$KAVRION_WORKSPACE/target/release/xpkg"
                "$KAVRION_WORKSPACE/repos/xpkg/target/release/xpkg"
                "$KAVRION_WORKSPACE/cache/xpm/bundle/bin/xpkg"
            )
            ;;
        XPM_AUR_BIN)
            candidates+=(
                "$KAVRION_WORKSPACE/.local/target-packaging/release/xpm-aur"
                "$KAVRION_WORKSPACE/.local/target-integ/release/xpm-aur"
                "$KAVRION_WORKSPACE/target/release/xpm-aur"
                "$KAVRION_WORKSPACE/repos/xpm-aur/target/release/xpm-aur"
                "$KAVRION_WORKSPACE/cache/xpm/xpm-aur/bin/xpm-aur"
            )
            ;;
    esac
    local tool_name=""
    case "$env_name" in
        XPM_BIN) tool_name="xpm" ;;
        XPKG_BIN) tool_name="xpkg" ;;
        XPM_AUR_BIN) tool_name="xpm-aur" ;;
    esac
    if [[ -n "$tool_name" ]] && command -v "$tool_name" >/dev/null 2>&1; then
        candidates+=("$(command -v "$tool_name")")
    fi
    for candidate in "${candidates[@]}"; do
        [[ -n "$candidate" && -x "$candidate" ]] || continue
        realpath -e -- "$candidate"
        return 0
    done
    return 1
}

prepare_kavrion_online_assets() {
    local pkg_dir="$1"
    local need
    for need in "$pkg_dir/scripts" "$pkg_dir/installer" "$pkg_dir/policy/policy.toml"; do
        [[ -e "$need" ]] || die "missing Kavrion overlay source: $need"
    done

    KAVRION_REPO_DIR=""
    KAVRION_XPM_BIN="$(resolve_online_tool XPM_BIN CLI_XPM_BIN || true)"
    KAVRION_XPKG_BIN="$(resolve_online_tool XPKG_BIN CLI_XPKG_BIN || true)"
    KAVRION_XPM_AUR_BIN="$(resolve_online_tool XPM_AUR_BIN "" || true)"
    if [[ -z "$KAVRION_XPM_BIN" || -z "$KAVRION_XPKG_BIN" || -z "$KAVRION_XPM_AUR_BIN" ]]; then
        die "online Kavrion overlay requires xpm, xpkg and xpm-aur binaries (set XPM_BIN/XPKG_BIN/XPM_AUR_BIN or --xpm-bin/--xpkg-bin)"
    fi

    local efi="${KAVRION_ONLINE_KERNEL_EFI:-${KAVRION_KERNEL_EFI:-}}"
    if [[ -z "$efi" ]]; then
        local target_dir="${CARGO_TARGET_DIR:-$KAVRION_WORKSPACE/target}"
        local candidate
        for candidate in \
            "$target_dir/x86_64-unknown-uefi/release/kernel-uefi.efi" \
            "$KAVRION_WORKSPACE/target/x86_64-unknown-uefi/release/kernel-uefi.efi" \
            "$KAVRION_WORKSPACE/.local/target-packaging/x86_64-unknown-uefi/release/kernel-uefi.efi"; do
            if [[ -f "$candidate" ]]; then
                efi="$candidate"
                break
            fi
        done
    fi
    [[ -n "$efi" && -f "$efi" ]] || die "online Kavrion overlay requires kernel.efi (set KAVRION_KERNEL_EFI or build it with cargo xtask uefi --release)"
    [[ "$(head -c 2 -- "$efi" | od -An -tx1 | tr -d ' \n')" == "4d5a" ]] || die "Kavrion kernel image is not a PE/EFI binary: $efi"

    local initrd="${KAVRION_ONLINE_INITRAMFS:-${KAVRION_INITRAMFS:-}}"
    if [[ -z "$initrd" || ! -f "$initrd" ]]; then
        local build_dir="$WORK_DIR/kavrion-online-initramfs"
        log_info "Building Kavrion initramfs for the online overlay"
        run_cmd bash "$pkg_dir/initramfs/build.sh" "$build_dir" >/dev/null
        initrd="$build_dir/initramfs.cpio"
    fi
    [[ -s "$initrd" ]] || die "online Kavrion overlay requires initramfs.cpio"

    local version="${KAVRION_ONLINE_VERSION:-}"
    if [[ -z "$version" && -f "$pkg_dir/PKGBUILD" ]]; then
        version="$(sed -n 's/^pkgver=//p' "$pkg_dir/PKGBUILD" | head -1)"
    fi
    [[ -n "$version" ]] || version="0.1.0"

    KAVRION_ONLINE_KERNEL_EFI="$(realpath -e -- "$efi")"
    KAVRION_ONLINE_INITRAMFS="$(realpath -e -- "$initrd")"
    KAVRION_ONLINE_VERSION="$version"
    KAVRION_ONLINE_KERNEL_DIR="${version}-kavrion"
    log_debug "Kavrion online assets: xpm=$KAVRION_XPM_BIN xpkg=$KAVRION_XPKG_BIN xpm-aur=$KAVRION_XPM_AUR_BIN kernel=$KAVRION_ONLINE_KERNEL_EFI initramfs=$KAVRION_ONLINE_INITRAMFS version=$version"
}

prepare_kavrion_repo() {
    if ! kavrion_enabled; then
        log_info "Kavrion live overlay disabled"
        return 0
    fi
    local want_iso=0 want_netboot=0
    array_contains iso "${buildmodes[@]}" && want_iso=1
    array_contains netboot "${buildmodes[@]}" && want_netboot=1
    if (( ! want_iso && ! want_netboot )); then
        log_debug "Kavrion overlay not needed for bootstrap-only build"
        return 0
    fi

    KAVRION_WORKSPACE="${KAVRION_WORKSPACE:-$(cd -- "$SCRIPT_DIR/.." && pwd)}"
    local pkg_dir="$KAVRION_WORKSPACE/repos/packaging"
    [[ -d "$pkg_dir" ]] || die "Kavrion workspace not found at $KAVRION_WORKSPACE (missing repos/packaging)"

    local force_local=0
    if [[ -n "${CLI_KAVRION_REPO:-}" || -n "${KAVRION_REPO_OUT:-}" ]] || (( CLI_BUILD_KAVRION )); then
        force_local=1
    fi
    if kavrion_online_enabled && (( ! force_local )); then
        KAVRION_OVERLAY_ONLINE_ACTIVE=1
        prepare_kavrion_online_assets "$pkg_dir"
        return 0
    fi
    KAVRION_OVERLAY_ONLINE_ACTIVE=0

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
            "$KAVRION_WORKSPACE/cache/kavrion-repo/repo" \
            "$KAVRION_WORKSPACE/out/kavrion-iso/kavrion-repo"; do
            [[ -n "$candidate" && -d "$candidate" ]] || continue
            if KAVRION_REPO_DIR="$(resolve_kavrion_repo "$candidate")"; then
                break
            fi
            KAVRION_REPO_DIR=""
        done
        if [[ -z "${KAVRION_REPO_DIR:-}" ]]; then
            die "local Kavrion repo not found; run repos/packaging/tools/build-packages.sh, pass --kavrion-repo DIR, or use --no-kavrion"
        fi
    fi

    KAVRION_XPM_BIN=""
    if [[ -n "${CLI_XPM_BIN:-}" && -x "${CLI_XPM_BIN}" ]]; then
        KAVRION_XPM_BIN="$CLI_XPM_BIN"
    elif [[ -n "${XPM_BIN:-}" && -x "${XPM_BIN}" ]]; then
        KAVRION_XPM_BIN="$XPM_BIN"
    elif [[ -x "$KAVRION_WORKSPACE/repos/xpm/target/release/xpm" ]]; then
        KAVRION_XPM_BIN="$KAVRION_WORKSPACE/repos/xpm/target/release/xpm"
    elif command -v xpm >/dev/null 2>&1; then
        KAVRION_XPM_BIN="$(command -v xpm)"
    fi

    KAVRION_XPKG_BIN=""
    if [[ -n "${CLI_XPKG_BIN:-}" && -x "${CLI_XPKG_BIN}" ]]; then
        KAVRION_XPKG_BIN="$CLI_XPKG_BIN"
    elif [[ -n "${XPKG_BIN:-}" && -x "${XPKG_BIN}" ]]; then
        KAVRION_XPKG_BIN="$XPKG_BIN"
    elif [[ -x "$KAVRION_WORKSPACE/repos/xpkg/target/release/xpkg" ]]; then
        KAVRION_XPKG_BIN="$KAVRION_WORKSPACE/repos/xpkg/target/release/xpkg"
    elif [[ -x "$KAVRION_WORKSPACE/cache/xpm/bundle/bin/xpkg" ]]; then
        KAVRION_XPKG_BIN="$KAVRION_WORKSPACE/cache/xpm/bundle/bin/xpkg"
    elif command -v xpkg >/dev/null 2>&1; then
        KAVRION_XPKG_BIN="$(command -v xpkg)"
    fi

    if [[ -z "$KAVRION_XPM_BIN" || -z "$KAVRION_XPKG_BIN" ]]; then
        die "Kavrion overlay requires xpm and xpkg binaries (set XPM_BIN/XPKG_BIN, use --xpm-bin/--xpkg-bin, build repos/xpm and repos/xpkg, or use --no-kavrion)"
    fi
    log_debug "Kavrion repo: $KAVRION_REPO_DIR"
    log_debug "Kavrion xpm/xpkg: $KAVRION_XPM_BIN $KAVRION_XPKG_BIN"
}

generate_xpm_conf() {
    generate_xpm_conf_for "$WORK_ROOT" "$WORK_DIR/xpm.conf"
}

copy_prebuilt_root() {
    local src="$1"
    [[ -d "$src" ]] || die "prebuilt root is not a directory: $src"
    log_info "Copying prebuilt live root: $src"
    mkdir -p -- "$WORK_ROOT"
    cp -a --no-preserve=ownership -- "$src/." "$WORK_ROOT/"
}

stage_airootfs_overlay() {
    if [[ -d "$PROFILE_DIR/airootfs" ]]; then
        copy_tree_normalized "$PROFILE_DIR/airootfs" "$WORK_ROOT"
    else
        log_debug "Profile has no airootfs directory"
    fi
}

stage_profile_overlays() {
    local phase="$1"
    local -a dirs=()
    local dir
    if [[ "$phase" == "pre" ]]; then
        dirs=("${profile_overlays[@]}")
    else
        dirs=("${profile_overlays_after[@]}")
    fi
    for dir in "${dirs[@]}"; do
        [[ -n "$dir" && -d "$dir" ]] || continue
        log_info "Applying profile overlay: $(basename -- "$dir")"
        copy_tree_normalized "$dir" "$WORK_ROOT"
    done
}

stage_profile_overlay() {
    stage_airootfs_overlay
    stage_profile_overlays pre
    stage_target_image
}

stage_post_package_overlays() {
    stage_profile_overlays post
    stage_airootfs_overlay
    stage_target_image
}

stage_target_image() {
    [[ -n "${target_image:-}" ]] || return 0
    [[ -f "$target_image" ]] || die "target_image does not exist: $target_image"
    if ! validate_root_relative_path "$target_image_dest"; then
        die "unsafe target_image_dest: $target_image_dest"
    fi
    local dest="$WORK_ROOT$target_image_dest"
    if ! path_within "$WORK_ROOT" "$dest"; then
        die "target_image_dest escapes live root: $target_image_dest"
    fi
    mkdir -p -- "$(dirname -- "$dest")"
    install -m0644 -- "$target_image" "$dest"
    log_info "Staged target image at $target_image_dest"
}

run_profile_hooks() {
    local stage="$1"
    local var="hooks_${stage}"
    local -n hooks_ref="$var"
    local script
    for script in "${hooks_ref[@]}"; do
        [[ -n "$script" ]] || continue
        [[ -f "$script" ]] || die "hook script does not exist: $script"
        log_info "Running profile hook ($stage): $(basename -- "$script")"
        if ! env -i \
            PATH="/usr/local/bin:/usr/bin:/bin" \
            HOME="${HOME:-/tmp}" \
            LC_ALL=C.UTF-8 \
            TZ=UTC \
            MKXISO_STAGE="$stage" \
            MKXISO_PROFILE_DIR="$PROFILE_DIR" \
            MKXISO_WORK_DIR="$WORK_DIR" \
            MKXISO_ROOTFS="$WORK_ROOT" \
            MKXISO_ISO_DIR="$ISO_DIR" \
            MKXISO_OUT_DIR="$OUT_DIR" \
            MKXISO_ARCH="$ARCH" \
            MKXISO_SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" \
            bash "$script"; then
            die "profile hook failed ($stage): $script"
        fi
    done
    unset -n hooks_ref
}

resolve_xpm_bin() {
    if [[ -n "${CLI_XPM_BIN:-}" && -x "${CLI_XPM_BIN}" ]]; then
        printf '%s\n' "$CLI_XPM_BIN"
        return 0
    fi
    if [[ -n "${XPM_BIN:-}" && -x "${XPM_BIN}" ]]; then
        printf '%s\n' "$XPM_BIN"
        return 0
    fi
    if command -v xpm >/dev/null 2>&1; then
        command -v xpm
        return 0
    fi
    die "xpm binary not found (set XPM_BIN, --xpm-bin, or put xpm in PATH)"
}

xpm_sync() {
    local xpm_bin="$1"
    local conf="$2"
    run_cmd "$xpm_bin" --config "$conf" --no-confirm --no-color \
        --no-shell-integration --no-alpm-hooks sync
}

xpm_install_into() {
    local xpm_bin="$1"
    local conf="$2"
    local root="$3"
    local scriptlet_mode="$4"
    shift 4
    local -a global_args=(
        --config "$conf" --root "$root"
        --dbpath "$root/var/lib/xpm" --cachedir "$PKG_CACHE_DIR"
        --no-confirm --no-color --no-shell-integration
    )
    if [[ "$scriptlet_mode" == "skip" ]]; then
        global_args+=(--noscriptlet)
    else
        global_args+=(--scriptlets "$scriptlet_mode")
    fi
    if [[ "${EFFECTIVE_ALPM_HOOKS:-0}" != "1" ]]; then
        global_args+=(--no-alpm-hooks)
    fi
    local -a prefix=()
    if (( EUID != 0 )) && [[ "$scriptlet_mode" != "skip" ]]; then
        if [[ "$ROOT_STRATEGY_EFFECTIVE" == "userns" ]] && (( USERNS_CHROOT_AVAILABLE )); then
            prefix=(unshare -Ur -m --)
        fi
    fi
    run_cmd "${prefix[@]}" "$xpm_bin" "${global_args[@]}" \
        install --needed --as-explicit "$@"
}

prepare_root_dirs() {
    local root="$1"
    mkdir -p -- "$root/etc/xpm/gnupg" "$root/var/lib/xpm" "$root/var/cache/xpm/pkg" \
        "$root/var/log" "$root/var/tmp" "$root/tmp" "$root/usr/bin" "$root/etc"
}

resolve_scriptlet_policy_for_root() {
    local mode="$1"
    local -a result=()
    case "$mode" in
        skip)
            result=(--noscriptlet)
            ;;
        require)
            if ! root_can_chroot; then
                die_precondition "scriptlets=require needs a root or user namespace chroot (or use --scriptlet-mode skip / --allow-rootless)"
            fi
            result=(--scriptlets require)
            ;;
        auto)
            if (( EUID == 0 )); then
                result=(--scriptlets auto)
            elif (( USERNS_CHROOT_AVAILABLE )) && [[ "$ROOT_STRATEGY_EFFECTIVE" == "userns" ]]; then
                result=(--scriptlets auto)
            else
                log_info "Rootless build: xpm scriptlets are skipped"
                result=(--noscriptlet)
            fi
            ;;
    esac
    REPLY_LIST=("${result[@]}")
}

install_packages_xpm() {
    local xpm_bin
    xpm_bin="$(resolve_xpm_bin)"
    local conf="$WORK_DIR/xpm.conf"
    [[ -f "$conf" ]] || die "internal error: missing generated xpm config $conf"
    prepare_root_dirs "$WORK_ROOT"
    if [[ "${package_siglevel:-required}" != "never" || ${#keyring_keys[@]} -gt 0 ]]; then
        prepare_keyring "$WORK_ROOT/etc/xpm/gnupg" "$WORK_ROOT"
    fi

    local effective_mode="$EFFECTIVE_SCRIPTLETS"
    if [[ "$effective_mode" == "require" ]] && ! root_can_chroot; then
        die_precondition "scriptlets=require needs a root or user namespace chroot (use skip or --allow-rootless)"
    elif [[ "$effective_mode" == "auto" ]] && (( EUID != 0 )) \
        && ! { (( USERNS_CHROOT_AVAILABLE )) && [[ "$ROOT_STRATEGY_EFFECTIVE" == "userns" ]]; }; then
        log_info "Rootless build: xpm scriptlets are skipped"
        effective_mode="skip"
    fi
    local -a scriptlet_args=()
    if [[ "$effective_mode" == "skip" ]]; then
        scriptlet_args=(--noscriptlet)
    else
        scriptlet_args=(--scriptlets "$effective_mode")
    fi

    log_info "Synchronizing xpm package databases"
    if ! xpm_sync "$xpm_bin" "$conf"; then
        die "xpm sync failed; check repositories in $XPM_CONF"
    fi

    local -a bootstrap_list=("${package_bootstrap[@]}")
    if (( ${#bootstrap_list[@]} > 0 )); then
        log_info "Bootstrapping live root with xpm (${bootstrap_list[*]})"
        if ! xpm_install_into "$xpm_bin" "$conf" "$WORK_ROOT" skip \
            "${bootstrap_list[@]}"; then
            die "xpm bootstrap phase failed"
        fi
    fi

    if (( ${#PACKAGE_LIST[@]} == 0 )); then
        log_warn "package list is empty; skipping main xpm installation"
    else
        log_info "Installing ${#PACKAGE_LIST[@]} package(s) with xpm"
        local -a prefix_args=()
        if (( EUID != 0 )) && [[ "$effective_mode" != "skip" ]] \
            && [[ "$ROOT_STRATEGY_EFFECTIVE" == "userns" ]] && (( USERNS_CHROOT_AVAILABLE )); then
            prefix_args=(unshare -Ur -m --)
        fi
        if ! run_cmd "${prefix_args[@]}" "$xpm_bin" --config "$conf" --root "$WORK_ROOT" \
            --dbpath "$WORK_ROOT/var/lib/xpm" --cachedir "$PKG_CACHE_DIR" \
            --no-confirm --no-color --no-shell-integration --no-alpm-hooks \
            install --needed --as-explicit "${scriptlet_args[@]}" "${PACKAGE_LIST[@]}"; then
            die "xpm package installation failed"
        fi
    fi

    if [[ "${package_siglevel:-required}" != "never" || ${#keyring_keys[@]} -gt 0 ]]; then
        prepare_keyring "$WORK_ROOT/etc/xpm/gnupg" "$WORK_ROOT"
    fi
    log_debug "Package transaction complete"
}

run_finalizer_id() {
    local id="$1"
    local root="$WORK_ROOT"
    case "$id" in
        ldconfig)
            if [[ -e "$root/etc/ld.so.conf" || -x "$root/sbin/ldconfig" || -x "$root/usr/sbin/ldconfig" ]]; then
                if root_can_chroot; then
                    run_in_chroot "$root" 'if command -v ldconfig >/dev/null 2>&1; then ldconfig; fi' || log_warn "ldconfig finalizer failed"
                elif command -v ldconfig >/dev/null 2>&1 && [[ -e "$root/etc/ld.so.conf" ]]; then
                    run_cmd ldconfig -r "$root" >/dev/null 2>&1 || log_warn "ldconfig -r failed"
                else
                    log_debug "ldconfig finalizer skipped (no chroot/host alternative)"
                fi
            fi
            ;;
        sysusers)
            if [[ -d "$root/usr/lib/sysusers.d" || -d "$root/etc/sysusers.d" ]]; then
                if root_can_chroot; then
                    run_in_chroot "$root" 'if command -v systemd-sysusers >/dev/null 2>&1; then systemd-sysusers; fi' || log_warn "sysusers finalizer failed"
                elif command -v systemd-sysusers >/dev/null 2>&1; then
                    run_cmd systemd-sysusers --root="$root" >/dev/null 2>&1 || log_warn "systemd-sysusers --root failed"
                else
                    log_debug "sysusers finalizer skipped"
                fi
            fi
            ;;
        tmpfiles)
            if [[ -d "$root/usr/lib/tmpfiles.d" || -d "$root/etc/tmpfiles.d" ]]; then
                if root_can_chroot; then
                    run_in_chroot "$root" 'if command -v systemd-tmpfiles >/dev/null 2>&1; then systemd-tmpfiles --create; fi' || log_warn "tmpfiles finalizer failed"
                elif command -v systemd-tmpfiles >/dev/null 2>&1; then
                    run_cmd systemd-tmpfiles --root="$root" --create >/dev/null 2>&1 || log_warn "systemd-tmpfiles --root failed"
                else
                    log_debug "tmpfiles finalizer skipped"
                fi
            fi
            ;;
        ca-trust)
            if [[ -x "$root/usr/bin/update-ca-trust" || -x "$root/usr/sbin/update-ca-trust" ]]; then
                if root_can_chroot; then
                    run_in_chroot "$root" 'update-ca-trust' || log_warn "ca-trust finalizer failed"
                else
                    log_warn "ca-trust finalizer requires chroot; skipped"
                fi
            fi
            ;;
        hwdb)
            if [[ -d "$root/usr/lib/udev/hwdb.d" || -d "$root/etc/udev/hwdb.d" ]]; then
                if root_can_chroot; then
                    run_in_chroot "$root" 'if command -v systemd-hwdb >/dev/null 2>&1; then systemd-hwdb update; fi' || log_warn "hwdb finalizer failed"
                elif command -v systemd-hwdb >/dev/null 2>&1; then
                    run_cmd systemd-hwdb --root="$root" update >/dev/null 2>&1 || log_warn "systemd-hwdb --root failed"
                fi
            fi
            ;;
        journal-catalog)
            if [[ -d "$root/usr/lib/systemd/catalog" ]]; then
                if root_can_chroot; then
                    run_in_chroot "$root" 'if command -v journalctl >/dev/null 2>&1; then journalctl --update-catalog; fi' || log_warn "journal-catalog finalizer failed"
                fi
            fi
            ;;
        locale)
            if [[ -f "$root/etc/locale.gen" ]]; then
                if root_can_chroot; then
                    run_in_chroot "$root" 'if command -v locale-gen >/dev/null 2>&1; then locale-gen; fi' || log_warn "locale finalizer failed"
                fi
            fi
            ;;
        depmod)
            local kver="" pbase
            local moddir
            for moddir in "$root"/usr/lib/modules/*; do
                [[ -d "$moddir" ]] || continue
                if [[ -f "$moddir/pkgbase" ]]; then
                    pbase="$(tr -d '[:space:]' <"$moddir/pkgbase")"
                    if [[ "$pbase" == "${live_kernel_pkgbase:-linux}" ]]; then
                        kver="$(basename -- "$moddir")"
                        break
                    fi
                fi
            done
            if [[ -n "$kver" ]]; then
                if root_can_chroot; then
                    run_in_chroot "$root" "if command -v depmod >/dev/null 2>&1; then depmod -a $kver; fi" || log_warn "depmod finalizer failed"
                elif command -v depmod >/dev/null 2>&1; then
                    run_cmd depmod -b "$root" -a "$kver" >/dev/null 2>&1 || log_warn "depmod -b failed"
                fi
            fi
            ;;
        schemas)
            if [[ -d "$root/usr/share/glib-2.0/schemas" ]] && root_can_chroot; then
                run_in_chroot "$root" 'if command -v glib-compile-schemas >/dev/null 2>&1; then glib-compile-schemas /usr/share/glib-2.0/schemas; fi' || log_warn "schemas finalizer failed"
            fi
            ;;
        desktop-db)
            if [[ -x "$root/usr/bin/update-desktop-database" ]] && root_can_chroot; then
                run_in_chroot "$root" 'update-desktop-database -q /usr/share/applications' || log_warn "desktop-db finalizer failed"
            fi
            ;;
        icon-cache)
            if [[ -x "$root/usr/bin/gtk-update-icon-cache" ]] && root_can_chroot; then
                run_in_chroot "$root" 'gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor' || log_warn "icon-cache finalizer failed"
            fi
            ;;
        fontconfig)
            if [[ -x "$root/usr/bin/fc-cache" ]] && root_can_chroot; then
                run_in_chroot "$root" 'fc-cache -f' || log_warn "fontconfig finalizer failed"
            fi
            ;;
        customize_airootfs)
            if [[ -f "$root/root/customize_airootfs.sh" ]]; then
                if root_can_chroot; then
                    log_warn "running deprecated customize_airootfs.sh in chroot"
                    run_in_chroot "$root" 'sh /root/customize_airootfs.sh' || die "customize_airootfs.sh failed"
                    rm -f -- "$root/root/customize_airootfs.sh"
                else
                    log_warn "rootless build: skipping deprecated customize_airootfs.sh"
                fi
            fi
            ;;
        *)
            die "unknown finalizer: $id"
            ;;
    esac
}

run_finalizers() {
    local -a expanded=()
    local -a configured=()
    if (( ${#finalizers[@]} > 0 )); then
        configured=("${finalizers[@]}")
    else
        configured=('default')
    fi
    local item
    for item in "${configured[@]}"; do
        if [[ "$item" == "none" ]]; then
            expanded=()
            continue
        fi
        if [[ "$item" == "default" ]]; then
            expanded+=(ldconfig sysusers tmpfiles ca-trust hwdb journal-catalog locale depmod customize_airootfs)
        else
            expanded+=("$item")
        fi
    done
    array_unique expanded expanded 2>/dev/null || true
    if (( ${#expanded[@]} == 0 )); then
        log_debug "No finalizers configured"
        return 0
    fi
    log_info "Running finalizers (${expanded[*]})"
    for item in "${expanded[@]}"; do
        run_finalizer_id "$item"
    done
}

finalize_live_root() {
    run_finalizers
}

apply_kavrion_online_overlay() {
    local pkg_dir="$KAVRION_WORKSPACE/repos/packaging"
    [[ -d "$pkg_dir/scripts" && -d "$pkg_dir/installer" ]] || die "missing Kavrion overlay source under $pkg_dir"
    [[ -n "${KAVRION_ONLINE_KERNEL_EFI:-}" && -s "$KAVRION_ONLINE_KERNEL_EFI" ]] || die "internal error: online kernel.efi not prepared"
    [[ -n "${KAVRION_ONLINE_INITRAMFS:-}" && -s "$KAVRION_ONLINE_INITRAMFS" ]] || die "internal error: online initramfs.cpio not prepared"

    log_info "Applying online Kavrion live overlay (no local package repository)"
    if [[ -n "${KAVRION_FAST_ZSTD:-}" && -s "$KAVRION_FAST_ZSTD" ]]; then
        install -d -m0755 "$WORK_ROOT/usr/lib/kavrion"
        install -m0755 "$KAVRION_FAST_ZSTD" "$WORK_ROOT/usr/lib/kavrion/fast-zstd"
    fi
    install -d -m0755 \
        "$WORK_ROOT/usr/bin" \
        "$WORK_ROOT/usr/share/kavrion" \
        "$WORK_ROOT/usr/share/kavrion/kernel-policy" \
        "$WORK_ROOT/usr/lib/kavrion/kernel-policy" \
        "$WORK_ROOT/etc" \
        "$WORK_ROOT/etc/xpm/gnupg" \
        "$WORK_ROOT/etc/xpm/keyring" \
        "$WORK_ROOT/etc/systemd/system/multi-user.target.wants"

    install -m0755 "$KAVRION_XPM_BIN" "$WORK_ROOT/usr/bin/xpm"
    install -m0755 "$KAVRION_XPKG_BIN" "$WORK_ROOT/usr/bin/xpkg"
    install -m0755 "$KAVRION_XPM_AUR_BIN" "$WORK_ROOT/usr/bin/xpm-aur"

    rm -rf -- "$WORK_ROOT/usr/share/kavrion/scripts" "$WORK_ROOT/usr/share/kavrion/installer"
    mkdir -p -- "$WORK_ROOT/usr/share/kavrion/scripts" "$WORK_ROOT/usr/share/kavrion/installer"
    cp -a --no-preserve=ownership,mode,timestamps,xattr -- "$pkg_dir/scripts/." "$WORK_ROOT/usr/share/kavrion/scripts/"
    cp -a --no-preserve=ownership,mode,timestamps,xattr -- "$pkg_dir/installer/." "$WORK_ROOT/usr/share/kavrion/installer/"
    find "$WORK_ROOT/usr/share/kavrion/scripts" "$WORK_ROOT/usr/share/kavrion/installer" \
        -type f \( -name '*.sh' -o -name 'x' -o -name 'xinstall' \) \
        -exec chmod 0755 {} +

    ln -sfn /usr/share/kavrion/scripts/bin/x "$WORK_ROOT/usr/bin/x"
    ln -sfn /usr/share/kavrion/installer/xinstall "$WORK_ROOT/usr/bin/xinstall"

    local kdir="$WORK_ROOT/usr/share/kavrion/kernel/$KAVRION_ONLINE_KERNEL_DIR"
    rm -rf -- "$WORK_ROOT/usr/share/kavrion/kernel"/*-kavrion "$WORK_ROOT/usr/share/kavrion/kernel/current"
    mkdir -p -- "$kdir"
    install -m0644 "$KAVRION_ONLINE_KERNEL_EFI" "$kdir/kernel.efi"
    install -m0644 "$KAVRION_ONLINE_INITRAMFS" "$kdir/initramfs.cpio"
    if [[ -n "${KAVRION_ONLINE_KBI:-}" && -s "$KAVRION_ONLINE_KBI" ]]; then
        install -m0644 "$KAVRION_ONLINE_KBI" "$kdir/kavrion-${KAVRION_ONLINE_VERSION}.efi"
    fi
    printf '%s\n' "$KAVRION_ONLINE_VERSION" > "$kdir/version"
    printf '%s\n' "1" > "$kdir/abi"
    printf '%s\n' "$ARCH" > "$kdir/arch"
    printf '%s\n' "KMA 1" > "$kdir/module-abi"
    printf '%s\n' "kavrion-kernel" > "$kdir/pkgbase"
    chmod 0644 "$kdir/version" "$kdir/abi" "$kdir/arch" "$kdir/module-abi" "$kdir/pkgbase"
    ln -sfn "$KAVRION_ONLINE_KERNEL_DIR" "$WORK_ROOT/usr/share/kavrion/kernel/current"

    install -m0644 "$pkg_dir/policy/policy.toml" \
        "$WORK_ROOT/usr/share/kavrion/kernel-policy/policy.toml"
    printf 'schema=1\npolicy=policy.toml\n' > "$WORK_ROOT/usr/lib/kavrion/kernel-policy/schema.txt"
    cat > "$WORK_ROOT/usr/lib/kavrion/kernel-policy/README" <<'EOF'
Kavrion kernel policy (data only).

xpm reads /usr/share/kavrion/kernel-policy/policy.toml, applies
/etc/kavrion/kernel-policy.d/*.toml overrides and selects the profile
from /etc/kavrion/profile (kavrion or arch-compat). Both profiles use
the official userland repositories; compatibility kernels stay blocked.
EOF
    chmod 0644 "$WORK_ROOT/usr/lib/kavrion/kernel-policy/schema.txt" \
        "$WORK_ROOT/usr/lib/kavrion/kernel-policy/README"

    if [[ ! -f "$WORK_ROOT/etc/xpm.conf" ]]; then
        generate_live_xpm_conf "$WORK_ROOT/etc/xpm.conf"
    fi
    chmod 0644 -- "$WORK_ROOT/etc/xpm.conf"

    if [[ -f "$pkg_dir/installer/kavrion-autoinstall.service" ]]; then
        install -Dm0644 "$pkg_dir/installer/kavrion-autoinstall.service" \
            "$WORK_ROOT/etc/systemd/system/kavrion-autoinstall.service"
        ln -sfn /etc/systemd/system/kavrion-autoinstall.service \
            "$WORK_ROOT/etc/systemd/system/multi-user.target.wants/kavrion-autoinstall.service"
    fi
    ln -sfn /usr/lib/systemd/system/NetworkManager.service \
        "$WORK_ROOT/etc/systemd/system/multi-user.target.wants/NetworkManager.service"
}

apply_kavrion_overlay() {
    if ! kavrion_enabled; then
        return 0
    fi
    local want_iso=0 want_netboot=0
    array_contains iso "${buildmodes[@]}" && want_iso=1
    array_contains netboot "${buildmodes[@]}" && want_netboot=1
    if (( ! want_iso && ! want_netboot )); then
        return 0
    fi
    if (( KAVRION_OVERLAY_ONLINE_ACTIVE )); then
        apply_kavrion_online_overlay
        return 0
    fi
    [[ -n "${KAVRION_REPO_DIR:-}" ]] || die "internal error: Kavrion repo not prepared"
    local pkg_dir="$KAVRION_WORKSPACE/repos/packaging"
    local need
    for need in "$pkg_dir/scripts" "$pkg_dir/installer"; do
        [[ -e "$need" ]] || die "missing Kavrion overlay source: $need"
    done

    log_info "Applying Kavrion live overlay"
    install -d -m0755 \
        "$WORK_ROOT/usr/bin" \
        "$WORK_ROOT/usr/share/kavrion" \
        "$WORK_ROOT/root/kavrion/repo" \
        "$WORK_ROOT/etc" \
        "$WORK_ROOT/etc/xpm/gnupg" \
        "$WORK_ROOT/etc/systemd/system/multi-user.target.wants"

    install -m0755 "$KAVRION_XPM_BIN" "$WORK_ROOT/usr/bin/xpm"
    install -m0755 "$KAVRION_XPKG_BIN" "$WORK_ROOT/usr/bin/xpkg"

    rm -rf -- "$WORK_ROOT/usr/share/kavrion/scripts" "$WORK_ROOT/usr/share/kavrion/installer"
    mkdir -p -- "$WORK_ROOT/usr/share/kavrion/scripts" "$WORK_ROOT/usr/share/kavrion/installer"
    cp -a --no-preserve=ownership,mode,timestamps,xattr -- "$pkg_dir/scripts/." "$WORK_ROOT/usr/share/kavrion/scripts/"
    cp -a --no-preserve=ownership,mode,timestamps,xattr -- "$pkg_dir/installer/." "$WORK_ROOT/usr/share/kavrion/installer/"
    find "$WORK_ROOT/usr/share/kavrion/scripts" "$WORK_ROOT/usr/share/kavrion/installer" \
        -type f \( -name '*.sh' -o -name 'x' -o -name 'xinstall' \) \
        -exec chmod 0755 {} +

    ln -sfn /usr/share/kavrion/scripts/bin/x "$WORK_ROOT/usr/bin/x"
    ln -sfn /usr/share/kavrion/installer/xinstall "$WORK_ROOT/usr/bin/xinstall"

    rm -rf -- "$WORK_ROOT/root/kavrion/repo"
    mkdir -p -- "$WORK_ROOT/root/kavrion/repo"
    cp -a --no-preserve=ownership -- "$KAVRION_REPO_DIR/." "$WORK_ROOT/root/kavrion/repo/"

    if [[ ! -f "$WORK_ROOT/etc/xpm.conf" ]]; then
        generate_live_xpm_conf "$WORK_ROOT/etc/xpm.conf"
    fi
    chmod 0644 -- "$WORK_ROOT/etc/xpm.conf"

    if [[ -f "$pkg_dir/installer/kavrion-autoinstall.service" ]]; then
        install -Dm0644 "$pkg_dir/installer/kavrion-autoinstall.service" \
            "$WORK_ROOT/etc/systemd/system/kavrion-autoinstall.service"
        ln -sfn /etc/systemd/system/kavrion-autoinstall.service \
            "$WORK_ROOT/etc/systemd/system/multi-user.target.wants/kavrion-autoinstall.service"
    fi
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
        if ! path_within "$WORK_ROOT" "$dest"; then
            log_warn "Skipping user '$user' with escaping home directory '$home'"
            continue
        fi
        if [[ ! -d "$dest" ]]; then
            mkdir -p -- "$dest"
            chmod 0750 -- "$dest"
        fi
        if [[ -d "$WORK_ROOT/etc/skel" ]]; then
            if ! cp -a --no-preserve=ownership --update=none -- "$WORK_ROOT/etc/skel/." "$dest/" 2>/dev/null; then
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
    local filename perms uid gid mode target recursive parent_real root_real
    root_real="$(realpath -m -- "$WORK_ROOT")"
    for filename in "${!file_permissions[@]}"; do
        perms="${file_permissions[$filename]}"
        IFS=':' read -r uid gid mode <<<"$perms"
        if ! validate_root_relative_path "$filename"; then
            die "unsafe file_permissions path: $filename"
        fi
        target="$WORK_ROOT$filename"
        parent_real="$(realpath -m -- "$(dirname -- "$target")")"
        if [[ "$parent_real" != "$root_real" && "$parent_real" != "$root_real"/* ]]; then
            die "file_permissions path escapes live root: $filename"
        fi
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
            log_warn "Non-root build: ownership changes from file_permissions are simulated with fakeroot when available"
            warned_chown=1
        fi
        if (( recursive )); then
            find -P "$target" \( -type f -o -type d \) -exec chmod -f "$mode" {} +
        elif [[ -L "$target" ]]; then
            chmod -fh -- "$mode" "$target" 2>/dev/null || true
        else
            chmod -f -- "$mode" "$target"
        fi
    done
}

generate_ownership_script() {
    local root="$1"
    local script="$2"
    local root_real
    root_real="$(realpath -m -- "$root")"
    mkdir -p -- "$(dirname -- "$script")"
    {
        printf '#!/usr/bin/env bash\n'
        printf 'set -u\n'
        printf 'chown -hR -- 0:0 %q 2>/dev/null || true\n' "$root"
        local filename perms uid gid mode target recursive
        for filename in "${!file_permissions[@]}"; do
            perms="${file_permissions[$filename]}"
            IFS=':' read -r uid gid mode <<<"$perms"
            validate_root_relative_path "$filename" || continue
            target="$root$filename"
            recursive=0
            [[ "$filename" == */ ]] && recursive=1
            if (( recursive )); then
                printf 'if [[ -e %q || -L %q ]]; then chown -fhR -- %q %q 2>/dev/null || true; fi\n' \
                    "$target" "$target" "$uid:$gid" "$target"
            else
                printf 'if [[ -e %q || -L %q ]]; then chown -fh -- %q %q 2>/dev/null || true; fi\n' \
                    "$target" "$target" "$uid:$gid" "$target"
            fi
        done
    } >"$script"
    chmod 0700 -- "$script"
}

prepare_fakeroot_state() {
    local root="$1"
    local state="$2"
    ROOT_OWNERSHIP_STATE=""
    ROOTLESS_OWNERSHIP_ACTIVE=0
    if (( EUID == 0 )); then
        return 0
    fi
    if [[ "$ROOT_STRATEGY_EFFECTIVE" == "none" ]] || (( ! FAKEROOT_AVAILABLE )); then
        return 0
    fi
    local script="$WORK_DIR/tmp/ownership-$(basename -- "$root").sh"
    generate_ownership_script "$root" "$script"
    rm -f -- "$state"
    if ! run_cmd fakeroot -s "$state" -- bash "$script" >/dev/null 2>&1; then
        log_warn "fakeroot ownership simulation failed; falling back to -all-root images"
        rm -f -- "$state"
        return 0
    fi
    ROOT_OWNERSHIP_STATE="$state"
    ROOTLESS_OWNERSHIP_ACTIVE=1
    log_debug "Prepared fakeroot ownership state: $state"
}

run_image_tool_prefix() {
    if (( EUID != 0 )) && (( USERNS_CHROOT_AVAILABLE )); then
        printf '%s\0' unshare -Ur -m --
    fi
    if [[ -n "${ROOT_OWNERSHIP_STATE:-}" && -f "$ROOT_OWNERSHIP_STATE" ]]; then
        printf '%s\0' fakeroot -i "$ROOT_OWNERSHIP_STATE" --
    fi
}

run_image_tool() {
    local -a prefix=()
    if (( EUID != 0 )) && (( USERNS_CHROOT_AVAILABLE )); then
        prefix+=(unshare -Ur -m --)
    fi
    if [[ -n "${ROOT_OWNERSHIP_STATE:-}" && -f "$ROOT_OWNERSHIP_STATE" ]]; then
        prefix+=(fakeroot -i "$ROOT_OWNERSHIP_STATE" --)
    fi
    run_cmd "${prefix[@]}" "$@"
}

check_initramfs_ucode() {
    NEED_EXTERNAL_UCODES=0
    if [[ "${ARCH}" != "x86_64" ]]; then
        return 0
    fi
    if ! command -v bsdtar >/dev/null 2>&1; then
        log_warn "bsdtar not found; assuming initramfs does not embed microcode"
        NEED_EXTERNAL_UCODES=1
        return 0
    fi
    local initrd
    for initrd in "$BOOT_DIR"/initramfs-*.img "$WORK_ROOT"/boot/initramfs-*.img; do
        [[ -f "$initrd" ]] || continue
        if ! bsdtar -tf "$initrd" 'early_cpio' 'kernel/x86/microcode/*.bin' >/dev/null 2>&1; then
            NEED_EXTERNAL_UCODES=1
            log_debug "Initramfs lacks embedded microcode: $initrd"
            return 0
        fi
    done
    return 0
}

validate_kavrion_live_inputs() {
    local efi="" initrd=""
    if [[ -n "${CLI_KAVRION_KERNEL_EFI:-}" ]]; then
        efi="$CLI_KAVRION_KERNEL_EFI"
    elif [[ -n "${kavrion_live_kernel:-}" ]]; then
        efi="$(abs_path "$PROFILE_DIR" "$kavrion_live_kernel")"
    elif [[ -n "${KAVRION_KERNEL_EFI:-}" ]]; then
        efi="$KAVRION_KERNEL_EFI"
    else
        efi="${KAVRION_WORKSPACE:-$(cd -- "$SCRIPT_DIR/.." && pwd)}/target/x86_64-unknown-uefi/release/kernel-uefi.efi"
    fi
    if [[ ! -f "$efi" ]]; then
        die "--kavrion-live requires a Kavrion KBI/EFI image (pass --kavrion-kernel-efi FILE or set kavrion_live_kernel/KAVRION_KERNEL_EFI); $efi not found"
    fi
    local magic
    magic="$(head -c 2 -- "$efi" | od -An -tx1 | tr -d ' \n')"
    if [[ "$magic" != "4d5a" ]]; then
        die "Kavrion live kernel is not a PE/EFI image: $efi"
    fi
    if [[ -n "${CLI_KAVRION_INITRAMFS:-}" ]]; then
        initrd="$CLI_KAVRION_INITRAMFS"
    elif [[ -n "${kavrion_live_initramfs:-}" ]]; then
        initrd="$(abs_path "$PROFILE_DIR" "$kavrion_live_initramfs")"
    elif [[ -f "$WORK_ROOT/usr/share/kavrion/initramfs.cpio" ]]; then
        initrd="$WORK_ROOT/usr/share/kavrion/initramfs.cpio"
    elif [[ -f "$WORK_ROOT/boot/initramfs.cpio" ]]; then
        initrd="$WORK_ROOT/boot/initramfs.cpio"
    fi
    if [[ -z "$initrd" || ! -s "$initrd" ]]; then
        die "--kavrion-live requires a Kavrion initramfs cpio (pass --kavrion-initramfs FILE or provide /usr/share/kavrion/initramfs.cpio in the live root)"
    fi
    local imagic
    imagic="$(head -c 4 -- "$initrd" | od -An -tx1 | tr -d ' \n' | head -c 8)"
    case "$imagic" in
        1f8b*|fd377a58|28b52ffd|04224d18|30373037|30373032) ;;
        *)
            die "Kavrion live initramfs does not look like cpio/gzip/xz/zstd/lz4: $initrd"
            ;;
    esac
    KAVRION_LIVE_EFI_SRC="$(realpath -e -- "$efi")"
    KAVRION_LIVE_INITRAMFS_SRC="$(realpath -e -- "$initrd")"
}

ensure_initramfs() {
    local boot="$WORK_ROOT/boot"
    mkdir -p -- "$boot" "$BOOT_DIR"
    if [[ "$initramfs_mode" == "kavrion" || "$live_kernel_package" == "kavrion-kernel" ]]; then
        validate_kavrion_live_inputs
        NEED_EXTERNAL_UCODES=0
        return 0
    fi
    if [[ ! -s "$BOOT_DIR/$KERNEL_IMAGE_NAME" && -s "$boot/$KERNEL_IMAGE_NAME" ]]; then
        cp -a --no-preserve=ownership -- "$boot/$KERNEL_IMAGE_NAME" "$BOOT_DIR/"
    fi
    if [[ ! -s "$BOOT_DIR/$INITRAMFS_IMAGE_NAME" && -s "$boot/$INITRAMFS_IMAGE_NAME" ]]; then
        cp -a --no-preserve=ownership -- "$boot/$INITRAMFS_IMAGE_NAME" "$BOOT_DIR/"
    fi

    if [[ -n "${CLI_KERNEL:-}" ]]; then
        [[ -f "$CLI_KERNEL" ]] || die "kernel override does not exist: $CLI_KERNEL"
        install -Dm0644 -- "$CLI_KERNEL" "$boot/$KERNEL_IMAGE_NAME"
    fi
    if [[ -n "${CLI_INITRAMFS:-}" ]]; then
        [[ -f "$CLI_INITRAMFS" ]] || die "initramfs override does not exist: $CLI_INITRAMFS"
        install -Dm0644 -- "$CLI_INITRAMFS" "$boot/$INITRAMFS_IMAGE_NAME"
    fi

    if [[ "$initramfs_mode" == "prebuilt" ]]; then
        if [[ -n "${live_kernel_prebuilt:-}" ]]; then
            local pk
            pk="$(abs_path "$PROFILE_DIR" "$live_kernel_prebuilt")"
            [[ -f "$pk" ]] || die "live_kernel_prebuilt does not exist: $pk"
            install -Dm0644 -- "$pk" "$boot/$KERNEL_IMAGE_NAME"
        fi
        if [[ -n "${live_initramfs_prebuilt:-}" ]]; then
            local pi
            pi="$(abs_path "$PROFILE_DIR" "$live_initramfs_prebuilt")"
            [[ -f "$pi" ]] || die "live_initramfs_prebuilt does not exist: $pi"
            install -Dm0644 -- "$pi" "$boot/$INITRAMFS_IMAGE_NAME"
        fi
    fi

    # Kernel from /usr/lib/modules/<kver>/vmlinuz if present.
    if [[ ! -s "$boot/$KERNEL_IMAGE_NAME" && ! -s "$BOOT_DIR/$KERNEL_IMAGE_NAME" ]]; then
        local moddir kver pbase
        for moddir in "$WORK_ROOT"/usr/lib/modules/*; do
            [[ -d "$moddir" ]] || continue
            if [[ -f "$moddir/pkgbase" ]]; then
                pbase="$(tr -d '[:space:]' <"$moddir/pkgbase")"
            else
                pbase="$(basename -- "$moddir")"
            fi
            if [[ "$pbase" == "${live_kernel_pkgbase:-linux}" || "$pbase" == "linux" ]] \
                && [[ -f "$moddir/vmlinuz" ]]; then
                kver="$(basename -- "$moddir")"
                log_info "Using kernel image from /usr/lib/modules/$kver/vmlinuz"
                install -Dm0644 -- "$moddir/vmlinuz" "$boot/$KERNEL_IMAGE_NAME"
                break
            fi
        done
    fi

    if [[ "$initramfs_mode" != "none" ]]; then
        if [[ ! -s "$BOOT_DIR/$KERNEL_IMAGE_NAME" && ! -s "$boot/$KERNEL_IMAGE_NAME" ]]; then
            die "live root is missing /boot/$KERNEL_IMAGE_NAME; install the '${live_kernel_package:-linux}' package, provide --prebuilt-root with boot files, or pass --kernel FILE"
        fi
        if [[ ! -s "$BOOT_DIR/$INITRAMFS_IMAGE_NAME" && ! -s "$boot/$INITRAMFS_IMAGE_NAME" ]]; then
            if [[ "$initramfs_mode" == "archiso-mkinitcpio" ]]; then
                if root_can_chroot; then
                    log_info "Building live initramfs in chroot with mkinitcpio -P"
                    if ! run_in_chroot "$WORK_ROOT" 'mkinitcpio -P'; then
                        die "mkinitcpio -P failed in live root; check mkinitcpio-archiso or pass --initramfs FILE"
                    fi
                else
                    die_precondition "live root is missing /boot/$INITRAMFS_IMAGE_NAME and no chroot is available for mkinitcpio; pass --initramfs FILE, use --initramfs-mode=prebuilt, or run as root"
                fi
            else
                die "live root is missing /boot/$INITRAMFS_IMAGE_NAME (pass --initramfs FILE or use --prebuilt-root with boot files)"
            fi
        fi
        [[ -s "$boot/$KERNEL_IMAGE_NAME" || -s "$BOOT_DIR/$KERNEL_IMAGE_NAME" ]] \
            || die "live kernel is missing or empty: $KERNEL_IMAGE_NAME"
        [[ -s "$boot/$INITRAMFS_IMAGE_NAME" || -s "$BOOT_DIR/$INITRAMFS_IMAGE_NAME" ]] \
            || die "live initramfs is missing or empty: $INITRAMFS_IMAGE_NAME (pass --initramfs FILE if rootless)"
    else
        log_warn "initramfs_mode=none: live kernel/initramfs may be incomplete; medium boot is not guaranteed"
    fi
    if [[ -s "$boot/$KERNEL_IMAGE_NAME" ]]; then
        cp -a --no-preserve=ownership -- "$boot/$KERNEL_IMAGE_NAME" "$BOOT_DIR/"
    fi
    if [[ -s "$boot/$INITRAMFS_IMAGE_NAME" ]]; then
        cp -a --no-preserve=ownership -- "$boot/$INITRAMFS_IMAGE_NAME" "$BOOT_DIR/"
    fi
    check_initramfs_ucode
    if (( ${CLI_KAVRION_LIVE:-0} )) || [[ "${live_kernel_package:-linux}" == "kavrion-kernel" ]]; then
        validate_kavrion_live_inputs
    fi
}

collect_pkglist_lines() {
    local root="$1"
    local out="$2"
    local explicit_conf="${3:-}"
    local xpm_bin="" conf=""
    : >"$out"
    if [[ -d "$root/var/lib/xpm/local" ]]; then
        if xpm_bin="$(resolve_xpm_bin 2>/dev/null || true)" && [[ -n "$xpm_bin" ]]; then
            conf="$explicit_conf"
            if [[ -z "$conf" ]]; then
                if [[ "$root" == "$WORK_ROOT" && -f "$WORK_DIR/xpm.conf" ]]; then
                    conf="$WORK_DIR/xpm.conf"
                else
                    conf="$WORK_DIR/pkglist-query.conf"
                    if [[ -f "${XPM_CONF:-}" ]]; then
                        local saved_source="${XPM_CONF:-}"
                        generate_xpm_conf_for "$root" "$conf" >/dev/null 2>&1 || true
                        XPM_CONF="$saved_source"
                    fi
                fi
            fi
            if [[ -f "$conf" ]]; then
                local tmp="$WORK_DIR/pkglist.tmp"
                if "$xpm_bin" --config "$conf" --root "$root" --no-confirm --no-color \
                    query >"$tmp" 2>"$WORK_DIR/pkglist.err"; then
                    grep -E '^[^[:space:]#]+[[:space:]]+[^[:space:]]+' "$tmp" \
                        | awk '{print $1, $2}' | LC_ALL=C sort -u -k1,1 >"$out" || true
                fi
                rm -f -- "$tmp"
                [[ "$conf" == "$WORK_DIR/pkglist-query.conf" ]] && rm -f -- "$conf"
            fi
        fi
    fi
    if [[ ! -s "$out" && -d "$root/var/lib/xpm/local" ]]; then
        local desc
        while IFS= read -r desc; do
            [[ -f "$desc" ]] || continue
            awk -v d="$desc" '
                /^%NAME%$/ { getline; name=$0 }
                /^%VERSION%$/ { getline; version=$0 }
                END { if (name != "") print name, version }
            ' "$desc"
        done < <(find "$root/var/lib/xpm/local" -mindepth 2 -maxdepth 2 -type f -name desc | LC_ALL=C sort) \
            | LC_ALL=C sort -u -k1,1 >"$out"
    fi
    if [[ ! -s "$out" ]]; then
        log_warn "pkglist is empty for $root (no xpm local database or query failed)"
    fi
}

write_pkglist_for() {
    local root="$1"
    local out="$2"
    local conf="${3:-}"
    mkdir -p -- "$(dirname -- "$out")"
    local tmp="${out}.tmp"
    collect_pkglist_lines "$root" "$tmp" "$conf"
    mv -- "$tmp" "$out"
    chmod 0644 -- "$out"
}

write_pkglist() {
    write_pkglist_for "$WORK_ROOT" "$ISO_DIR/$INSTALL_DIR/pkglist.$ARCH.txt"
}

generate_sbom() {
    local pkgfile="$1"
    local out="$2"
    mkdir -p -- "$(dirname -- "$out")"
    local tmp="${out}.tmp"
    local created
    created="$(date -u -d "@$SOURCE_DATE_EPOCH" +%Y-%m-%dT%H:%M:%SZ)"
    local name_esc created_esc ns
    name_esc="$(json_escape "${ISO_NAME}-${ISO_VERSION}-${ARCH}")"
    created_esc="$(json_escape "$created")"
    ns="https://kavrion.invalid/sbom/${ISO_UUID:-$SOURCE_DATE_EPOCH}"
    {
        printf '{\n'
        printf '  "spdxVersion": "SPDX-2.3",\n'
        printf '  "dataLicense": "CC0-1.0",\n'
        printf '  "SPDXID": "SPDXRef-DOCUMENT",\n'
        printf '  "name": "%s",\n' "$name_esc"
        printf '  "documentNamespace": "%s",\n' "$(json_escape "$ns")"
        printf '  "creationInfo": {\n'
        printf '    "created": "%s",\n' "$created_esc"
        printf '    "creators": ["Tool: mkxiso %s"]\n' "$(json_escape "$MKXISO_VERSION")"
        printf '  },\n'
        printf '  "packages": ['
        local first=1 pkg ver idx=0 pkg_esc ver_esc
        if [[ -f "$pkgfile" ]]; then
            while read -r pkg ver _; do
                [[ -n "$pkg" ]] || continue
                [[ "$pkg" == \#* ]] && continue
                pkg_esc="$(json_escape "$pkg")"
                ver_esc="$(json_escape "${ver:-unknown}")"
                if (( first )); then first=0; else printf ','; fi
                printf '\n    {"SPDXID": "SPDXRef-Package-%d", "name": "%s", "versionInfo": "%s", "downloadLocation": "NOASSERTION", "filesAnalyzed": false}' \
                    "$idx" "$pkg_esc" "$ver_esc"
                idx=$((idx + 1))
            done <"$pkgfile"
        fi
        if (( ! first )); then printf '\n  '; fi
        printf '],\n'
        printf '  "relationships": [\n'
        if (( idx > 0 )); then
            printf '    {"spdxElementId": "SPDXRef-DOCUMENT", "relationshipType": "DESCRIBES", "relatedSpdxElement": "SPDXRef-Package-0"}\n'
        fi
        printf '  ]\n'
        printf '}\n'
    } >"$tmp"
    mv -- "$tmp" "$out"
    chmod 0644 -- "$out"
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

normalize_generated_state() {
    local root="$1"
    local day=$(( ${SOURCE_DATE_EPOCH:-0} / 86400 ))
    # xpm transaction journals carry wall-clock times and PIDs.
    rm -rf -- "$root/var/lib/xpm/journal" 2>/dev/null || true
    rm -f -- "$root/var/lib/xpm/transaction.lock" 2>/dev/null || true
    # Build-time GPG homedirs contain wall-clock keybox/trustdb metadata; the
    # live keyring is imported by x-keyring.service at boot instead.
    if [[ -d "$root/etc/xpm/gnupg" ]]; then
        find "$root/etc/xpm/gnupg" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + 2>/dev/null || true
        chmod 0700 -- "$root/etc/xpm/gnupg" 2>/dev/null || true
    fi
    rm -f -- "$root/var/cache/ldconfig/aux-cache" 2>/dev/null || true
    rm -f -- "$root/etc/passwd-" "$root/etc/shadow-" "$root/etc/group-" \
        "$root/etc/gshadow-" "$root/etc/subuid-" "$root/etc/subgid-" \
        "$root/etc/.pwd.lock" 2>/dev/null || true
    if [[ -f "$root/etc/shadow" ]]; then
        local mode tmp
        mode="$(stat -c '%a' "$root/etc/shadow" 2>/dev/null || echo 600)"
        tmp="$(mktemp "$root/etc/.shadow.mkxiso.XXXXXX")"
        awk -F: -v OFS=: -v day="$day" 'NF >= 3 { $3 = day } { print }' \
            "$root/etc/shadow" >"$tmp"
        chmod "$mode" -- "$tmp" 2>/dev/null || true
        if (( EUID == 0 )); then
            chown --reference="$root/etc/shadow" -- "$tmp" 2>/dev/null || true
        fi
        mv -f -- "$tmp" "$root/etc/shadow"
    fi
}

cleanup_rootfs() {
    log_info "Cleaning up live rootfs"
    chmod u+w -- "$WORK_ROOT" 2>/dev/null || true
    if [[ -d "$WORK_ROOT/boot" ]] && [[ -n "$(find "$WORK_ROOT/boot" -mindepth 1 -print -quit 2>/dev/null)" ]]; then
        rm -rf -- "$BOOT_DIR"
        mkdir -p -- "$BOOT_DIR"
        cp -a --no-preserve=ownership -- "$WORK_ROOT/boot/." "$BOOT_DIR/"
        find "$WORK_ROOT/boot" -mindepth 1 -delete
    else
        mkdir -p -- "$BOOT_DIR"
    fi

    if [[ -d "$WORK_ROOT/var/lib/xpm/sync" ]]; then
        find "$WORK_ROOT/var/lib/xpm/sync" -mindepth 1 -delete
    fi
    if [[ -d "$WORK_ROOT/var/lib/xpm" ]]; then
        find "$WORK_ROOT/var/lib/xpm" -maxdepth 1 -type f -delete
    fi
    if [[ -d "$WORK_ROOT/var/lib/xpm/local" ]]; then
        find "$WORK_ROOT/var/lib/xpm/local" -maxdepth 1 -type f \( -name '*.lck' -o -name '*.lock' \) -delete 2>/dev/null || true
    fi
    if [[ -d "$WORK_ROOT/var/lib/pacman" ]]; then
        find "$WORK_ROOT/var/lib/pacman" -maxdepth 1 -type f -delete
        if [[ -d "$WORK_ROOT/var/lib/pacman/sync" ]]; then
            find "$WORK_ROOT/var/lib/pacman/sync" -mindepth 1 -delete
        fi
    fi
    if [[ -d "$WORK_ROOT/var/cache/xpm" ]]; then
        find "$WORK_ROOT/var/cache/xpm" -mindepth 1 -maxdepth 2 -delete 2>/dev/null || true
    fi
    if [[ -d "$WORK_ROOT/var/cache/pacman/pkg" ]]; then
        find "$WORK_ROOT/var/cache/pacman/pkg" -type f -delete
    fi
    if [[ -d "$WORK_ROOT/var/log" ]]; then
        find "$WORK_ROOT/var/log" -type f -delete
    fi
    if [[ -d "$WORK_ROOT/var/tmp" ]]; then
        find "$WORK_ROOT/var/tmp" -mindepth 1 -delete
    fi
    if [[ -d "$WORK_ROOT/tmp" ]]; then
        find "$WORK_ROOT/tmp" -mindepth 1 -delete
    fi
    find "$WORK_ROOT" \( -name '*.pacnew' -o -name '*.pacsave' -o -name '*.pacorig' \) -delete 2>/dev/null || true

    local extra extra_target extra_parent root_real
    root_real="$(realpath -m -- "$WORK_ROOT")"
    for extra in "${cleanup_extra[@]}"; do
        [[ -n "$extra" ]] || continue
        if ! validate_root_relative_path "$extra"; then
            log_warn "skipping unsafe cleanup_extra path: $extra"
            continue
        fi
        extra_target="$WORK_ROOT$extra"
        extra_parent="$(realpath -m -- "$(dirname -- "$extra_target")")"
        if [[ "$extra_parent" != "$root_real" && "$extra_parent" != "$root_real"/* ]]; then
            log_warn "cleanup_extra escapes rootfs: $extra"
            continue
        fi
        rm -rf -- "$extra_target"
    done

    mkdir -p -- "$WORK_ROOT/etc" "$WORK_ROOT/usr/lib" "$WORK_ROOT/tmp" "$WORK_ROOT/var/tmp" \
        "$WORK_ROOT/var/log" "$WORK_ROOT/var/lib" "$WORK_ROOT/var/cache" "$WORK_ROOT/run" \
        "$WORK_ROOT/proc" "$WORK_ROOT/sys" "$WORK_ROOT/dev"
    chmod 0755 -- "$WORK_ROOT" 2>/dev/null || true
    chmod 1777 -- "$WORK_ROOT/tmp" "$WORK_ROOT/var/tmp" 2>/dev/null || true
    normalize_generated_state "$WORK_ROOT"
    rm -f -- "$WORK_ROOT/etc/xpm/gnupg/.mkxiso-keyring"
    if [[ -d "$WORK_ROOT/etc/xpm/gnupg" ]]; then
        find "$WORK_ROOT/etc/xpm/gnupg" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + 2>/dev/null || true
        chmod 0700 -- "$WORK_ROOT/etc/xpm/gnupg" 2>/dev/null || true
    fi
    rm -f -- "$WORK_ROOT/etc/machine-id"
    printf 'uninitialized\n' | install -m 0444 /dev/stdin "$WORK_ROOT/etc/machine-id"

    rm -f -- "$WORK_ROOT/version"
    printf '%s\n' "$ISO_VERSION" | install -m 0644 /dev/stdin "$WORK_ROOT/version"
    update_os_release

    mkdir -p -- "$WORK_ROOT/usr/lib"
    touch -m -d "@$SOURCE_DATE_EPOCH" -- "$WORK_ROOT/usr/lib/clock-epoch"
}

mksquashfs_supports_repro_time() {
    if [[ -z "${MKSQUASHFS_REPRO_TIME_CACHED:-}" ]]; then
        if mksquashfs -help-section time 2>&1 | grep -- '-repro-time' >/dev/null; then
            MKSQUASHFS_REPRO_TIME_CACHED=1
        else
            MKSQUASHFS_REPRO_TIME_CACHED=0
        fi
    fi
    [[ "$MKSQUASHFS_REPRO_TIME_CACHED" == "1" ]]
}

build_squashfs_from() {
    local source="$1"
    local out_dir="$2"
    local image="$out_dir/airootfs.sfs"
    mkdir -p -- "$out_dir"
    rm -f -- "$image"
    local -a opts=()
    local -a env_prefix=()
    local help_time
    help_time="$(mksquashfs -help-section time 2>&1 || true)"
    if grep -- '-mkfs-time' <<<"$help_time" >/dev/null && \
       grep -- '-inode-time' <<<"$help_time" >/dev/null; then
        # Explicitly normalize both the filesystem and every inode timestamp.
        # Some mksquashfs versions accept -repro-time without applying it to
        # regular files, which makes directory mtimes leak into the image.
        opts+=(-mkfs-time "$SOURCE_DATE_EPOCH" -inode-time "$SOURCE_DATE_EPOCH")
        env_prefix=(env -u SOURCE_DATE_EPOCH)
    elif grep -- '-repro-time' <<<"$help_time" >/dev/null; then
        opts+=(-repro-time "$SOURCE_DATE_EPOCH")
        env_prefix=(env -u SOURCE_DATE_EPOCH)
    fi
    if [[ -z "${ROOT_OWNERSHIP_STATE:-}" ]]; then
        opts+=(-all-root)
    fi
    if (( VERBOSE == 0 )); then
        opts+=(-no-progress -quiet)
    fi
    local sub
    for sub in "${squashfs_uncompressed_paths[@]}"; do
        opts+=(-action "uncompressed@subpathname(${sub#/})")
    done
    log_info "Creating squashfs live image"
    run_image_tool "${env_prefix[@]}" mksquashfs "$source" "$image" -noappend \
        "${airootfs_image_tool_options[@]}" "${opts[@]}"
    [[ -s "$image" ]] || die "mksquashfs did not produce $image"
}

build_erofs_image() {
    local out_dir="$1"
    local image="$out_dir/airootfs.erofs"
    mkdir -p -- "$out_dir"
    rm -f -- "$image"
    local -a opts=(-U 00000000-0000-0000-0000-000000000000 "-T${SOURCE_DATE_EPOCH}")
    if [[ -z "${ROOT_OWNERSHIP_STATE:-}" ]]; then
        opts+=(--all-root)
    fi
    if (( VERBOSE == 0 )); then
        opts+=(--quiet)
    fi
    log_info "Creating erofs live image"
    run_image_tool mkfs.erofs "${opts[@]}" "${airootfs_image_tool_options[@]}" \
        -- "$image" "$WORK_ROOT"
    [[ -s "$image" ]] || die "mkfs.erofs did not produce $image"
}

build_ext4_squashfs_image() {
    local out_dir="$1"
    mkdir -p -- "$out_dir"
    local image="$out_dir/airootfs.sfs"
    rm -f -- "$image"
    local ext4_dir="$WORK_DIR/tmp/ext4"
    rm -rf -- "$ext4_dir"
    mkdir -p -- "$ext4_dir"
    local ext4_img="$ext4_dir/airootfs.ext4"
    local size="${CLI_EXT4_SIZE:-$ext4_image_size}"
    truncate -s "$size" "$ext4_img"
    local seed
    seed="$(ext4_hash_seed "$SOURCE_DATE_EPOCH")"
    log_info "Creating ext4 image ($size) and wrapping it in squashfs"
    run_image_tool env E2FSPROGS_FAKE_TIME="$SOURCE_DATE_EPOCH" \
        mkfs.ext4 -q -F -m 0 -U clear \
        -O ^has_journal,^resize_inode \
        -E "lazy_itable_init=0,root_owner=0:0,hash_seed=$seed" \
        -d "$WORK_ROOT" "$ext4_img"
    [[ -s "$ext4_img" ]] || die "mkfs.ext4 did not produce $ext4_img"
    build_squashfs_from "$ext4_img" "$out_dir"
    rm -rf -- "$ext4_dir"
}

build_rootfs_image() {
    local out_dir="$ISO_DIR/$INSTALL_DIR/$ARCH"
    mkdir -p -- "$out_dir"
    rm -f -- "$out_dir"/airootfs.sfs "$out_dir"/airootfs.erofs \
        "$out_dir"/airootfs.sha512 "$out_dir"/airootfs.sha256 \
        "$out_dir"/airootfs.sfs.sig "$out_dir"/airootfs.sfs.cms.sig \
        "$out_dir"/airootfs.erofs.sig "$out_dir"/airootfs.erofs.cms.sig \
        "$out_dir"/airootfs.*.roothash "$out_dir"/airootfs.*.verity

    prepare_fakeroot_state "$WORK_ROOT" "$WORK_DIR/fakeroot-live.state"
    case "$airootfs_image_type" in
        squashfs)
            build_squashfs_from "$WORK_ROOT" "$out_dir"
            ;;
        erofs)
            build_erofs_image "$out_dir"
            ;;
        ext4+squashfs)
            build_ext4_squashfs_image "$out_dir"
            ;;
        *)
            die "unsupported airootfs_image_type: $airootfs_image_type"
            ;;
    esac

    local image
    if [[ "$airootfs_image_type" == "erofs" ]]; then
        image="$out_dir/airootfs.erofs"
    else
        image="$out_dir/airootfs.sfs"
    fi
    [[ -s "$image" ]] || die "rootfs image was not created: $image"
    log_info "Creating checksums for $(basename -- "$image")"
    (
        cd -- "$out_dir" || exit 1
        sha512sum "$(basename -- "$image")" >airootfs.sha512
        sha256sum "$(basename -- "$image")" >airootfs.sha256
    )
    sign_rootfs_image "$image"
    verity_create_for_image "$image"
    ROOTFS_IMAGE_PATH="$image"
    ROOTFS_IMAGE_NAME="$(basename -- "$image")"
    log_info "Rootfs image ready: $image"
}

build_squashfs() {
    if [[ "$airootfs_image_type" != "squashfs" ]]; then
        die "build_squashfs called for image type $airootfs_image_type"
    fi
    build_rootfs_image
}
