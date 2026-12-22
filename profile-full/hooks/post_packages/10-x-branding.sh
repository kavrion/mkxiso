#!/usr/bin/env bash
set -euo pipefail

root="${MKXISO_ROOTFS:?MKXISO_ROOTFS is required}"
mkdir -p "$root/etc" "$root/usr/lib" "$root/etc/systemd/system"

cat > "$root/usr/lib/os-release" <<'OSREL'
NAME="X"
PRETTY_NAME="X"
ID=x
ID_LIKE=arch
BUILD_ID=rolling
VERSION="rolling"
ANSI_COLOR="38;2;0;200;255"
HOME_URL="https://xscriptor.io/x"
OSREL
chmod 0644 "$root/usr/lib/os-release"

if [[ -L "$root/etc/os-release" ]]; then
    :
elif [[ -e "$root/etc/os-release" ]]; then
    cp "$root/usr/lib/os-release" "$root/etc/os-release"
    chmod 0644 "$root/etc/os-release"
else
    ln -s ../usr/lib/os-release "$root/etc/os-release"
fi

printf 'X (Kavrion) (\\l)\n' > "$root/etc/issue"
chmod 0644 "$root/etc/issue"

if [[ -e "$root/etc/motd" || -L "$root/etc/motd" ]]; then
    cat > "$root/etc/motd" <<'MOTD'
X live medium (Kavrion kernel)

Run `xinstall` to install the system. The target boots the Kavrion kernel with
an ext4 root filesystem, systemd-boot and a Kavrion Boot Image (UEFI only).
You can also use this live medium as a shell: xpm and xpm-aur are preinstalled
and configured for online packages, or pass extra packages in the installer.

Unattended: add `kavrion.auto=1` (or `xauto=1`) to the kernel command line and
attach a disk labeled `cidata` with `x-install.json`.
MOTD
    chmod 0644 "$root/etc/motd"
fi

# Do not display Arch compatibility metadata or recurring compatibility timers.
rm -f "$root/etc/arch-release"
ln -sfn /dev/null "$root/etc/systemd/system/archlinux-keyring-wkd-sync.timer"

# Brand the live systemd binaries and shared libraries without changing their
# size so version output never exposes the compatibility suffix.
brand_systemd_file() {
    local file="$1" token branded escaped
    [[ -f "$file" ]] || return 0
    token="$(grep -aoE '[0-9]+(\.[0-9]+)+-[0-9]+-arch' "$file" | head -1 || true)"
    if [[ -n "$token" ]]; then
        branded="${token%-arch}-kavr"
        escaped="$(printf '%s' "$token" | sed 's/[.[\*^$()+?{|]/\\&/g')"
        sed -i "s/${escaped}/${branded}/g" "$file"
    fi
    if grep -aq 'Detected architecture ' "$file"; then
        sed -i 's/Detected architecture /Detected machine type /g' "$file"
    fi
}
for f in "$root/usr/lib/systemd/systemd" \
         "$root/usr/lib/systemd/systemd-udevd" \
         "$root"/usr/lib/systemd/libsystemd-shared-*.so \
         "$root"/usr/lib/systemd/libsystemd-core-*.so; do
    brand_systemd_file "$f"
done
