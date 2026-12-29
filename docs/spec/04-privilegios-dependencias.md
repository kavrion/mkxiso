# 04 — Estrategia de privilegios y dependencias del host

[← Índice de SPEC](../SPEC.md) · [Anterior: pipeline S0–S12](03-pipeline.md) · [Siguiente: reproducibilidad, seguridad, validación, migración y estado →](05-repro-seguridad-validacion-migracion-estado.md)

## 7. Estrategia de privilegios (root / rootless)

### 7.1 Modos

`--root-mode` / `root_strategy`:

- `auto` (default): detectar y elegir el mejor modo:
  1. Si `EUID == 0` -> `root`.
  2. Si existe `fakeroot` y el staging no requiere chroot -> `fakeroot` (con
     avisos de scriptlets/finalizers omitidos).
  3. Si `unshare --map-auto --map-root-user` funciona y se pueden ejecutar las
     operaciones necesarias (no requiere `mount` si el pipeline no monta) ->
     `userns` para chroot/scriptlets ligeros; si `mount` falla, no usar para
     pacstrap/arch-chroot.
  4. Si no, `fakeroot` si está disponible; si una etapa crítica falla, error 3.
- `root`: exige `EUID == 0`; puede montar pseudo-filesystems y ejecutar
  scriptlets/finalizers en chroot. No usa sudo internamente.
- `fakeroot`: ejecuta `xpm`/herramientas de extracción bajo `fakeroot --`;
  `xpm install --scriptlets=skip --no-alpm-hooks` para evitar chroot; no
  ejecuta finalizers que requieran chroot (solo los que tengan alternativa
  `--root`); `mksquashfs -all-root`. Puede fallar con xattrs/capabilities.
- `userns`: ejecuta bajo `unshare --map-auto --map-root-user`; permite
  `chroot` si el kernel lo permite, pero **no** asume `mount` (verificado:
  `mount` denegado en este host). Útil para fases sin montaje; no usar con
  `pacstrap`/`arch-chroot`.
- `none`: solo operaciones que no requieren privilegios; rechaza cualquier
  etapa que los necesite.

### 7.2 Reglas por etapa

- **Overlay/permisos**: en `root` usar `chown`/`chmod` reales; en
  `fakeroot`/`userns` usar `fakeroot` para simular ownership; en `none`
  normalizar a usuario actual y registrar que la propiedad final se corrige
  con `mksquashfs -all-root` (los modos sí se aplican).
- **Paquetes**: `xpm` con `--scriptlets=skip` y `--no-alpm-hooks` siempre que
  no haya chroot disponible. Si el perfil pide `scriptlets=auto|require`, el
  runner debe tener `chroot` funcional y pseudo-filesystems montados; si no,
  fallar con código 3 antes de continuar.
- **Finalizers**: clasificar en `host_root_ok` (`ldconfig -r`, `sysusers
  --root`, `tmpfiles --root`), `chroot_only` (`mkinitcpio`, `depmod`, scripts
  de paquetes) y `optional`. En `fakeroot`/`none`, ejecutar solo los de
  `host_root_ok`; los `chroot_only` requeridos abortan con indicación de usar
  `--root-mode=root` o `--initramfs-mode=prebuilt`.
- **Initramfs `archiso-mkinitcpio`**: requiere `chroot` funcional que además
  vea los archivos del rootfs y ejecute `mkinitcpio` del rootfs; en `root` es
  directo (`arch-chroot`/chroot con `/proc`/`/dev` montados si hace falta). En
  `userns` solo si el chroot funciona sin `mount` y `mkinitcpio` no necesita
  `/proc`; verificar antes con un smoke; si no, usar `prebuilt`.
- **mksquashfs**: siempre `-all-root` en modos no root; `-all-root` también en
  root para ownership determinista. En caso de xattrs/capabilities, si falla
  la extracción o se pierden capabilities, abortar en preflight o documentar
  limitación; no eliminar capabilities silenciosamente.
- **mkfs.fat/mcopy/xorriso/grub-mkstandalone**: sin privilegios.
- **Montajes**: el runner solo monta pseudo-filesystems en `root`; en otros
  modos no intenta `mount` y falla explícitamente si una etapa lo requiere.

### 7.3 Comprobaciones previas

Antes de construir, `mkxiso` debe probar y reportar:

- modo efectivo (`root`/`fakeroot`/`userns`/`none`);
- `chroot` funcional en un directorio temporal propio (solo si se va a usar);
- `mount` en userns (solo informativo; no usarlo si falla);
- disponibilidad de `fakeroot`, `gpg`, `mkinitcpio` en rootfs, hooks
  `archiso*`;
- si el perfil pide `erofs` y falta `mkfs.erofs`;
- si `root_mode` no puede cumplir una etapa requerida, fallar aquí con
  mensaje accionable (no a mitad de construir).

---

## 8. Dependencias del host

### 8.1 Obligatorias para construir ISO (con `xpm`)

- `bash >= 5`, `coreutils`, `findutils`, `grep`, `sed`, `gawk`, `gzip`,
  `tar`, `cpio`, `xz`, `zstd`, `bzip2` (según compresión), `util-linux`,
  `libarchive` (`bsdtar`), `openssl`, `gnupg`, `openssh`/`curl` no necesarios
  si offline.
- `squashfs-tools` (`mksquashfs`), `libisoburn` (`xorriso`), `dosfstools`
  (`mkfs.fat`), `mtools` (`mcopy`, `mmd`, `mdir`).
- `xpm` (binario del workspace o instalado; versión con
  `--scriptlets/--no-alpm-hooks/--no-shell-integration/--root/--dbpath/--cachedir`
  y `--sysroot`), `xpkg` opcional (solo si se valida/crea repo fuera del
  pipeline; `build-packages.sh` lo usa).
- Para `uefi.grub`: `grub` (`grub-mkstandalone` y módulos
  `/usr/lib/grub/x86_64-efi`, `/usr/share/grub/sbat.csv`).
- Para `bios.syslinux`: assets `syslinux` (idealmente desde el rootfs;
  `syslinux` en host como fallback).
- Para `archiso-mkinitcpio` en rootfs: `mkinitcpio` y
  `mkinitcpio-archiso` instalados como paquetes del perfil; `mkinitcpio` del
  rootfs ejecutado en chroot (no basta el del host).
- `gpg` para keyring/firmas; `uuidgen` (util-linux) solo para
  `ext4+squashfs`.
- `mkfs.ext4` (e2fsprogs) solo `ext4+squashfs`; `mkfs.erofs` (erofs-utils)
  solo `erofs`.

### 8.2 Opcionales / según perfil

- `qemu-system-x86_64`, `qemu-img`, OVMF (`edk2-ovmf`:
  `/usr/share/edk2/x64/OVMF_CODE.4m.fd` y `OVMF_VARS.4m.fd`), `timeout`,
  `blkid`, `file`, `mdir`, `unsquashfs` para tests/validación.
- `fakeroot` para rootless simulado.
- `shellcheck` para lint de scripts.
- `python3` para harness de tests (opcional; se puede usar Bash).

### 8.3 Paquetes mínimos del live (orientativos)

El perfil decide; lista orientativa para un live Arch mínimo con instalador de
X (Kavrion) (los perfiles oficiales actuales usan el live Kavrion con
`kavrion-kernel` y no incluyen `linux`/`mkinitcpio-archiso`):

- Núcleo live Arch: `base`, `linux`, `linux-firmware`, `systemd`,
  `mkinitcpio`, `mkinitcpio-archiso`, `mkinitcpio-nfs-utils` (si PXE),
  `archlinux-keyring`, `bash`, `coreutils`, `util-linux`, `kbd`, `iproute2`,
  `gptfdisk`, `dosfstools`, `e2fsprogs`, `squashfs-tools`, `xz`/`zstd`,
  `parted`, `grub` (si `uefi.grub`/BIOS), `syslinux` (si `bios.syslinux`),
  `efibootmgr`, `edk2-shell`, `memtest86+`, `memtest86+-efi`, `os-prober`.
- Red/instalación: `networkmanager`, `iwd`, `wpa_supplicant`, `openssh`,
  `curl`, `wget`, `git`, `gnupg`, `jq`, `tar`, `unzip`, `gum`, `sudo`,
  `arch-install-scripts` (si el instalador usa `arch-chroot`/`genfstab`).
- Identidad/terminal: `terminus-font`, `noto-fonts` (opcional), `vim`/`nano`,
  `man-db`, `less`, `tmux`.
- Kavrion: `xpm`, `x-release`/`x-wallpapers`/`x-dev` si el perfil los usa,
  `kavrion-kernel-policy`, `kavrion-scripts`, `kavrion-kernel` (para target;
  el live Arch no debe instalar `kavrion-kernel` en la lista si choca con
  `linux`).

### 8.4 Keyring y red

- Si `package_siglevel=required` para Arch, el build necesita claves públicas
  (rootfs `archlinux-keyring` o `/usr/share/pacman/keyrings/archlinux.gpg` del
  host) y acceso a los mirrors o a un repo Arch local.
- Para CI offline, preparar un repo Arch local con `xpm install --download-only`
  (como `x-full`) y configurar `package_repos`/`local_repo_paths`; `mkxiso` no
  descarga mirrors por sí mismo salvo el `xpm sync`/`install` sobre las URLs
  configuradas.
