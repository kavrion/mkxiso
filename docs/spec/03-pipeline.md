# 03 — Pipeline de construcción ISO (S0–S12)

[← Índice de SPEC](../SPEC.md) · [Anterior: perfil y xpm](02-perfil-xpm.md) · [Siguiente: privilegios y dependencias →](04-privilegios-dependencias.md)

## 6. Pipeline de construcción ISO

Orden canónico de etapas. Cada etapa es idempotente mediante marcadores en
`work_dir/run-once/` (o re-ejecutable sin efectos laterales) y registra un log
estructurado con inicio/fin/duración.

### S0 — Preflight y validación de host

- Resolver `profile_dir`, `work_dir`, `out_dir`; comprobar que `profile_dir`
  existe y no está dentro de `work_dir`/`out_dir`.
- Comprobar herramientas obligatorias según perfil: `xpm` (o `--xpm-bin`),
  `gpg`, `xorriso`, `mksquashfs`, `bsdtar`, `sha512sum`, `sha256sum`, `cpio`,
  `awk`, `sed`, `find`, `gzip`, `tar`; según bootmodes: `mkfs.fat`/`mcopy`/`mmd`
  (UEFI), `grub-mkstandalone` + `/usr/share/grub/sbat.csv` (uefi.grub),
  `syslinux` assets en rootfs o host (bios.syslinux), `systemd-boot` en rootfs
  (uefi.systemd-boot); según imagen: `mkfs.ext4`/`mkfs.erofs`; según
  initramfs: `mkinitcpio` o prebuilt; para QEMU no requerido por build.
- Detectar versión de herramientas y registrar en log/`build-info.json`.
- Detectar estrategia root (`auto`/root/fakeroot/userns/none) y capacidades
  (`CAP_SYS_CHROOT` efectivo, `mount` en userns, `fakeroot`, `arch-chroot`,
  `/dev/kvm` solo para tests) sin modificar el host.
- Comprobar espacio libre mínimo configurable (`--min-free-mib`, default
  razonable según imagen; warning/error) y que `out_dir` sea escribible.

### S1 — Carga y validación de perfil

- `source profiledef.sh` en un shell controlado (ver §11); aplicar defaults.
- Fijar `SOURCE_DATE_EPOCH` (CLI > entorno `SOURCE_DATE_EPOCH` >
  `work_dir/build_date` > `<perfil>/source-date-epoch` > ahora) y exportarlo;
  crear `work_dir/build_date` si no existe.
- Cargar `packages`/`bootstrap_packages`, validar líneas y al menos un
  paquete; normalizar rutas; comprobar `install_dir` (`^[a-z0-9]+$`, <=30).
- Validar bootmodes, reglas mutuamente excluyentes, existencia de directorios y
  cfg; validar `file_permissions`; validar extensiones (§4.2).
- Validar que el perfil declara `initramfs_mode` compatible con
  `live_kernel_package`; si no hay `archiso.conf` en `archiso-mkinitcpio`,
  error con mensaje que indique el archivo esperado y los hooks requeridos.
- `--dry-run` termina aquí imprimiendo plan (herramientas, repos, paquetes,
  bootmodes, estrategia root, artefactos esperados).

### S2 — Preparación de entorno y workdir

- Crear `work_dir`, `work_dir/logs`, `work_dir/xpm-cache` (o el directorio de
  `--cache-dir`/`MKXISO_CACHE_DIR`), `run-once`, `iso`, `<arch>/airootfs`.
- Escribir `work_dir/package.conf` o `work_dir/pacman.conf` (§5.2), permisos
  `0644`.
- Preparar keyring de build/rootfs según §5.3.
- Computar `iso_uuid` (UTC `%F-%H-%M-%S-00` de `SOURCE_DATE_EPOCH`, o
  `iso_uuid_override` si se declaró para tests) y `search_filename =
  /boot/<iso_uuid>.uuid`.
- Generar config templatizada de GRUB/syslinux/systemd-boot ANTES de copiar
  bootloaders (necesita `iso_label`, `install_dir`, `arch`, `kernel_params`,
  `search_filename`).
- Si `target_image` está definido, validar que existe y registrar destino.

### S3 — Overlay inicial del rootfs

- Crear `<rootfs>` con modo 0755 y ownership root:root (o simulado).
- Copiar `profile/airootfs/.` con ownership/mode normalizados (archivos 0644,
  directorios 0755, symlinks preservados sin seguir; no preservar ownership ni
  mode del host). Rechazar rutas que escapen del rootfs.
- Si `target_image` está definido, copiarlo a `<rootfs><target_image_dest>`
  (crear directorios, modo 0644); este archivo queda excluido de reemplazos
  accidentales por paquetes (los paquetes no deberían poseer esa ruta).
- No aplicar todavía `file_permissions` definitivo (se aplica en S7).

### S4 — Instalación de paquetes

- Ejecutar §5.4 (sync, fase A, fase B) con el `root_runner` elegido.
- Si el runner requiere chroot/montajes, montar/desmontar de forma segura y
  registrar en trap de limpieza.
- Si falla cualquier transacción: abortar, conservar `work_dir` (salvo cleanup
  solicitado), mostrar log de `xpm` y salida; nunca continuar a imagen.

### S5 — Keyring final del rootfs y overlays posteriores

- Asegurar que `<rootfs>/etc/xpm/gnupg` contiene el keyring preparado y que
  `/etc/xpm.conf` del live (si el perfil lo aporta) apunta a repos correctos.
  Si el perfil no aporta `/etc/xpm.conf`, no inventar uno que rompa el
  instalador; el perfil es responsable de su configuración live.
- Reaplicar `profile/airootfs/.` (segunda pasada) para garantizar que los
  archivos del perfil prevalecen frente a paquetes (`/etc/passwd`, configs,
  scripts, etc.). Conservar ownership/mode normalizados; no borrar archivos
  que no estén en el perfil.
- Copiar de nuevo `target_image` si fue definido (por si un paquete lo
  reemplazó; no debería).
- Aplicar `file_permissions` ahora: comprobar path traversal con `realpath`
  contra `<rootfs>`; si falta, warning; `chown`/`chmod` (o simulación
  fakeroot/registro de intención en rootless). Para recursivo usar `/`.

### S6 — Finalizers

Los finalizers son pasos explícitos e idempotentes que sustituyen los efectos
secundarios de scriptlets/hooks de paquetes (mkinitcpio, ldconfig, sysusers,
tmpfiles, ca-trust, etc.). Cada finalizer declara:

- `id`, comando a ejecutar en chroot o alternativa host con `--root`;
- prerrequisito (`root`/`chroot` o host tool con `--root`);
- comportamiento si no se puede ejecutar (`required` -> error; `optional` ->
  warning y continuar; `skip` si no está instalado).

Conjunto `default` (orden):

1. `ldconfig`: `ldconfig` en chroot o `ldconfig -r <rootfs>` en host.
2. `sysusers`: `systemd-sysusers` en chroot o `systemd-sysusers --root=<rootfs>`
   (si el binario está en el rootfs/host con soporte `--root`).
3. `tmpfiles`: `systemd-tmpfiles --create` en chroot o
   `systemd-tmpfiles --root=<rootfs> --create`.
4. `ca-trust`: si existe `/usr/bin/update-ca-trust`, ejecutar en chroot o
   alternativa documentada; opcional si el paquete no está.
5. `hwdb`: `systemd-hwdb update` (opcional; warning si falla).
6. `journal-catalog`: `journalctl --update-catalog` (opcional).
7. `locale`: `locale-gen` si existe `/etc/locale.gen` y el perfil lo requiere
   (opcional; warning si falla).
8. `depmod`: `depmod -a <kver>` para el kernel live detectado (necesario antes
   de mkinitcpio; en chroot o con `-b <rootfs>` si se implementa wrapper).
9. `schemas`, `desktop-db`, `icon-cache`, `fontconfig`: opcionales, solo si el
   binario existe en rootfs; warning si fallan. No son necesarios para el live
   mínimo.
10. `customize_airootfs.sh` (compatibilidad): si existe en rootfs y hay chroot
    root, ejecutar y borrar; en rootless warning controlado.

Reglas:

- Si un finalizer requerido (ldconfig/sysusers/tmpfiles si están en el rootfs,
  depmod/mkinitcpio para initramfs) no puede ejecutarse por falta de
  root/chroot, `mkxiso` debe fallar con código 3 indicando `--root-mode=root` o
  la herramienta/estrategia concreta; no se permite generar una ISO que no
  arranque por un initramfs ausente.
- Los finalizers usan `env -i`/entorno controlado, `PATH` acotado y no leen
  secretos del host.

### S7 — Metadata de identidad y lista de paquetes

- `version`: escribir `<rootfs>/version` y `<isofs>/<install_dir>/version`
  (modo 0644, una línea `iso_version`).
- `os-release`: localizar `<rootfs>/etc/os-release` o
  `<rootfs>/usr/lib/os-release`; eliminar líneas `IMAGE_ID=` y
  `IMAGE_VERSION=` existentes; añadir `IMAGE_ID=<iso_name>` e
  `IMAGE_VERSION=<iso_version>` (validar que el path resuelto está dentro del
  rootfs; si es symlink que sale del rootfs, warning y no escribir).
- `clock-epoch`: `touch -m -d @SOURCE_DATE_EPOCH <rootfs>/usr/lib/clock-epoch`
  (crear directorio si hace falta).
- `machine-id`: reemplazar `<rootfs>/etc/machine-id` por `uninitialized\n`
  modo 0444 (como archiso; el id real se genera en primer arranque).
- `pkglist`: generar `<isofs>/<install_dir>/pkglist.<arch>.txt` con líneas
  `name version\n` ordenadas, extraídas de `xpm --root <rootfs> query`
  (formato plain, una por línea; si `xpm query` no está disponible, leer
  `<rootfs>/var/lib/xpm/local/*/version` y nombre de directorio) o del journal
  de build. Debe incluir todos los paquetes instalados, incluido kernel live y
  herramientas.
- `grubenv` y archivo de búsqueda:
  - `search_filename=/boot/<iso_uuid>.uuid`; crear `<isofs>/boot/<uuid>.uuid`
    vacío (modo 0644).
  - `<isofs>/<install_dir>/grubenv` limitado con `# GRUB Environment Block`,
    `NAME=<iso_name>`, `VERSION=<iso_version>`, relleno `#` hasta 1024 bytes.
  - `<isofs>/boot/grub/grubenv` completo (o en `work/grub/grubenv` para
    GRUB) con `NAME`, `VERSION`, `ARCHISO_LABEL`, `INSTALL_DIR`, `ARCH`,
    `ARCHISO_SEARCH_FILENAME`, relleno `#` hasta 1024 bytes.

### S8 — Initramfs live y kernel live

Estrategias:

#### 8.1 `archiso-mkinitcpio` (modo archiso/legado; el default oficial actual es `kavrion`)

- Requisitos en rootfs: paquete `mkinitcpio`, hooks `mkinitcpio-archiso`
  (`/usr/lib/initcpio/install/archiso*`, `/hooks/archiso*`), kernel live con
  `/usr/lib/modules/<kver>/vmlinuz` + `pkgbase`, drop-in
  `live_initramfs_config` (por defecto `/etc/mkinitcpio.conf.d/archiso.conf`)
  con `HOOKS` que incluyan `archiso` (y `archiso_loop_mnt`, `archiso_pxe_*`
  si se quiere netboot) y `COMPRESSION*`.
- Verificar contenido del drop-in: debe contener `archiso` en `HOOKS`; si no,
  error de validación con diagnóstico (gap típico del perfil actual).
- Instalar/asegurar preset: si el perfil define `live_initramfs_preset`, se
  copia a `/etc/mkinitcpio.d/<pkgbase>.preset`; si no, se usa el preset por
  defecto del paquete kernel/mkinitcpio (v92 releng no lo personaliza) o se
  genera uno mínimo con `ALL_kver=/boot/vmlinuz-<pkgbase>`,
  `PRESETS=('default')`, `default_image=/boot/initramfs-<pkgbase>.img`.
- Localizar `kver`: leer `/usr/lib/modules/*/pkgbase` y comparar con
  `live_kernel_pkgbase`; si hay más de uno, error o selección explícita.
- Asegurar `/boot/vmlinuz-<pkgbase>`: si no existe, copiar desde
  `/usr/lib/modules/<kver>/vmlinuz` (como hace el instalador `equislinux/x`
  para kernels locales). No asumir que el paquete lo dejé en `/boot`.
- Ejecutar el finalizer `depmod -a <kver>` y `mkinitcpio -P` (o
  `mkinitcpio -p <preset>`) en el rootfs mediante `root_runner` (§8).
  `mkinitcpio` no tiene un `--root` completo; en rootless solo puede
  intentarse en un entorno con chroot funcional (`userns` con `/proc` no
  disponible puede fallar; si falla la generación, error 3 con alternativa
  `prebuilt` o root real). No se debe usar el `mkinitcpio` del host sin
  chroot porque leería `/etc/mkinitcpio.conf` y `/usr/lib/modules` del host.
- Verificar que existen `<rootfs>/boot/vmlinuz-<pkgbase>` y
  `<rootfs>/boot/initramfs-<pkgbase>.img` no vacíos; copiar ambos a
  `<work_dir>/<arch>/boot/` y a `<isofs>/<install_dir>/boot/<arch>/` según
  §9.
- Detectar ucodes externos: si los initramfs no empiezan con `early_cpio` o no
  incluyen `kernel/x86/microcode/*.bin`, marcar `need_external_ucodes=1` y
  copiar los ucodes presentes en `/boot` (`intel-uc.img`, `intel-ucode.img`,
  `amd-uc.img`, `amd-ucode.img`, `early_ucode.cpio`, `microcode.cpio`) a
  `<isofs>/<install_dir>/boot/` y a la ESP FAT si el bootmode lo requiere.
- Nombres de archivo esperados en ISO: `vmlinuz-<pkgbase>` e
  `initramfs-<pkgbase>.img` (con `live_kernel_pkgbase=linux`:
  `vmlinuz-linux` / `initramfs-linux.img`, compatibles con los perfiles
  actuales).

#### 8.2 `prebuilt`

- Copiar `live_kernel_prebuilt` y `live_initramfs_prebuilt` desde el perfil (o
  rutas absolutas permitidas por CLI) a `<work_dir>/<arch>/boot/` y
  `<isofs>/<install_dir>/boot/<arch>/` con los nombres
  `vmlinuz-<pkgbase>` y `initramfs-<pkgbase>.img` (o mantener nombres
  declarados). Verificar que no están vacíos y que el kernel es un binario
  válido (ELF bzImage/PE según arquitectura; comprobación básica de tamaño y
  magia).
- No requiere `mkinitcpio` ni chroot. Es la vía de escape para builds
  rootless o CI sin root.

#### 8.3 `none`

- Solo válido si el perfil declara bootloader con kernel/initrd preexistentes
  y no se usa initramfs generado (por ejemplo pruebas de estructura ISO). No
  es un modo para medio arrancable; `mkxiso` avisa y no garantiza arranque.

#### 8.4 Modo `kavrion`: live Kavrion real (ruta oficial)

- `--kavrion-live` es la ruta de producción UEFI-only: valida y coloca el
  KBI/EFI Kavrion (`kernel.efi`) y su `initramfs.cpio` en el medio y añade una
  entrada de arranque UEFI (systemd-boot; también GRUB en el diseño genérico).
  `--live-kernel kavrion` y `live_kernel_package=kavrion-kernel` requieren
  `--kavrion-live` y se rechazan sin él (validación explícita).
- El live Kavrion completo quedó cerrado y validado el 2026-12-22 (ISO9660 +
  SquashFS + loop + overlay en el kernel, initramfs live y KBI UEFI): los
  perfiles oficiales `mkxiso/profile` y `mkxiso/profile-full` usan
  `initramfs_mode="kavrion"`, `live_kernel_package="kavrion-kernel"` y
  `bootmodes=('uefi.systemd-boot')`, sin kernel Arch, `mkinitcpio-archiso` ni
  `quiet`. El adaptador `--kavrion-live` (con `--kavrion-kernel-efi` y
  `--kavrion-initramfs`) fue el origen experimental UEFI-only de esta ruta.
- El target instalado sigue siendo responsabilidad del instalador (KBI +
  initramfs oficial), no del initramfs live de la ISO.

### S9 — Boot payloads y bootmodes

#### 9.1 Copia común del kernel/initramfs al ISO

- Crear `<isofs>/<install_dir>/boot/<arch>/`.
- Copiar `vmlinuz-*` e `initramfs-*.img` desde `<work_dir>/<arch>/boot/` (o
  directamente desde rootfs antes de cleanup).
- Copiar ucodes externos y licencias si `need_external_ucodes=1` a
  `<isofs>/<install_dir>/boot/` (y a la ESP si el bootmode lo necesita).

#### 9.2 Plantillas

- Sustituir en `syslinux/*.cfg`, `grub/*.cfg` y
  `efiboot/loader/entries/*.conf`:
  `%ARCHISO_LABEL%`, `%ARCHISO_UUID%`, `%INSTALL_DIR%`,
  `%KERNEL_PARAMS%`, `%ARCH%`; y en GRUB además
  `%ARCHISO_SEARCH_FILENAME%`.
- `loader.conf` no se templatiza.
- Copiar `grub/loopback.cfg` templatizado a `<isofs>/boot/grub/loopback.cfg`
  si existe (aunque el bootmode no sea GRUB, como archiso).

#### 9.3 `bios.syslinux`

- Validar rootfs/paquetes: `syslinux` instalado en rootfs o assets en host
  (preferir rootfs para que la versión coincida con el live); `profile/syslinux`
  con al menos un `*.cfg`.
- Copiar cfg templatizados a `<isofs>/boot/syslinux/`; `splash.png` si existe.
- Copiar `*.c32`, `lpxelinux.0`, `memdisk`, `isolinux.bin`, `isohdpfx.bin`
  desde `<rootfs>/usr/lib/syslinux/bios/` (fallback host solo si se declara
  explícitamente y se registra la versión).
- `hdt`: si `hdt.c32` existe, copiar `pciids.gz` y `modalias.gz` como archiso.
- `memtest`: si `<work>/<arch>/boot/memtest86+/memtest.bin` existe, copiar a
  `<isofs>/boot/memtest86+/memtest` y licencia SPDX si está en rootfs.
- Añadir opciones xorriso BIOS (§9.6).

#### 9.4 `uefi.grub`

- Validar `profile/grub/grub.cfg`, `grub-mkstandalone`, `sbat.csv`,
  `mkfs.fat`, `mcopy`, `mmd`; módulos GRUB disponibles en
  `/usr/lib/grub/<target>`. Target: `x86_64-efi` (y `i386-efi` opcional si
  existe).
- Generar `work_dir/grub/grub.cfg` templatizado desde `profile/grub/*.cfg`.
- Generar `work_dir/grub-embed.cfg` con la misma lógica de búsqueda que
  archiso 92 (corrección de `cmdpath` en El Torito, `ARCHISO_HINT`, `search
  --no-floppy --file '<search_filename>' --hint`, `probe --set ARCHISO_UUID
  --fs-uuid`, carga de `(${ARCHISO_HINT})/boot/grub/grub.cfg`). El nombre del
  archivo de búsqueda se sustituye textualmente.
- Generar `work_dir/grub/grubenv` completo (§7).
- Ejecutar `grub-mkstandalone -O <target> --modules="<lista archiso 92>"
  --locales="en@quot" --themes="" --sbat=/usr/share/grub/sbat.csv
  --disable-shim-lock -o <isofs>/EFI/BOOT/BOOTX64.EFI
  "boot/grub/grub.cfg=<work>/grub-embed.cfg"`.
  Generar `BOOTIA32.EFI` en `i386-efi` si está disponible y el perfil no lo
  desactiva (`grub_ia32=0` extensión opcional).
- Copiar `work_dir/grub/*` (incluye `grubenv`) y archivos no `*.cfg` de
  `profile/grub/` a `<isofs>/boot/grub/`.
- Copiar UEFI shell desde rootfs (`/usr/share/edk2-shell/x64/Shell_Full.efi`)
  a `<isofs>/shellx64.efi` (y ia32 si existe); copiar memtest EFI si existe a
  `<isofs>/boot/memtest86+/`.
- Construir `efiboot.img` (§9.5) con `isofs/EFI` + shells; NO copiar kernel ni
  initramfs a la ESP de GRUB.
- Añadir opciones xorriso UEFI (§9.6).

#### 9.5 `uefi.systemd-boot`

- Validar `profile/efiboot/loader/loader.conf` y al menos una entrada `.conf`;
  rootfs con `/usr/lib/systemd/boot/efi/systemd-bootx64.efi` (y ia32 si
  existe); `mkfs.fat`, `mcopy`, `mmd`.
- Copiar `loader.conf` a `work_dir/loader/loader.conf`; templatizar entradas a
  `work_dir/loader/entries/`, omitiendo arquitecturas ajenas salvo `IA32` en
  `x86_64`.
- Copiar `work_dir/loader` a `<isofs>/loader/`.
- Copiar `systemd-boot<arch>.efi` a `<isofs>/EFI/BOOT/BOOTX64.EFI` (y IA32);
  shell y memtest si existen.
- Construir `efiboot.img` (§9.5) incluyendo `EFI/`, `loader/`, shells,
  memtest, `vmlinuz-*`, `initramfs-*.img` y ucodes externos; usar `mmd`/`mcopy`
  para árboles `boot/...`.
- Añadir opciones xorriso UEFI (§9.6).

#### 9.6 Imagen FAT de la ESP (`efiboot.img`)

- Calcular tamaño como archiso 92: `du -bcs` de los archivos/directorios a
  copiar (excluyendo el propio `efiboot.img`), convertir a KiB, sumar 8192 KiB,
  redondear hacia arriba a MiB; usar `>= 36864 KiB` para `-F 32`.
- `mkfs.fat -C -n <efi_label> [-F 32] <work>/efiboot.img <sizeKiB>`
  (`efi_label` por defecto `ARCHISO_EFI`; el tamaño va como `BLOCKS` tras el
  archivo destino).
- Copiar con `mcopy -s`/`mmd`; verificar con `mdir`/`mcopy` la presencia de
  `EFI/BOOT/BOOTX64.EFI` y, para systemd-boot, kernel/initramfs/loader.
- En reproducibilidad usar `--invariant` y `-i <volid>` si se busca hash
  estable; documentar que archiso 92 no los usa.

#### 9.7 Opciones xorriso

Base (idéntica a archiso 92):

```text
xorriso -no_rc [-report_about SORRY] -as mkisofs \
  -iso-level 3 -full-iso9660-filenames -joliet -joliet-long -rational-rock \
  -volid <iso_label> -appid <iso_application> -publisher <iso_publisher> \
  -preparer "prepared by mkxiso" \
  <opciones bootmode> \
  [-no-pad si tamaño aparente > 900 MiB] \
  -output <out_dir>/<iso_name>-<iso_version>-<arch>.iso <isofs>/
```

- BIOS (`bios.syslinux`): `-eltorito-boot boot/syslinux/isolinux.bin
  -eltorito-catalog boot/syslinux/boot.cat -no-emul-boot -boot-load-size 4
  -boot-info-table -isohybrid-mbr <isofs>/boot/syslinux/isohdpfx.bin
  --mbr-force-bootable -partition_offset 16`.
- UEFI común (cualquier `uefi.*`): si no hay `-partition_offset 16`, añadirlo;
  `-append_partition 2 C12A7328-F81F-11D2-BA4B-00A0C93EC93B <efiboot.img>`;
  si no hay `bios.syslinux` -> `-appended_part_as_gpt`, si hay ->
  `-isohybrid-gpt-basdat`; `-eltorito-alt-boot -e
  --interval:appended_partition_2:all:: -no-emul-boot`; si no hay ningún
  bootmode con prefijo `bios.` -> `-eltorito-catalog EFI/boot.cat`.
- Si no hay GRUB entre los bootmodes, generar `<isofs>/boot/grub/grubenv` y
  `loopback.cfg` como archiso (compatibilidad con loopback/GRUB externo).
- Verificación post-xorriso: `xorriso -indev <iso> -report_el_torito plain` o
  equivalente para confirmar catálogo y boot images; validar con `mdir` la
  ESP adjunta si aplica (`xorriso -osirrox` no expone la partición adjunta
  directamente; se valida el `efiboot.img` construido).

### S10 — Limpieza del rootfs

Antes de empaquetar la imagen rootfs:

- Borrar el contenido de `<rootfs>/boot` (los archivos ya se copiaron a
  `<work_dir>/<arch>/boot` y al ISO).
- Limpiar gestión de paquetes:
  - `<rootfs>/var/cache/xpm/pkg/*` (archivos), `<rootfs>/var/cache/xpm/*`
    temporales;
  - `<rootfs>/var/lib/xpm/sync/*` (sync DBs), lock/journal temporales
    (`transaction.lock`, `journal/*` opcional; conservar `local/` para que
    `xpm query` funcione en el live);
  - si por compatibilidad hay `var/lib/pacman`: borrar archivos maxdepth 1,
    `sync/`, caché `var/cache/pacman/pkg/*`;
  - `<rootfs>/var/log/*` (archivos, conservar directorios), `var/tmp/*`,
    `tmp/*` (conservar modos 1777);
  - eliminar `*.pacnew`, `*.pacsave`, `*.pacorig` en todo el staging;
  - eliminar `cleanup_extra` declarados por el perfil (validados dentro del
    rootfs).
- Recrear `<rootfs>/etc/machine-id` con `uninitialized` (por si algún
  finalizer lo tocó).
- Asegurar modos base: `/tmp` y `/var/tmp` 1777; `/root` 0700 salvo
  `file_permissions`; directorios FHS presentes.
- No borrar `/etc/xpm/gnupg` si el perfil lo requiere vivo; si se conserva,
  asegurar que solo contiene material público.
- Registrar inventario de archivos/cachés eliminados (resumen de tamaños) para
  el reporte de build.

### S11 — Imagen rootfs

- `squashfs` (obligatorio):
  - `mksquashfs <rootfs> <isofs>/<install_dir>/<arch>/airootfs.sfs -noappend
    <opciones perfil> -all-root [-root-mode 0755] [-no-progress -quiet]`
    (añadir `-all-root` si el proceso no es root; en root real puede omitirse
    si el ownership ya es correcto, pero mantenerlo garantiza reproducibilidad
    de ownership).
  - Opciones de reproducibilidad recomendadas/requeridas: añadir
    `-mkfs-time <SOURCE_DATE_EPOCH>` y `-inode-time <SOURCE_DATE_EPOCH>`
    (fallback `-repro-time <SOURCE_DATE_EPOCH>` si la versión de mksquashfs no
    soporta las anteriores); si el perfil pasa opciones conflictivas,
    documentar y respetar la última/precedencia definida
    (`airootfs_image_tool_options` + flags mkxiso añadidos al final).
  - Para payloads ya comprimidos (estilo `x-full`), aplicar
    `-action uncompressed@subpathname(<path>)` por cada
    `squashfs_uncompressed_paths`.
- `ext4+squashfs` (opcional, requiere `mkfs.ext4`):
  - Mismo algoritmo archiso: imagen ext4 de 32 GiB con `-d <rootfs>`,
    `-O ^has_journal,^resize_inode`, `-E
    lazy_itable_init=0,root_owner=0:0,hash_seed=<seed>`, `-m 0 -F -U clear`,
    seed con `uuidgen --sha1 --namespace
    93a870ff-8565-4cf3-a67b-f47299271a96 --name "<epoch> ext4 hash seed"`;
    luego `mksquashfs` de la imagen.
- `erofs` (opcional, requiere `mkfs.erofs`): `mkfs.erofs -U
  00000000-0000-0000-0000-000000000000 [--quiet] <opciones perfil> --
  airootfs.erofs <rootfs>`; si falta `mkfs.erofs`, error de validación (no
  fallback silencioso a squashfs).
- Generar `<isofs>/<install_dir>/<arch>/airootfs.sha512` con
  `sha512sum <imagen>` (formato `hash  nombre`).
- Firmas opcionales del rootfs (`-g`/`cms_certs`): mismas reglas que archiso
  (§10).

### S12 — Ensamblado ISO y publicación

- Construir `efiboot.img` si hay bootmodes UEFI.
- Ejecutar xorriso (§9.7) escribiendo primero a
  `<out_dir>/<image_name>.partial` y renombrar a `<image_name>` al completar.
- Calcular `sha256sum` de la ISO y escribir `<image_name>.sha256`.
- Firmar la ISO si el perfil/CLI lo pide (GPG/cms de ISO completa, extensión
  opcional distinta de la firma del rootfs).
- Emitir resumen de build: rutas, tamaños, `iso_uuid`, `search_filename`,
  `pkglist` count, versiones de herramientas, y `build-info.json` en
  `<out_dir>/<image_name>.build.json` (sin secretos).
- Si `-r` y no `--keep-work`, borrar `work_dir` tras publicar.
