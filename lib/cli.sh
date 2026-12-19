# shellcheck shell=bash
# Command line parsing and usage output for mkxiso.

usage() {
    cat <<EOF
usage: ${APP_NAME} [options] <profile_dir>

Build Kavrion / X Linux live media from an archiso-compatible profile using
xpm/xpkg repositories instead of pacman/pacstrap.

standard options:
  -A <application>   Set the ISO application name
  -C <file>          Set the xpm/pacman configuration file (build time)
  -D <install_dir>   Set the ISO install directory (archiso default: arch)
  -h, --help         Show this help and exit
  -L <label>         Set the ISO volume label (max 32 characters)
  -m [mode ..]       Build mode(s): iso, netboot, bootstrap, bootstrap+iso
  -o <out_dir>       Set the output directory (default: ./out)
  -p [package ..]    Add extra package(s), space separated or repeated
  -P <publisher>     Set the ISO publisher
  -r                 Remove the working directory on success
  -v                 Enable verbose output
  -w <work_dir>      Set the working directory (default: ./work)
  -c [cert key [ca]] CMS signing certificate, key and optional CA
  -g <gpg_key>       GPG key id or secret key file to sign rootfs/ISO
  -G <mbox>          GPG sender mailbox (--sender)

profile and build options:
  --arch <arch>          Override profile architecture (x86_64 or aarch64)
  --skip-packages        Do not install packages with xpm
  --prebuilt-root DIR    Use an existing live root tree (alias: --rootfs-dir)
  --rootfs-dir DIR       Alias for --prebuilt-root
  --initramfs FILE       Use a prebuilt initramfs image
  --kernel FILE          Use a prebuilt vmlinuz image
  --initramfs-mode MODE  auto, archiso-mkinitcpio, prebuilt or none
  --live-kernel KIND     arch (default) or kavrion (experimental adapter)
  --kavrion-live         Enable the optional Kavrion live entry
  --kavrion-kernel-efi F Kavrion KBI/EFI image for --kavrion-live
  --kavrion-initramfs F  Kavrion initramfs.cpio for --kavrion-live
  --no-kavrion           Skip the local Kavrion repo and live overlay
  --kavrion-repo DIR     Consume an existing local Kavrion repo directory
  --build-kavrion        Build the local Kavrion repo into the work directory
  --dry-run, --plan      Validate profile/host and print the plan only
  --check                Validate profile/host and exit 0/1
  --resume               Reuse a previous matching work directory
  --allow-rootless       Allow degraded builds without root/chroot
  --keep-work            Keep the working directory even when -r is passed
  --root-mode MODE       auto, root, fakeroot, userns, none or strict
  --scriptlet-mode MODE  skip (default), auto or require
  --alpm-hooks           Run ALPM hooks through xpm (requires root/chroot)
  --no-alpm-hooks        Disable ALPM hooks (default)
  --cache-dir DIR        Shared xpm package cache directory
  --source-date-epoch N  Override SOURCE_DATE_EPOCH (Unix timestamp)
  --no-checksums         Skip public ISO checksum sidecar files
  --no-sbom              Skip SBOM generation
  --verity               Generate dm-verity hash tree and root hash
  --persistence-label L  Add cow_label=<L> persistence kernel parameter
  --ext4-size SIZE       Override ext4+squashfs temporary image size
  --allow-unsigned-repos Explicitly allow sig_level=never for local dev repos

repository and signing options:
  --offline              Require every configured repository to be file://
  --offline-repo DIR     Use DIR as the only non-file Arch repository
  --repo NAME=URL        Add an extra repository (repeatable)
  --ala DATE             Use Arch Linux Archive snapshot YYYY/MM/DD
  --snapshot DATE        Alias for --ala
  --mirror URL           Override the Arch mirror base URL
  --sign-gpg KEY         GPG key id or secret key file (same as -g)
  --gpg-homedir DIR      GnuPG homedir containing the signing secret key
  --gpg-sender MBOX      GPG sender mailbox
  --sign-rootfs          Sign the rootfs image (default when -g is given)
  --no-sign-rootfs       Do not sign the rootfs image
  --sign-iso             Also sign the final ISO image
  --no-sign-iso          Do not sign the ISO image (default)
  --cms-cert FILE        CMS signing certificate (repeatable)
  --cms-key FILE         CMS signing private key
  --cms-ca FILE          CMS extra CA certificate
  --secure-boot          Require signed EFI artifacts (PE signing)
  --sign-pe-cert FILE    PE signing certificate (sbsign)
  --sign-pe-key FILE     PE signing private key (sbsign)
  --shim-efi FILE        Optional shim EFI binary to install as BOOT*.EFI
  --disable-shim-lock    Build GRUB with --disable-shim-lock
  --enable-shim-lock     Keep GRUB shim lock support enabled
  --version              Print mkxiso version and exit

Environment:
  SOURCE_DATE_EPOCH      Reproducibility timestamp; falls back to work/build_date
  XPM_BIN / XPKG_BIN     Paths to xpm/xpkg binaries
  MKXISO_XPM_BIN         Fallback path to xpm
  MKXISO_XPKG_BIN        Fallback path to xpkg
  MKXISO_ROOT_MODE       Default root strategy
  MKXISO_SCRIPTLET_MODE  Default scriptlet policy
  MKXISO_OFFLINE         Set to 1 to behave like --offline
  MKXISO_CACHE_DIR       Shared xpm package cache directory
  MKXISO_LOG             Structured JSON-lines event log path
  KAVRION_WORKSPACE      Workspace root (default: parent of mkxiso)
  KAVRION_REPO_OUT       Existing local Kavrion repo to consume
  KAVRION_KERNEL_EFI     Kavrion KBI/EFI image for --kavrion-live
  GRUB_SBAT              Path to sbat.csv
  GRUB_LIB_DIR           Override GRUB module directory root

exit codes:
  0 success, 1 execution/validation error, 2 invalid usage,
  3 missing privilege or chroot prerequisite
EOF
}

usage_error() {
    log_error "$*"
    usage >&2
    exit 2
}

normalize_buildmode_tokens() {
    local token
    local -a expanded=()
    for token in "$@"; do
        case "$token" in
            bootstrap+iso|iso+bootstrap)
                expanded+=("bootstrap" "iso")
                ;;
            iso|netboot|bootstrap)
                expanded+=("$token")
                ;;
            "")
                ;;
            *)
                usage_error "unsupported build mode: $token (supported: iso, netboot, bootstrap, bootstrap+iso)"
                ;;
        esac
    done
    REPLY_LIST=("${expanded[@]}")
}

parse_cli() {
    PROFILE_ARG=""
    OVERRIDE_WORK_DIR=""
    OVERRIDE_OUT_DIR=""
    OVERRIDE_ISO_LABEL=""
    OVERRIDE_ISO_PUBLISHER=""
    OVERRIDE_ISO_APPLICATION=""
    OVERRIDE_INSTALL_DIR=""
    OVERRIDE_XPM_CONF=""
    OVERRIDE_ARCH=""
    OVERRIDE_BUILDMODES=()
    CLI_EXTRA_PACKAGES=()
    CLI_REPO_ADD=()
    CLI_CMS_CERTS=()
    CLI_CMS_CERT_LIST=()
    CLI_SIGN_GPG=""
    CLI_GPG_HOMEDIR=""
    CLI_GPG_SENDER=""
    CLI_SIGN_ROOTFS=""
    CLI_SIGN_ISO=0
    CLI_CMS_KEY=""
    CLI_CMS_CA=""
    CLI_SIGN_PE_CERT=""
    CLI_SIGN_PE_KEY=""
    CLI_SHIM_EFI=""
    CLI_SECURE_BOOT=0
    CLI_DISABLE_SHIM_LOCK=""
    CLI_ROOT_MODE=""
    CLI_SCRIPTLET_MODE=""
    CLI_ALPM_HOOKS=""
    CLI_INITRAMFS_MODE=""
    CLI_LIVE_KERNEL=""
    CLI_KAVRION_LIVE=0
    CLI_KAVRION_KERNEL_EFI=""
    CLI_KAVRION_INITRAMFS=""
    CLI_DRY_RUN=0
    CLI_CHECK=0
    CLI_RESUME=0
    CLI_ALLOW_ROOTLESS=0
    CLI_KEEP_WORK=0
    CLI_OFFLINE=0
    CLI_OFFLINE_REPO=""
    CLI_ALA_DATE=""
    CLI_MIRROR_URL=""
    CLI_XPM_BIN="${MKXISO_XPM_BIN:-}"
    CLI_XPKG_BIN="${MKXISO_XPKG_BIN:-}"
    CLI_SOURCE_DATE_EPOCH=""
    CLI_NO_CHECKSUMS=0
    CLI_NO_SBOM=0
    CLI_VERITY=0
    CLI_PERSISTENCE_LABEL=""
    CLI_EXT4_SIZE=""
    CLI_CACHE_DIR="${MKXISO_CACHE_DIR:-}"
    CLI_ALLOW_UNSIGNED=0
    REMOVE_WORK=0
    VERBOSE=0
    CLI_SKIP_PACKAGES=0
    CLI_PREBUILT_ROOT=""
    CLI_INITRAMFS=""
    CLI_KERNEL=""
    CLI_NO_KAVRION=0
    CLI_KAVRION_REPO=""
    CLI_BUILD_KAVRION=0

    local -a PARSED_OPT_PAIR=()
    normalize_value_opt() {
        local arg="$1"
        case "$arg" in
            --root-mode=*|--scriptlet-mode=*|--initramfs-mode=*|--live-kernel=*|\
            --xpm-bin=*|--xpkg-bin=*|--source-date-epoch=*|--offline-repo=*|\
            --repo=*|--ala=*|--snapshot=*|--mirror=*|--arch=*|--sign-gpg=*|\
            --gpg-homedir=*|--gpg-sender=*|--cms-cert=*|--cms-key=*|--cms-ca=*|\
            --sign-pe-cert=*|--sign-pe-key=*|--prebuilt-root=*|--rootfs-dir=*|\
            --initramfs=*|--kernel=*|--kavrion-repo=*|--persistence-label=*|\
            --ext4-size=*|--cache-dir=*|--shim-efi=*|--kavrion-kernel-efi=*|\
            --kavrion-initramfs=*)
                local key="${arg%%=*}"
                local value="${arg#*=}"
                PARSED_OPT_PAIR=("$key" "$value")
                return 0
                ;;
        esac
        return 1
    }

    local arg value
    while (( $# > 0 )); do
        arg="$1"
        if normalize_value_opt "$arg"; then
            if (( ${#PARSED_OPT_PAIR[@]} != 2 )); then
                usage_error "option requires a value: ${arg%%=*}"
            fi
            set -- "${PARSED_OPT_PAIR[0]}" "${PARSED_OPT_PAIR[1]}" "${@:2}"
            arg="$1"
        fi
        case "$arg" in
            -h|--help)
                usage
                exit 0
                ;;
            --version|-V)
                printf 'mkxiso %s\n' "$MKXISO_VERSION"
                exit 0
                ;;
            -A)
                (( $# >= 2 )) || usage_error "option -A requires an argument"
                OVERRIDE_ISO_APPLICATION="$2"
                shift 2
                ;;
            -C)
                (( $# >= 2 )) || usage_error "option -C requires an argument"
                OVERRIDE_XPM_CONF="$2"
                shift 2
                ;;
            -D)
                (( $# >= 2 )) || usage_error "option -D requires an argument"
                OVERRIDE_INSTALL_DIR="$2"
                shift 2
                ;;
            -L)
                (( $# >= 2 )) || usage_error "option -L requires an argument"
                OVERRIDE_ISO_LABEL="$2"
                shift 2
                ;;
            -c)
                (( $# >= 2 )) || usage_error "option -c requires an argument"
                split_list "$2"
                CLI_CMS_CERTS=("${REPLY_LIST[@]}")
                shift 2
                ;;
            -g)
                (( $# >= 2 )) || usage_error "option -g requires an argument"
                CLI_SIGN_GPG="$2"
                shift 2
                ;;
            -G)
                (( $# >= 2 )) || usage_error "option -G requires an argument"
                CLI_GPG_SENDER="$2"
                shift 2
                ;;
            -m)
                (( $# >= 2 )) || usage_error "option -m requires an argument"
                split_list "$2"
                normalize_buildmode_tokens "${REPLY_LIST[@]}"
                OVERRIDE_BUILDMODES+=("${REPLY_LIST[@]}")
                shift 2
                ;;
            -o)
                (( $# >= 2 )) || usage_error "option -o requires an argument"
                OVERRIDE_OUT_DIR="$2"
                shift 2
                ;;
            -p)
                (( $# >= 2 )) || usage_error "option -p requires an argument"
                split_list "$2"
                CLI_EXTRA_PACKAGES+=("${REPLY_LIST[@]}")
                shift 2
                ;;
            -P)
                (( $# >= 2 )) || usage_error "option -P requires an argument"
                OVERRIDE_ISO_PUBLISHER="$2"
                shift 2
                ;;
            -r)
                REMOVE_WORK=1
                shift
                ;;
            -v)
                VERBOSE=$((VERBOSE + 1))
                shift
                ;;
            -w)
                (( $# >= 2 )) || usage_error "option -w requires an argument"
                OVERRIDE_WORK_DIR="$2"
                shift 2
                ;;
            --arch)
                (( $# >= 2 )) || usage_error "option --arch requires an argument"
                case "$2" in
                    x86_64|aarch64) OVERRIDE_ARCH="$2" ;;
                    *) usage_error "unsupported architecture: $2 (supported: x86_64, aarch64)" ;;
                esac
                shift 2
                ;;
            --skip-packages)
                CLI_SKIP_PACKAGES=1
                shift
                ;;
            --prebuilt-root|--rootfs-dir)
                (( $# >= 2 )) || usage_error "option $arg requires an argument"
                if [[ -n "$CLI_PREBUILT_ROOT" && "$CLI_PREBUILT_ROOT" != "$2" ]]; then
                    usage_error "conflicting prebuilt root directories"
                fi
                CLI_PREBUILT_ROOT="$2"
                shift 2
                ;;
            --initramfs)
                (( $# >= 2 )) || usage_error "option --initramfs requires an argument"
                CLI_INITRAMFS="$2"
                shift 2
                ;;
            --kernel)
                (( $# >= 2 )) || usage_error "option --kernel requires an argument"
                CLI_KERNEL="$2"
                shift 2
                ;;
            --initramfs-mode)
                (( $# >= 2 )) || usage_error "option --initramfs-mode requires an argument"
                case "$2" in
                    auto|archiso-mkinitcpio|prebuilt|none) CLI_INITRAMFS_MODE="$2" ;;
                    *) usage_error "invalid initramfs mode: $2" ;;
                esac
                shift 2
                ;;
            --live-kernel)
                (( $# >= 2 )) || usage_error "option --live-kernel requires an argument"
                case "$2" in
                    arch|kavrion) CLI_LIVE_KERNEL="$2" ;;
                    *) usage_error "invalid live kernel: $2 (supported: arch, kavrion)" ;;
                esac
                shift 2
                ;;
            --kavrion-live)
                CLI_KAVRION_LIVE=1
                CLI_LIVE_KERNEL="kavrion"
                shift
                ;;
            --kavrion-kernel-efi)
                (( $# >= 2 )) || usage_error "option --kavrion-kernel-efi requires an argument"
                CLI_KAVRION_KERNEL_EFI="$2"
                shift 2
                ;;
            --kavrion-initramfs)
                (( $# >= 2 )) || usage_error "option --kavrion-initramfs requires an argument"
                CLI_KAVRION_INITRAMFS="$2"
                shift 2
                ;;
            --no-kavrion)
                CLI_NO_KAVRION=1
                shift
                ;;
            --kavrion-repo)
                (( $# >= 2 )) || usage_error "option --kavrion-repo requires an argument"
                CLI_KAVRION_REPO="$2"
                shift 2
                ;;
            --build-kavrion)
                CLI_BUILD_KAVRION=1
                shift
                ;;
            --dry-run|--plan)
                CLI_DRY_RUN=1
                shift
                ;;
            --check)
                CLI_CHECK=1
                shift
                ;;
            --resume)
                CLI_RESUME=1
                shift
                ;;
            --allow-rootless)
                CLI_ALLOW_ROOTLESS=1
                shift
                ;;
            --keep-work)
                CLI_KEEP_WORK=1
                shift
                ;;
            --offline)
                CLI_OFFLINE=1
                shift
                ;;
            --offline-repo)
                (( $# >= 2 )) || usage_error "option --offline-repo requires an argument"
                CLI_OFFLINE_REPO="$2"
                shift 2
                ;;
            --repo)
                (( $# >= 2 )) || usage_error "option --repo requires an argument"
                [[ "$2" == *=* && -n "${2%%=*}" && -n "${2#*=}" ]] \
                    || usage_error "invalid --repo value '$2' (expected NAME=URL)"
                CLI_REPO_ADD+=("$2")
                shift 2
                ;;
            --ala|--snapshot)
                (( $# >= 2 )) || usage_error "option $arg requires an argument"
                CLI_ALA_DATE="$2"
                shift 2
                ;;
            --mirror)
                (( $# >= 2 )) || usage_error "option --mirror requires an argument"
                CLI_MIRROR_URL="$2"
                shift 2
                ;;
            --root-mode)
                (( $# >= 2 )) || usage_error "option --root-mode requires an argument"
                case "$2" in
                    auto|root|fakeroot|userns|none|strict) CLI_ROOT_MODE="$2" ;;
                    *) usage_error "invalid root mode: $2" ;;
                esac
                shift 2
                ;;
            --scriptlet-mode)
                (( $# >= 2 )) || usage_error "option --scriptlet-mode requires an argument"
                case "$2" in
                    skip|auto|require) CLI_SCRIPTLET_MODE="$2" ;;
                    *) usage_error "invalid scriptlet mode: $2" ;;
                esac
                shift 2
                ;;
            --alpm-hooks)
                CLI_ALPM_HOOKS=1
                shift
                ;;
            --no-alpm-hooks)
                CLI_ALPM_HOOKS=0
                shift
                ;;
            --cache-dir)
                (( $# >= 2 )) || usage_error "option --cache-dir requires an argument"
                CLI_CACHE_DIR="$2"
                shift 2
                ;;
            --xpm-bin)
                (( $# >= 2 )) || usage_error "option --xpm-bin requires an argument"
                CLI_XPM_BIN="$2"
                shift 2
                ;;
            --xpkg-bin)
                (( $# >= 2 )) || usage_error "option --xpkg-bin requires an argument"
                CLI_XPKG_BIN="$2"
                shift 2
                ;;
            --source-date-epoch)
                (( $# >= 2 )) || usage_error "option --source-date-epoch requires an argument"
                CLI_SOURCE_DATE_EPOCH="$2"
                shift 2
                ;;
            --no-checksums)
                CLI_NO_CHECKSUMS=1
                shift
                ;;
            --no-sbom)
                CLI_NO_SBOM=1
                shift
                ;;
            --verity)
                CLI_VERITY=1
                shift
                ;;
            --persistence-label)
                (( $# >= 2 )) || usage_error "option --persistence-label requires an argument"
                CLI_PERSISTENCE_LABEL="$2"
                shift 2
                ;;
            --ext4-size)
                (( $# >= 2 )) || usage_error "option --ext4-size requires an argument"
                CLI_EXT4_SIZE="$2"
                shift 2
                ;;
            --allow-unsigned-repos)
                CLI_ALLOW_UNSIGNED=1
                shift
                ;;
            --sign-gpg)
                (( $# >= 2 )) || usage_error "option --sign-gpg requires an argument"
                CLI_SIGN_GPG="$2"
                shift 2
                ;;
            --gpg-homedir)
                (( $# >= 2 )) || usage_error "option --gpg-homedir requires an argument"
                CLI_GPG_HOMEDIR="$2"
                shift 2
                ;;
            --gpg-sender)
                (( $# >= 2 )) || usage_error "option --gpg-sender requires an argument"
                CLI_GPG_SENDER="$2"
                shift 2
                ;;
            --sign-rootfs)
                CLI_SIGN_ROOTFS=1
                shift
                ;;
            --no-sign-rootfs)
                CLI_SIGN_ROOTFS=0
                shift
                ;;
            --sign-iso)
                CLI_SIGN_ISO=1
                shift
                ;;
            --no-sign-iso)
                CLI_SIGN_ISO=0
                shift
                ;;
            --cms-cert)
                (( $# >= 2 )) || usage_error "option --cms-cert requires an argument"
                CLI_CMS_CERT_LIST+=("$2")
                shift 2
                ;;
            --cms-key)
                (( $# >= 2 )) || usage_error "option --cms-key requires an argument"
                CLI_CMS_KEY="$2"
                shift 2
                ;;
            --cms-ca)
                (( $# >= 2 )) || usage_error "option --cms-ca requires an argument"
                CLI_CMS_CA="$2"
                shift 2
                ;;
            --secure-boot)
                CLI_SECURE_BOOT=1
                shift
                ;;
            --sign-pe-cert)
                (( $# >= 2 )) || usage_error "option --sign-pe-cert requires an argument"
                CLI_SIGN_PE_CERT="$2"
                shift 2
                ;;
            --sign-pe-key)
                (( $# >= 2 )) || usage_error "option --sign-pe-key requires an argument"
                CLI_SIGN_PE_KEY="$2"
                shift 2
                ;;
            --shim-efi)
                (( $# >= 2 )) || usage_error "option --shim-efi requires an argument"
                CLI_SHIM_EFI="$2"
                shift 2
                ;;
            --disable-shim-lock)
                CLI_DISABLE_SHIM_LOCK=1
                shift
                ;;
            --enable-shim-lock)
                CLI_DISABLE_SHIM_LOCK=0
                shift
                ;;
            --)
                shift
                while (( $# > 0 )); do
                    if [[ -n "$PROFILE_ARG" ]]; then
                        usage_error "unexpected extra argument: $1"
                    fi
                    PROFILE_ARG="$1"
                    shift
                done
                ;;
            -*)
                usage_error "unknown option: $arg"
                ;;
            *)
                if [[ -n "$PROFILE_ARG" ]]; then
                    usage_error "unexpected extra argument: $arg"
                fi
                PROFILE_ARG="$arg"
                shift
                ;;
        esac
    done

    if [[ -n "$CLI_ALA_DATE" && ! "$CLI_ALA_DATE" =~ ^[0-9]{4}/[0-9]{2}/[0-9]{2}$ ]]; then
        usage_error "invalid --ala date '$CLI_ALA_DATE' (expected YYYY/MM/DD)"
    fi
    if [[ -n "$CLI_SOURCE_DATE_EPOCH" && ! "$CLI_SOURCE_DATE_EPOCH" =~ ^[0-9]+$ ]]; then
        usage_error "--source-date-epoch must be a Unix timestamp: $CLI_SOURCE_DATE_EPOCH"
    fi
    if [[ -n "$CLI_EXT4_SIZE" && ! "$CLI_EXT4_SIZE" =~ ^[0-9]+[KMGTP]?$ ]]; then
        usage_error "invalid --ext4-size value: $CLI_EXT4_SIZE"
    fi
    if [[ -n "$CLI_PERSISTENCE_LABEL" && ! "$CLI_PERSISTENCE_LABEL" =~ ^[A-Za-z0-9_.-]+$ ]]; then
        usage_error "invalid --persistence-label value: $CLI_PERSISTENCE_LABEL"
    fi
    if (( CLI_KAVRION_LIVE )) && [[ -n "$CLI_LIVE_KERNEL" && "$CLI_LIVE_KERNEL" != "kavrion" ]]; then
        usage_error "--kavrion-live conflicts with --live-kernel $CLI_LIVE_KERNEL"
    fi
    if (( ${#CLI_CMS_CERTS[@]} > 0 )) && (( ${#CLI_CMS_CERTS[@]} < 2 || ${#CLI_CMS_CERTS[@]} > 3 )); then
        usage_error "option -c requires 'cert key [ca]' (2 or 3 files)"
    fi
    if (( CLI_KEEP_WORK )) && (( ! REMOVE_WORK )); then
        log_debug "--keep-work has no effect without -r"
    fi

    if [[ -z "$PROFILE_ARG" ]]; then
        usage_error "no profile directory specified"
    fi
}
