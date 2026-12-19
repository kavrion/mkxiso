#!/usr/bin/env bash
# Local QEMU boot/install test harness for mkxiso media.
set -Eeuo pipefail
export LC_ALL=C.UTF-8
export TZ=UTC

usage() {
    cat <<'EOF'
usage: qemu-harness.sh --iso FILE [options]

Local QEMU boot/install harness for mkxiso ISO media (no remote CI).

options:
  --iso FILE              ISO image to boot
  --mode MODE             bios (default), uefi, or uefi-secure
  --arch ARCH             x86_64 (default) or aarch64
  --timeout SEC           Wall-clock timeout (default: 180)
  --expect REGEX          Wait for regex in serial log (repeatable)
  --serial-log FILE       Serial log path (default: temporary file)
  --disk PATH[:SIZE]      Attach/create a qcow2 disk (default size 20G)
  --cidata FILE           Attach a raw cidata disk (for autoinstall JSON)
  --autoinstall           Expect KAVRION_INSTALL_DONE (adds default expect)
  --kernel FILE           Direct kernel boot instead of firmware boot menu
  --initrd FILE           Initrd for --kernel direct boot
  --append CMDLINE        Kernel command line for --kernel direct boot
  --tpm                   Attach swtpm TPM 2.0 emulator (requires swtpm)
  --net MODE              user (default) or none
  --memory MIB            Guest memory (default: 2048)
  --smp N                 Guest CPUs (default: 2)
  --no-kvm                Force TCG acceleration
  --hook FILE             Pre-boot hook: prints extra QEMU args, env has
                          QEMU_SERIAL_LOG, QEMU_TMP_DIR, QEMU_MODE, QEMU_ISO
  --qemu-bin FILE         Override qemu-system-$arch binary
  --ovmf-code FILE        Override OVMF code firmware path
  --ovmf-vars FILE        Override OVMF vars firmware path
  --swtpm-bin FILE        Override swtpm binary path
  --keep                  Keep temporary runtime directory
  --dry-run               Validate options and print the QEMU command only
  -h, --help              Show this help

exit codes: 0 success, 1 runtime/validation error, 2 usage error,
            124 timeout without all expectations satisfied
EOF
}

die() { printf 'qemu-harness: ERROR: %s\n' "$*" >&2; exit 1; }
usage_error() { printf 'qemu-harness: ERROR: %s\n' "$*" >&2; usage >&2; exit 2; }

ISO=""
MODE="bios"
ARCH="$(uname -m)"
TIMEOUT=180
EXPECTS=()
SERIAL_LOG=""
DISK=""
CIDATA=""
AUTOINSTALL=0
KERNEL=""
INITRD=""
APPEND=""
TPM=0
NET="user"
MEMORY=2048
SMP=2
NO_KVM=0
HOOK=""
QEMU_BIN=""
OVMF_CODE=""
OVMF_VARS=""
SWTPM_BIN=""
KEEP=0
DRY_RUN=0

while (( $# > 0 )); do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --iso) (( $# >= 2 )) || usage_error "--iso requires an argument"; ISO="$2"; shift 2 ;;
        --mode) (( $# >= 2 )) || usage_error "--mode requires an argument"; MODE="$2"; shift 2 ;;
        --arch) (( $# >= 2 )) || usage_error "--arch requires an argument"; ARCH="$2"; shift 2 ;;
        --timeout) (( $# >= 2 )) || usage_error "--timeout requires an argument"; TIMEOUT="$2"; shift 2 ;;
        --expect) (( $# >= 2 )) || usage_error "--expect requires an argument"; EXPECTS+=("$2"); shift 2 ;;
        --serial-log) (( $# >= 2 )) || usage_error "--serial-log requires an argument"; SERIAL_LOG="$2"; shift 2 ;;
        --disk) (( $# >= 2 )) || usage_error "--disk requires an argument"; DISK="$2"; shift 2 ;;
        --cidata) (( $# >= 2 )) || usage_error "--cidata requires an argument"; CIDATA="$2"; shift 2 ;;
        --autoinstall) AUTOINSTALL=1; shift ;;
        --kernel) (( $# >= 2 )) || usage_error "--kernel requires an argument"; KERNEL="$2"; shift 2 ;;
        --initrd) (( $# >= 2 )) || usage_error "--initrd requires an argument"; INITRD="$2"; shift 2 ;;
        --append) (( $# >= 2 )) || usage_error "--append requires an argument"; APPEND="$2"; shift 2 ;;
        --tpm) TPM=1; shift ;;
        --net) (( $# >= 2 )) || usage_error "--net requires an argument"; NET="$2"; shift 2 ;;
        --memory) (( $# >= 2 )) || usage_error "--memory requires an argument"; MEMORY="$2"; shift 2 ;;
        --smp) (( $# >= 2 )) || usage_error "--smp requires an argument"; SMP="$2"; shift 2 ;;
        --no-kvm) NO_KVM=1; shift ;;
        --hook) (( $# >= 2 )) || usage_error "--hook requires an argument"; HOOK="$2"; shift 2 ;;
        --qemu-bin) (( $# >= 2 )) || usage_error "--qemu-bin requires an argument"; QEMU_BIN="$2"; shift 2 ;;
        --ovmf-code) (( $# >= 2 )) || usage_error "--ovmf-code requires an argument"; OVMF_CODE="$2"; shift 2 ;;
        --ovmf-vars) (( $# >= 2 )) || usage_error "--ovmf-vars requires an argument"; OVMF_VARS="$2"; shift 2 ;;
        --swtpm-bin) (( $# >= 2 )) || usage_error "--swtpm-bin requires an argument"; SWTPM_BIN="$2"; shift 2 ;;
        --keep) KEEP=1; shift ;;
        --dry-run) DRY_RUN=1; shift ;;
        --) shift; break ;;
        -*) usage_error "unknown option: $1" ;;
        *) break ;;
    esac
done
(( $# == 0 )) || usage_error "unexpected argument: $1"

[[ -n "$ISO" ]] || usage_error "--iso is required"
[[ -f "$ISO" && -s "$ISO" ]] || die "ISO does not exist or is empty: $ISO"
case "$MODE" in bios|uefi|uefi-secure) ;; *) usage_error "invalid --mode: $MODE" ;; esac
case "$ARCH" in x86_64|aarch64) ;; *) usage_error "invalid --arch: $ARCH" ;; esac
case "$NET" in user|none) ;; *) usage_error "invalid --net: $NET" ;; esac
[[ "$TIMEOUT" =~ ^[0-9]+$ ]] || usage_error "--timeout must be an integer: $TIMEOUT"
[[ "$MEMORY" =~ ^[0-9]+$ ]] || usage_error "--memory must be an integer: $MEMORY"
[[ "$SMP" =~ ^[0-9]+$ ]] || usage_error "--smp must be an integer: $SMP"
if (( AUTOINSTALL )); then
    EXPECTS+=("KAVRION_INSTALL_DONE")
fi
if [[ -n "$KERNEL" && ! -f "$KERNEL" ]]; then die "kernel does not exist: $KERNEL"; fi
if [[ -n "$INITRD" && ! -f "$INITRD" ]]; then die "initrd does not exist: $INITRD"; fi
if [[ -n "$CIDATA" && ! -f "$CIDATA" ]]; then die "cidata disk does not exist: $CIDATA"; fi
if [[ -n "$HOOK" && ! -f "$HOOK" ]]; then die "hook script does not exist: $HOOK"; fi
if [[ -n "$DISK" ]]; then
    disk_path="${DISK%%:*}"
    disk_size="20G"
    if [[ "$DISK" == *:* ]]; then disk_size="${DISK#*:}"; fi
fi

if [[ -z "$QEMU_BIN" ]]; then
    QEMU_BIN="$(command -v "qemu-system-$ARCH" 2>/dev/null || true)"
fi
if [[ -z "$QEMU_BIN" ]]; then
    die "qemu-system-$ARCH not found in PATH"
fi
if (( ! DRY_RUN )) && [[ ! -x "$QEMU_BIN" ]]; then
    die "qemu binary is not executable: $QEMU_BIN"
fi
if (( TPM )); then
    SWTPM_BIN="${SWTPM_BIN:-$(command -v swtpm 2>/dev/null || true)}"
    if [[ -z "$SWTPM_BIN" ]]; then
        die "--tpm requires swtpm in PATH or --swtpm-bin"
    fi
fi

RUNTIME_DIR="$(mktemp -d "${MKXISO_QEMU_TMP:-${TMPDIR:-/tmp}}/mkxiso-qemu.XXXXXX")"
QEMU_PID=""
SWTPM_PID=""
cleanup() {
    if [[ -n "$SWTPM_PID" ]] && kill -0 "$SWTPM_PID" 2>/dev/null; then
        kill "$SWTPM_PID" 2>/dev/null || true
        wait "$SWTPM_PID" 2>/dev/null || true
    fi
    if [[ -n "$QEMU_PID" ]] && kill -0 "$QEMU_PID" 2>/dev/null; then
        kill "$QEMU_PID" 2>/dev/null || true
        wait "$QEMU_PID" 2>/dev/null || true
    fi
    if (( ! KEEP )); then
        rm -rf -- "$RUNTIME_DIR" 2>/dev/null || true
    fi
}
trap cleanup EXIT

if [[ -z "$SERIAL_LOG" ]]; then
    SERIAL_LOG="$RUNTIME_DIR/serial.log"
fi
mkdir -p -- "$(dirname -- "$SERIAL_LOG")"
: >"$SERIAL_LOG"

if [[ "$MODE" != "bios" ]]; then
    if [[ -z "$OVMF_CODE" ]]; then
        if [[ "$MODE" == "uefi-secure" ]]; then
            OVMF_CODE="/usr/share/edk2/x64/OVMF_CODE.secboot.4m.fd"
        else
            OVMF_CODE="/usr/share/edk2/x64/OVMF_CODE.4m.fd"
        fi
    fi
    if [[ -z "$OVMF_VARS" ]]; then
        OVMF_VARS="/usr/share/edk2/x64/OVMF_VARS.4m.fd"
    fi
    if (( ! DRY_RUN )); then
        [[ -f "$OVMF_CODE" ]] || die "OVMF code firmware not found: $OVMF_CODE"
        [[ -f "$OVMF_VARS" ]] || die "OVMF vars firmware not found: $OVMF_VARS"
        cp -- "$OVMF_VARS" "$RUNTIME_DIR/OVMF_VARS.fd"
    fi
fi

declare -a cmd=()
cmd+=("$QEMU_BIN")
if [[ "$ARCH" == "x86_64" ]]; then
    cmd+=(-machine q35)
fi
if (( ! NO_KVM )) && [[ -r /dev/kvm && -w /dev/kvm ]] && [[ "$ARCH" == "x86_64" ]]; then
    cmd+=(-enable-kvm)
else
    cmd+=(-accel tcg)
fi
cmd+=(-m "$MEMORY" -smp "$SMP" -display none -monitor none -no-reboot)
cmd+=(-serial "file:$SERIAL_LOG")

if [[ "$NET" == "none" ]]; then
    cmd+=(-nic none)
else
    cmd+=(-netdev user,id=n0 -device virtio-net-pci,netdev=n0)
fi

if [[ -n "$KERNEL" ]]; then
    cmd+=(-kernel "$KERNEL")
    [[ -n "$INITRD" ]] && cmd+=(-initrd "$INITRD")
    local_append="$APPEND"
    if (( AUTOINSTALL )); then
        local_append="${local_append:+$local_append }kavrion.auto=1 console=ttyS0 kavrion.poweroff=1"
    fi
    [[ -n "$local_append" ]] && cmd+=(-append "$local_append")
    if [[ -n "$DISK" ]]; then
        cmd+=(-drive "file=$disk_path,if=virtio,format=qcow2")
    fi
    cmd+=(-cdrom "$ISO")
else
    cmd+=(-cdrom "$ISO")
    if [[ "$MODE" == "bios" ]]; then
        cmd+=(-boot d)
    else
        cmd+=(
            -drive "if=pflash,format=raw,readonly=on,file=$OVMF_CODE"
            -drive "if=pflash,format=raw,file=$RUNTIME_DIR/OVMF_VARS.fd"
        )
    fi
    if [[ -n "$DISK" ]]; then
        cmd+=(-drive "file=$disk_path,if=virtio,format=qcow2")
    fi
fi

if [[ -n "$CIDATA" ]]; then
    cmd+=(-drive "file=$CIDATA,if=virtio,format=raw,readonly=on")
fi

if (( TPM )); then
    sock="$RUNTIME_DIR/swtpm.sock"
    cmd+=(
        -chardev "socket,id=chrtpm,path=$sock"
        -tpmdev "emulator,id=tpm0,chardev=chrtpm"
        -device tpm-tis,tpmdev=tpm0
    )
fi

if [[ -n "$HOOK" ]]; then
    # shellcheck disable=SC2016
    mapfile -t hook_args < <(QEMU_SERIAL_LOG="$SERIAL_LOG" QEMU_TMP_DIR="$RUNTIME_DIR" \
        QEMU_MODE="$MODE" QEMU_ISO="$ISO" QEMU_ARCH="$ARCH" bash "$HOOK")
    for arg in "${hook_args[@]}"; do
        [[ -n "$arg" ]] || continue
        cmd+=("$arg")
    done
fi

print_cmd() {
    printf 'qemu-harness:'
    printf ' %q' "$@"
    printf '\n'
}

if (( DRY_RUN )); then
    print_cmd "${cmd[@]}"
    printf 'qemu-harness: serial=%s timeout=%s expects=%s\n' \
        "$SERIAL_LOG" "$TIMEOUT" "${#EXPECTS[@]}"
    exit 0
fi

if [[ -n "$DISK" && ! -f "$disk_path" ]]; then
    command -v qemu-img >/dev/null 2>&1 || die "qemu-img is required to create --disk"
    qemu-img create -f qcow2 "$disk_path" "$disk_size" >/dev/null
fi

if (( TPM )); then
    mkdir -p -- "$RUNTIME_DIR/tpmstate"
    "$SWTPM_BIN" socket --tpm2 --tpmstate "dir=$RUNTIME_DIR/tpmstate" \
        --ctrl "type=unixio,path=$RUNTIME_DIR/swtpm.sock" --flags not-need-init,startup-clear \
        >"$RUNTIME_DIR/swtpm.log" 2>&1 &
    SWTPM_PID=$!
    for _ in $(seq 1 50); do
        [[ -S "$RUNTIME_DIR/swtpm.sock" ]] && break
        sleep 0.1
    done
    [[ -S "$RUNTIME_DIR/swtpm.sock" ]] || die "swtpm failed to create control socket"
fi

log_info="qemu-harness: starting QEMU ($MODE, arch $ARCH, timeout ${TIMEOUT}s)"
printf '%s\n' "$log_info" >&2
"${cmd[@]}" >"$RUNTIME_DIR/qemu.log" 2>&1 &
QEMU_PID=$!

start_ts="$(date +%s)"
matched=0
all_matched=0
while kill -0 "$QEMU_PID" 2>/dev/null; do
    now="$(date +%s)"
    elapsed=$((now - start_ts))
    if (( elapsed >= TIMEOUT )); then
        break
    fi
    if (( ${#EXPECTS[@]} > 0 )); then
        all_matched=1
        for pattern in "${EXPECTS[@]}"; do
            if ! grep -Eq -- "$pattern" "$SERIAL_LOG" 2>/dev/null; then
                all_matched=0
                break
            fi
        done
        if (( all_matched )); then
            matched=1
            break
        fi
    fi
    sleep 1
done

if (( ${#EXPECTS[@]} > 0 )); then
    all_matched=1
    for pattern in "${EXPECTS[@]}"; do
        if ! grep -Eq -- "$pattern" "$SERIAL_LOG" 2>/dev/null; then
            all_matched=0
            break
        fi
    done
    if (( all_matched )); then
        matched=1
    fi
fi

if kill -0 "$QEMU_PID" 2>/dev/null; then
    kill "$QEMU_PID" 2>/dev/null || true
    wait "$QEMU_PID" 2>/dev/null || true
    QEMU_PID=""
fi
if [[ -n "$SERIAL_LOG" && ! -s "$SERIAL_LOG" ]]; then
    printf 'qemu-harness: serial log is empty: %s\n' "$SERIAL_LOG" >&2
fi

if (( ${#EXPECTS[@]} > 0 )); then
    if (( matched )); then
        printf 'qemu-harness: all expectations matched (serial: %s)\n' "$SERIAL_LOG"
        exit 0
    fi
    printf 'qemu-harness: timeout/missing expectation after %ss (serial: %s)\n' \
        "$TIMEOUT" "$SERIAL_LOG" >&2
    exit 124
fi
printf 'qemu-harness: serial log: %s\n' "$SERIAL_LOG"
exit 0
