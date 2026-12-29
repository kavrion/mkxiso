# 04 — Inventario del host y matriz rootless

[← Índice de RESEARCH](../RESEARCH.md) · [Anterior: activos del workspace](03-activos-workspace.md) · [Siguiente: gaps del perfil legado y referencias →](05-gaps-legado-y-referencias.md)

## 4. Inventario y sondas del host

### 4.1 Herramientas verificadas

| Herramienta | Estado / versión |
|---|---|
| `xorriso` / `xorrisofs` | 1.5.8.pl02; soporta `-append_partition`, `-appended_part_as_gpt`, `-isohybrid-gpt-basdat`, `-partition_offset`, `-eltorito-alt-boot` |
| `mksquashfs` / `unsquashfs` | 4.7.5; `-help-section`; soporta `-all-root`, `-repro`, `-repro-time`, `-mkfs-time`, `-inode-time`, xattrs por defecto |
| `mkfs.fat` / `mkfs.vfat` | 4.2; soporta `-C`, `-n`, `-F`, `--invariant`, `-i` |
| `mcopy`, `mmd`, `mformat` | disponibles |
| `grub-mkstandalone` | GRUB 2.16-1; directorios `/usr/lib/grub/{x86_64-efi,i386-efi,i386-pc}`; `/usr/share/grub/sbat.csv` |
| `syslinux`, `isohybrid` | disponibles; `/usr/lib/syslinux/bios/` con `isolinux.bin`, `isohdpfx.bin`, `*.c32`, `lpxelinux.0`, `memdisk` |
| `mkinitcpio` | 42.2; opciones `-r/--moduleroot`, `-c`, `-g`, `-k`, `-p/-P`, `-D/--hookdir` |
| `/usr/lib/initcpio/install/archiso*` y `hooks/archiso*` | presentes (archiso, archiso_kms, archiso_loop_mnt, archiso_pxe_common/http/nbd/nfs) |
| `pacman` | 7.1.0/libalpm 16.0.1; DB local vacía (`/var/lib/pacman/local` sin paquetes registrados), sin `/etc/pacman.d/gnupg` |
| `pacstrap`, `arch-chroot` | presentes |
| `pacman-key` | presente; `/usr/share/pacman/keyrings/archlinux.gpg`, `-trusted`, `-revoked` presentes |
| `bsdtar` | 3.8.11 |
| `openssl` | 4.1.0 |
| `gpg` | 2.4.9 |
| `fakeroot` | 1.37.2 |
| `unshare`, `setpriv`, `chroot` | presentes |
| `qemu-system-x86_64`, `qemu-img` | presentes; `/dev/kvm` `crw-rw-rw-` |
| OVMF | `/usr/share/edk2/x64/OVMF_CODE.4m.fd`, `OVMF_VARS.4m.fd`, `OVMF_CODE.secboot.4m.fd` |
| `systemd-boot` EFI | `/usr/lib/systemd/boot/efi/systemd-bootx64.efi`, `systemd-bootia32.efi` |
| `edk2-shell` | `/usr/share/edk2-shell/x64/Shell_Full.efi` (y aa64/riscv64) |
| `sgdisk`, `parted`, `sfdisk`, `mkfs.ext4`, `mkfs.btrfs`, `uuidgen`, `cpio`, `xz`, `zstd` | disponibles |
| `mkarchiso` | **ausente** |
| `mkfs.erofs` | **ausente** |
| `proot`, `archinstall`, binario `gptfdisk` | ausentes (sí `sgdisk`/`gdisk`? `gptfdisk` nombre de paquete/binario no existe; `sgdisk` sí) |
| `xpm` / `xpkg` del workspace | binarios release presentes: `xpm 0.1.1`, `xpkg 0.1.0` |

Rutas OVMF para tests: `/usr/share/edk2/x64/OVMF_CODE.4m.fd` y
`/usr/share/edk2/x64/OVMF_VARS.4m.fd`.

### 4.2 Sondas de privilegios/rootless

| Sonda | Resultado verificado |
|---|---|
| `id` | uid 1000 no root; grupos incluyen `kvm`, `libvirt`, `wheel` |
| `sudo -n true` | falla: `sudo: a password is required` |
| `unshare -Ur true` | rc=0 (user namespace disponible) |
| `unshare --map-auto --map-root-user -- true` | rc=0 |
| `unshare -Ur sh -c 'mount -t tmpfs tmpfs DIR'` | falla `permission denied` (rc=32) |
| `unshare --map-auto --map-root-user -- sh -c 'mount -t tmpfs tmpfs DIR'` | falla `permission denied` (rc=32) |
| `unshare -Ur sh -c 'chroot / /bin/true'` | rc=0 (CAP_SYS_CHROOT dentro del userns) |
| `fakeroot -- sh -c 'id -u'` | imprime `0` |
| `fakeroot -- mount -t tmpfs tmpfs DIR` | falla `must be superuser to use mount` |
| `fakeroot -- chroot / true` | falla `Operation not permitted` (rc=125) |
| `fakeroot -- xpm install ...` (reportado y coherente con la fuente) | la extracción funciona; scriptlets con `root != "/"` fallan en `chroot()` y en modo `auto` se omiten con warning |

Conclusión de sondas: en este host el userns permite `chroot` pero no `mount`;
fakeroot permite simular ownership pero no `chroot` ni `mount`; mkarchiso en
modo no-root depende de `unshare` con montajes (pacstrap/arch-chroot), por lo
que fallaría en este host. `mksquashfs -all-root`, `mkfs.fat`, `mcopy`/`mmd`,
`grub-mkstandalone`, `xorriso` y `mksquashfs` no requieren root.

---

## 5. Matriz de operaciones: root/chroot frente a rootless

| Operación | ¿Root/chroot? | Alternativa rootless verificada o posible |
|---|---|---|
| Descargar sincronizar repos (`xpm sync`) | No | Sí, con keyring público preparado y `gpg` |
| Extraer paquetes a un staging (`xpm install --root`) | No (ownership real), fakeroot para ownership | Sí con fakeroot/no-root; xattrs/caps pueden fallar |
| `.INSTALL` scriptlets de paquetes | Sí: xpm hace `chroot(root)` y ejecuta `/bin/sh` | Omitir con `--scriptlets=skip`; con `require` no hay alternativa sin root o entorno que permita chroot |
| ALPM hooks (`.hook`) | Sí: xpm hace `chroot(root)` salvo `XPM_ALPM_HOOKS_NO_CHROOT=1` | Omitir con `--no-alpm-hooks` (recomendado en build de imagen) |
| `xpm bootstrap` | Sí: finaliza con `arch-chroot` incondicional | No usar bootstrap; hacer fases con `xpm install` + finalizers |
| `ldconfig` en root alternativo | No si se usa `ldconfig -r ROOT` | Sí (host `ldconfig -r`) |
| `systemd-sysusers` / `systemd-tmpfiles` en root alternativo | No si se usa `--root=ROOT` | Sí (host con `--root`) |
| `update-ca-trust`, `locale-gen`, `depmod`, `mkinitcpio`, `systemd-hwdb`, `fc-cache`, `glib-compile-schemas` | Normalmente ejecutados en chroot del rootfs | Requieren chroot/root o herramientas con soporte de root; `mkinitcpio` no tiene opción de chroot y usa rutas absolutas del host (`-r` solo cambia module root) |
| `mksquashfs` del rootfs | No | Sí con `-all-root` (y opciones de reproducibilidad); xattrs/caps limitados sin root |
| `mkfs.fat` + `mcopy`/`mmd` | No | Sí |
| `grub-mkstandalone` (GRUB EFI standalone) | No | Sí (módulos locales; `--disable-shim-lock`; `--sbat`) |
| `syslinux` assets / configuración | No | Sí (solo copia de archivos y xorriso) |
| `xorriso -as mkisofs` con `-append_partition` | No | Sí |
| Montar loop/squashfs para validar la ISO | No necesariamente | Se puede validar con `unsquashfs`, `xorriso`, `mdir` y QEMU |
| QEMU/OVMF/SeaBIOS | No | Sí (KVM disponible en el host) |
