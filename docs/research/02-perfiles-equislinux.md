# 02 — Perfiles y scripts de equislinux/x y x-full

[← Índice de RESEARCH](../RESEARCH.md) · [Anterior: mkarchiso 92](01-mkarchiso-92.md) · [Siguiente: activos del workspace →](03-activos-workspace.md)

## 2. Perfiles y scripts de equislinux/x y x-full

### 2.1 Perfil histórico `equislinux/x`

`profiledef.sh`:

- `iso_name="x"`, etiqueta `x_<YYYYMM>`, versión `YYYY.MM.DD`,
  `install_dir="arch"`, `buildmodes=('iso')`, `bootmodes=('bios.syslinux'
  'uefi.grub')`, `arch="x86_64"`, `packages_file="packages.x86_64"` (nombre no
  reconocido por mkarchiso; funciona porque el default `packages.x86_64`
  existe), `pacman_conf="pacman.conf"`, `squashfs` con
  `('-comp' 'xz' '-Xbcj' 'x86' '-b' '1M' '-Xdict-size' '1M')`.
- `file_permissions` incluye `/etc/shadow`, `/root`, `.automated_script.sh`,
  `.gnupg`, helpers y `xinstall`/`xgen`.
- `packages.x86_64`: 160+ líneas (base Archiso releng ampliado con escritorio,
  fuentes, firefox, networkmanager, gum, x-release, x-wallpapers, x-dev, xpm,
  xgen). Incluye `mkinitcpio`, `mkinitcpio-archiso`,
  `mkinitcpio-nfs-utils`, `syslinux`, `grub`, `linux`, `archlinux-keyring`,
  `zsh`, `grml-zsh-config`, `cloud-init`, etc.
- `pacman.conf`: repos `[x]` con `SigLevel = Never` en build host
  (`https://equislinux.github.io/x-repo/repo/x86_64`), `core`/`extra` desde
  mirrorlist; `SigLevel = Required DatabaseOptional`.
- `airootfs/etc/mkinitcpio.conf.d/archiso.conf`:

  ```text
  HOOKS=(base udev microcode modconf kms memdisk archiso archiso_loop_mnt archiso_pxe_common archiso_pxe_nbd archiso_pxe_http archiso_pxe_nfs block filesystems keyboard)
  COMPRESSION="xz"
  COMPRESSION_OPTIONS=(-9e)
  ```

- `airootfs/etc/mkinitcpio.d/linux.preset`: `PRESETS=('archiso')`,
  `ALL_kver='/boot/vmlinuz-linux'`,
  `archiso_config='/etc/mkinitcpio.conf.d/archiso.conf'`,
  `archiso_image="/boot/initramfs-linux.img"`.
- `airootfs/etc/passwd`: `root:x:0:0:root:/root:/usr/bin/zsh`;
  `etc/shadow`: `root::14871::::::` (root sin contraseña).
- Autologin `getty@tty1.service.d/autologin.conf` con
  `/sbin/agetty -o '-p -f -- \\u' --noclear --autologin root`; `root/.zlogin`
  lanza `.automated_script.sh` y el instalador en tty1 salvo `script=`/`xauto=1`.
- `grub/grub.cfg`: búsqueda por `/%INSTALL_DIR%/%ARCHISO_SEARCH_FILENAME%`;
  entradas interactiva, autoinstall (`xauto=1 console=ttyS0`), speech, memtest,
  shell (comprueba `/EFI/Shell_Full.efi`), firmware, halt/reboot; kernel/initrd
  en `/%INSTALL_DIR%/boot/%ARCH%/vmlinuz-linux` e `initramfs-linux.img`.
- `syslinux/`: conjunto completo (`syslinux.cfg`, `archiso_head.cfg`,
  `archiso_sys.cfg`, `archiso_sys-linux.cfg`, `archiso_pxe.cfg`,
  `archiso_pxe-linux.cfg`, `archiso_tail.cfg`, `splash.png`); entradas BIOS,
  autoinstall y speech.
- `airootfs/etc/xpm.conf`: `root_dir="/"`, `db_path="/var/lib/xpm"`,
  `gpg_dir="/etc/xpm/gnupg"`, `sig_level="required"`,
  `database_sig_level="optional"`, `mirror_pacman=false`,
  `parallel_downloads=15`, repos `x` (required), `core`, `extra`.
- Keyring nativo: `x-keyring.service` (oneshot `x-repo-key`, condicionado a
  `/etc/pacman.d/x-repo.pub` y `/usr/share/pacman/keyrings/archlinux.gpg`) y
  `/etc/systemd/system/etc-pacman.d-gnupg.mount` (tmpfs). `x-repo-key` importa
  `archlinux.gpg` + `x-repo.pub` en `/etc/xpm/gnupg`, importa ownertrust,
  marca el fingerprint de `[x]` como trusting y comprueba la clave con gpg.
- Autoinstall: `x-autoinstall.service` (`ConditionPathExists` autoinstall.sh,
  `After=systemd-udevd.service x-keyring.service`, `Wants=x-keyring.service`).
  `autoinstall.sh` exige `xauto=1` en cmdline, busca disco `cidata`, monta en
  `/run/cidata`, lee `x-install.json`/`kavrion-install.json`, opcional
  `x-install.env`, ejecuta `install.sh` con `X_AUTO=1`.
- `tools/fetch-iso-packages.sh` descarga paquetes fijados por
  `tools/iso-packages.lock` (xpm, xpm-aur, xgen) desde releases de GitHub con
  verificación SHA-256 a `airootfs/root/x-installer/packages/`.
- `tools/sync-x-kernels.sh` copia paquetes `linux-x`, `linux-x-mainline` y sus
  headers/firmas desde `x-kernel/out/` al payload del instalador.

Instalador `equislinux/x` (`airootfs/root/x-installer/install.sh`):

- Backend `pacman` o `xpm` (`X_INSTALL_BACKEND`); para `xpm`:
  - Prepara keyring nativo en live y target con `x-repo-key` (no usa
    `pacman-key`).
  - Escribe `xpm_bootstrap.conf` en `/run/xpm-bootstrap.conf` con
    `root_dir=MNT`, `db_path=MNT/var/lib/xpm`, `cache_dir=MNT/var/cache/xpm/pkg`,
    `gpg_dir=MNT/etc/xpm/gnupg`, repos `x`, `core`, `extra`.
  - `xpm sync` con `--scriptlets=skip --no-confirm`.
  - Fases: `install --needed filesystem bash` con `--scriptlets=skip`;
    `xpm_bind_pseudo` (bind `/dev`, `/proc`, `/sys`, `/run` en `/mnt`);
    `archlinux-keyring` skip; `base` auto; resto `auto`; paquetes locales
    bundled con `--no-alpm-hooks --scriptlets=skip`; `x-scripts` con
    `--scriptlets=require`.
  - `arch-chroot "$MNT" xpm --no-confirm sync`, comprueba backend del target
    (`--no-alpm-hooks`), borra `transaction.lock`, instala kernel:
    `install_kernel_xpm` con `--assume-installed initramfs=1`,
    `--no-alpm-hooks --scriptlets=skip`; para kernel local verifica firmas
    con `verify_bundled_kernel_signatures`; después
    `xpm_install_local_kernel_boot` copia
    `/usr/lib/modules/$kver/vmlinuz` a `/boot/vmlinuz-$pkgbase`, crea preset
    desde `/usr/share/mkinitcpio/hook.preset` si falta, `depmod -a`, y
    `mkinitcpio -P`.
  - Finalizers en chroot: `ldconfig`, `systemd-sysusers`,
    `systemd-tmpfiles --create`, `update-ca-trust`, `depmod -a` por módulo,
    `mkinitcpio -P`; verifica `/boot/vmlinuz-$KERNEL` e
    `/boot/initramfs-$KERNEL.img`.
- El instalador soporta raíz btrfs (`@/@home/@snapshots/@xstate`), LUKS2,
  `pacstrap` fallback; el port Kavrion de `repos/packaging` es más restrictivo
  (UEFI, ext4, sin LUKS, systemd-boot + KBI).

### 2.2 `equislinux/x-full` (enfoque de imagen objetivo offline)

- Objetivo: ISO offline con un único target prebuilt (Hyprland + equisdots +
  `linux-x` + NVIDIA). Medido y verificado (2026-11-24): ISO
  `x-full-2026.11.24-x86_64.iso` de 4.17 GB; instalaciones QEMU sin red 24-65 s
  (UEFI/BIOS), LUKS2 ~48 s; presupuesto de test 90 s.
- `build/x-full-build.sh` pasos:
  1. `doctor` (herramientas, claves, keyring pacman, `/dev/kvm`, >=40 GiB
     libres).
  2. `prepare`: crea keyring pacman (`pacman-key --init`, `--populate
     archlinux`).
  3. `fetch`: clona repos org equisdots, xscriptor-colors, recetas AUR, fuente
     `x-kernel`; genera `manifests/equisdots.lock`.
  4. `aur`: construye `xwww-bin`/`xfetch-bin` con makepkg.
  5. `base`: `xpm bootstrap --root $BASE_ROOTFS ... filesystem bash grep sed
     gawk coreutils findutils` con `--scriptlets=skip --no-alpm-hooks
     --no-shell-integration`, luego instala `base` y una lista
     `manifests/base.x86_64` (63 líneas) también con scriptlets skip/hooks
     off; finaliza con `arch-chroot` (`ldconfig`, `systemd-sysusers`,
     `systemd-tmpfiles --create`, `update-ca-trust`, `x-release-apply`,
     `fc-cache`), limpia estado y empaqueta `out/x-rootfs.tar.zst` con tar
     zstd.
  6. `repo`: `xpm sync` y `xpm install --download-only --needed` de los
     manifiestos de la edición (`hyprland`, `nvidia`) + `mkinitcpio`; recopila
     `.pkg.tar.zst` de la caché + paquetes locales `linux-x`/AUR; crea
     repositorio OFFLINE con `repo-add -q offline.db.tar.gz` y symlinks
     `offline.db`/`offline.files` (`file://$REPO_DIR`).
  7. `target`: extrae `base`; `xpm sync`; instala paquetes de la edición con
     `xpm --root "$TARGET_ROOTFS" --scriptlets=skip --no-alpm-hooks --needed`;
     finaliza en chroot: `ldconfig`, `systemd-sysusers`,
     `systemd-tmpfiles --create`, `update-ca-trust`, `fc-cache`, configura
     DNS de NetworkManager (`dns=default`, `rc-manager=file`), añade `zsh` a
     `/etc/shells`, actualiza schemas/desktop/icon caches, construye DKMS
     NVIDIA con `arch-chroot`, prepara keyrings `pacman-key --gpgdir` para
     `/etc/pacman.d/gnupg` y `/etc/xpm/gnupg` con clave `[x]` (`--lsign-key`),
     escribe `xpm.conf` online, staging del escritorio equisdots offline con
     `dots install` (con `fetch_repo` anulado), `setup_initramfs` (mkinitcpio
     genérico del kernel `linux-x`, NO archiso), `clean_target`, y empaqueta
     `out/x-target.tar.zst` (~8.4 GB sin comprimir, ~2.85 GB zstd).
  8. `iso`: copia `profile/` a `work/profile`; inyecta
     `airootfs/root/x-target.tar.zst`, instalador y assets en
     `airootfs/root/xfull`; ejecuta `mkarchiso -C configs/pacman-build.conf -v
     -w ... -o out ...`.
- Perfil live `profile/`:
  - `profiledef.sh`: `iso_name="x-full"`, `bootmodes=('bios.syslinux'
    'uefi.grub')`, `squashfs` con
    `('-comp' 'zstd' '-Xcompression-level' '19' '-b' '1M' '-action' 'uncompressed@subpathname(root/x-target.tar.zst)')`
    para no recomprimir la imagen zstd interna.
  - `packages.x86_64`: 45 líneas, incluye `base`, `linux`, `mkinitcpio-archiso`,
    `mkinitcpio-nfs-utils`, `syslinux`, `grub`, `xpm`, `x-release`, `gum`,
    `systemd`, `linux-firmware`, etc. (sin `xpkg`, sin `zsh`).
  - `airootfs/etc/mkinitcpio.conf.d/archiso.conf`: mismos hooks archiso que
    `equislinux/x` (incluye `kms`); `linux.preset` `PRESETS=('archiso')`.
  - `airootfs/root/.bash_profile` y `.zlogin` lanzan el instalador en tty1 o
    ttyS0 según `xfull.auto=1`/`xfull.no_tui=1`.
  - No hay `airootfs/etc/passwd` ni `shadow`; el login de root lo resuelve el
    paquete base/systemd.
- Instalador `installer/xfull-install` (558 líneas): extrae
  `/root/x-target.tar.zst` en la partición raíz, personaliza hostname/usuario/
  locale/keymap/timezone, opcional LUKS2, instala GRUB o systemd-boot, no
  resuelve ni descarga paquetes. `tests/offline-install.sh` arranca QEMU con
  OVMF o SeaBIOS, instala automático con cmdline `xfull.*`, mide tiempo
  (`XFULL_DONE seconds=`), arranca el disco instalado y verifica login,
  `Hyprland --verify-config`, Firefox, shader de kitty y red opcional.
