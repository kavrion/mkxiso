#!/usr/bin/env bash
# shellcheck disable=SC2034

iso_name="kavrion"
iso_label="KAVRION_$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y%m)"
iso_publisher="Kavrion - X - Xscriptor <https://xscriptor.io/x>"
iso_application="Kavrion / X Linux Live Installer"
iso_version="$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y.%m.%d)"
install_dir="arch"
buildmodes=('iso')
bootmodes=('bios.syslinux' 'uefi.grub')
packages_file="packages.x86_64"
arch="x86_64"
xpm_conf="xpm.conf"
airootfs_image_type="squashfs"
airootfs_image_tool_options=('-comp' 'xz' '-Xbcj' 'x86' '-b' '1M' '-Xdict-size' '1M')
bootstrap_tarball_compression=('zstd' '-c' '-T0' '--auto-threads=logical' '--long' '-19')
kavrion_overlay="yes"
kernel_params_x86_64=""
file_permissions=(
  ["/etc/shadow"]="0:0:400"
  ["/root"]="0:0:750"
  ["/root/.automated_script.sh"]="0:0:755"
  ["/root/.zlogin"]="0:0:755"
  ["/root/.bash_profile"]="0:0:644"
  ["/usr/bin/x"]="0:0:755"
  ["/usr/bin/xinstall"]="0:0:755"
)
