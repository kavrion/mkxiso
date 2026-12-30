# mkxiso


> **Estado 2026-12-30:** todos los repositorios están commiteados y mergeados a
> `main`/`dev`, con árbol limpio. Validación vigente: workspace con 3251 tests,
> `fmt`/`clippy`/UEFI OK y `repos/packaging/tests/run.sh` OK. En esta oleada no
> se re-ejecutaron builds de ISO, `mkxiso/tests/test.sh`, `xpm`/`xpkg`/`xpm-aur`
> ni smokes QEMU/libvirt; la última pasada histórica de `mkxiso` dio 785/786
> (fallo preexistente del caso 629).

> **Actualización 2026-12-30 (última ISO construida):** están integradas las
> correcciones de teclado PS/2/VGA, SMP con 10-16 vCPU, `O_NONBLOCK` de consola
> (systemd 263), branding de systemd sin punto de versión y la consola GOP
> monocroma a pantalla completa (sin franjas de color, con ANSI/cursor/UTF-8
> para el TUI). La última ISO construida es
> `out/kavrion-online-final5/kavrion-2026.12.20-x86_64.iso` (821.641.216 bytes,
> SHA-256
> `d25cac3d31d7b29eb6ba766e00b23d1861d13e0cab42234bc4e821c9ecd56fd5`,
> `SOURCE_DATE_EPOCH=1797724800`, systemd 263-1), reproducible bit a bit en
> `out/kavrion-online-final6/`; `libvirt-live-smoke.py --phase all` pasa
> `live`, `auto` core e `installed`, y `ps2-tui-smoke.py` recorre el
> configurador completo con teclado PS/2/VGA. Evidencia en
> `.local/tmp/final5-live/`. La validación interactiva full/Hyprland con
> `final65` queda como histórica.

Generador oficial de medios de instalación de X (kernel Kavrion) escrito en
Bash. Sustituye a `mkarchiso` como generador de ISO y no invoca
`mkarchiso`, `pacman` ni `pacstrap`: todas las transacciones de paquetes usan
`xpm` con repositorios Arch oficiales, ALA/snapshot, offline o Kavrion y
keyring nativo (`/etc/xpm/gnupg`).

## Estado actual

`mkxiso` implementa paridad funcional con archiso y añade capacidades propias:

- Modos de construcción `iso`, `netboot`, `bootstrap` (tarball) y
  `bootstrap+iso` (equivalente a `-m "bootstrap iso"`), con
  `--dry-run`/`--plan`, `--check`, `--resume`, `--allow-rootless`,
  `--keep-work` y salida estructurada JSON-lines en `work/logs/events.jsonl`.
- Arquitecturas `x86_64` y `aarch64` (`--arch`), con `packages.<arch>`,
  `bootstrap_packages.<arch>`, `BOOTAA64.EFI` y `systemd-bootaa64.efi`.
- Tipos de imagen rootfs `squashfs`, `erofs` y `ext4+squashfs`, con checksums
  SHA-256/SHA-512, firma GPG/CMS, dm-verity (`--verity`), SBOM SPDX y `pkglist`
  ordenado.
- Bootloaders BIOS SYSLINUX, GRUB EFI (x86_64 + IA32 opcional, arm64) y
  `uefi.systemd-boot`, con memtest, shell UEFI, microcódigo Intel/AMD,
  `loopback.cfg`, `grubenv` de 1024 bytes, `.uuid` y ESP FAT invariante.
- Firma de ISO/rootfs/tarball con claves externas (GPG, CMS/OpenSSL y PE con
  `sbsign`/shim opcional), sin copiar claves privadas al repositorio ni a los
  artefactos.
- Builds reproducibles bit-a-bit con `SOURCE_DATE_EPOCH` fijo: doble build
  produce ISO, squashfs/erofs, ESP FAT, binario EFI de GRUB y `build-info.json`
  idénticos byte a byte (verificado en la suite local y con el perfil online
  real). Si no se pasa `SOURCE_DATE_EPOCH`, `mkxiso` usa
  `<perfil>/source-date-epoch` cuando existe. La limpieza elimina journals de
  xpm, keyring GPG de build, `aux-cache` de ldconfig y backups de sysusers,
  normaliza `/etc/shadow` a la fecha de build y fija `-mkfs-time`/`-inode-time`
  de squashfs (con fallback `-repro-time`) para que los mtimes de directorios no
  se filtren.
- Rootless real con user namespaces/fakeroot: ownership simulado con estado
  `fakeroot` para imágenes y tarballs, finalizers con alternativa `--root` o
  chroot en namespace, degradación explícita con `--allow-rootless`.
- Repositorios firmados por defecto (`sig_level = "required"`,
  `database_sig_level = "optional"`), keyring nativo con
  `archlinux-keyring`/`keyring_keys`/`keyring_trust_x`, conversión de
  `pacman.conf` (incluidos `Include` de mirrorlist), `--offline`,
  `--offline-repo`, `--ala`/`--snapshot`, `--mirror`, `--repo`,
  `local_repo_paths` y `package_repos`.
- Perfil base `profile/` y perfil completo Hyprland `profile-full/`, con
  instalador `xinstall`/autoinstalación, servicio de keyring, configuración
  `xpm.conf` firmada y overlays de escritorio.

## Estructura

```text
mkxiso/
├── mkxiso                     # CLI ejecutable
├── README.md                  # este documento
├── docs/{SPEC,PROJECTION,RESEARCH}.md
├── docs/spec/                 # bloques de SPEC.md (§1–§13)
├── docs/research/             # bloques de RESEARCH.md (§1–§7)
├── lib/
│   ├── common.sh              # logging/eventos, errores, plantillas, stages
│   ├── cli.sh                 # parseo estricto de opciones y ayuda
│   ├── profile.sh             # esquema archiso + extensiones Kavrion
│   ├── config.sh              # xpm.conf efectivo, repos, ALA/offline, keyring
│   ├── rootfs.sh              # rootfs, xpm, overlays, finalizers, imágenes
│   ├── boot.sh                # GRUB/SYSLINUX/systemd-boot, ESP, metadatos
│   ├── sign.sh                # GPG/CMS/PE, dm-verity
│   ├── iso.sh                 # xorriso -as mkisofs reproducible
│   └── modes.sh               # bootstrap/netboot, checksums, build-info
├── profile/                   # perfil live base (instalador X/Kavrion)
├── profile-full/              # perfil full con escritorio Hyprland
└── tests/
    ├── test.sh                # suite local (sin root ni CI remota)
    ├── lib-test.sh            # helpers y fixtures
    ├── cases-*.sh             # casos CLI, perfil, config, E2E, firma, QEMU
    ├── validate-static.sh     # validador estático de ISO
    └── qemu-harness.sh        # harness QEMU BIOS/UEFI/SecureBoot/TPM
```

## Requisitos del host

- Bash 5, coreutils, sed, awk, findutils, `realpath`, `sha256sum`,
  `sha512sum`, `tar`, `gzip`, `xz`, `zstd`.
- `xorriso`, `mksquashfs` (squashfs-tools), `mkfs.fat`/`mmd`/`mcopy`/`mdir`
  (dosfstools/mtools).
- Para `uefi.grub`: `grub-mkstandalone` y módulos
  `/usr/lib/grub/{x86_64-efi,i386-efi,arm64-efi}` más
  `/usr/share/grub/sbat.csv` (o `GRUB_LIB_DIR`/`GRUB_SBAT`).
- Para `bios.syslinux`: `isolinux.bin`, `isohdpfx.bin`, `*.c32`,
  `memdisk`, `lpxelinux.0` en `/usr/lib/syslinux/bios` del host o de la raíz
  live.
- Para `uefi.systemd-boot`: `systemd-bootx64.efi`/`systemd-bootia32.efi`/
  `systemd-bootaa64.efi` en la raíz live o en el host.
- Opcionales según perfil: `mkfs.erofs` (erofs), `mkfs.ext4` +
  `uuidgen` (ext4+squashfs), `veritysetup` (dm-verity), `gpg`, `openssl`,
  `sbsign`, `bsdtar` (detección de microcódigo), `fakeroot`, `unshare`,
  `qemu-system-*`/`qemu-img`/OVMF/`swtpm`, `jq`, `unsquashfs`.
- `xpm` en `PATH`, `--xpm-bin` o `XPM_BIN`; `xpkg` y `xpm-aur` para el overlay
  Kavrion (`--xpkg-bin`/`XPKG_BIN` y `XPM_AUR_BIN`; el overlay online exige los
  tres binarios).

## Uso

```bash
# ISO normal (perfil incluido)
./mkxiso -w ./work -o ./out profile

# Perfil full/Hyprland
./mkxiso -w ./work-full -o ./out-full profile-full

# Validar sin construir
./mkxiso --dry-run profile
./mkxiso --check profile

# Netboot, bootstrap y combinado
./mkxiso -m netboot -w ./work -o ./out profile
./mkxiso -m bootstrap -w ./work -o ./out profile
./mkxiso -m bootstrap+iso -w ./work -o ./out profile

# Rootless explícito, reanudación y limpieza
./mkxiso --allow-rootless --prebuilt-root ./rootfs --no-kavrion -w ./work -o ./out profile
./mkxiso --resume -w ./work -o ./out profile
./mkxiso -r -w ./work -o ./out profile

# Offline / ALA / snapshot / repositorio extra
./mkxiso --offline-repo ./cache/offline-repo -w ./work -o ./out profile
./mkxiso --ala 2024/01/01 -w ./work -o ./out profile
./mkxiso --mirror https://mirror.example --repo kavrion=https://repo.example/x -w ./work -o ./out profile

# Firma externa (GPG, CMS, PE/Secure Boot) y dm-verity
./mkxiso -g ./keys/sign-secret.gpg --sign-iso -w ./work -o ./out profile
./mkxiso -c "./keys/iso.pem ./keys/iso.key" --sign-iso -m netboot -w ./work -o ./out profile
./mkxiso --secure-boot --sign-pe-cert ./keys/pe.pem --sign-pe-key ./keys/pe.key --shim-efi ./keys/shimx64.efi -w ./work -o ./out profile
./mkxiso --verity -w ./work -o ./out profile

# Harness QEMU local y validador estático
./tests/qemu-harness.sh --iso ./out/kavrion-2026.12.20-x86_64.iso --mode uefi --timeout 180 --expect 'login:'
./tests/validate-static.sh ./out/kavrion-2026.12.20-x86_64.iso
```

Salidas por modo:

- `iso`: `<out>/<iso_file>` (por defecto `<iso_name>-<iso_version>-<arch>.iso`),
  con `.sha256`, `.sha512` y firmas opcionales `.sig`/`.cms.sig`.
- `netboot`: `<out>/<iso_name>-<iso_version>-<arch>-netboot/` con árbol HTTP
  (`<install_dir>/...`), `pxelinux.cfg/default`, `netboot.ipxe`,
  `netboot-auto.ipxe`, `SHA256SUMS`, `SHA512SUMS` y firmas `.ipxe.sig`.
- `bootstrap`: `<out>/<iso_name>-bootstrap-<iso_version>-<arch>.tar.<ext>`
  según `bootstrap_tarball_compression` (por defecto zstd), con checksums.
- `bootstrap+iso` genera ambos artefactos en una sola pasada.

### Opciones principales

| Opción | Descripción |
|---|---|
| `-w <dir>` / `-o <dir>` | Directorio de trabajo / salida. |
| `-r`, `--keep-work` | Borrar work al terminar / conservarlo aunque se pase `-r`. |
| `-v` | Salida verbose (comandos y configuración). |
| `-m [modo ..]` | `iso`, `netboot`, `bootstrap`, `bootstrap+iso`. |
| `-C <file>` | Configuración xpm (TOML) o `pacman.conf` compatible. |
| `-p [pkgs ..]` | Paquetes extra. |
| `-A/-P/-L/-D` | `iso_application`, `iso_publisher`, `iso_label`, `install_dir`. |
| `-c [cert key [ca]]` | Firma CMS de rootfs/ISO/netboot. |
| `-g <key>` / `-G <mbox>` | Clave GPG (id o fichero de clave secreta externa) y remitente. |
| `--arch <arch>` | `x86_64` o `aarch64`. |
| `--dry-run`/`--plan` | Valida perfil/host e imprime el plan sin escribir. |
| `--check` | Valida perfil/host y sale 0/1. |
| `--resume` | Reutiliza un work coherente y salta etapas completadas. |
| `--allow-rootless` | Permite build degradado sin root/chroot. |
| `--root-mode <modo>` | `auto`, `root`, `fakeroot`, `userns`, `none`, `strict`. |
| `--scriptlet-mode <modo>` | `skip` (defecto), `auto`, `require`; prioridad CLI > `MKXISO_SCRIPTLET_MODE` > `XPM_SCRIPTLET_MODE` > perfil. |
| `--alpm-hooks`/`--no-alpm-hooks` | Hooks ALPM (requieren chroot). |
| `--initramfs-mode <modo>` | `auto`, `kavrion`, `archiso-mkinitcpio`, `prebuilt`, `none`. |
| `--kernel`/`--initramfs` | Kernel/initramfs preconstruidos. |
| `--live-kernel <arch\|kavrion>` | Kernel live `arch` o `kavrion` (perfil por defecto; UEFI-only). |
| `--kavrion-live` | Ruta de producción UEFI-only del live Kavrion: añade KBI/initramfs live (`--kavrion-kernel-efi`, `--kavrion-initramfs`) y la entrada systemd-boot `X (Kavrion) live`. |
| `--no-kavrion`, `--kavrion-repo DIR`, `--build-kavrion` | Overlay y repo Kavrion. |
| `kavrion_overlay="online"` (perfil) | Overlay directo sin repo local: kernel, scripts, `xpm`/`xpkg`/`xpm-aur` como archivos; requiere `KAVRION_KERNEL_EFI`/`KAVRION_ONLINE_INITRAMFS`, `KAVRION_ONLINE_VERSION` opcional y binarios. |
| `--offline` | Exige servidores `file://` en todos los repos. |
| `--offline-repo DIR` | Sustituye repos remotos por `arch` local `file://DIR`. |
| `--ala DATE`/`--snapshot DATE` | Snapshot del Arch Linux Archive `YYYY/MM/DD` (capa de compatibilidad). |
| `--mirror URL`, `--repo NAME=URL` | Mirror Arch y repositorio adicional. |
| `--sign-gpg`, `--gpg-homedir`, `--gpg-sender` | Firma GPG externa. |
| `--sign-rootfs`/`--no-sign-rootfs`, `--sign-iso`/`--no-sign-iso` | Activar/desactivar firmas. |
| `--cms-cert`, `--cms-key`, `--cms-ca` | Certificado/clave/CA CMS. |
| `--secure-boot`, `--sign-pe-cert`, `--sign-pe-key`, `--shim-efi` | Firma PE y shim Secure Boot. |
| `--disable-shim-lock`/`--enable-shim-lock` | Control de `--disable-shim-lock` en GRUB. |
| `--verity` | Genera árbol dm-verity y `*.roothash`. |
| `--persistence-label L` | Añade `cow_label=L` a las cmdlines. |
| `--ext4-size SIZE`, `--no-checksums`, `--no-sbom`, `--cache-dir DIR` | Ajustes de imagen, checksums, SBOM y caché compartida. |
| `--source-date-epoch N`, `--version` | Reproducibilidad y versión. |

Códigos de salida: `0` éxito, `1` error de validación/ejecución, `2` uso
inválido, `3` falta de privilegios/chroot requerido.

Variables de entorno: `SOURCE_DATE_EPOCH`, `XPM_BIN`/`MKXISO_XPM_BIN`,
`XPKG_BIN`/`MKXISO_XPKG_BIN`, `XPM_AUR_BIN`,
`MKXISO_SCRIPTLET_MODE` (principal) y `XPM_SCRIPTLET_MODE` (fallback),
`MKXISO_ROOT_MODE`, `MKXISO_OFFLINE`, `MKXISO_CACHE_DIR`, `MKXISO_LOG`,
`KAVRION_WORKSPACE`, `KAVRION_REPO_OUT`, `KAVRION_REPO_PATH`,
`KAVRION_KERNEL_EFI`/`KAVRION_ONLINE_KERNEL_EFI`,
`KAVRION_ONLINE_INITRAMFS`/`KAVRION_INITRAMFS`, `KAVRION_ONLINE_VERSION`,
`GRUB_SBAT`, `GRUB_LIB_DIR`.

Precedencia y valores por defecto:

- `SOURCE_DATE_EPOCH`: CLI `--source-date-epoch` > entorno `SOURCE_DATE_EPOCH` >
  `<work>/build_date` > `<perfil>/source-date-epoch` > hora actual.
- Scriptlets: CLI `--scriptlet-mode` > `MKXISO_SCRIPTLET_MODE` >
  `XPM_SCRIPTLET_MODE` > `scriptlets` del perfil > `skip`.
- Caché de xpm: `--cache-dir` > `MKXISO_CACHE_DIR` > `<work>/xpm-cache`.
- Overlay online: `KAVRION_KERNEL_EFI` (o `KAVRION_ONLINE_KERNEL_EFI`),
  `KAVRION_ONLINE_INITRAMFS` (o `KAVRION_INITRAMFS`) y `KAVRION_ONLINE_VERSION`
  opcional; `KAVRION_WORKSPACE` localiza el workspace y los assets por defecto.

## Esquema del perfil

`profiledef.sh` es compatible con archiso 92 y añade extensiones Kavrion.

Campos archiso:

| Variable | Uso |
|---|---|
| `iso_name`, `iso_label`, `iso_publisher`, `iso_application`, `iso_version` | Metadatos de la ISO. |
| `iso_file` | Nombre de salida; admite `%ISO_NAME%`, `%ISO_VERSION%`, `%ARCH%`. |
| `install_dir` | Directorio en la ISO (`[a-z0-9]`, máx. 30). |
| `buildmodes` | `iso`, `netboot`, `bootstrap`, `bootstrap+iso`. |
| `bootmodes` | `bios.syslinux`, `uefi.grub`, `uefi.systemd-boot` (UEFI mutuamente excluyentes; aliases antiguos remapeados con aviso). |
| `arch` | `x86_64` o `aarch64`. |
| `packages` / `packages_file` | Lista de paquetes en archivo, array o cadena inline; fallback `packages.<arch>`. |
| `bootstrap_packages` | Lista de paquetes del modo bootstrap. |
| `xpm_conf` / `pacman_conf` | Configuración de build; se convierte a TOML efectivo. |
| `airootfs_image_type` | `squashfs`, `erofs`, `ext4+squashfs`. |
| `airootfs_image_tool_options` | Opciones para `mksquashfs`/`mkfs.erofs`. |
| `bootstrap_tarball_compression` | Programa + argumentos (`zstd`, `gzip`, `xz`, `cat`, etc.). |
| `file_permissions` | Mapa `["/ruta"]="uid:gid:modo"`; barra final recursiva. |
| `kernel_params_<arch>` | Parámetros sustituidos en `%KERNEL_PARAMS%`. |

Extensiones Kavrion/mkxiso:

| Variable | Uso |
|---|---|
| `package_backend` | Solo `xpm`. |
| `package_bootstrap` | Paquetes de la fase bootstrap (`filesystem`, `bash`). |
| `package_repos`, `local_repo_paths`, `local_repo_names` | Repositorios extra y locales. |
| `package_siglevel`, `package_database_siglevel` | `required` (defecto) / `optional`; `never` solo con `--allow-unsigned-repos`. |
| `local_repo_sig_level`, `local_repo_database_sig_level`, `kavrion_repo_sig_level`, `kavrion_repo_database_sig_level` | Siglevels por origen. |
| `xpm_gpg_dir`, `keyring_keys`, `keyring_packages`, `keyring_trust_x` | Keyring nativo. |
| `kavrion_overlay` | `yes` (defecto), `no` u `online`; `online` instala el overlay directo sin repo local. |
| `initramfs_mode`, `live_kernel_package`, `live_kernel_pkgbase`, `live_initramfs_config`, `live_kernel_prebuilt`, `live_initramfs_prebuilt` | Kernel/initramfs live. |
| `kavrion_live_kernel`, `kavrion_live_initramfs` | KBI/EFI y `initramfs.cpio` del live Kavrion (UEFI-only). |
| `arch_repositories`, `arch_mirror`, `arch_mirrors` | Repos Arch oficiales, mirror simple y lista de mirrors. |
| `ala_date` | Snapshot `YYYY/MM/DD` del Arch Linux Archive. |
| `root_strategy`, `scriptlets`, `alpm_hooks` | Privilegios y política xpm. |
| `finalizers` | Lista ordenada o `default`/`none`. |
| `cleanup_extra`, `target_image`, `target_image_dest` | Limpieza y payload objetivo. |
| `profile_overlays`, `profile_overlays_after`, `hooks_<etapa>` | Overlays y hooks (`profile/hooks/<etapa>/*.sh`). |
| `squashfs_uncompressed_paths`, `ext4_image_size`, `verity` | Opciones de imagen. |
| `grub_ia32`, `efi_label`, `grub_disable_shim_lock`, `secure_boot`, `shim_efi`, `sign_pe_cert`, `sign_pe_key` | UEFI/Secure Boot. |
| `sign_rootfs_pgp`, `sign_iso_pgp`, `iso_sign_gpg_key`, `gpg_sender`, `cms_certs`, `cms_cert`, `cms_key`, `cms_ca` | Firmas. |
| `iso_uuid_override`, `persistence_label`, `netboot_server`, `sbom`, `allow_unsigned_repos` | Determinismo y extras. |

El perfil `profile/` incluye `xpm.conf` firmado (`sig_level=required`),
`keyring_packages=('archlinux-keyring')`, servicio `x-keyring.service`,
autologin/instalador `xinstall`, `initramfs_mode="kavrion"` por defecto (KBI
UEFI + initramfs live; sin `linux`/`mkinitcpio-archiso` en los perfiles),
microcódigo Intel/AMD, `bootstrap_packages.x86_64/aarch64`, `packages.aarch64`,
`source-date-epoch` (`1797724800`), `airootfs/etc/hostname` (`x`),
configuraciones de GRUB, SYSLINUX y systemd-boot, y
`hooks/post_packages/10-x-branding.sh`. Ese hook escribe `/usr/lib/os-release`
y `/etc/os-release` con `NAME/PRETTY_NAME="X"`, `ID=x` e `ID_LIKE=arch`,
`/etc/issue` `X (Kavrion)` y MOTD X; elimina `/etc/arch-release`, enmascara el
timer de `archlinux-keyring` y reescribe los binarios systemd live con el
sufijo `-arch` -> `-kavr`. Los perfiles incluyen
`.bash_profile` y `.zlogin`: `tty1` lanza `xinstall` salvo `kavrion.auto=1`/
`xauto=1`/`kavrion.no_tui=1`, y al salir o cancelar el instalador queda una
shell autologueada con `xpm` y `xpm-aur` preinstalados (`ttyS0` también ofrece
shell autologueada). `profile-full/` añade la lista de paquetes completos
Hyprland/escritorio, el hook de branding y el overlay `overlays/hyprland`
(Hyprland, kitty, Waybar, Hyprpaper).

## Pipeline

1. Validación estricta de CLI, perfil, rutas, permisos, firmas, repos y
   herramientas; `--dry-run`/`--check` terminan aquí sin escribir.
2. Preparación del work, `SOURCE_DATE_EPOCH`, `iso_uuid`, digest del perfil y
   checkpoints (`work/run-once/*.done`) para `--resume`.
3. Rootfs live: overlay `airootfs` + overlays de perfil, instalación con
   `xpm` (sync, fase bootstrap sin scriptlets, fase principal), keyring nativo,
   overlay Kavrion (`xpm`/`xpkg`/`scripts`/`installer`/repo),
   segunda pasada de `airootfs`, `file_permissions`, finalizers y
   `ensure_initramfs` (`mkinitcpio -P`, prebuilt o `none`).
4. Limpieza reproducible, `machine-id`, `version`, `os-release`
   (`IMAGE_ID`/`IMAGE_VERSION`), `clock-epoch`, `pkglist.<arch>.txt`, SBOM
   `sbom.spdx.json` y metadatos de arranque (`grubenv`, `.uuid`, `.disk/info`).
5. Imagen rootfs: `squashfs` con `-mkfs-time`/`-inode-time` (fallback
   `-repro-time`), `erofs` con `-T`/`-U`,
   `ext4+squashfs` con seed determinista, ownership con fakeroot o `-all-root`,
   checksums SHA-256/SHA-512, firmas GPG/CMS y dm-verity.
6. Boot/ISO: kernel+initramfs, microcódigo/memtest/shell, GRUB EFI
   (`grub-mkstandalone`, SBAT, IA32 opcional, firma PE/shim), systemd-boot,
   SYSLINUX BIOS, ESP FAT `--invariant`, xorriso con ISO9660/Joliet/RockRidge,
   El Torito BIOS/UEFI, GPT/híbrido y fechas fijadas
   (`--modification-date`, `--set_all_file_dates`).
7. Salida: ISO/netboot/bootstrap, checksums, firmas, `build-info.json` y
   resumen.

## Reproducibilidad, firmware y seguridad

- `SOURCE_DATE_EPOCH` controla fechas de imagen, `grubenv`, versión, volúmenes
  ISO, `mksquashfs -mkfs-time/-inode-time`, `mkfs.erofs -T`, seed ext4, FAT
  `--invariant`/volid y timestamps de tar. La suite hace doble build y compara
  ISO, rootfs, ESP, GRUB EFI, checksums y `build-info.json` bit a bit; el
  perfil online (`kavrion_overlay="online"`) tiene además una prueba E2E
  rootless con doble build. `scripts/build-iso-online.sh` fija el toolchain
  pinneado, remapea rutas de Cargo/workspace, usa `--locked` y normaliza el
  timestamp PE de `kernel.efi`; `KAVRION_ALA_DATE=YYYY/MM/DD` congela los
  paquetes online con Arch Linux Archive.
- Las claves privadas nunca se incluyen en el repo ni en los artefactos; las
  claves pasadas por fichero se importan a un homedir temporal bajo el work que
  se elimina al terminar. Los certificados que contienen `PRIVATE KEY` se
  rechazan.
- Secure Boot: GRUB/systemd-boot/KBI se firman con `sbsign` si se solicita;
  `--shim-efi` instala shim como `BOOT*.EFI` y GRUB firmado como
  `grub*.efi`. `--disable-shim-lock` es configurable por perfil/CLI.
- dm-verity genera `<imagen>.verity`, `<imagen>.roothash` (salt determinista)
  y se autoverifica con `veritysetup verify`.

## Rootless frente a root

| Capacidad | Rootless (fakeroot/userns/none) | Root |
|---|---|---|
| Overlay/limpieza/permisos | Sí; ownership real simulado con fakeroot | Sí |
| Scriptlets xpm | `skip` por defecto; `auto` en userns/chroot | Sí |
| Finalizers | Alternativas `--root`/-r o chroot en userns; resto omite con aviso | Chroot completo |
| `mkinitcpio -P` | Solo con chroot userns o `prebuilt`/`--initramfs` | Sí |
| `chown` de `file_permissions` | Simulado con fakeroot (o `-all-root`) | Real |
| `--root-mode root/strict` | Error 3 salvo `--allow-rootless` | Sí |

## Tests

```bash
cd /ruta/a/mkxiso
bash tests/test.sh
```

`tests/test.sh` se ejecuta como usuario normal, usa temporales bajo
`.local/tmp/mkxiso/` (o `MKXISO_TEST_TMP`), no toca `repos/`, `cache/` ni
`.local/` fuera de sus temporales y no usa CI remota. Cubre sintaxis, CLI y
validación estricta, carga/validación de perfil y extensiones, generación
`xpm.conf` (TOML, `pacman.conf` con `Include`, ALA, mirror, offline, repos
locales), keyring GPG, plantillas, modos `iso`/`netboot`/`bootstrap`/
`bootstrap+iso`, `squashfs`/`erofs`/`ext4+squashfs`, dm-verity, GPG/CMS/PE+
shim, reproducibilidad bit-a-bit, `--resume`, `-r`/`--keep-work`,
`--allow-rootless` y códigos de salida 2/3, overlay Kavrion, xpm offline/
ALA (con doble falso de xpm), perfil full/Hyprland, `aarch64`, Kavrion live
`validate-static.sh` y `qemu-harness.sh` (dry-run, contrato y
loop real con QEMU falso).

Validación vigente (2026-12-30): `mkxiso/tests/test.sh` no se re-ejecutó en la
última oleada. Su última pasada histórica dio `785 passed, 1 failed, 0 skipped`
con `bash tests/test.sh`; el fallo es el caso 629, preexistente. En la pasada
histórica del 2026-12-22 la suite dio `786 passed, 0 failed, 0 skipped`. En la
oleada actual sí se validó el workspace (3251 tests, `fmt`/`clippy`/UEFI OK) y
`repos/packaging/tests/run.sh` OK; en el cierre 2026-12-30 se ejecutaron builds de ISO reproducibles `final5`/`final6` y smokes
QEMU/libvirt.

La suite rootless no arranca una ISO completa en QEMU/OVMF (usa dobles de
`xpm`); la validación real se hace con `../scripts/build-iso-online.sh` y
`../repos/tests/qemu/libvirt-live-smoke.py` contra mirrors Arch online. La
última ISO construida (2026-12-25, re-ejecutada en el cierre 2026-12-30) es
`out/kavrion-online-final5/kavrion-2026.12.20-x86_64.iso` (821.641.216 bytes,
SHA-256 `d25cac3d31d7b29eb6ba766e00b23d1861d13e0cab42234bc4e821c9ecd56fd5`,
`SOURCE_DATE_EPOCH=1797724800`, systemd 263-1), reproducible bit a bit en
`out/kavrion-online-final6/`. Arranca con el kernel Kavrion real (ISO9660 +
SquashFS + loop + overlay) y `systemd-boot`; pasan las fases libvirt `live`,
`auto` (autoinstalación `core`) e `installed` (login `x`/`kavrion`,
`/proc/version` Kavrion y branding X) y `ps2-tui-smoke.py` recorre el
configurador completo con teclado PS/2/VGA; evidencia en
`.local/tmp/final5-live/`. Los ciclos históricos con `final65`
(`out/kavrion-live-final65/kavrion-2026.12.20-x86_64.iso`, SHA-256
`616997ff3358909a37fbee90251b6f1ecc8ce667f5e96a9510e171d2924cb665`,
reproducible en `out/kavrion-live-final66/`) quedan como históricos: el E2E
interactivo full/Hyprland completó paquetes, AUR y provisión (el wrapper de 3 h
agotó el tiempo en `== nvim config` de `x setup --user`; la finalización se
completó manualmente) y el login gráfico Hyprland vía SDDM funciona con
contraseña y con autologin (Hyprland 0.57.2 + Quickshell). La limitación de
`dbus-broker` de usuario quedó resuelta en el kernel y el instalador ya no
fuerza `QT_WAYLAND_SHELL_INTEGRATION=layer-shell`. Queda pendiente el release
firmado de producción.

## ISO online de X (Kavrion kernel)

El perfil `profile/` usa `kavrion_overlay="online"`: el rootfs live se
construye con paquetes Arch oficiales (xpm online) y el overlay añade el kernel
Kavrion, los scripts, el instalador y los binarios `xpm`/`xpkg`/`xpm-aur`
directamente, sin repositorio local ni `.xp` embebidos. El constructor completo
es `../scripts/build-iso-online.sh`, que compila herramientas y kernel, genera
el initramfs oficial, y ejecuta `mkxiso` con `--allow-rootless`. El flujo
instala online (mirrors Arch + AUR con `xpm-aur`) y no copia ningún repo local
al sistema destino.

## Limitaciones y trabajo fuera de mkxiso

- Los perfiles `profile/` y `profile-full/` usan por defecto el live Kavrion
  real (`initramfs_mode="kavrion"`, `live_kernel_package="kavrion-kernel"`,
  `bootmodes=('uefi.systemd-boot')`): el medio arranca el KBI con initramfs
  live, monta ISO9660 + SquashFS + loop + overlay y no incluye
  `linux`/`mkinitcpio-archiso` ni `quiet`. `scripts/build-iso-online.sh`
  construye y pasa `--kavrion-live --kavrion-kernel-efi ... --kavrion-initramfs ...`.
- Los tests unitarios/E2E genéricos que no construyen KBI usan copias de perfil
  adaptadas al modo legado `archiso-mkinitcpio`/`linux`; las pruebas `--check`
  y `--dry-run` validan el perfil de producción por defecto.
- La validación de arranque real en libvirt/QEMU/OVMF, Secure Boot/TPM y la
  instalación E2E con los paquetes del perfil requieren red/mirrors Arch en el
  host; `scripts/build-iso-online.sh` y
  `repos/tests/qemu/libvirt-live-smoke.py` cubren el camino online
  (perfil online, sin repo local), pero la suite rootless por defecto no los
  ejecuta.
- El perfil no incluye claves públicas `x-repo` reales (no se versionan claves);
  colocar las claves públicas en `airootfs/etc/xpm/keyring/*.pub` o usar
  `keyring_keys=('ruta/publica.pub')` con `sig_level=required`.
- `profile-full` requiere acceso a los paquetes AUR/extra de Hyprland
  (`quickshell-git`, etc.) mediante `--repo`, repo Kavrion firmado o mirrors
  con esos paquetes.
- Integración y trabajo pendiente: los perfiles oficiales viven en
  `mkxiso/profile/` (online) y `mkxiso/profile-full/` (Hyprland), y el
  constructor oficial del workspace es `scripts/build-iso-online.sh`; el perfil
  `repos/packaging/iso` y su `build-iso.sh` con `mkarchiso` son legado y
  se mantienen como referencia histórica. Queda publicar las claves públicas
  del repo Kavrion y el repositorio `[x]` firmado, además del release firmado
  de producción, la validación en hardware físico UEFI/Secure Boot/TPM y
  repetir el E2E interactivo full/Hyprland con el live actual (el live Kavrion
  completo con ISO9660/SquashFS/loop, initramfs live y KBI UEFI ya está
  cerrado; la validación interactiva con `final65` es histórica).
