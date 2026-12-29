# 01 — Comportamiento actual de mkarchiso 92

[← Índice de RESEARCH](../RESEARCH.md) · [Siguiente: perfiles equislinux/x y x-full →](02-perfiles-equislinux.md)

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
