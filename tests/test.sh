#!/usr/bin/env bash
# Local test suite for mkxiso (rootless, no remote CI).
set -o pipefail

TESTS_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd)"

# shellcheck source=lib-test.sh
source "$TESTS_DIR/lib-test.sh"
# shellcheck source=cases-static-cli.sh
source "$TESTS_DIR/cases-static-cli.sh"
# shellcheck source=cases-units-profile.sh
source "$TESTS_DIR/cases-units-profile.sh"
# shellcheck source=cases-config.sh
source "$TESTS_DIR/cases-config.sh"
# shellcheck source=cases-validation.sh
source "$TESTS_DIR/cases-validation.sh"
# shellcheck source=cases-e2e-basic.sh
source "$TESTS_DIR/cases-e2e-basic.sh"
# shellcheck source=cases-e2e-extra.sh
source "$TESTS_DIR/cases-e2e-extra.sh"
# shellcheck source=cases-e2e-tools.sh
source "$TESTS_DIR/cases-e2e-tools.sh"

trap cleanup_tests EXIT

setup_fixtures

printf '== syntax and docs ==\n'
test_syntax_and_docs
printf '== CLI ==\n'
test_cli
printf '== dry-run and check ==\n'
test_dry_run
printf '== profile units ==\n'
test_units_profile
printf '== config units ==\n'
test_config_units
printf '== profile validation ==\n'
test_profile_validation
printf '== end-to-end baseline/repro/resume ==\n'
test_e2e_baseline
printf '== end-to-end modes ==\n'
test_e2e_remove_work_and_root_modes
test_e2e_bootstrap
test_e2e_netboot
test_e2e_images
test_e2e_custom_hooks_and_overlays
test_e2e_profile_full_and_aarch64
test_e2e_kavrion_live
printf '== end-to-end xpm/overlay/signing ==\n'
test_e2e_fake_xpm_live_and_bootstrap
test_e2e_kavrion_overlay
test_e2e_kavrion_online_overlay
test_e2e_gpg_signing
test_e2e_pe_secure_boot
printf '== harness and static validator ==\n'
test_harness_and_static_validator

printf '\n%d passed, %d failed, %d skipped\n' "$PASS_COUNT" "$FAIL_COUNT" "$SKIP_COUNT"
if (( FAIL_COUNT > 0 )); then
    exit 1
fi
exit 0
