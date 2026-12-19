# shellcheck shell=bash
# Command line parsing and usage output for mkxiso.

usage() {
    cat <<EOF
usage: ${APP_NAME} [options] <profile_dir>

Build a Kavrion live ISO from an archiso-compatible profile using xpm/xpkg
instead of pacman/pacstrap.

standard options:
  -A <application>   Set the ISO application name
  -C <file>          Set the xpm configuration file (build time)
  -D <install_dir>   Set the ISO install directory
  -h                 Show this help and exit
  -L <label>         Set the ISO volume label (max 32 characters)
  -m [mode ..]       Build mode(s); only 'iso' is supported initially
  -o <out_dir>       Set the output directory (default: ./out)
  -p [package ..]    Add extra package(s), space separated or repeated
  -P <publisher>     Set the ISO publisher
  -r                 Remove the working directory on success
  -v                 Enable verbose output
  -w <work_dir>      Set the working directory (default: ./work)

prototype options:
  --skip-packages        Do not install packages with xpm
  --prebuilt-root DIR    Use an existing live root tree (alias: --rootfs-dir)
  --rootfs-dir DIR       Alias for --prebuilt-root
  --initramfs FILE       Use a prebuilt initramfs-linux.img (for testing)
  --kernel FILE          Use a prebuilt vmlinuz-linux (for testing)
  --no-kavrion           Skip the local Kavrion repo and live overlay
  --kavrion-repo DIR     Consume an existing local Kavrion repo directory
  --build-kavrion        Build the local Kavrion repo into the work directory

Environment:
  SOURCE_DATE_EPOCH      Reproducibility timestamp; falls back to work/build_date
                         and then to the current time
  XPM_BIN                Path to the xpm binary used for package installation
  XPKG_BIN               Path to the xpkg binary copied into the live overlay
  KAVRION_WORKSPACE      Workspace root (default: parent of mkxiso)
  KAVRION_REPO_OUT       Existing local Kavrion repo to consume
EOF
}

usage_error() {
    log_error "$*"
    usage >&2
    exit 2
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
    OVERRIDE_BUILDMODES=()
    CLI_EXTRA_PACKAGES=()
    REMOVE_WORK=0
    VERBOSE=0
    CLI_SKIP_PACKAGES=0
    CLI_PREBUILT_ROOT=""
    CLI_INITRAMFS=""
    CLI_KERNEL=""
    CLI_NO_KAVRION=0
    CLI_KAVRION_REPO=""
    CLI_BUILD_KAVRION=0

    local arg value
    while (( $# > 0 )); do
        arg="$1"
        case "$arg" in
            -h|--help)
                usage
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
            -m)
                (( $# >= 2 )) || usage_error "option -m requires an argument"
                split_list "$2"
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

    if [[ -z "$PROFILE_ARG" ]]; then
        usage_error "no profile directory specified"
    fi
}
