#!/usr/bin/env bash
# shellcheck disable=SC2034
# Kavrion / X Linux live installer profile (archiso-compatible schema).

iso_name="kavrion-full"
iso_label="KAVRION_FULL_$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y%m)"
iso_publisher="Kavrion - X - Xscriptor <https://xscriptor.io/x>"
iso_application="Kavrion / X Linux Full (Hyprland) Live Installer"
iso_version="$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y.%m.%d)"
iso_file="%ISO_NAME%-%ISO_VERSION%-%ARCH%.iso"
install_dir="arch"
arch="x86_64"
buildmodes=('iso')
bootmodes=('bios.syslinux' 'uefi.grub')
xpm_conf="xpm.conf"
airootfs_image_type="squashfs"
airootfs_image_tool_options=('-comp' 'zstd' '-Xcompression-level' '19' '-b' '1M')
bootstrap_tarball_compression=('zstd' '-c' '-T0' '--auto-threads=logical' '--long' '-19')
file_permissions=(
  ["/etc/shadow"]="0:0:400"
  ["/root"]="0:0:750"
  ["/root/.automated_script.sh"]="0:0:755"
  ["/root/.zlogin"]="0:0:755"
  ["/root/.bash_profile"]="0:0:644"
  ["/usr/bin/x"]="0:0:755"
  ["/usr/bin/xinstall"]="0:0:755"
  ["/etc/xpm/gnupg"]="0:0:700"
  ["/root/.bashrc"]="0:0:644"
  ["/root/.zshrc"]="0:0:644"
)

profile_overlays=('overlays/hyprland')

# Kavrion / mkxiso extensions.
package_backend="xpm"
package_bootstrap=('filesystem' 'bash')
package_siglevel="required"
package_database_siglevel="optional"
local_repo_sig_level="required"
local_repo_database_sig_level="required"
kavrion_repo_sig_level="required"
keyring_packages=('archlinux-keyring')
keyring_keys=()
keyring_trust_x="no"
xpm_gpg_dir="/etc/xpm/gnupg"
initramfs_mode="archiso-mkinitcpio"
live_kernel_package="linux"
live_kernel_pkgbase="linux"
live_initramfs_config="/etc/mkinitcpio.conf.d/archiso.conf"
root_strategy="auto"
scriptlets="skip"
alpm_hooks="0"
finalizers=('default')
cleanup_extra=()
target_image=""
target_image_dest="/root/x-target.tar.zst"
squashfs_uncompressed_paths=()
grub_ia32="yes"
efi_label="ARCHISO_EFI"
grub_disable_shim_lock="yes"
secure_boot="no"
verity="no"
sbom="yes"
ext4_image_size="32G"
netboot_server="http://192.168.0.1"
kavrion_overlay="yes"
kernel_params_x86_64=""
kernel_params_aarch64=""
# Full / Hyprland profile: target desktop packages live in packages.x86_64.
# Use --repo or the signed Kavrion repository for AUR extras.
