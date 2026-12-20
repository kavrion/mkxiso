# Investigación verificada para mkxiso

Fecha de corte: 2026-12-16.

Este documento es una instantánea histórica de investigación y reúne hechos
comprobados en fuentes locales (sin ejecutar operaciones git ni modificar el
workspace fuera de `mkxiso/docs/`). Sirve como base factual para `SPEC.md` y
`PROJECTION.md`; los perfiles oficiales actuales viven en `mkxiso/profile/`
(online) y `mkxiso/profile-full/` (Hyprland), y el live Kavrion completo
(ISO9660/SquashFS/loop + initramfs live + KBI UEFI) es el próximo hito.

Fuentes principales:

- Paquete `archiso 92-1` extraído: `usr/bin/mkarchiso`,
  `usr/share/doc/archiso/*`, `usr/share/archiso/configs/{baseline,releng}`.
- Checkout de referencia `equislinux/x` y `equislinux/x-full`.
- Workspace: `repos/kernel-packaging`, `repos/xpm`, `repos/xpkg`.
- Inventario y sondas del host de build.

---

## 1. Comportamiento actual de mkarchiso 92

### 1.1 Paquete y dependencias

`archiso 92-1` (`arch=any`, GPL-3.0-or-later) declara como dependencias:
`arch-install-scripts`, `bash`, `dosfstools`, `e2fsprogs`, `erofs-utils`,
`libarchive`, `libisoburn`, `mtools`, `squashfs-tools`. Opcionales:
`edk2-ovmf` y `qemu-desktop` para `run_archiso`, `gnupg` para firma PGP,
`grub` para `uefi.grub`, `openssl` para CMS.

Cambios relevantes del changelog:

- v92: adaptación al cambio de nombre del binario de `memtest86+-efi`; elimina
  `linux-atm` del perfil releng; elimina el hook `kms` de los perfiles releng.
- v91: `kernel_params_<arch>` por arquitectura en todos los bootloaders;
  soporta `stubble`/DTB en aarch64; compresión `lz4`/`pzstd` para bootstrap;
  documenta el uso de `unshare`; avisa si se ejecuta como root vía sudo;
  elimina `buildmodes` de los perfiles releng/baseline y elimina el
  `linux.preset` personalizado de los perfiles (el preset por defecto basta).
- v89: soporte de ejecución como usuario regular mediante `unshare` (requiere
  user namespaces).
- v87: soporte multiarquitectura UEFI (aarch64/riscv64/loongarch64; sin
  cross-build); soporte de `packages`/`bootstrap_packages` sin sufijo de
  arquitectura como fallback; el kernel y el initramfs siempre se copian al
  ISO aunque no haya bootmodes (para transposición de sistema de archivos).

### 1.2 Entorno, opciones CLI y valores por defecto

`mkarchiso` fija `umask 0022`, `LC_ALL=C.UTF-8`, y exporta
`SOURCE_DATE_EPOCH` (si no está definido, usa la hora actual). `app_name` es
el nombre del ejecutable.

Opciones (`getopts 'c:p:C:L:P:A:D:w:m:o:g:G:vrh?'`):

| Opción | Significado | Default |
|---|---|---|
| `-A <application>` | `iso_application` | `mkarchiso iso` |
| `-C <file>` | `pacman.conf` | `/etc/pacman.conf` |
| `-D <install_dir>` | directorio de instalación en el ISO | `mkarchiso` |
| `-L <label>` | etiqueta de volumen ISO | `MKARCHISO` |
| `-P <publisher>` | `iso_publisher` | `mkarchiso` |
| `-c [cert ..]` | lista separada por espacios: cert de firma, clave, CA opcional (CMS) | vacío |
| `-g <gpg_key>` | clave PGP para firmar la imagen rootfs | vacío |
| `-G <mbox>` | remitente PGP (`--sender`) | vacío |
| `-h` | ayuda | |
| `-m [mode ..]` | buildmodes (`bootstrap`, `iso`, `netboot`) | `iso` |
| `-o <out_dir>` | directorio de salida | `./out` |
| `-p [package ..]` | paquetes extra a instalar | vacío |
| `-r` | borrar el work dir al final | desactivado |
| `-v` | salida verbosa (`quiet=n`) | `quiet=y` por defecto |
| `-w <work_dir>` | directorio de trabajo | `./work` |

Notas de ejecución:

- Si existe `${work_dir}/build_date` se lee antes de `_read_profile` y se usa
  como `SOURCE_DATE_EPOCH`; si no existe se escribe al iniciar el ciclo base.
- `realpath` se aplica a `profile`, `work_dir`, `out_dir`, `pacman_conf`,
  `packages`, `bootstrap_packages`.
- El nombre de ISO es `${iso_name}-${iso_version}-${arch}.iso`; si
  `iso_version` queda vacío el nombre contiene `--`.
- `-m iso` es el modo por defecto si `buildmodes` está vacío.
- `iso_uuid` se calcula con `TZ=UTC printf '%(%F-%H-%M-%S-00)T'` a partir de
  `SOURCE_DATE_EPOCH` (por ejemplo `2026-12-16-15-00-00-00`).

### 1.3 Contrato de perfil (`profiledef.sh`)

Variables leídas por `mkarchiso 92`:

- `iso_name`, `iso_label`, `iso_publisher`, `iso_application`, `iso_version`.
- `install_dir`: solo `[a-z0-9]`, máximo 30 caracteres en modo ISO.
- `buildmodes`: `bootstrap`, `iso`, `netboot`; default `iso`.
- `bootmodes`: `bios.syslinux`, `uefi.grub`, `uefi.systemd-boot`.
  `uefi.systemd-boot` y `uefi.grub` son mutuamente excluyentes.
- `arch`: si vacío, `uname -m`; se usa para resolver
  `packages.${arch}` y `bootstrap_packages.${arch}` y para
  `kernel_params_<arch>`.
- `packages`: ruta a lista de paquetes. Si no está definido, usa
  `packages.${arch}` si existe; si no, `packages`.
- `bootstrap_packages`: análogo para el modo bootstrap.
- `pacman_conf`: configuración de pacman del perfil.
- `airootfs_image_type`: `squashfs` (default), `ext4+squashfs`, `erofs`.
- `airootfs_image_tool_options`: array de opciones para `mksquashfs` o
  `mkfs.erofs`.
- `bootstrap_tarball_compression`: array con programa y argumentos de
  compresión (`bzip2`, `gzip`, `lrzip`, `lzip`, `lzop`, `lz4`, `pzstd`, `xz`,
  `zstd`, `zstdmt` o `cat`).
- `file_permissions`: array asociativo `["/ruta"]="uid:gid:mode"`. Si la clave
  termina en `/`, aplica recursivamente (`chown -fhR`, `chmod -fR`). Comprueba
  con `realpath` que la ruta no escape del `pacstrap_dir`; si el archivo no
  existe emite warning.
- `kernel_params_<arch>` (por ejemplo `kernel_params_x86_64`).

Estructura del perfil:

```text
profile/
├── profiledef.sh
├── packages[.arch]
├── bootstrap_packages[.arch]      # solo buildmode bootstrap
├── pacman.conf
├── airootfs/                      # overlay opcional
├── grub/                          # obligatorio para uefi.grub
├── syslinux/                      # obligatorio para bios.syslinux
└── efiboot/loader/                # obligatorio para uefi.systemd-boot
    ├── loader.conf
    └── entries/*.conf
```

Listas de paquetes: una entrada por línea; se eliminan comentarios `#...` y
líneas vacías; debe quedar al menos un paquete.

Placeholders sustituidos con `sed`:

- Todos los `.cfg` de `syslinux/`, `grub/` y `efiboot/loader/entries/*.conf`:
  `%ARCHISO_LABEL%`, `%ARCHISO_UUID%`, `%INSTALL_DIR%`,
  `%KERNEL_PARAMS%`, `%ARCH%`.
- GRUB añade `%ARCHISO_SEARCH_FILENAME%` en `grub/*.cfg` y
  `grub/loopback.cfg`.
- `loader.conf` de systemd-boot no se templatiza; las entradas de arquitectura
  extranjera se omiten salvo IA32 cuando `arch=x86_64`.

`pacman.conf` del perfil se transforma en `_make_pacman_conf`:

- `pacman-conf --config <conf>` genera el contenido efectivo.
- Se eliminan `CacheDir`, `DBPath`, `HookDir`, `LogFile`, `RootDir` y se
  insertan en `[options]`: `CacheDir` (el del perfil solo si no es el default
  `/var/cache/pacman/pkg` ni igual al del sistema; si no, el del sistema) y
  `HookDir = ${pacstrap_dir}/etc/pacman.d/hooks/`.
- Se escribe en `${work_dir}/${buildmode}.pacman.conf`.
- Validación: el archivo debe existir.

### 1.4 Pipeline del modo ISO (orden real)

1. `_make_work_dir`: crea `work_dir`; si existe y `-r`, desactiva el borrado
   final con warning.
2. Escribe `work/build_date` si no existe (epoch de `SOURCE_DATE_EPOCH`).
3. `_make_pacman_conf`: genera `work/iso.pacman.conf`.
4. `_export_gpg_publickey` si `-g`: exporta `work/pubkey.gpg`.
5. `_make_custom_airootfs`: crea `pacstrap_dir` (`work/<arch>/airootfs`) con
   `install -d -m 0755 -o 0 -g 0`; copia `profile/airootfs/.` con
   `cp -af --no-preserve=ownership,mode`; aplica `file_permissions`
   (`chown` y luego `chmod`; recursivo si termina en `/`). Todo bajo `_unshare`
   cuando no es root.
6. `_make_packages`: ejecuta

   ```text
   pacstrap -C <work>/<buildmode>.pacman.conf -c -G -M -- <pacstrap_dir> <pkg_list...>
   ```

   Añade `-N` si `EUID != 0`. Antes de invocar exporta los descriptores
   `ARCHISO_GNUPG_FD` (si hay `-g`), `ARCHISO_TLS_FD` y `ARCHISO_TLSCA_FD`
   (si hay `-c`) para que el hook initramfs `archiso` los embeba. Ejecuta con
   `env -u TMPDIR pacstrap` (workaround task 70580).
   `-G` evita copiar el keyring del host al destino; `-M` evita copiar el
   mirrorlist; `-c` usa la caché del host.
7. `_make_version`:
   - Escribe `pacstrap_dir/version` (0644) y `iso/<install_dir>/version`.
   - Busca `etc/os-release` o `usr/lib/os-release` dentro del rootfs; elimina
     líneas `IMAGE_ID=`/`IMAGE_VERSION=` y añade
     `IMAGE_ID=<iso_name>` e `IMAGE_VERSION=<iso_version>`.
   - `touch -m -d @SOURCE_DATE_EPOCH pacstrap_dir/usr/lib/clock-epoch`.
8. `_make_iso_limited_grubenv_and_search_uuid_file` (solo buildmode `iso`):
   - Crea `iso/<install_dir>/grubenv` limitado (1024 bytes, `NAME`, `VERSION`).
   - Crea `/boot/<iso_uuid>.uuid` vacío en `iso/`.
   - Define `search_filename="/boot/${iso_uuid}.uuid"`.
9. `_make_customize_airootfs`:
   - Si existe `profile/airootfs/etc/passwd`, copia `/etc/skel` a los homes de
     UIDs 1000..59999, crea el home si falta (0750) y ajusta ownership;
     comprueba path traversal con `realpath`.
   - Si existe `pacstrap_dir/root/customize_airootfs.sh`, lo ejecuta con
     `arch-chroot` (`-N` si no root), avisa de que está deprecado y lo borra.
10. `_copy_boot_out_of_pacstrap_dir`:
    `cp -aT pacstrap_dir/boot work/<arch>/boot`.
11. `stubble` en aarch64 (solo si aplica).
12. `_make_pkglist`:
    - ISO/netboot: `pacman -Q --sysroot <pacstrap_dir>` a
      `iso/<install_dir>/pkglist.<arch>.txt`.
    - Bootstrap: a `bootstrap_parent/pkglist.<arch>.txt`.
13. `_check_if_initramfs_has_ucode` (en x86): comprueba con
    `bsdtar -tf initramfs-*.img 'early_cpio' 'kernel/x86/microcode/*.bin'`;
    si falta, marca `need_external_ucodes=1` para copiar
    `intel-uc.img`, `intel-ucode.img`, `amd-uc.img`, `amd-ucode.img`,
    `early_ucode.cpio`, `microcode.cpio` desde `work/<arch>/boot`.
14. `_make_boot_on_iso9660`: copia `initramfs-*.img` y `vmlinuz-*` desde
    `work/<arch>/boot` a `iso/<install_dir>/boot/<arch>/`; copia ucodes
    externos y sus licencias a `iso/<install_dir>/boot/`.
15. `_make_bootmodes`: ejecuta `_run_once _make_bootmode_<bootmode>` para cada
    bootmode. Si ningún bootmode contiene `grub`, ejecuta
    `_run_once _make_common_grubenv_and_loopbackcfg` (escribe
    `iso/boot/grub/grubenv` completo y, si existe `profile/grub/loopback.cfg`,
    lo templatiza a `iso/boot/grub/loopback.cfg`).
16. `_cleanup_pacstrap_dir`:
    - Borra contenido de `pacstrap_dir/boot`, archivos en
      `var/lib/pacman` (maxdepth 1), contenido de `var/lib/pacman/sync`,
      archivos en `var/cache/pacman/pkg`, archivos de log en `var/log`,
      contenido de `var/tmp`, y `*.pacnew`/`*.pacsave`/`*.pacorig` en
      `work_dir`.
    - Recrea `etc/machine-id` con `uninitialized\n` en modo 0444.
17. `_prepare_airootfs_image`: ejecuta `_run_once _mkairootfs_<type>`, genera
    `airootfs.sha512` y firma opcional GPG/CMS.
18. `_build_iso_image`:
    - Si `-r`, borra `pacstrap_dir` antes de xorriso (la imagen ya existe).
    - Construye opciones de xorriso según bootmodes y ejecuta xorriso.
    - Salida en `out_dir/<iso_name>-<iso_version>-<arch>.iso`.

### 1.5 Imágenes de airootfs

- `squashfs` (`_mkairootfs_squashfs`):
  `mksquashfs <pacstrap_dir> iso/<install_dir>/<arch>/airootfs.sfs -noappend <profile_opts...> [-root-mode 0755] [-no-progress -quiet]`.
- `ext4+squashfs` (`_mkairootfs_ext4+squashfs`): crea una imagen ext4 de 32 GiB
  con `mkfs.ext4 -d <pacstrap_dir> -O ^has_journal,^resize_inode -E lazy_itable_init=0,root_owner=0:0,hash_seed=<seed> -m 0 -F -U clear <img> 32G`,
  donde `seed` se deriva con
  `uuidgen --sha1 --namespace 93a870ff-8565-4cf3-a67b-f47299271a96 --name "$SOURCE_DATE_EPOCH ext4 hash seed"`;
  luego empaqueta esa imagen con `mksquashfs` en `airootfs.sfs` y borra el
  `.img`.
- `erofs` (`_mkairootfs_erofs`): `mkfs.erofs -U 00000000-0000-0000-0000-000000000000 [--quiet] <profile_opts...> -- airootfs.erofs <pacstrap_dir>`.
- `_mkchecksum`: `sha512sum airootfs.sfs > airootfs.sha512` (o `.erofs`).
- Validación de herramientas: `mksquashfs` para squashfs; `mkfs.ext4` +
  `mksquashfs` para ext4+squashfs; `mkfs.erofs` para erofs.

### 1.6 Bootmodes

#### bios.syslinux

Requisitos de validación: arquitectura x86; paquete `syslinux` presente en la
lista; existe `profile/syslinux/` con al menos un `*.cfg`. `memtest86+` es
opcional (info).

`_make_bootmode_bios.syslinux`:

- Crea `iso/boot/syslinux`.
- Templatiza todos los `profile/syslinux/*.cfg` a `iso/boot/syslinux/`.
- Copia `splash.png` si existe.
- Copia todos los `.c32`, `lpxelinux.0` y `memdisk` desde
  `pacstrap_dir/usr/lib/syslinux/bios/`.
- Si existe `iso/boot/syslinux/hdt.c32`, crea `boot/syslinux/hdt/` con
  `pciids.gz` (de `usr/share/hwdata/pci.ids`) y `modalias.gz` (de
  `usr/lib/modules/*/modules.alias`).
- Si existe `work/<arch>/boot/memtest86+/memtest.bin`, lo copia como
  `iso/boot/memtest86+/memtest` y añade licencia SPDX GPL-2.0-only.
- Copia `isolinux.bin` e `isohdpfx.bin`.

Opciones xorriso asociadas:

```text
-eltorito-boot boot/syslinux/isolinux.bin
-eltorito-catalog boot/syslinux/boot.cat
-no-emul-boot -boot-load-size 4 -boot-info-table
-isohybrid-mbr <isofs>/boot/syslinux/isohdpfx.bin
--mbr-force-bootable
-partition_offset 16
```

#### uefi.grub

Requisitos: arquitectura en `uefi_arch` (`x86_64=x64`, `aarch64=AA64`,
`riscv64=RISCV64`, `loongarch64=LOONGARCH64`); `mkfs.fat`, `mmd`, `mcopy`;
`grub-mkstandalone`; `profile/grub/` con `grub.cfg` y al menos un `*.cfg`;
no puede combinarse con `uefi.systemd-boot`.

`_make_common_bootmode_grub_cfg`:

- Templatiza `profile/grub/*.cfg` a `work/grub/` con todos los placeholders
  (incluido `%ARCHISO_SEARCH_FILENAME%`).
- Genera `work/grub-embed.cfg`, que:
  1. Corrige `cmdpath` si el firmware lo entrega como `(cdX)/EFI/BOOT` durante
     El Torito (issue archiso 183 / GRUB bug 62886).
  2. Deriva `ARCHISO_HINT` de `cmdpath`.
  3. Ejecuta
     `search --no-floppy --set=archiso_device --file '<search_filename>' --hint "${ARCHISO_HINT}"`.
  4. Hace `probe --set ARCHISO_UUID --fs-uuid`.
  5. Carga `(${ARCHISO_HINT})/boot/grub/grub.cfg` con `configfile`.
- Escribe `work/grub/grubenv` (1024 bytes, contenido `# GRUB Environment
  Block`, `NAME`, `VERSION`, `ARCHISO_LABEL`, `INSTALL_DIR`, `ARCH`,
  `ARCHISO_SEARCH_FILENAME`, relleno con `#`).

`_make_bootmode_uefi.grub`:

- Lista de módulos GRUB fija:
  `all_video at_keyboard boot btrfs cat chain configfile echo efifwsetup
  efinet exfat ext2 f2fs fat font gfxmenu gfxterm gzio halt hfsplus iso9660
  jpeg keylayouts linux loadenv loopback lsefi lsefimmap minicmd normal ntfs
  ntfscomp part_apple part_gpt part_msdos png read reboot regexp search
  search_fs_file search_fs_uuid search_label serial sleep tpm udf usb
  usbserial_common usbserial_ftdi usbserial_pl2303 usbserial_usbdebug video
  xfs zstd`.
- `grub-mkstandalone -O <x86_64-efi|i386-efi|arm64-efi> --modules="..."
  --locales="en@quot" --themes="" --sbat=/usr/share/grub/sbat.csv
  --disable-shim-lock -o <isofs>/EFI/BOOT/BOOT<X64|IA32>.EFI
  "boot/grub/grub.cfg=<work>/grub-embed.cfg"`.
  Para x86_64 también genera `BOOTIA32.EFI` si existe
  `/usr/lib/grub/i386-efi`.
- Copia `work/grub/*` y los archivos no `*.cfg` de `profile/grub/` a
  `iso/boot/grub/`.
- Copia `Shell_Full.efi` de `edk2-shell` a `iso/shell<x64|ia32>.efi` si está
  en el rootfs.
- Copia `memtest86<arch>.efi` y licencia a `iso/boot/memtest86+/`.
- Calcula tamaño de `efiboot.img` a partir de `isofs/EFI`, shells, memtest:
  `du -bcs` -> KiB -> ceil((KiB + 8192) / 1024) MiB; crea FAT con
  `mkfs.fat -C -n ARCHISO_EFI [-F 32] work/efiboot.img <sizeKiB>` (FAT32 desde
  36864 KiB = 36 MiB).
- Copia `isofs/EFI` y shells a la raíz de la ESP con `mcopy -s`.
- El kernel y el initramfs NO se copian a la ESP de GRUB; GRUB los lee del
  ISO 9660 mediante la búsqueda del archivo UUID.

#### uefi.systemd-boot

Requisitos: UEFI común + `profile/efiboot/loader/entries/` con al menos un
`.conf` + `profile/efiboot/loader/loader.conf`; no combinable con `uefi.grub`.

`_make_bootmode_uefi.systemd-boot`:

- Copia `loader.conf` a `work/loader/loader.conf` (sin templatizar).
- Templatiza las entradas `.conf` a `work/loader/entries/`; omite entradas de
  arquitectura distinta a la objetivo salvo `IA32` cuando `arch=x86_64`.
- Copia `work/loader` a `iso/loader/`.
- Copia `systemd-boot<arch>.efi` a `iso/EFI/BOOT/BOOT<X64|IA32>.EFI`; copia
  shell, memtest y licencia si existen.
- Añade a `efiboot.img`: `isofs/EFI`, `isofs/loader`, shells, memtest,
  `work/<arch>/boot/vmlinuz-*`, `initramfs-*.img` y ucodes externos (los
  copia con `mmd`/`mcopy`). systemd-boot solo puede leer su propia ESP, por eso
  kernel/initramfs van dentro de `efiboot.img`.

Opciones xorriso UEFI comunes:

```text
-partition_offset 16
-append_partition 2 C12A7328-F81F-11D2-BA4B-00A0C93EC93B <efiboot.img>
# si NO hay bios.syslinux:
-appended_part_as_gpt
# si hay bios.syslinux:
-isohybrid-gpt-basdat
-eltorito-alt-boot
-e --interval:appended_partition_2:all::
-no-emul-boot
# si no hay ningún bootmode con bios.:
-eltorito-catalog EFI/boot.cat
```

#### xorriso completo

```text
xorriso -no_rc [-report_about SORRY si quiet] -as mkisofs \
  -iso-level 3 -full-iso9660-filenames -joliet -joliet-long -rational-rock \
  -volid <iso_label> -appid <iso_application> -publisher <iso_publisher> \
  -preparer "prepared by mkarchiso" \
  <opciones de bootmodes> \
  [-no-pad si el tamaño aparente de isofs/ > 900 MiB] \
  -output <out_dir>/<iso_name>-<iso_version>-<arch>.iso <isofs>/
```

### 1.7 Reproducibilidad, firmas y artefactos auxiliares

- `SOURCE_DATE_EPOCH` se exporta y se usa para `build_date`, `iso_uuid`,
  `clock-epoch`, y el `hash_seed` ext4. `airootfs_image_tool_options` decide
  las opciones de `mksquashfs`/`mkfs.erofs`; mkarchiso no añade opciones de
  reproducibilidad propias salvo el hash seed ext4.
- Firma PGP (`-g`): exporta `work/pubkey.gpg`; lo pasa a pacstrap mediante
  `ARCHISO_GNUPG_FD` para que el hook `archiso` lo embeba; firma
  `airootfs.sfs`/`.erofs` con
  `gpg --batch --no-armor --no-include-key-block --output <img>.sig --detach-sign --default-key <gpg_key> [--sender <gpg_sender>] <img>`.
- Firma CMS (`-c cert key [ca]`): valida al menos dos archivos; con openssl
  `cms -sign -binary -nocerts -noattr -outform DER` genera `<rootfs>.cms.sig`;
  pasa `ARCHISO_TLS_FD`/`ARCHISO_TLSCA_FD` a pacstrap (certificados dentro del
  initramfs); en netboot firma también ucodes, `vmlinuz-*` e
  `initramfs-*.img` con sufijo `.ipxe.sig` en formato DER sin certificados.
- `buildmode=netboot`: usa `_build_iso_base` (mismas etapas base, bootmodes no
  se generan porque `buildmode == netboot`), firma artefactos si hay certificados,
  y `_export_netboot_artifacts` copia `isofs/<install_dir>/` a `out_dir/` y
  elimina `grubenv`.
- `buildmode=bootstrap`:
  - Raíz `work/<arch>/bootstrap/root.<arch>`.
  - Requiere archivo `bootstrap_packages` no vacío.
  - `_make_custom_airootfs` NO se ejecuta (no hay overlay airootfs).
  - `_make_packages` instala `bootstrap_pkg_list` con pacstrap.
  - `_make_version` escribe `bootstrap_parent/version` y
    `root.<arch>/version`.
  - `_make_pkglist` escribe `bootstrap_parent/pkglist.<arch>.txt`.
  - `_cleanup_pacstrap_dir` limpia el root bootstrap.
  - Empaqueta con `bsdtar -cf - root.<arch> pkglist.<arch>.txt version`
    (o comprimido con `bootstrap_tarball_compression`) a
    `out/<iso_name>-bootstrap-<iso_version>-<arch>.tar[.ext]`.
  - Extensiones: `.bz2`, `.gz`, `.lrz`, `.lz`, `.lzo`, `.lz4`, `.xz`, `.zst`;
    sin compresión no añade extensión.

### 1.8 Validaciones de mkarchiso 92

- Build iso/netboot: `install_dir` regex `^[a-z0-9]+$`; en ISO longitud <=30.
- Lista de paquetes existente y no vacía; `pacman`, `find`, `gzip`, `awk`
  disponibles en el host.
- `bootmodes` no vacío; cada modo soportado y con requisitos satisfechos.
- `airootfs_image_type` con función `_mkairootfs_<tipo>` y herramientas.
- `uefi.systemd-boot` + `uefi.grub` prohibido.
- Certificados `-c`: existen, al menos dos, y `openssl` presente.
- `bootmodes` BIOS en arquitecturas no x86 emiten warning y se eliminan.
- Modos deprecated (`bios.syslinux.{eltorito,mbr}`,
  `uefi-{x64,ia32}.{grub,systemd-boot}.{esp,eltorito}`) se remapean con
  warning.

### 1.9 Ejecución sin root en mkarchiso 92

- Si `EUID == 0`, `_unshare()` ejecuta directamente; si hay `SUDO_USER` avisa
  de que no se recomienda root.
- Si `EUID != 0`, `_unshare()` ejecuta
  `unshare --map-auto --map-root-user -- "$@"`.
- `_make_packages` añade `-N` a pacstrap (modo unshare).
- `_make_customize_airootfs` usa `arch-chroot -N` para
  `customize_airootfs.sh`.
- El man page advierte que ejecutar como usuario regular requiere `unshare(1)`
  y soporte de user namespaces en el kernel.

---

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
  `pacstrap` fallback; el port Kavrion de `kernel-packaging` es más restrictivo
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

---

## 3. Activos actuales del workspace

### 3.1 Perfil ISO legado en `repos/kernel-packaging/iso` (histórico)

Contenido actual:

```text
iso/
├── profiledef.sh
├── packages.x86_64
├── pacman.conf
├── build-iso.sh
├── grub/grub.cfg
└── airootfs/
    ├── etc/hostname
    ├── etc/motd
    ├── etc/systemd/system/getty@tty1.service.d/autologin.conf
    ├── etc/systemd/system/serial-getty@ttyS0.service.d/autologin.conf
    ├── root/.automated_script.sh
    └── root/.zlogin
```

`profiledef.sh`:

- `iso_name="kavrion"`, etiqueta `KAVRION_<YYYYMM>`, versión `YYYY.MM.DD`,
  `install_dir="arch"`, `buildmodes=('iso')`,
  `bootmodes=('bios.syslinux' 'uefi.grub')`, `packages_file="packages.x86_64"`,
  `arch="x86_64"`, `pacman_conf="pacman.conf"`,
  `airootfs_image_type="squashfs"`, opciones xz BCJ x86 (`-b 1M -Xdict-size 1M`),
  compresión bootstrap zstd.
- `file_permissions`: `/etc/shadow`, `/root`, `/root/.automated_script.sh`,
  `/root/.zlogin`, `/usr/bin/xinstall` (esta última puede no existir en el
  overlay; `build-iso.sh` la instala después vía symlink).

`packages.x86_64` (50 líneas): `base`, `linux`, `linux-firmware`,
`archlinux-keyring`, `arch-install-scripts`, `mkinitcpio-archiso`,
`mkinitcpio-nfs-utils`, `bzip2`, `xz`, `zstd`, `dosfstools`, `e2fsprogs`,
`gptfdisk`, `grub`, `efibootmgr`, `os-prober`, `systemd`, `sudo`,
`networkmanager`, `iwd`, `wpa_supplicant`, `openssh`, `curl`, `wget`, `git`,
`gnupg`, `jq`, `tar`, `unzip`, `gum`, `parted`, `util-linux`, `kbd`,
`iproute2`, `pciutils`, `usbutils`, `memtest86+`, `memtest86+-efi`,
`edk2-shell`, `syslinux`, `terminus-font`, `noto-fonts`, `noto-fonts-emoji`,
`vim`, `nano`, `man-db`, `less`, `tmux`.

`grub/grub.cfg`: búsqueda por `/%INSTALL_DIR%/%ARCHISO_SEARCH_FILENAME%`,
entradas UEFI interactiva, autoinstall (`kavrion.auto=1 console=ttyS0
kavrion.poweroff=1`), memtest, shell (`/EFI/Shell_Full.efi`), firmware,
halt/reboot; kernel `vmlinuz-linux` e `initramfs-linux.img`.

`iso/build-iso.sh`:

- Ejecuta `tools/build-packages.sh "$repo_out"` (repo local `kavrion.db`).
- Copia `profiledef.sh`, `packages.x86_64`, `pacman.conf`, `grub/`,
  `airootfs/` a `out/work/profile`.
- Inyecta en `airootfs`: binarios `xpm` y `xpkg` desde
  `repos/{xpm,xpkg}/target/release`, `scripts/`, `installer/`, symlinks
  `/usr/bin/x`, `/usr/bin/xinstall`, repo local en `/root/kavrion/repo/`,
  `kavrion-autoinstall.service` y symlink a `multi-user.target.wants`,
  `NetworkManager.service` enabled.
- Genera `airootfs/etc/xpm.conf` con `root_dir="/"`, `db_path="/var/lib/xpm"`,
  `gpg_dir="/etc/xpm/gnupg"`, `sig_level="never"`,
  `database_sig_level="never"`, `alpm_hooks=false`, repo local `file:///root/kavrion/repo`
  y `core`/`extra` online.
- Si no encuentra `mkarchiso`, aborta dejando el perfil staged en
  `out/work/profile`.

### 3.2 `repos/kernel-packaging/tools/build-packages.sh`

- Construye con `cargo xtask uefi --release --offline` y
  `initramfs/build.sh` (salvo `KAVRION_SKIP_BUILD=1`).
- Prepara `artifacts/{kernel.efi,initramfs.cpio,version,abi,arch,module-abi,pkgbase}`
  y ejecuta `xpkg kavrion kernel --artifacts ... --outdir ... --release <pkgrel>`.
- Construye `kavrion-kernel-policy` (XBUILD), `kavrion-scripts` (XBUILD), y
  recetas temporales XBUILD para empaquetar los binarios `xpm` y `xpkg`.
- Crea repo local en `OUT_DIR/repo/`: copia `.xp`, ejecuta
  `xpkg repo-add kavrion.db <pkg>` por cada `.xp`, genera `kavrion.db` y
  `kavrion.files` (requisito de `xpm sync`), más `history.json`.
- Usa configuración xpkg con `sign=false`, `strip_binaries=false`,
  `compress="zstd"`, `compress_level=3`.
- Dependencias de los paquetes de herramientas: `xpm` declara
  `glibc, xz, arch-install-scripts, gnupg`; `xpkg` declara `glibc, xz, bzip2`.

### 3.3 Instalador y scripts de `kernel-packaging`

- `installer/xinstall` ejecuta `installer.sh` (o `autoinstall.sh` si
  `KAVRION_AUTO=1`/cmdline `kavrion.auto=1`/`xauto=1`).
- `install.sh` exige UEFI, raíz ext4, sin LUKS, backend `xpm`, kernel
  `kavrion-kernel`, bootloader `systemd-boot`; perfiles `full`/`core`,
  escritorios `none|sway|hyprland|niri|kde`.
- Flujo de paquetes: `write_xpm_conf` con `root_dir=$MNT`, repos `kavrion`
  local (`file://$KAVRION_REPO_DIR`, `sig never`) + `core/extra` (sig
  `required`), o repo Arch offline vía `KAVRION_ARCH_REPO_URL` con
  `database_sig_level=never`; `prepare_keyring` copia desde
  `/etc/xpm/gnupg` o `/etc/pacman.d/gnupg` del live, si no hay usa
  `pacman-key --gpgdir ... --init --populate archlinux`, y si sigue sin
  keyring exige `X_KAVRION_INSECURE=1`; luego `xpm sync --scriptlets=skip
  --no-alpm-hooks`; instala `filesystem bash` (skip), `archlinux-keyring`
  (skip), `base` (auto), `kavrion-kernel-policy` (skip, escribe
  `/etc/kavrion/profile=kavrion`), `xpm`/`xpkg` si existen en repo (auto),
  `kavrion-kernel` y `kavrion-scripts` (skip), listas `core` + `full` +
  escritorio/virtualización (auto). Usa `XPM_KAVRION=0` durante la
  instalación; fija `--no-alpm-hooks` en todas las llamadas y
  `--scriptlets=skip`/`auto`.
- `bind_pseudo` monta `--rbind /dev /proc /sys /run` en `/mnt` (requiere
  root/CAP_SYS_ADMIN).
- Finalizers en `arch-chroot`: `ldconfig`, `systemd-sysusers`,
  `systemd-tmpfiles --create`, `systemd-machine-id-setup`, `systemd-hwdb
  update`, `journalctl --update-catalog`, `update-ca-trust`; config de sistema,
  usuario, servicios, `x setup` y `x setup --user`; `bootctl --esp-path=/boot
  install`, copia manual de `systemd-bootx64.efi` si falta, `x kernel sync
  --cmdline "root=UUID=... rw"` para generar KBI en `/boot/EFI/Linux/` y entrada
  `loader/entries/kavrion.conf`.
- `autoinstall.sh`: activa sólo con `kavrion.auto=1` o `xauto=1`, monta
  `/dev/disk/by-label/cidata`, lee `x-install.json`/`kavrion-install.json` y
  opcional `x-install.env`, ejecuta `install.sh` con `X_AUTO=1`; si
  `kavrion.poweroff=1` apaga al terminar.
- `kavrion-autoinstall.service`: oneshot `ExecStart=/usr/bin/xinstall`,
  `ConditionKernelCommandLine=kavrion.auto=1 xauto=1` (en systemd varias
  palabras en una condición implican que todas estén presentes; el menú GRUB
  sólo pasa `kavrion.auto=1`, por lo que el servicio no se activa con esa
  entrada).
- `scripts/` (paquete `kavrion-scripts`): CLI `x` con `x setup`, `x info`,
  `x update`, `x kernel sync`, `x kernel list`; `x kernel sync` construye el
  KBI añadiendo `.kavrion` con `objcopy`, escribe
  `/boot/EFI/Linux/kavrion-<ver>.efi`, fallback
  `/boot/EFI/BOOT/initramfs.cpio` y entrada systemd-boot; no usa
  mkinitcpio/depmod.

### 3.4 `xpm` (v0.1.1): capacidades y límites relevantes

CLI: `sync`/`Sy`, `install`/`S`, `bootstrap`, `remove`/`R`, `upgrade`/`Su`,
`query`/`Q`, `search`/`Ss`, `info`/`Si`, `files`/`Ql`, `repo`, `history`,
`rollback`, `diff`, `import-pacman`, `check`/`Qk`, `mark`/`D`, `deptest`/`T`,
`groups`, `list`, `clean`, `file-db`, `usage`, `kavrion`.

Flags globales: `-c/--config`, `-r/--root`, `--sysroot`, `-b/--dbpath`,
`--cachedir`, `--no-confirm`, `--no-color`, `--no-alpm-hooks`,
`--scriptlets auto|skip|require`, `--noscriptlet`, `--no-shell-integration`,
`--shell-integration`, `--no-progressbar`, `-v`.

Hechos de implementación (fuente Rust):

- Configuración TOML `/etc/xpm.conf` con `[options]` y `[[repo]]`; también
  acepta un archivo llamado `pacman.conf` y lo parsea con
  `XpmConfig::from_pacman` (incluye `Include`/mirrorlist).
- `--root` y `--sysroot`: `--sysroot` lee `<root>/etc/xpm.conf` y reubica
  db/cache/gpg/log en el guest; `--root` mantiene rutas explícitas salvo
  defaults (`/var/lib/xpm/`, `/var/cache/xpm/pkg/`, `/etc/xpm/gnupg/`,
  `/var/log/xpm.log`), que reubica bajo root.
- Clave: resolución `gpg_dir` configurado si existe, si no `/etc/xpm/gnupg`,
  si no el configurado; `keyring_path()` prefiere `trustedkeys.gpg` o
  `pubring.gpg`; verificación con el binario `gpg` del host.
- Instalación local directa: cualquier argumento que sea un archivo regular se
  trata como paquete local (`origin=local`), incluyendo `.xp` y
  `.pkg.tar.zst`; sus dependencias se resuelven contra los repos sincronizados.
- Resolución SAT con `resolvo`; `--needed`, `--print`, `--download-only`,
  `--overwrite`, `--assume-installed`, `--force`.
- `sync`: descarga `<repo>.db` (obligatorio) y `<repo>.files` (best effort) a
  `<db_path>/sync/`; `file://` funciona; ETag/If-Modified-Since; firmas y
  SHA-256.
- `install` escribe en `<root>/var/lib/xpm/local/<pkg>/` (`version`, `files`,
  `depends`, `provides`, `reason`, `origin`) y usa un journal en
  `<db_path>/journal/`.
- Extracción:
  - `apply_entry_attrs` sólo ejecuta `lchown` si `geteuid() == 0`; los modos y
    mtimes siempre se aplican; los xattrs del tar se aplican con `lsetxattr`
    (puede fallar sin privilegios).
  - Archivos de configuración (`backup`) preexistentes distintos se preservan y
    el paquete se escribe como `.pacnew` (`should_keep_existing`), tanto en
    install como en upgrade.
  - Hardlinks diferidos; symlinks; rechazo de extraer a través de symlinks.
  - `shell_integration` desactivado por defecto; no crea shims salvo opt-in.
- Scriptlets `.INSTALL`:
  - Modos `auto` (warning y continúa si falla), `skip` (no ejecuta),
    `require` (fallo aborta).
  - Con `root_dir != "/"` intenta `chroot()` mediante `pre_exec` y ejecuta
    `/bin/sh` dentro del root; si el target no tiene `/bin/sh`, en `auto` avisa
    y omite, en `require` falla. En `root_dir == "/"` ejecuta `/bin/sh` en cwd
    `/`.
  - Variables exportadas: `XPM_ROOT_DIR=/`, `XPM_PKG_NAME`,
    `XPM_PKG_VERSION`; entorno limpio (`env_clear`) con `PATH`, `HOME=/root`,
    `SHELL=/bin/sh`, `LANG=C`, `SHLVL=1`.
  - `run_scriptlet_functions` sólo ejecuta la primera función aplicable
    (`pre_install`, `post_install`, etc.) si el script la define.
- ALPM hooks (`.hook` en `/usr/share/libalpm/hooks` y
  `/etc/pacman.d/hooks`, override `XPM_ALPM_HOOKS_DIRS`):
  - Se ejecutan con `current_dir("/")`; si `root != "/"` hacen `chroot(root)`
    salvo `XPM_ALPM_HOOKS_NO_CHROOT=1`.
  - La política Kavrion (`kavrion-kernel-policy`) puede denegar hooks por
    target o comando (`skip_scriptlets`, `deny_commands`).
  - `--no-alpm-hooks` los desactiva por transacción.
- `bootstrap`:
  - Requiere `--root` distinto de `/`; crea `<root>/var/lib/xpm`; sincroniza
    usando el keyring del host (copia sólo material público al final a
    `<root>/etc/xpm/gnupg`); instala `filesystem` y `bash` con scriptlets skip;
    luego los paquetes indicados (default `base-devel`) con scriptlets auto;
    desactiva ALPM hooks.
  - Al final ejecuta **`arch-chroot <root> sh -c "... update-ca-trust; ldconfig;
    systemd-sysusers; systemd-tmpfiles --create"`** de forma incondicional. Por
    tanto `xpm bootstrap` no es ejecutable como usuario sin root/CAP_SYS_CHROOT
    ni sin montar proc/sys/dev en el root.
  - Escribe `<root>/etc/xpm.conf` con repos y `sig_level="optional"`.
- `query` sin filtros imprime `name version` ordenado; `--format tsv` imprime
  `name\tversion`; `--quiet` sólo nombres. Sirve para generar `pkglist`.
- Integración Kavrion opt-in (`kavrion-kernel-policy`, `/etc/kavrion/profile` o
  env `XPM_KAVRION=1`): bloquea kernels Arch, protege paquetes Kavrion, omite
  scriptlets/hooks y ejecuta acciones (`kernel-sync`, `policy-reload`,
  `module-index`). `XPM_KAVRION=0` lo desactiva.
- Limitaciones relevantes para mkxiso:
  - No existe un modo "instalar en staging sin chroot y sin hooks" más allá de
    `--scriptlets=skip --no-alpm-hooks --no-shell-integration`; `auto` con
    `root != "/"` intenta chroot y falla en entornos sin CAP_SYS_CHROOT.
  - `bootstrap` depende de `arch-chroot` (root).
  - No hace finalizers (ldconfig, sysusers, tmpfiles, ca-trust, mkinitcpio) en
    `install`; sólo `bootstrap` los intenta.
  - No genera initramfs, ISO, boot payloads ni ISO9660/FAT.
  - La extracción sin root no aplica `lchown` (propiedad del usuario actual) y
    puede fallar con xattrs/capabilities; `lsetxattr` no está aislado por
    fakeroot.
  - No hay opción nativa para "rootfs reproducible" ni `-all-root`; se delega
    en `mksquashfs -all-root` o en root real.

### 3.5 `xpkg` (v0.1.0): capacidades y límites relevantes

- CLI: `build`, `lint`, `new`, `srcinfo`, `info`, `verify`, `repo-add`,
  `repo-remove`, `repo-prune`, `kavrion` (`kernel`, `module`, `inspect`).
- `xpkg build` procesa XBUILD (TOML) o PKGBUILD (`--pkgbuild`): parseo, fetch,
  prepare, build, check, package, strip opcional, archivo, firma opcional
  (sequoia-openpgp).
- Produce paquetes `.xp` (tar.zst con `.PKGINFO`, `.BUILDINFO`, `.MTREE`,
  opcional `.INSTALL`). El nombre es
  `<name>-<version>-<release>-<arch>.xp`. No genera `.pkg.tar.zst` con nombre
  Arch.
- `.INSTALL`: `create_package` empaqueta `$PKGDIR/.INSTALL` si existe. El
  parser de PKGBUILD no maneja la variable `install=` ni copia un archivo
  `.install` automáticamente (no aparece en el modelo `Recipe`); las recetas
  deben crear `.INSTALL` en `$PKGDIR` o usar XBUILD.
- `xpkg repo-add <db> <pkg>`:
  - lee el paquete con lector genérico `.xp`/tar comprimido; extrae
    `.PKGINFO`, calcula SHA-256, `filename` a partir del nombre de archivo;
  - actualiza `.db` (formato ALPM tar comprimido), `.files` y `history.json`;
  - `--sign` firma con `sign_key`; `--keep N` aplica retención;
  - la documentación lo define para `.xp`; aunque el lector detecta
    compresión zstd/gzip/xz, no se ha verificado el uso con `.pkg.tar.zst`
    (no asumir sin prueba).
- `xpkg kavrion kernel` construye `kavrion-kernel` con layout
  `usr/lib/kavrion/kernel/<version>-kavrion/{kernel.efi,initramfs.cpio,abi,arch,module-abi,pkgbase,version}`;
  `xpkg kavrion module` construye `kavrion-module-<name>` con `.kmod`/`.toml`.
  `xpkg kavrion inspect` valida layout y metadatos.
- Limitaciones: sin split packages, sin cross-compilación, sin chroot limpio
  nativo por namespaces (roadmap), sin `install=` de PKGBUILD; firma de base de
  datos con formato propio (verificar interoperabilidad con gpg de xpm si se
  usa `sig_level=required`).

### 3.6 Initramfs Kavrion frente a requisito live de Arch

- `repos/kernel-packaging/initramfs/init.c` + `init.ld` + `build.sh` producen
  `init` ELF freestanding estático (~13 KiB) y `initramfs.cpio` newc
  reproducible.
- Flujo del `/init` oficial:
  1. Monta `/proc` y lee `/proc/cmdline`.
  2. Resuelve `root=/dev/...`, `UUID=...`, `LABEL=...` comparando superbloque
     ext4 de nodos `DT_BLK`, o `root=auto`/sin root escaneando dispositivos
     ext4; no abre nodos de carácter.
  3. Desmonta el montaje RO de `/mnt`, monta la raíz ext4 RW, monta proc,
     sysfs, cgroup2, devtmpfs, devpts, tmpfs `/dev/shm` y `/run`.
  4. `chroot("/mnt")`, `chdir("/")`, `execve("/usr/lib/systemd/systemd
     --log-target=console")` o `init=`.
- El kernel Kavrion (`kavrion-kernel`) es un PE/EFI con stub UEFI propio; el
  initramfs va embebido en el KBI (sección `.kavrion.initrd`) y/o fallback en
  ESP. No hay `vmlinuz-linux` ni `initramfs-linux.img` estándar.
- Limitaciones documentadas del kernel/VFS Kavrion: sólo UEFI; raíz ext4;
  filesystems disponibles ext4, tmpfs, proc, sysfs, cgroup2, devtmpfs, devpts,
  9p, cpio/initramfs, overlay; **no** squashfs, **no** ISO9660, **no** loop,
  **no** vfat (por eso `/boot` no se monta en runtime y la ESP la lee
  systemd-boot). Sin LUKS/dm-crypt; sin módulos Linux/DKMS.
- Consecuencia: el live de la ISO necesita un kernel Linux Arch (`linux`) con
  `mkinitcpio-archiso` y hook `archiso` (loop + squashfs/erofs + overlay +
  búsqueda de medio por `archisosearchuuid`/`archisobasedir`). El kernel
  Kavrion no puede arrancar el live actual; sí el sistema instalado vía KBI +
  initramfs oficial en ext4.
- Para un live futuro con kernel Kavrion se requiere: implementar en el kernel
  squashfs (o erofs), ISO9660, loop y lógica de montaje/overlay en un initramfs
  live (o adaptar el init oficial para `archisobasedir`, búsqueda de medio,
  squashfs/overlay/cow), además de soporte de bootloader para cargar
  `kernel.efi` + initramfs live, o embeker el initramfs live en un KBI/UKI
  específico.

---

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

---

## 6. Gaps verificados del perfil ISO legado (`repos/kernel-packaging/iso`, histórico)

Nota histórica: este análisis corresponde al perfil legado
`repos/kernel-packaging/iso`. Los perfiles oficiales actuales son
`mkxiso/profile/` (online) y `mkxiso/profile-full/` (Hyprland), que ya cubren
keyring, branding X + Kavrion, autoinstalación y shell fallback. El live
Kavrion completo (ISO9660/SquashFS/loop + initramfs live + KBI UEFI) es el
próximo hito.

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
12. **`kernel-packaging` no aporta repositorio Arch offline** para el live; el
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
- Workspace: `repos/kernel-packaging/{README.md,PKGBUILD,kernel.preset,uki.conf,initramfs/**,installer/**,iso/**,policy/**,scripts/**,tools/build-packages.sh,tests/run.sh,tests/installer-test.sh,docs/**}`,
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
