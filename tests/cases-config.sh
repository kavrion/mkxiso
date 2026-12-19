#!/usr/bin/env bash
# Config generation, repositories, offline/ALA and keyring unit tests.

config_test_defaults() {
    local tests_dir="$1"
    APP_NAME="mkxiso"
    MKXISO_VERSION="0.2.0"
    PROFILE_DIR="$TMP_ROOT/config-prof"
    WORK_DIR="$TMP_ROOT/config-work"
    WORK_ROOT="$WORK_DIR/x86_64/airootfs"
    PKG_CACHE_DIR="$WORK_DIR/xpm-cache"
    mkdir -p "$PROFILE_DIR" "$WORK_ROOT" "$PKG_CACHE_DIR"
    arch="x86_64"
    package_siglevel="required"
    package_database_siglevel="optional"
    local_repo_sig_level="required"
    local_repo_database_sig_level="required"
    kavrion_repo_sig_level="required"
    kavrion_repo_database_sig_level="required"
    xpm_gpg_dir="/etc/xpm/gnupg"
    allow_unsigned_repos="no"
    local_repo_paths=()
    local_repo_names=()
    package_repos=()
    keyring_keys=()
    keyring_packages=()
    keyring_trust_x="no"
    finalizers=()
    cleanup_extra=()
    package_bootstrap=('filesystem' 'bash')
    PACKAGE_LIST=('filesystem' 'bash')
    CLI_REPO_ADD=()
    CLI_ALA_DATE=""
    CLI_MIRROR_URL=""
    CLI_OFFLINE_REPO=""
    CLI_OFFLINE=0
    CLI_ALLOW_UNSIGNED=0
    CLI_SIGN_GPG=""
    CLI_GPG_HOMEDIR=""
    CLI_GPG_SENDER=""
    CLI_SIGN_ROOTFS=""
    CLI_SIGN_ISO=0
    CLI_SECURE_BOOT=0
    CLI_VERITY=0
    CLI_CMS_CERTS=()
    CLI_CMS_CERT_LIST=()
    CLI_CMS_KEY=""
    CLI_CMS_CA=""
    CLI_SIGN_PE_CERT=""
    CLI_SIGN_PE_KEY=""
    CLI_SHIM_EFI=""
    CLI_DISABLE_SHIM_LOCK=""
    CLI_KAVRION_LIVE=0
    CLI_PREBUILT_ROOT=""
    CLI_INITRAMFS=""
    CLI_KERNEL=""
    MKXISO_OFFLINE=0
    EFFECTIVE_SCRIPTLETS="skip"
    EFFECTIVE_ALPM_HOOKS=0
    KAVRION_REPO_DIR=""
    KAVRION_OFFLINE_REPO_DIR=""
    KAVRION_WORKSPACE="$WORKSPACE"
    XPM_CONF="$TMP_ROOT/config-xpm.conf"
    : "$tests_dir"
    config_reset_repos
}

test_config_units() {
    set +u
    # shellcheck source=../lib/common.sh
    source "$MKXISO_DIR/lib/common.sh"
    # shellcheck source=../lib/config.sh
    source "$MKXISO_DIR/lib/config.sh"
    # shellcheck source=../lib/profile.sh
    source "$MKXISO_DIR/lib/profile.sh"
    config_test_defaults "$TESTS_DIR"
    local out="$TMP_ROOT/generated-xpm.conf"
    cat >"$XPM_CONF" <<'EOF'
[options]
root_dir = "/"
db_path = "/var/lib/xpm"
cache_dir = "/var/cache/xpm/pkg"
log_file = "/var/log/xpm.log"
gpg_dir = "/etc/xpm/gnupg"
sig_level = "required"
database_sig_level = "optional"
color = false
parallel_downloads = 9
shell_integration = false
alpm_hooks = false
architecture = "x86_64"

[[repo]]
name = "core"
server = ["https://geo.mirror.pkgbuild.com/$repo/os/$arch"]
sig_level = "required"
database_sig_level = "optional"

[[repo]]
name = "extra"
server = [
    "https://geo.mirror.pkgbuild.com/$repo/os/$arch",
    "https://mirror2.example/$repo/os/$arch",
]
sig_level = "required"
database_sig_level = "optional"
EOF
    generate_xpm_conf_for "$WORK_ROOT" "$out"
    assert_file_contains "xpm config root_dir set to rootfs" "$out" "root_dir = \"$WORK_ROOT\""
    assert_file_contains "xpm config db_path under rootfs" "$out" "db_path = \"$WORK_ROOT/var/lib/xpm\""
    assert_file_contains "xpm config cache_dir uses work cache" "$out" "cache_dir = \"$PKG_CACHE_DIR\""
    assert_file_contains "xpm config gpg_dir under rootfs" "$out" "gpg_dir = \"$WORK_ROOT/etc/xpm/gnupg\""
    assert_file_contains "xpm config architecture" "$out" 'architecture = "x86_64"'
    assert_file_contains "xpm config preserves parallel downloads" "$out" "parallel_downloads = 9"
    assert_file_contains "xpm config scriptlet mode" "$out" 'scriptlet_mode = "skip"'
    assert_file_contains "xpm config alpm hooks false" "$out" "alpm_hooks = false"
    assert_file_contains "xpm config check_space false" "$out" "check_space = false"
    assert_file_contains "xpm config shell integration false" "$out" "shell_integration = false"
    assert_file_contains "xpm config core repo" "$out" 'name = "core"'
    assert_file_contains "xpm config extra multiline server" "$out" 'https://mirror2.example/$repo/os/$arch'
    assert_file_contains "xpm config required sig level" "$out" 'sig_level = "required"'
    assert_file_not_contains "xpm config no never" "$out" '"never"'

    if command -v xpm >/dev/null 2>&1; then
        local empty_root="$TMP_ROOT/xpm-parse-root"
        mkdir -p "$empty_root/var/lib/xpm"
        if xpm --config "$out" --root "$empty_root" --no-confirm --no-color query >/dev/null 2>&1; then
            pass "real xpm parses generated config"
        else
            fail "real xpm parses generated config" "xpm query failed"
        fi
    else
        skip "real xpm parses generated config" "xpm not installed"
    fi

    mkdir -p "$TMP_ROOT/config-prof/localrepo" "$TMP_ROOT/config-prof/extra"
    printf 'db\n' >"$TMP_ROOT/config-prof/localrepo/lv.db"
    printf 'files\n' >"$TMP_ROOT/config-prof/localrepo/lv.files"
    printf 'db\n' >"$TMP_ROOT/config-prof/extra/ex.db"
    printf 'files\n' >"$TMP_ROOT/config-prof/extra/ex.files"
    local_repo_paths=("$TMP_ROOT/config-prof/localrepo")
    package_repos=('extra=extra')
    CLI_REPO_ADD=('cli=https://cli.example/repo')
    generate_xpm_conf_for "$WORK_ROOT" "$out"
    assert_file_contains "local repo path converted to file url" "$out" "file://$TMP_ROOT/config-prof/localrepo"
    assert_file_contains "local repo name inferred from db" "$out" 'name = "lv"'
    assert_file_contains "package_repos relative url resolved" "$out" "file://$TMP_ROOT/config-prof/extra"
    assert_file_contains "CLI repo added" "$out" "https://cli.example/repo"
    local order
    order="$(grep '^name = ' "$out" | tr '\n' ' ')"
    assert_eq "repo order local+extra+cli+core" \
        'name = "lv" name = "extra" name = "cli" name = "core" ' "$order"
    local_repo_paths=()
    local_repo_names=()
    package_repos=()
    CLI_REPO_ADD=()

    CLI_ALA_DATE="2024/01/01"
    generate_xpm_conf_for "$WORK_ROOT" "$out"
    assert_file_contains "ALA rewrites core server" "$out" \
        'https://archive.archlinux.org/repos/2024/01/01/$repo/os/$arch'
    assert_file_not_contains "ALA removes original mirror" "$out" "mirror2.example"
    CLI_ALA_DATE=""
    CLI_MIRROR_URL="https://mirror.test/arch"
    generate_xpm_conf_for "$WORK_ROOT" "$out"
    assert_file_contains "mirror rewrites core server" "$out" \
        'https://mirror.test/arch/$repo/os/$arch'
    CLI_MIRROR_URL=""

    mkdir -p "$TMP_ROOT/config-offline"
    printf 'db\n' >"$TMP_ROOT/config-offline/arch.db"
    printf 'files\n' >"$TMP_ROOT/config-offline/arch.files"
    CLI_OFFLINE_REPO="$TMP_ROOT/config-offline"
    CLI_ALLOW_UNSIGNED=1
    package_siglevel="never"
    package_database_siglevel="never"
    generate_xpm_conf_for "$WORK_ROOT" "$out"
    assert_file_contains "offline repo added as file url" "$out" "file://$TMP_ROOT/config-offline"
    assert_file_not_contains "offline repo removes remote servers" "$out" "https://"
    CLI_OFFLINE_REPO=""
    CLI_ALLOW_UNSIGNED=0
    package_siglevel="required"
    package_database_siglevel="optional"

    local pdir="$TMP_ROOT/pacman-conf"
    mkdir -p "$pdir"
    cat >"$pdir/pacman.conf" <<'EOF'
[options]
Architecture = x86_64
SigLevel = Required DatabaseOptional
ParallelDownloads = 7

[core]
Include = mirrorlist

[extra]
Server = https://extra.example/$repo/os/$arch
SigLevel = Optional
EOF
    printf 'Server = https://mirror.example/$repo/os/$arch\n' >"$pdir/mirrorlist"
    XPM_CONF="$pdir/pacman.conf"
    generate_xpm_conf_for "$WORK_ROOT" "$out"
    assert_file_contains "pacman.conf Include mirror server parsed" "$out" 'https://mirror.example/$repo/os/$arch'
    assert_file_contains "pacman.conf repo server parsed" "$out" 'https://extra.example/$repo/os/$arch'
    assert_file_contains "pacman.conf parallel downloads parsed" "$out" "parallel_downloads = 7"
    assert_file_contains "pacman.conf core repo preserved" "$out" 'name = "core"'
    assert_file_contains "pacman.conf extra repo preserved" "$out" 'name = "extra"'
    assert_file_contains "pacman.conf repo siglevel optional" "$out" 'sig_level = "optional"'
    assert_file_not_contains "pacman.conf conversion has no Include" "$out" "Include"

    sed -i 's|Include = mirrorlist|Include = missing-mirrorlist|' "$pdir/pacman.conf"
    if ! ( generate_xpm_conf_for "$WORK_ROOT" "$out" ) >/dev/null 2>&1; then
        pass "pacman.conf unresolvable Include fails"
    else
        fail "pacman.conf unresolvable Include fails" "unexpected success"
    fi
    XPM_CONF="$TMP_ROOT/config-xpm.conf"

    CLI_OFFLINE=1
    if ! ( validate_offline_plan ) >/dev/null 2>&1; then
        pass "offline plan validation rejects remote repo"
    else
        fail "offline plan validation rejects remote repo" "unexpected success"
    fi
    CLI_OFFLINE=0

    local_repo_paths=("$TMP_ROOT/config-prof/localrepo")
    local_repo_names=("customname")
    generate_xpm_conf_for "$WORK_ROOT" "$out"
    assert_file_contains "local_repo_names override inferred name" "$out" 'name = "customname"'
    local_repo_paths=()
    local_repo_names=()

    KAVRION_REPO_DIR="$TMP_ROOT/config-prof/localrepo"
    generate_live_xpm_conf "$TMP_ROOT/live-xpm.conf"
    assert_file_contains "live xpm.conf kavrion repo path" "$TMP_ROOT/live-xpm.conf" 'file:///root/kavrion/repo'
    assert_file_contains "live xpm.conf signed" "$TMP_ROOT/live-xpm.conf" 'sig_level = "required"'
    assert_file_not_contains "live xpm.conf no never" "$TMP_ROOT/live-xpm.conf" '"never"'
    KAVRION_REPO_DIR=""

    if setup_signing_material; then
        local kr="$TMP_ROOT/keyring-home"
        rm -rf -- "$kr"
        package_siglevel="required"
        keyring_keys=("$GPG_PUBLIC")
        keyring_trust_x="yes"
        prepare_keyring "$kr" ""
        assert_eq "keyring directory mode 0700" "700" "$(stat -c '%a' "$kr")"
        if gpg --batch --no-tty --homedir "$kr" --list-keys >/dev/null 2>&1; then
            pass "keyring imports public key"
        else
            fail "keyring imports public key" "gpg list-keys failed"
        fi
        if gpg --batch --no-tty --homedir "$kr" --export-ownertrust 2>/dev/null | grep -q ':6:'; then
            pass "keyring sets ownertrust 6"
        else
            fail "keyring sets ownertrust 6" "no ownertrust entry"
        fi
        assert_path_absent "keyring has no private keys directory" "$kr/private-keys-v1.d"
        assert_file_exists "keyring marker written" "$kr/.mkxiso-keyring"
        local marker_before
        marker_before="$(cat "$kr/.mkxiso-keyring")"
        prepare_keyring "$kr" ""
        assert_eq "keyring second call is idempotent" "$marker_before" "$(cat "$kr/.mkxiso-keyring")"
        keyring_keys=()
        keyring_trust_x="no"
    else
        skip "keyring preparation" "gpg key generation failed"
    fi
    set -u
}
