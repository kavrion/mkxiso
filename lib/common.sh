# shellcheck shell=bash
# Shared helpers for mkxiso.

APP_NAME="${APP_NAME:-mkxiso}"
MKXISO_VERSION="0.2.0"

log_info() {
    printf '[%s] INFO: %s\n' "$APP_NAME" "$*"
    log_event info "$*"
}

log_warn() {
    printf '[%s] WARNING: %s\n' "$APP_NAME" "$*" >&2
    log_event warn "$*"
}

log_error() {
    printf '[%s] ERROR: %s\n' "$APP_NAME" "$*" >&2
    log_event error "$*"
}

log_debug() {
    if (( ${VERBOSE:-0} > 0 )); then
        printf '[%s] DEBUG: %s\n' "$APP_NAME" "$*" >&2
    fi
    log_event debug "$*"
}

die() {
    log_error "$*"
    exit 1
}

die_precondition() {
    log_event error "$*"
    printf '[%s] ERROR: %s\n' "$APP_NAME" "$*" >&2
    exit 3
}

json_escape() {
    local value="$1"
    value="${value//\\/\\\\}"
    value="${value//\"/\\\"}"
    value="${value//$'\n'/\\n}"
    value="${value//$'\r'/\\r}"
    value="${value//$'\t'/\\t}"
    printf '%s' "$value"
}

# Escape a string for a TOML basic string.
toml_escape() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

log_event() {
    local level="$1"
    shift
    local file="${EVENTS_LOG_FILE:-${MKXISO_LOG:-}}"
    [[ -n "$file" ]] || return 0
    local dir
    dir="$(dirname -- "$file")"
    [[ -d "$dir" ]] || mkdir -p -- "$dir" 2>/dev/null || return 0
    local ts msg event
    ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    msg="$(json_escape "$*")"
    event="$(json_escape "${CURRENT_STAGE:-general}")"
    printf '{"ts":"%s","level":"%s","stage":"%s","message":"%s"}\n' \
        "$ts" "$level" "$event" "$msg" >>"$file" 2>/dev/null || true
}

set_stage() {
    CURRENT_STAGE="$1"
    log_event "stage $1"
}

run_cmd() {
    if (( ${VERBOSE:-0} > 0 )); then
        printf '[%s] RUN:' "$APP_NAME" >&2
        printf ' %q' "$@" >&2
        printf '\n' >&2
    fi
    if [[ -n "${COMMAND_LOG:-}" ]]; then
        {
            printf '%s ' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
            printf '%q ' "$@"
            printf '\n'
        } >>"$COMMAND_LOG" 2>/dev/null || true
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

is_truthy() {
    case "${1:-}" in
        1|yes|YES|Yes|true|TRUE|True|on|ON|On) return 0 ;;
        *) return 1 ;;
    esac
}

# Render an archiso-style boot template using the current build globals.
render_template() {
    local src="$1"
    local dest="$2"
    local v_label v_uuid v_install v_arch v_params v_search
    local v_pkg v_persist v_netboot v_iso_name v_iso_version
    v_label="$(sed_escape "${ISO_LABEL:-}")"
    v_uuid="$(sed_escape "${ISO_UUID:-}")"
    v_install="$(sed_escape "${INSTALL_DIR:-}")"
    v_arch="$(sed_escape "${ARCH:-}")"
    v_params="$(sed_escape "${KERNEL_PARAMS:-}")"
    v_search="$(sed_escape "${SEARCH_FILENAME:-}")"
    v_pkg="$(sed_escape "${LIVE_KERNEL_PKG:-linux}")"
    v_persist="$(sed_escape "${PERSISTENCE_PARAMS:-}")"
    v_netboot="$(sed_escape "${NETBOOT_SERVER:-}")"
    v_iso_name="$(sed_escape "${ISO_NAME:-}")"
    v_iso_version="$(sed_escape "${ISO_VERSION:-}")"
    mkdir -p -- "$(dirname -- "$dest")"
    sed \
        -e "s|%ARCHISO_LABEL%|${v_label}|g" \
        -e "s|%ARCHISO_UUID%|${v_uuid}|g" \
        -e "s|%INSTALL_DIR%|${v_install}|g" \
        -e "s|%KERNEL_PARAMS%|${v_params}|g" \
        -e "s|%ARCH%|${v_arch}|g" \
        -e "s|%ARCHISO_SEARCH_FILENAME%|${v_search}|g" \
        -e "s|%KERNEL_PKG%|${v_pkg}|g" \
        -e "s|%PERSISTENCE_PARAMS%|${v_persist}|g" \
        -e "s|%NETBOOT_SERVER%|${v_netboot}|g" \
        -e "s|%ISO_NAME%|${v_iso_name}|g" \
        -e "s|%ISO_VERSION%|${v_iso_version}|g" \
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

# Check that a resolved path stays inside a base directory.
path_within() {
    local base="$1"
    local path="$2"
    local base_real path_real
    base_real="$(realpath -m -- "$base")"
    path_real="$(realpath -m -- "$path")"
    [[ "$path_real" == "$base_real" || "$path_real" == "$base_real"/* ]]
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

array_unique() {
    local -n _src_ref="$1"
    local -n _dst_ref="$2"
    local -a _copy=("${_src_ref[@]}")
    _dst_ref=()
    local -A _seen=()
    local item
    for item in "${_copy[@]}"; do
        [[ -n "$item" ]] || continue
        if [[ -z "${_seen[$item]:-}" ]]; then
            _seen["$item"]=1
            _dst_ref+=("$item")
        fi
    done
}

# Deterministic hash over the profile tree contents and relative paths.
profile_digest() {
    local dir="$1"
    (
        cd -- "$dir" || exit 1
        find . -type f -not -path './.git/*' -print0 \
            | LC_ALL=C sort -z \
            | xargs -0 -r sha256sum
    ) | sha256sum | awk '{print $1}'
}

stage_marker_path() {
    printf '%s/%s.done\n' "${WORK_DONE_DIR:-$WORK_DIR/run-once}" "$1"
}

stage_is_done() {
    (( ${RESUME:-0} > 0 )) || return 1
    [[ -f "$(stage_marker_path "$1")" ]]
}

stage_marker_value() {
    local file
    file="$(stage_marker_path "$1")"
    [[ -f "$file" ]] && cat -- "$file"
}

mark_stage() {
    local name="$1"
    local value="${2:-done}"
    local dir file tmp
    dir="${WORK_DONE_DIR:-$WORK_DIR/run-once}"
    mkdir -p -- "$dir"
    file="$dir/$name.done"
    tmp="$dir/.$name.done.tmp"
    printf '%s\n' "$value" >"$tmp"
    mv -- "$tmp" "$file"
}

# Refuse to delete obviously protected paths.
safe_rm_rf() {
    local target="$1"
    [[ -n "$target" ]] || die "refusing to remove an empty path"
    local resolved home ws
    resolved="$(realpath -m -- "$target")"
    home="$(realpath -m -- "${HOME:-/root}")"
    ws="${KAVRION_WORKSPACE:-}"
    [[ "$resolved" != "/" ]] || die "refusing to remove /"
    [[ "$resolved" != "$home" ]] || die "refusing to remove HOME: $resolved"
    if [[ -n "$ws" ]]; then
        [[ "$resolved" != "$(realpath -m -- "$ws")" ]] || die "refusing to remove workspace root"
    fi
    rm -rf -- "$resolved"
}

iso_date_stamp() {
    local epoch="$1"
    date -u -d "@$epoch" +%Y%m%d%H%M%S00
}

deterministic_hex32() {
    local seed="$1"
    printf '%s' "$seed" | sha256sum | cut -c1-8
}

# Compute a deterministic hash-seed UUID for ext4.
ext4_hash_seed() {
    local epoch="$1"
    local ns="93a870ff-8565-4cf3-a67b-f47299271a96"
    if command -v uuidgen >/dev/null 2>&1; then
        uuidgen --sha1 --namespace "$ns" --name "$epoch ext4 hash seed" 2>/dev/null && return 0
    fi
    local hex
    hex="$(printf '%s' "$epoch ext4 hash seed" | sha256sum | awk '{print $1}')"
    printf '%s-%s-%s-%s-%s\n' "${hex:0:8}" "${hex:8:4}" "${hex:12:4}" "${hex:16:4}" "${hex:20:12}"
}

file_sha256() {
    sha256sum -- "$1" | awk '{print $1}'
}

file_size() {
    stat -c %s -- "$1"
}

copy_tree_normalized() {
    local src="$1"
    local dest="$2"
    [[ -d "$src" ]] || return 0
    mkdir -p -- "$dest"
    # cp keeps symlinks and applies source permission bits masked by umask
    # (0022) without preserving host ownership or timestamps. Existing files
    # in the destination that are not present in the overlay are untouched.
    cp -a --no-preserve=ownership,mode,timestamps,xattr -- "$src/." "$dest/"
}
