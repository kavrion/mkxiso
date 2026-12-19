# shellcheck shell=bash
# Shared helpers for mkxiso.

APP_NAME="${APP_NAME:-mkxiso}"

log_info() {
    printf '[%s] INFO: %s\n' "$APP_NAME" "$*"
}

log_warn() {
    printf '[%s] WARNING: %s\n' "$APP_NAME" "$*" >&2
}

log_error() {
    printf '[%s] ERROR: %s\n' "$APP_NAME" "$*" >&2
}

log_debug() {
    if (( ${VERBOSE:-0} > 0 )); then
        printf '[%s] DEBUG: %s\n' "$APP_NAME" "$*" >&2
    fi
}

die() {
    log_error "$*"
    exit 1
}

run_cmd() {
    if (( ${VERBOSE:-0} > 0 )); then
        printf '[%s] RUN:' "$APP_NAME" >&2
        printf ' %q' "$@" >&2
        printf '\n' >&2
    fi
    "$@"
}

require_cmd() {
    local tool="$1"
    local hint="${2:-}"
    if ! command -v "$tool" >/dev/null 2>&1; then
        if [[ -n "$hint" ]]; then
            die "required host tool not found: $tool ($hint)"
        fi
        die "required host tool not found: $tool"
    fi
}

require_file() {
    local path="$1"
    local what="${2:-file}"
    [[ -f "$path" ]] || die "missing $what: $path"
}

require_dir() {
    local path="$1"
    local what="${2:-directory}"
    [[ -d "$path" ]] || die "missing $what: $path"
}

# Convert a path relative to a base directory into an absolute path.
abs_path() {
    local base="$1"
    local path="$2"
    if [[ "$path" == /* ]]; then
        printf '%s\n' "$path"
    else
        printf '%s/%s\n' "${base%/}" "$path"
    fi
}

# Split a whitespace-separated list into the global array REPLY_LIST.
split_list() {
    REPLY_LIST=()
    local value="$1"
    local -a raw=()
    if [[ -n "$value" ]]; then
        IFS=$' \t\n' read -r -a raw <<<"$value" || true
    fi
    local item
    for item in "${raw[@]}"; do
        if [[ -n "$item" ]]; then
            REPLY_LIST+=("$item")
        fi
    done
}

# Escape a value for use as a sed replacement when '|' is the delimiter.
sed_escape() {
    printf '%s' "$1" | sed -e 's/[\\&|]/\\&/g'
}

# Render an archiso-style boot template using the current build globals.
render_template() {
    local src="$1"
    local dest="$2"
    local v_label v_uuid v_install v_arch v_params v_search
    v_label="$(sed_escape "${ISO_LABEL:-}")"
    v_uuid="$(sed_escape "${ISO_UUID:-}")"
    v_install="$(sed_escape "${INSTALL_DIR:-}")"
    v_arch="$(sed_escape "${ARCH:-}")"
    v_params="$(sed_escape "${KERNEL_PARAMS:-}")"
    v_search="$(sed_escape "${SEARCH_FILENAME:-}")"
    sed \
        -e "s|%ARCHISO_LABEL%|${v_label}|g" \
        -e "s|%ARCHISO_UUID%|${v_uuid}|g" \
        -e "s|%INSTALL_DIR%|${v_install}|g" \
        -e "s|%KERNEL_PARAMS%|${v_params}|g" \
        -e "s|%ARCH%|${v_arch}|g" \
        -e "s|%ARCHISO_SEARCH_FILENAME%|${v_search}|g" \
        "$src" >"$dest"
}

# Reject relative paths and path traversal components.
validate_root_relative_path() {
    local path="$1"
    [[ -n "$path" ]] || return 1
    [[ "$path" == /* ]] || return 1
    local component
    local IFS='/'
    local -a parts=()
    read -r -a parts <<<"$path"
    for component in "${parts[@]}"; do
        if [[ "$component" == ".." ]]; then
            return 1
        fi
    done
    return 0
}

# Check whether an array has a given value.
array_contains() {
    local needle="$1"
    shift
    local item
    for item in "$@"; do
        if [[ "$item" == "$needle" ]]; then
            return 0
        fi
    done
    return 1
}

# Escape a string for a TOML basic string.
toml_escape() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}
