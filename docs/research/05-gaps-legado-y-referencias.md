# 05 — Gaps del perfil legado y referencias inspeccionadas

[← Índice de RESEARCH](../RESEARCH.md) · [Anterior: inventario del host y matriz rootless](04-host-y-matriz.md)

## 6. Gaps verificados del perfil ISO legado (`repos/packaging/iso`, histórico)

Nota histórica: este análisis corresponde al perfil legado
`repos/packaging/iso`. Los perfiles oficiales actuales son
`mkxiso/profile/` (online) y `mkxiso/profile-full/` (Hyprland), que ya cubren
keyring, branding X + Kavrion, autoinstalación y shell fallback. El live
Kavrion completo (ISO9660/SquashFS/loop + initramfs live + KBI UEFI), que en la
instantánea era el próximo hito, quedó cerrado y validado el 2026-12-22.

1. **Falta `airootfs/etc/mkinitcpio.conf.d/archiso.conf`** (y no hay preset
   `archiso`). `packages.x86_64` incluye `mkinitcpio-archiso`, pero sin el
   drop-in de configuración el initramfs por defecto no usa los hooks
   `archiso`/`archiso_loop_mnt`/etc.; el live no encontrará/montará el medio.
   El perfil releng 92 usa `airootfs/etc/mkinitcpio.conf.d/archiso.conf` con
   los hooks y sin `kms` (v92 eliminó `kms` de releng), por lo que el perfil
   actual tampoco coincide con el modelo v92.
2. **Falta `syslinux/`** mientras `profiledef.sh` declara
   `bootmodes=('bios.syslinux' 'uefi.grub')`. mkarchiso valida y aborta si no
   existe `profile/syslinux/` con al menos un `.cfg`. El perfil solo tiene
   `grub/grub.cfg`.
3. **Falta `.bash_profile` y `zsh`**: el perfil copia `/root/.zlogin` (de
   zsh/releng), pero `packages.x86_64` no incluye `zsh`/`grml-zsh-config` ni
   `airootfs/etc/passwd`/`shadow` que pongan `/usr/bin/zsh` como shell de root.
   Con bash, `.zlogin` no se ejecuta, por lo que el instalador `xinstall` no se
   lanza automáticamente en tty1. Además `.automated_script.sh` no está
   invocado por ningún `.bash_profile`/`.profile`.
4. **Sin inicialización de keyring en el live**: no hay servicio tipo
   `x-keyring.service`/`pacman-init.service` ni `/etc/pacman.d/x-repo.pub`.
   El `xpm.conf` generado por `build-iso.sh` usa `sig_level="never"` y
   `database_sig_level="never"` para todos los repos (incluidos `core`/`extra`
   online), lo que evita el keyring pero desactiva la verificación de firmas
   en el live; el instalador en target intenta preparar el keyring copiando de
   `/etc/xpm/gnupg` o `/etc/pacman.d/gnupg` (inexistentes) y recurre a
   `pacman-key`/`X_KAVRION_INSECURE=1`.
5. **`packages_file` no es variable de mkarchiso**: se ignora; funciona por
   coincidencia porque el archivo por defecto se llama `packages.x86_64`.
6. **Autoinstall no fiable**: `kavrion-autoinstall.service` usa
   `ConditionKernelCommandLine=kavrion.auto=1 xauto=1`; el menú GRUB sólo pasa
   `kavrion.auto=1`, así que la condición no se cumple si systemd exige ambas
   palabras. Además el arranque interactivo depende del `.zlogin` inexistente
   en bash (punto 3).
7. **Sin `efiboot/`/systemd-boot en el live**: no es un problema para
   `uefi.grub`, pero el perfil no ofrece la alternativa `uefi.systemd-boot`.
8. **`grub/grub.cfg` referencia `/EFI/Shell_Full.efi`** para la entrada UEFI
   Shell, mientras mkarchiso coloca el shell como `/shellx64.efi` (y el
   archivo en `edk2-shell` está en `/usr/share/edk2-shell/x64/Shell_Full.efi`);
   la entrada no aparecerá aunque el shell se copie.
9. **Sin `buildmodes` alternativos ni `bootstrap_packages`** en el perfil
   (solo `iso`); no hay `airootfs` de keyring ni configuración de red
   persistente más allá de lo que aporte el instalador.
10. **El live usa kernel Arch `linux`**, no Kavrion: el perfil es coherente con
    las limitaciones actuales del kernel Kavrion (sin squashfs/ISO9660/loop),
    pero un live Kavrion requiere trabajo de kernel e initramfs (ver §3.6).
11. **`build-iso.sh` requiere `mkarchiso`** (ausente en este host) y
    `root/CAP_SYS_ADMIN` (el host no tiene sudo no interactivo y los montajes
    en userns están denegados). No es un builder propio y no puede ejecutarse
    en este host tal cual.
12. **`repos/packaging` no aporta repositorio Arch offline** para el live; el
    `xpm.conf` del live apunta a `core`/`extra` online, y el instalador en
    target necesita red salvo `KAVRION_ARCH_REPO_URL`/repo local preparado.

---

## 7. Referencias de archivos inspeccionados

- `archiso 92-1`: `usr/bin/mkarchiso`, `usr/share/doc/archiso/README.profile.rst`,
  `README.rst`, `CHANGELOG.rst`, `usr/share/archiso/configs/releng/*`,
  `usr/share/archiso/configs/baseline/*`, man page `mkarchiso.1.gz`.
- `equislinux/x`: `profiledef.sh`, `packages.x86_64`, `pacman.conf`,
  `xbuild.sh`, `x.sh`, `grub/grub.cfg`, `grub/loopback.cfg`, `syslinux/*.cfg`,
  `airootfs/etc/mkinitcpio.conf.d/archiso.conf`,
  `airootfs/etc/mkinitcpio.d/linux.preset`, `airootfs/etc/passwd`,
  `airootfs/etc/shadow`, `airootfs/etc/xpm.conf`, `airootfs/root/.zlogin`,
  `airootfs/root/.automated_script.sh`, `airootfs/etc/systemd/system/*`,
  `airootfs/usr/local/bin/x-repo-key`,
  `airootfs/root/x-installer/{install.sh,installer.sh,autoinstall.sh,early-xpm.sh}`,
  `tools/{fetch-iso-packages.sh,sync-x-kernels.sh,iso-packages.lock}`,
  `docs/{build-iso.md,installation.md,project-state.md,vm-testing.md,installer.md}`,
  `tests/e2e-autoinstall.py`.
- `equislinux/x-full`: `README.md`, `build/x-full-build.sh`,
  `profile/{profiledef.sh,packages.x86_64,pacman.conf,grub/grub.cfg}`,
  `profile/airootfs/**`, `installer/xfull-install`,
  `tests/offline-install.sh`, `manifests/*`, `configs/pacman-build.conf`.
- Workspace: `repos/packaging/{README.md,PKGBUILD,kernel.preset,uki.conf,initramfs/**,installer/**,iso/**,policy/**,scripts/**,tools/build-packages.sh,tests/run.sh,tests/installer-test.sh,docs/**}`,
  `repos/xpm/{README.md,docs/en/*.md,etc/xpm.conf.example,crates/**}`,
  `repos/xpkg/{README.md,docs/*.md,crates/**}`,
  `docs/{estado-y-roadmap.md,proposito-y-alcance.md}`.
- Host: `which`/`--version` de herramientas, `/usr/bin/{pacstrap,arch-chroot}`,
  `/usr/lib/initcpio/{install,hooks}/archiso*`, `/usr/lib/syslinux/bios/*`,
  `/usr/lib/grub/*`, `/usr/lib/systemd/boot/efi/*`, `/usr/share/edk2*`,
  `/usr/share/pacman/keyrings/*`, `/etc/mkinitcpio.d/linux.preset`,
  `/etc/pacman.conf`, `mksquashfs -help-section {perms,time,build,xattrs}`,
  `mkfs.fat --help`, `xorriso -as mkisofs -help`, `grub-mkstandalone --help`,
  `mkinitcpio --help`, sondas de `unshare`/`fakeroot`/`sudo -n`.
