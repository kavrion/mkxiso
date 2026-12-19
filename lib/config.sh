# shellcheck shell=bash
# Effective xpm configuration, repositories, keyring and offline/ALA support.

CONFIG_REPO_NAMES=()
declare -A CONFIG_REPO_SERVERS=()
declare -A CONFIG_REPO_SIG=()
declare -A CONFIG_REPO_DBSIG=()
CONFIG_PARALLEL_DOWNLOADS=5
CONFIG_PARSED_SIG=""
CONFIG_PARSED_DBSIG=""

config_reset_repos() {
    CONFIG_REPO_NAMES=()
    CONFIG_REPO_SERVERS=()
    CONFIG_REPO_SIG=()
    CONFIG_REPO_DBSIG=()
    CONFIG_PARALLEL_DOWNLOADS=5
    CONFIG_PARSED_SIG=""
    CONFIG_PARSED_DBSIG=""
}

config_add_repo() {
    local name="$1"
    local servers="$2"
    local sig="$3"
    local dbsig="$4"
    local replace="${5:-0}"
    if (( replace )) && array_contains "$name" "${CONFIG_REPO_NAMES[@]}"; then
        local -a filtered=()
        local r
        for r in "${CONFIG_REPO_NAMES[@]}"; do
            [[ "$r" == "$name" ]] || filtered+=("$r")
        done
        CONFIG_REPO_NAMES=("${filtered[@]}")
    fi
    if ! array_contains "$name" "${CONFIG_REPO_NAMES[@]}"; then
        CONFIG_REPO_NAMES+=("$name")
    fi
    CONFIG_REPO_SERVERS["$name"]="$servers"
    CONFIG_REPO_SIG["$name"]="$sig"
    CONFIG_REPO_DBSIG["$name"]="$dbsig"
}

config_prepend_repo_order() {
    local name="$1"
    local -a new_order=("$name")
    local r
    for r in "${CONFIG_REPO_NAMES[@]}"; do
        [[ "$r" == "$name" ]] || new_order+=("$r")
    done
    CONFIG_REPO_NAMES=("${new_order[@]}")
}

is_pacman_conf_file() {
    local file="$1"
    if [[ "${file##*/}" == "pacman.conf" ]]; then
        return 0
    fi
    if grep -Eq '^[[:space:]]*(SigLevel|Architecture|Server|Include)[[:space:]]*=' "$file" 2>/dev/null; then
        return 0
    fi
    return 1
}

pacman_siglevel_split() {
    local value="$1"
    local pkg="" db=""
    local token lower
    local -a tokens=()
    split_list "$value"
    tokens=("${REPLY_LIST[@]}")
    for token in "${tokens[@]}"; do
        lower="${token,,}"
        case "$lower" in
            required) pkg="${pkg:-required}" ;;
            optional) pkg="${pkg:-optional}" ;;
            never) pkg="${pkg:-never}" ;;
            databaserequired) db="required" ;;
            databaseoptional) db="optional" ;;
            databasenever) db="never" ;;
            database*) ;;
        esac
    done
    # Pacman tokens may be joined without spaces after the top-level token
    # (e.g. "Required DatabaseOptional"); handle split pieces conservatively.
    if [[ -z "$pkg" ]]; then
        local first="${value%% *}"
        case "${first,,}" in
            required) pkg=required ;;
            optional) pkg=optional ;;
            never) pkg=never ;;
        esac
    fi
    if [[ -z "$db" ]]; then
        if [[ "${value,,}" == *databaseoptional* ]]; then
            db=optional
        elif [[ "${value,,}" == *databaserequired* ]]; then
            db=required
        elif [[ "${value,,}" == *databasenever* ]]; then
            db=never
        else
            db="$pkg"
        fi
    fi
    PACMAN_SIG_PKG="$pkg"
    PACMAN_SIG_DB="$db"
}

pacman_resolve_include() {
    local conf_dir="$1"
    local include_path="$2"
    local abs
    if [[ "$include_path" == /* ]]; then
        abs="$include_path"
    else
        abs="$conf_dir/$include_path"
    fi
    [[ -f "$abs" ]] || return 1
    printf '%s\n' "$abs"
}

pacman_include_servers() {
    local abs="$1"
    local line val
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%%#*}"
        [[ "$line" =~ ^[[:space:]]*Server[[:space:]]*=[[:space:]]*(.+) ]] || continue
        val="${BASH_REMATCH[1]}"
        val="${val#"${val%%[![:space:]]*}"}"
        val="${val%"${val##*[![:space:]]}"}"
        [[ -n "$val" ]] && printf '%s\n' "$val"
    done <"$abs"
}

parse_pacman_conf() {
    local file="$1"
    local conf_dir
    conf_dir="$(dirname -- "$file")"
    config_reset_repos
    local section=""
    local current_repo=""
    local -a extra_servers=()
    local line key value section_name
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%%#*}"
        line="$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
        [[ -n "$line" ]] || continue
        if [[ "$line" =~ ^\[(.+)\]$ ]]; then
            section_name="${BASH_REMATCH[1]}"
            if [[ "$section_name" == "options" || "$section_name" == "Options" ]]; then
                section="options"
                current_repo=""
            else
                section="repo"
                current_repo="$section_name"
                config_add_repo "$current_repo" "" "" ""
            fi
            continue
        fi
        [[ "$line" == *=* ]] || continue
        key="${line%%=*}"
        value="${line#*=}"
        key="$(printf '%s' "$key" | sed -e 's/[[:space:]]*$//')"
        value="$(printf '%s' "$value" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
        if [[ "$section" == "options" ]]; then
            case "${key,,}" in
                siglevel)
                    pacman_siglevel_split "$value"
                    CONFIG_PARSED_SIG="${PACMAN_SIG_PKG:-required}"
                    CONFIG_PARSED_DBSIG="${PACMAN_SIG_DB:-optional}"
                    ;;
                paralleldownloads)
                    if [[ "$value" =~ ^[0-9]+$ ]]; then
                        CONFIG_PARALLEL_DOWNLOADS="$value"
                    fi
                    ;;
                include)
                    local inc_abs=""
                    if ! inc_abs="$(pacman_resolve_include "$conf_dir" "$value")"; then
                        die "cannot resolve pacman.conf Include file: $value"
                    fi
                    ;;
            esac
        elif [[ "$section" == "repo" && -n "$current_repo" ]]; then
            case "${key,,}" in
                server)
                    extra_servers=()
                    while IFS= read -r srv; do
                        extra_servers+=("$srv")
                    done < <(printf '%s' "${CONFIG_REPO_SERVERS[$current_repo]:-}" | sed '/^$/d')
                    extra_servers+=("$value")
                    CONFIG_REPO_SERVERS["$current_repo"]="$(
                        printf '%s\n' "${extra_servers[@]}"
                    )"
                    ;;
                include)
                    local inc_abs="" srv
                    if ! inc_abs="$(pacman_resolve_include "$conf_dir" "$value")"; then
                        die "cannot resolve pacman.conf Include file: $value"
                    fi
                    while IFS= read -r srv; do
                        [[ -n "$srv" ]] || continue
                        extra_servers=()
                        while IFS= read -r existing; do
                            extra_servers+=("$existing")
                        done < <(printf '%s' "${CONFIG_REPO_SERVERS[$current_repo]:-}" | sed '/^$/d')
                        extra_servers+=("$srv")
                        CONFIG_REPO_SERVERS["$current_repo"]="$(
                            printf '%s\n' "${extra_servers[@]}"
                        )"
                    done < <(pacman_include_servers "$inc_abs")
                    ;;
                siglevel)
                    pacman_siglevel_split "$value"
                    CONFIG_REPO_SIG["$current_repo"]="${PACMAN_SIG_PKG:-}"
                    CONFIG_REPO_DBSIG["$current_repo"]="${PACMAN_SIG_DB:-}"
                    ;;
            esac
        fi
    done <"$file"
}

extract_toml_string() {
    local line="$1"
    local value
    if [[ "$line" =~ \"([^\"]*)\" ]]; then
        value="${BASH_REMATCH[1]}"
        printf '%s' "$value"
        return 0
    fi
    if [[ "$line" =~ \'([^\']*)\' ]]; then
        value="${BASH_REMATCH[1]}"
        printf '%s' "$value"
        return 0
    fi
    return 1
}

parse_toml_xpm_conf() {
    local file="$1"
    config_reset_repos
    local in_repo=0 current_repo="" in_servers=0
    local line key value
    while IFS= read -r line || [[ -n "$line" ]]; do
        local stripped="${line%%#*}"
        stripped="$(printf '%s' "$stripped" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
        [[ -n "$stripped" ]] || continue
        if [[ "$stripped" =~ ^\[\[[[:space:]]*repo[[:space:]]*\]\]$ ]]; then
            in_repo=1
            current_repo=""
            in_servers=0
            continue
        fi
        if [[ "$stripped" =~ ^\[(.+)\]$ ]]; then
            in_repo=0
            current_repo=""
            in_servers=0
            continue
        fi
        if (( in_repo )); then
            if (( in_servers )); then
                local srv
                while IFS= read -r srv; do
                    [[ -n "$srv" ]] || continue
                    local existing
                    existing="${CONFIG_REPO_SERVERS[$current_repo]:-}"
                    if [[ -n "$existing" ]]; then
                        CONFIG_REPO_SERVERS["$current_repo"]="${existing}"$'\n'"$srv"
                    else
                        CONFIG_REPO_SERVERS["$current_repo"]="$srv"
                    fi
                done < <(printf '%s\n' "$stripped" | grep -oE '"[^"]*"' | sed -e 's/^"//' -e 's/"$//')
                if [[ "$stripped" == *"]"* ]]; then
                    in_servers=0
                fi
                continue
            fi
            if [[ "$stripped" =~ ^name[[:space:]]*=[[:space:]]*(.*)$ ]]; then
                value="$(extract_toml_string "${BASH_REMATCH[1]}" || true)"
                current_repo="$value"
                if [[ -n "$current_repo" ]]; then
                    config_add_repo "$current_repo" "" "" ""
                fi
                continue
            fi
            if [[ -n "$current_repo" ]]; then
                if [[ "$stripped" =~ ^server[[:space:]]*=[[:space:]]*(.*)$ ]]; then
                    local rest="${BASH_REMATCH[1]}"
                    local srv
                    while IFS= read -r srv; do
                        [[ -n "$srv" ]] || continue
                        local existing="${CONFIG_REPO_SERVERS[$current_repo]:-}"
                        if [[ -n "$existing" ]]; then
                            CONFIG_REPO_SERVERS["$current_repo"]="${existing}"$'\n'"$srv"
                        else
                            CONFIG_REPO_SERVERS["$current_repo"]="$srv"
                        fi
                    done < <(printf '%s\n' "$rest" | grep -oE '"[^"]*"' | sed -e 's/^"//' -e 's/"$//')
                    if [[ "$rest" != *"]"* ]]; then
                        in_servers=1
                    fi
                    continue
                fi
                if [[ "$stripped" =~ ^sig_level[[:space:]]*=[[:space:]]*\"?([a-zA-Z]+)\"?$ ]]; then
                    CONFIG_REPO_SIG["$current_repo"]="${BASH_REMATCH[1],,}"
                    continue
                fi
                if [[ "$stripped" =~ ^database_sig_level[[:space:]]*=[[:space:]]*\"?([a-zA-Z]+)\"?$ ]]; then
                    CONFIG_REPO_DBSIG["$current_repo"]="${BASH_REMATCH[1],,}"
                    continue
                fi
            fi
        else
            if [[ "$stripped" =~ ^parallel_downloads[[:space:]]*=[[:space:]]*([0-9]+) ]]; then
                CONFIG_PARALLEL_DOWNLOADS="${BASH_REMATCH[1]}"
            elif [[ "$stripped" =~ ^sig_level[[:space:]]*=[[:space:]]*\"?([a-zA-Z]+)\"?$ ]]; then
                CONFIG_PARSED_SIG="${BASH_REMATCH[1],,}"
            elif [[ "$stripped" =~ ^database_sig_level[[:space:]]*=[[:space:]]*\"?([a-zA-Z]+)\"?$ ]]; then
                CONFIG_PARSED_DBSIG="${BASH_REMATCH[1],,}"
            fi
        fi
    done <"$file"
}

config_load_source() {
    local file="$1"
    if is_pacman_conf_file "$file"; then
        parse_pacman_conf "$file"
    else
        parse_toml_xpm_conf "$file"
    fi
}

config_server_list() {
    local code="$1"
    local server
    printf '%s\n' "$code" | sed '/^[[:space:]]*$/d'
}

config_normalize_servers() {
    local code="$1"
    printf '%s\n' "$code" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | sed '/^$/d'
}

config_effective_role_sig() {
    local parsed="$1"
    local fallback="$2"
    if [[ -z "$parsed" || "$parsed" == "never" ]]; then
        printf '%s' "$fallback"
    else
        printf '%s' "$parsed"
    fi
}

config_apply_ala_or_mirror() {
    local a_date="${CLI_ALA_DATE:-${ala_date:-}}"
    local mirror="${CLI_MIRROR_URL:-${arch_mirror:-}}"
    local template=""
    if [[ -n "$a_date" ]]; then
        template="https://archive.archlinux.org/repos/${a_date}/\$repo/os/\$arch"
    elif [[ -n "$mirror" ]]; then
        template="${mirror%/}/\$repo/os/\$arch"
    elif (( ${#arch_mirrors[@]} > 0 )); then
        return 0
    fi
    local -a arch_repo_names=(core extra multilib)
    local found_arch=0 name
    if [[ -n "$template" ]]; then
        for name in "${CONFIG_REPO_NAMES[@]}"; do
            case "$name" in
                core|extra|multilib)
                    found_arch=1
                    CONFIG_REPO_SERVERS["$name"]="$template"
                    ;;
            esac
        done
        if (( ! found_arch )); then
            CONFIG_REPO_NAMES+=("core" "extra")
            CONFIG_REPO_SERVERS["core"]="$template"
            CONFIG_REPO_SERVERS["extra"]="$template"
            CONFIG_REPO_SIG["core"]="${package_siglevel}"
            CONFIG_REPO_SIG["extra"]="${package_siglevel}"
            CONFIG_REPO_DBSIG["core"]="${package_database_siglevel}"
            CONFIG_REPO_DBSIG["extra"]="${package_database_siglevel}"
        fi
    elif is_truthy "${arch_repositories:-no}" || (( ${#arch_mirrors[@]} > 0 )); then
        local mirrors_code=""
        if (( ${#arch_mirrors[@]} > 0 )); then
            mirrors_code="$(printf '%s\n' "${arch_mirrors[@]}")"
        else
            mirrors_code="https://geo.mirror.pkgbuild.com/\$repo/os/\$arch"
        fi
        for name in core extra; do
            if ! array_contains "$name" "${CONFIG_REPO_NAMES[@]}"; then
                CONFIG_REPO_NAMES+=("$name")
            fi
            CONFIG_REPO_SERVERS["$name"]="$mirrors_code"
            CONFIG_REPO_SIG["$name"]="${package_siglevel}"
            CONFIG_REPO_DBSIG["$name"]="${package_database_siglevel}"
        done
    fi
}

config_apply_offline_repo() {
    local dir="$1"
    local odir
    odir="$(realpath -m -- "$dir")"
    [[ -d "$odir" ]] || die "offline repository directory does not exist: $dir"
    local -a kept=()
    local name server
    for name in "${CONFIG_REPO_NAMES[@]}"; do
        local all_local=1
        while IFS= read -r server; do
            [[ -n "$server" ]] || continue
            [[ "$server" == file://* ]] || all_local=0
        done < <(config_normalize_servers "${CONFIG_REPO_SERVERS[$name]:-}")
        if (( all_local )) && [[ "$name" != "arch" ]]; then
            kept+=("$name")
        fi
    done
    CONFIG_REPO_NAMES=("arch")
    CONFIG_REPO_SERVERS["arch"]="file://$odir"
    CONFIG_REPO_SIG["arch"]="${package_siglevel}"
    CONFIG_REPO_DBSIG["arch"]="${package_database_siglevel}"
    for name in "${kept[@]}"; do
        CONFIG_REPO_NAMES+=("$name")
    done
    KAVRION_OFFLINE_REPO_DIR="$odir"
}

validate_offline_plan() {
    local offline=0
    if (( ${CLI_OFFLINE:-0} )) || is_truthy "${MKXISO_OFFLINE:-0}"; then
        offline=1
    fi
    [[ -n "${CLI_OFFLINE_REPO:-}" ]] && offline=1
    (( offline )) || return 0
    if [[ -n "${CLI_OFFLINE_REPO:-}" ]]; then
        local odir
        odir="$(realpath -m -- "$CLI_OFFLINE_REPO")"
        [[ -d "$odir" ]] || die "offline repository directory does not exist: $CLI_OFFLINE_REPO"
        return 0
    fi
    local bad=0 entry url name server
    for entry in "${package_repos[@]}"; do
        if [[ "$entry" == *=* ]]; then url="${entry#*=}"; else url="${entry#*|}"; fi
        if [[ "$url" != file://* && "$url" != *://*/* && "$url" != /* ]]; then
            :
        fi
        if [[ "$url" == *://* && "$url" != file://* ]]; then
            log_error "offline build requested but package_repos contains a remote URL: $url"
            bad=1
        fi
    done
    for entry in "${CLI_REPO_ADD[@]}"; do
        url="${entry#*=}"
        if [[ "$url" != file://* && "$url" == *://* ]]; then
            log_error "offline build requested but --repo contains a remote URL: $url"
            bad=1
        fi
    done
    if [[ -n "${CLI_ALA_DATE:-${ala_date:-}}" || -n "${CLI_MIRROR_URL:-${arch_mirror:-}}" ]] \
        || is_truthy "${arch_repositories:-no}"; then
        log_error "offline build requested but Arch mirror/ALA repository selection is remote"
        bad=1
    fi
    if [[ -f "${XPM_CONF:-}" ]]; then
        config_reset_repos
        config_load_source "$XPM_CONF"
        for name in "${CONFIG_REPO_NAMES[@]}"; do
            while IFS= read -r server; do
                [[ -n "$server" ]] || continue
                if [[ "$server" != file://* ]]; then
                    log_error "offline build requested but repository '$name' requires network: $server"
                    bad=1
                fi
            done < <(config_normalize_servers "${CONFIG_REPO_SERVERS[$name]:-}")
        done
    fi
    if (( bad )); then
        die "offline mode requires every repository server to use file:// URLs"
    fi
}

config_validate_offline() {
    local name server had_remote=0
    for name in "${CONFIG_REPO_NAMES[@]}"; do
        while IFS= read -r server; do
            [[ -n "$server" ]] || continue
            if [[ "$server" != file://* ]]; then
                had_remote=1
                log_error "offline build requested but repository '$name' requires network: $server"
            fi
        done < <(config_normalize_servers "${CONFIG_REPO_SERVERS[$name]:-}")
    done
    if (( had_remote )); then
        die "offline mode requires every repository server to use file:// URLs"
    fi
}

config_validate_key_material() {
    local sig="$1"
    [[ "$sig" == "never" ]] && return 0
    local have_material=0
    if [[ -f /usr/share/pacman/keyrings/archlinux.gpg ]]; then
        have_material=1
    fi
    if (( ${#keyring_keys[@]} > 0 )); then
        have_material=1
    fi
    if [[ -n "${WORK_ROOT:-}" && -f "$WORK_ROOT/usr/share/pacman/keyrings/archlinux.gpg" ]]; then
        have_material=1
    fi
    if [[ -n "${xpm_gpg_dir:-}" && -d "$xpm_gpg_dir" ]]; then
        have_material=1
    fi
    if (( ! have_material )); then
        local name any_required=0
        for name in "${CONFIG_REPO_NAMES[@]}"; do
            if [[ "${CONFIG_REPO_SIG[$name]:-$sig}" != "never" ]]; then
                any_required=1
                break
            fi
        done
        if (( any_required )); then
            die "signature verification requires key material (host /usr/share/pacman/keyrings/archlinux.gpg, rootfs keyring, or keyring_keys) for required repositories"
        fi
    fi
    return 0
}

write_xpm_config_toml() {
    local out="$1"
    local root="$2"
    local cache="$3"
    local logfile="$4"
    local gpgdir="$5"
    local sig="$6"
    local dbsig="$7"
    local alpm_hooks_value="$8"
    local scriptlet_mode_value="$9"
    local architecture="${10}"
    local live_mode="${11:-0}"
    local -a extra_repos=()
    local tmp root_prefix
    if [[ "$root" == "/" ]]; then root_prefix=""; else root_prefix="${root%/}"; fi
    tmp="$out.tmp"
    {
        printf '# Generated by %s %s\n' "$APP_NAME" "$MKXISO_VERSION"
        printf '[options]\n'
        printf 'root_dir = "%s"\n' "$(toml_escape "$root")"
        printf 'db_path = "%s"\n' "$(toml_escape "$root_prefix/var/lib/xpm")"
        printf 'cache_dir = "%s"\n' "$(toml_escape "$cache")"
        printf 'log_file = "%s"\n' "$(toml_escape "$logfile")"
        printf 'gpg_dir = "%s"\n' "$(toml_escape "$gpgdir")"
        printf 'architecture = "%s"\n' "$(toml_escape "$architecture")"
        printf 'sig_level = "%s"\n' "$(toml_escape "$sig")"
        printf 'database_sig_level = "%s"\n' "$(toml_escape "$dbsig")"
        printf 'color = false\n'
        printf 'parallel_downloads = %s\n' "$CONFIG_PARALLEL_DOWNLOADS"
        printf 'check_space = false\n'
        printf 'shell_integration = false\n'
        printf 'alpm_hooks = %s\n' "$(is_truthy "$alpm_hooks_value" && echo true || echo false)"
        printf 'scriptlet_mode = "%s"\n' "$(toml_escape "$scriptlet_mode_value")"
    } >"$tmp"
    local name server
    for name in "${CONFIG_REPO_NAMES[@]}"; do
        {
            printf '\n[[repo]]\n'
            printf 'name = "%s"\n' "$(toml_escape "$name")"
            printf 'server = [\n'
            while IFS= read -r server; do
                [[ -n "$server" ]] || continue
                printf '    "%s",\n' "$(toml_escape "$server")"
            done < <(config_normalize_servers "${CONFIG_REPO_SERVERS[$name]:-}")
            printf ']\n'
            printf 'sig_level = "%s"\n' "$(toml_escape "${CONFIG_REPO_SIG[$name]:-$sig}")"
            printf 'database_sig_level = "%s"\n' "$(toml_escape "${CONFIG_REPO_DBSIG[$name]:-$dbsig}")"
        } >>"$tmp"
    done
    if (( live_mode )); then :; fi
    mv -- "$tmp" "$out"
    chmod 0644 -- "$out"
}

generate_xpm_conf_for() {
    local root="$1"
    local out="$2"
    local source_conf="${XPM_CONF:-}"
    config_reset_repos
    local allow_unsigned=0
    if (( ${CLI_ALLOW_UNSIGNED:-0} )) || is_truthy "${allow_unsigned_repos:-no}"; then
        allow_unsigned=1
    fi
    if [[ -f "$source_conf" ]]; then
        config_load_source "$source_conf"
    elif [[ -n "$source_conf" ]]; then
        die "xpm configuration file not found: $source_conf"
    else
        die "no xpm configuration file configured (use -C or profile xpm_conf)"
    fi

    local eff_sig="${package_siglevel:-required}"
    local eff_dbsig="${package_database_siglevel:-optional}"
    if [[ "$eff_sig" == "never" || "$eff_dbsig" == "never" ]]; then
        if (( ! allow_unsigned )); then
            die "signature verification disabled in effective configuration; pass --allow-unsigned-repos explicitly"
        fi
    fi
    local name
    for name in "${CONFIG_REPO_NAMES[@]}"; do
        local rsig rdbsig
        rsig="$(config_effective_role_sig "${CONFIG_REPO_SIG[$name]:-}" "$eff_sig")"
        rdbsig="$(config_effective_role_sig "${CONFIG_REPO_DBSIG[$name]:-}" "$eff_dbsig")"
        CONFIG_REPO_SIG["$name"]="$rsig"
        CONFIG_REPO_DBSIG["$name"]="$rdbsig"
    done

    local -a staged_names=()
    local -A staged_servers=() staged_sig=() staged_dbsig=()
    local repo_entry rname rurl repo_path db_name idx
    if (( ${#local_repo_paths[@]} > 0 )); then
        for (( idx=0; idx<${#local_repo_paths[@]}; idx++ )); do
            repo_entry="${local_repo_paths[$idx]}"
            repo_path="$repo_entry"
            if [[ "$repo_entry" == *=* && ! -d "$repo_entry" ]]; then
                rname="${repo_entry%%=*}"
                repo_path="${repo_entry#*=}"
            elif (( idx < ${#local_repo_names[@]} )) && [[ -n "${local_repo_names[$idx]}" ]]; then
                rname="${local_repo_names[$idx]}"
            else
                local dbf
                dbf="$(find "$repo_path" -maxdepth 1 -type f -name '*.db' ! -name '*.files*' -print -quit 2>/dev/null || true)"
                if [[ -z "$dbf" ]]; then
                    die "cannot infer repository name in $repo_path (no .db file)"
                fi
                db_name="$(basename -- "$dbf")"
                rname="${db_name%.db}"
            fi
            if [[ ! -f "$repo_path/$rname.files" ]]; then
                log_warn "local repository $repo_path has no $rname.files file"
            fi
            staged_names+=("$rname")
            staged_servers["$rname"]="file://$repo_path"
            staged_sig["$rname"]="${local_repo_sig_level:-$eff_sig}"
            staged_dbsig["$rname"]="${local_repo_database_sig_level:-$eff_dbsig}"
        done
    fi
    for repo_entry in "${package_repos[@]}"; do
        if [[ "$repo_entry" == *=* ]]; then
            rname="${repo_entry%%=*}"
            rurl="${repo_entry#*=}"
        else
            rname="${repo_entry%%|*}"
            rurl="${repo_entry#*|}"
        fi
        if [[ "$rurl" != *://* ]]; then
            rurl="file://$(realpath -m -- "$(abs_path "$PROFILE_DIR" "$rurl")")"
        fi
        staged_names+=("$rname")
        staged_servers["$rname"]="$rurl"
        staged_sig["$rname"]="$eff_sig"
        staged_dbsig["$rname"]="$eff_dbsig"
    done
    local add_entry
    for add_entry in "${CLI_REPO_ADD[@]}"; do
        rname="${add_entry%%=*}"
        rurl="${add_entry#*=}"
        staged_names+=("$rname")
        staged_servers["$rname"]="$rurl"
        staged_sig["$rname"]="$eff_sig"
        staged_dbsig["$rname"]="$eff_dbsig"
    done

    if [[ -n "${CLI_OFFLINE_REPO:-}" ]]; then
        config_apply_offline_repo "$CLI_OFFLINE_REPO"
    else
        config_apply_ala_or_mirror
    fi

    local -a final_names=()
    local -A final_servers=() final_sig=() final_dbsig=()
    for name in "${staged_names[@]}"; do
        if [[ -z "${final_servers[$name]+x}" ]]; then
            final_names+=("$name")
            final_servers["$name"]="${staged_servers[$name]}"
            final_sig["$name"]="${staged_sig[$name]}"
            final_dbsig["$name"]="${staged_dbsig[$name]}"
        fi
    done
    for name in "${CONFIG_REPO_NAMES[@]}"; do
        if [[ -z "${final_servers[$name]+x}" ]]; then
            final_names+=("$name")
            final_servers["$name"]="${CONFIG_REPO_SERVERS[$name]:-}"
            final_sig["$name"]="${CONFIG_REPO_SIG[$name]:-$eff_sig}"
            final_dbsig["$name"]="${CONFIG_REPO_DBSIG[$name]:-$eff_dbsig}"
        fi
    done
    if [[ -n "${KAVRION_REPO_DIR:-}" && -z "${final_servers[kavrion]+x}" ]]; then
        final_names+=("kavrion")
        final_servers["kavrion"]="file://$KAVRION_REPO_DIR"
        final_sig["kavrion"]="${kavrion_repo_sig_level:-$eff_sig}"
        final_dbsig["kavrion"]="${kavrion_repo_database_sig_level:-$eff_dbsig}"
    fi
    CONFIG_REPO_NAMES=("${final_names[@]}")
    for name in "${final_names[@]}"; do
        CONFIG_REPO_SERVERS["$name"]="${final_servers[$name]}"
        CONFIG_REPO_SIG["$name"]="${final_sig[$name]}"
        CONFIG_REPO_DBSIG["$name"]="${final_dbsig[$name]}"
    done

    if (( ${CLI_OFFLINE:-0} )) || is_truthy "${MKXISO_OFFLINE:-0}" || [[ -n "${CLI_OFFLINE_REPO:-}" ]]; then
        config_validate_offline
    fi
    config_validate_key_material "$eff_sig"

    local cache_dir="${PKG_CACHE_DIR:-$WORK_DIR/cache/xpm}"
    local gpgdir
    if [[ -n "${xpm_gpg_dir:-}" ]]; then
        if [[ "$xpm_gpg_dir" == /* ]]; then
            gpgdir="${root%/}$xpm_gpg_dir"
        else
            gpgdir="$root/$xpm_gpg_dir"
        fi
    else
        gpgdir="$root/etc/xpm/gnupg"
    fi
    local scriptlet_mode_value="${EFFECTIVE_SCRIPTLETS:-skip}"
    local hooks_value="${EFFECTIVE_ALPM_HOOKS:-0}"
    write_xpm_config_toml "$out" "$root" "$cache_dir" "$WORK_DIR/xpm.log" \
        "$gpgdir" "$eff_sig" "$eff_dbsig" "$hooks_value" "$scriptlet_mode_value" "$arch"
    log_debug "Generated xpm configuration: $out"
}

generate_live_xpm_conf() {
    local out="$1"
    local eff_sig="${package_siglevel:-required}"
    local eff_dbsig="${package_database_siglevel:-optional}"
    local save_names=("${CONFIG_REPO_NAMES[@]}")
    local -A save_servers=() save_sig=() save_dbsig=()
    local name
    for name in "${CONFIG_REPO_NAMES[@]}"; do
        save_servers["$name"]="${CONFIG_REPO_SERVERS[$name]:-}"
        save_sig["$name"]="${CONFIG_REPO_SIG[$name]:-}"
        save_dbsig["$name"]="${CONFIG_REPO_DBSIG[$name]:-}"
    done

    CONFIG_REPO_NAMES=()
    CONFIG_REPO_SERVERS=()
    CONFIG_REPO_SIG=()
    CONFIG_REPO_DBSIG=()
    if [[ -n "${KAVRION_REPO_DIR:-}" ]]; then
        config_add_repo "kavrion" "file:///root/kavrion/repo" \
            "${kavrion_repo_sig_level:-$eff_sig}" \
            "${kavrion_repo_database_sig_level:-$eff_dbsig}"
    fi
    local a_date="${CLI_ALA_DATE:-${ala_date:-}}"
    local mirror="${CLI_MIRROR_URL:-${arch_mirror:-https://geo.mirror.pkgbuild.com}}"
    local template
    if [[ -n "$a_date" ]]; then
        template="https://archive.archlinux.org/repos/${a_date}/\$repo/os/\$arch"
    else
        template="${mirror%/}/\$repo/os/\$arch"
    fi
    config_add_repo "core" "$template" "$eff_sig" "$eff_dbsig"
    config_add_repo "extra" "$template" "$eff_sig" "$eff_dbsig"
    if [[ -n "${KAVRION_OFFLINE_REPO_DIR:-}" && -d "${WORK_ROOT:-/nonexistent}/root/kavrion/arch-repo" ]]; then
        local live_offline="/root/kavrion/arch-repo"
        config_add_repo "arch" "file://$live_offline" "$eff_sig" "$eff_dbsig" 1
    fi
    write_xpm_config_toml "$out" "/" "/var/cache/xpm/pkg" "/var/log/xpm.log" \
        "/etc/xpm/gnupg" "$eff_sig" "$eff_dbsig" "${EFFECTIVE_ALPM_HOOKS:-0}" \
        "${EFFECTIVE_SCRIPTLETS:-skip}" "$arch" 1

    CONFIG_REPO_NAMES=("${save_names[@]}")
    for name in "${save_names[@]}"; do
        CONFIG_REPO_SERVERS["$name"]="${save_servers[$name]:-}"
        CONFIG_REPO_SIG["$name"]="${save_sig[$name]:-}"
        CONFIG_REPO_DBSIG["$name"]="${save_dbsig[$name]:-}"
    done
}

keyring_input_digest() {
    local target="$1"
    local rootfs="${2:-}"
    local digest=""
    digest+="sig:${package_siglevel:-required};"
    local f
    for f in /usr/share/pacman/keyrings/archlinux.gpg "$rootfs/usr/share/pacman/keyrings/archlinux.gpg"; do
        [[ -f "$f" ]] || continue
        digest+="$(file_sha256 "$f");"
    done
    local key
    for key in "${keyring_keys[@]}"; do
        [[ -f "$key" ]] || continue
        digest+="$(file_sha256 "$key");"
    done
    digest+="trust:${keyring_trust_x:-0};"
    printf '%s' "$digest" | sha256sum | awk '{print $1}'
}

gpg_import_file() {
    local homedir="$1"
    local file="$2"
    local trust="${3:-0}"
    [[ -f "$file" ]] || return 0
    if (( trust )); then
        gpg --batch --no-tty --homedir "$homedir" --import-ownertrust "$file" >/dev/null 2>&1 || true
    else
        gpg --batch --yes --no-tty --homedir "$homedir" --import "$file" >/dev/null 2>&1 \
            || log_warn "gpg import failed for $file"
    fi
}

prepare_keyring() {
    local target="$1"
    local rootfs="${2:-}"
    local sig="${package_siglevel:-required}"
    if ! command -v gpg >/dev/null 2>&1; then
        if [[ "$sig" == "never" ]]; then
            mkdir -p -- "$target"
            chmod 0700 -- "$target" 2>/dev/null || true
            return 0
        fi
        die "gpg is required to prepare the xpm keyring"
    fi
    mkdir -p -- "$target"
    chmod 0700 -- "$target" 2>/dev/null || true
    local digest marker
    digest="$(keyring_input_digest "$target" "$rootfs")"
    marker="$target/.mkxiso-keyring"
    if [[ -f "$marker" ]] && [[ "$(cat -- "$marker")" == "$digest" ]]; then
        return 0
    fi
    local imported=0
    local arch_key=""
    if [[ -n "$rootfs" && -f "$rootfs/usr/share/pacman/keyrings/archlinux.gpg" ]]; then
        arch_key="$rootfs/usr/share/pacman/keyrings/archlinux.gpg"
    elif [[ -f /usr/share/pacman/keyrings/archlinux.gpg ]]; then
        arch_key="/usr/share/pacman/keyrings/archlinux.gpg"
    fi
    if [[ -n "$arch_key" && "$sig" != "never" ]]; then
        gpg_import_file "$target" "$arch_key"
        imported=1
        local trusted=""
        if [[ -n "$rootfs" && -f "$rootfs/usr/share/pacman/keyrings/archlinux-trusted" ]]; then
            trusted="$rootfs/usr/share/pacman/keyrings/archlinux-trusted"
        elif [[ -f /usr/share/pacman/keyrings/archlinux-trusted ]]; then
            trusted="/usr/share/pacman/keyrings/archlinux-trusted"
        fi
        if [[ -n "$trusted" ]]; then
            gpg_import_file "$target" "$trusted" 1
        fi
    fi
    if [[ -n "$rootfs" ]]; then
        local extra_key
        for extra_key in "$rootfs"/usr/share/pacman/keyrings/*.gpg; do
            [[ -f "$extra_key" ]] || continue
            [[ "$extra_key" == *"/archlinux.gpg" ]] && continue
            gpg_import_file "$target" "$extra_key"
            imported=1
        done
    fi
    local key
    for key in "${keyring_keys[@]}"; do
        [[ -f "$key" ]] || continue
        gpg_import_file "$target" "$key"
        imported=1
    done
    if is_truthy "${keyring_trust_x:-0}" && (( ${#keyring_keys[@]} > 0 )); then
        local first="${keyring_keys[0]}"
        local fpr=""
        if [[ -f "$first" ]]; then
            fpr="$(gpg --batch --no-tty --homedir "$target" --with-colons --show-keys "$first" 2>/dev/null \
                | awk -F: '$1=="fpr"{print $10; exit}')"
        fi
        if [[ -n "$fpr" ]]; then
            local trust_tmp
            trust_tmp="$(mktemp "${TMPDIR:-/tmp}/mkxiso-trust.XXXXXX")"
            printf '%s:6:\n' "$fpr" >"$trust_tmp"
            gpg --batch --no-tty --homedir "$target" --import-ownertrust "$trust_tmp" >/dev/null 2>&1 || true
            rm -f -- "$trust_tmp"
        fi
    fi
    if (( imported == 0 )) && [[ "$sig" != "never" ]]; then
        log_warn "no keyring material imported into $target (configure keyring_keys or archlinux-keyring)"
    fi
    printf '%s\n' "$digest" >"$marker"
    chmod 0600 -- "$marker" 2>/dev/null || true
    # Keep only public material and a clean permissions layout.
    chmod 0700 -- "$target" 2>/dev/null || true
    if [[ -d "$target/private-keys-v1.d" ]]; then
        rmdir -- "$target/private-keys-v1.d" 2>/dev/null || true
    fi
}
