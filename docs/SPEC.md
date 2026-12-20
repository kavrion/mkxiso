# mkxiso — Especificación técnica

Versión: 0.1 (diseño canónico para implementación).
Alcance: constructor propio de medios ISO de X (kernel Kavrion). No es un
wrapper de `mkarchiso`: define su propio pipeline, usa `xpm`/`xpkg` como
backend de paquetes y no depende de `pacman`/`pacstrap`/`mkarchiso` en tiempo
de ejecución.

Documento de referencia factual: `RESEARCH.md`. Planificación: `PROJECTION.md`.

---

## 1. Propósito, alcance y no-objetivos

### 1.1 Propósito

`mkxiso` construye una ISO arrancable (BIOS y UEFI) para un perfil de
distribución, a partir de:

- un perfil compatible con el contrato de archiso (`profiledef.sh`,
  `packages.x86_64`, `airootfs/`, `grub/`, `syslinux/`, `efiboot/`,
  `pacman.conf`/`xpm.conf`);
- paquetes Arch y paquetes locales `.xp`/`.pkg.tar.zst` resueltos e instalados
  por `xpm`;
- opcionalmente un repositorio local preconstruido con `xpkg`
  (`<repo>.db`/`<repo>.files` + `.xp`).

El resultado debe ser un ISO reproducible hasta donde lo permitan las
herramientas, firmable, verificable y construible en un host sin root cuando
la fase lo permita (con limitaciones explícitas y detección previa).

### 1.2 Objetivos funcionales iniciales

- Sustituir `mkarchiso` en los perfiles de X (kernel Kavrion) (oficiales en
  `mkxiso/profile` y `mkxiso/profile-full`; `repos/kernel-packaging/iso`
  legado).
- Aceptar las opciones CLI y los campos de perfil de archiso donde tenga
  sentido, con extensiones explícitas para Kavrion/`xpm`/imagen offline.
- Construir ISO con:
  - kernel live Arch (`linux`) + initramfs generado con `mkinitcpio` y hooks
    `mkinitcpio-archiso` (estrategia actual viable);
  - rootfs `squashfs` (obligatorio), opcionalmente `ext4+squashfs` y `erofs`
    si el host tiene las herramientas;
  - bootmodes `bios.syslinux`, `uefi.grub`, `uefi.systemd-boot`;
  - ESP FAT32 con `mkfs.fat` + `mtools`;
  - ensamblado ISO con `xorriso -as mkisofs`.
- Soportar un modo de imagen objetivo offline prebuilt (estilo `x-full`):
  incluir un `x-target.tar.zst` dentro del rootfs live y que el perfil decida
  su instalador; `mkxiso` solo lo transporta y lo trata como parte de
  `airootfs`/payloads.
- Integrar `xpm` para resolver/instalar paquetes en el staging rootfs, con
  repositorios `file://` locales, keyring nativo (`/etc/xpm/gnupg`) y sin
  `pacman`.
- Producir artefactos verificables: `airootfs.sha512`, `pkglist.<arch>.txt`,
  `version`, `grubenv`, `/boot/<iso_uuid>.uuid`, checksums SHA-256 de la ISO y
  firmas opcionales GPG/CMS.

### 1.3 No-objetivos del MVP

- No construir paquetes (`xpkg`/`makepkg`/`tools/build-packages.sh` son
  responsabilidad de otros flujos). `mkxiso` consume repositorios ya
  construidos o repositorios remotos configurados.
- No implementar un live con kernel Kavrion hasta que el kernel tenga
  squashfs/ISO9660/loop y un initramfs live; el diseño deja un adaptador
  explícito para esa etapa futura.
- No implementar Secure Boot completo ni firma de shim; solo deja los
  artefactos y ganchos para firma externa (`--disable-shim-lock`, `--sbat`,
  checksums/firmas opcionales).
- No reemplazar el instalador (`xinstall`/`xfull-install`) ni el formato de
  sistema objetivo.
- No soportar otras arquitecturas que no sean nativas en el MVP (aunque el
  diseño mantiene los nombres de arquitectura de archiso para no bloquearlo).

### 1.4 Principios de diseño

1. **Perfil como contrato declarativo**: el perfil describe entrada y salida;
   el pipeline ejecuta etapas explícitas y valida precondiciones antes de
   tocar el filesystem.
2. **Determinismo primero**: `SOURCE_DATE_EPOCH`, inventarios ordenados,
   opciones de herramienta controladas, sin datos de host en la salida.
3. **Rootless con degradación explícita**: nunca fingir que una fase crítica se
   ejecutó; si falta root/chroot para una etapa requerida, fallar antes de
   generar un ISO inválido o marcar modo `require_root`.
4. **Sin `pacman`/`pacstrap`**: el backend de paquetes es `xpm`; `xpkg` solo
   se usa fuera de `mkxiso` o como utilidad de validación de repos.
5. **Separación de etapas**: overlays, paquetes, finalizers, initramfs,
   bootloaders, empaquetado e ISO son módulos independientes y testeables.
6. **Compatibilidad archiso donde aporta**: mismos nombres de perfil,
   placeholders y semántica de arranque/búsqueda de medio, para migrar
   perfiles existentes con cambios mínimos.

---

## 2. Arquitectura

### 2.1 Componentes lógicos

```text
mkxiso
├── cli/                 # parseo de opciones, validación, logging, exit codes
├── profile/             # carga/validación de profiledef.sh y árbol de perfil
├── root/                # selección de estrategia root/rootless, chroot runner
├── backend/xpm/         # generación de config, sync, install, query, keyring
├── rootfs/              # overlay, permisos, finalizers, metadata, cleanup
├── initramfs/           # estrategia mkinitcpio-archiso / prebuilt / futuro kavrion
├── boot/                # syslinux, grub, systemd-boot, grubenv, search uuid
├── image/               # squashfs / ext4+squashfs / erofs
├── iso/                 # EFI FAT image, xorriso, validación estática
├── sign/                # sha512/sha256, gpg, cms (opcional)
└── tests/               # smokes QEMU/OVMF/BIOS, autoinstall, medición
```

Implementación recomendada para el MVP: **Bash 5 modular** (`mkxiso` +
`lib/*.sh`) con `set -Eeuo pipefail`, sin dependencias de build adicionales,
reutilizando las herramientas del host y los binarios `xpm`/`xpkg` ya
presentes en el workspace. La interfaz de etapas debe ser estable para poder
portar módulos a Rust sin cambiar el contrato de perfil/CLI. Cualquier
lenguaje elegido debe cumplir: sin `mkarchiso`, sin `pacstrap`, sin
`pacman` en el flujo de paquetes, y con tests ejecutables sin root cuando
aplique.

### 2.2 Modelo de directorios de trabajo

```text
<work_dir>/
├── build_date                     # epoch usado como SOURCE_DATE_EPOCH
├── xpm-cache/                     # caché compartida de xpm (--cache-dir/MKXISO_CACHE_DIR)
├── package.conf                   # config efectiva de paquetes (TOML)
├── pacman.conf                    # o config derivada en sintaxis pacman (basename obligatorio)
├── gnupg/                         # keyring de build (público; nunca claves privadas)
├── grub/
│   ├── grub.cfg                   # templatizado
│   ├── grub-embed.cfg             # embebido en grub-mkstandalone
│   └── grubenv
├── loader/
│   ├── loader.conf
│   └── entries/*.conf
├── efiboot.img                    # FAT ESP temporal
├── <arch>/
│   ├── airootfs/                  # staging rootfs
│   └── boot/                      # copia de /boot del staging antes de cleanup
├── iso/                           # árbol ISO 9660
│   ├── <install_dir>/
│   │   ├── version
│   │   ├── grubenv
│   │   ├── pkglist.<arch>.txt
│   │   ├── <arch>/airootfs.sfs (o airootfs.erofs)
│   │   ├── <arch>/airootfs.sha512
│   │   └── boot/<arch>/{vmlinuz-*,initramfs-*.img}
│   ├── boot/
│   │   ├── grub/{grub.cfg,grubenv,loopback.cfg}
│   │   ├── syslinux/{*.cfg,*.c32,isolinux.bin,isohdpfx.bin,memdisk,ldlinux/...}
│   │   ├── <iso_uuid>.uuid        # archivo de búsqueda de la ISO
│   │   └── memtest86+/...
│   ├── EFI/BOOT/BOOTX64.EFI ...
│   └── loader/...
├── run-once/                      # marcadores por etapa/buildmode
└── logs/
```

Salida (`<out_dir>/`):

```text
<out_dir>/
├── <iso_name>-<iso_version>-<arch>.iso
├── <iso_name>-<iso_version>-<arch>.iso.sha256
├── <iso_name>-<iso_version>-<arch>.iso.sig        # opcional (-g)
└── <iso_name>-<iso_version>-<arch>.iso.cms.sig    # opcional (-c)
```

Para `netboot`/`bootstrap` (fases posteriores) se aplican las convenciones de
archiso descritas en §11.

### 2.3 Invariantes

- El staging rootfs es siempre `<work_dir>/<arch>/airootfs`.
- `work_dir` y `out_dir` se resuelven a rutas absolutas; no se permite
  `profile_dir` dentro de `work_dir` ni borrar rutas fuera de `work_dir`.
- El ISO final solo se publica de forma atómica (escribir a `.partial` en
  `out_dir` y renombrar al terminar; si falla, no dejar un `.iso` truncado).
- Todas las escrituras de perfil se validan contra path traversal/symlinks
  antes de aplicar.
- Ninguna clave privada, contraseña ni credencial se copia al rootfs, al
  `work_dir` ni a los logs.

---

## 3. Interfaz CLI

### 3.1 Sinopsis

```text
mkxiso [OPTIONS] <profile_dir>
```

Opciones compatibles con `mkarchiso 92`:

| Opción | Argumento | Efecto | Default |
|---|---|---|---|
| `-A` | `<application>` | `iso_application` | perfil; si falta `mkxiso iso` |
| `-C` | `<file>` | configuración de paquetes (xpm TOML o `pacman.conf` compatible) | perfil `xpm_conf`/`pacman_conf`; si no `/etc/xpm.conf` |
| `-D` | `<install_dir>` | directorio de instalación en el ISO | perfil; si falta `arch` |
| `-L` | `<label>` | etiqueta de volumen ISO | perfil; si falta `MKXISO` |
| `-P` | `<publisher>` | `iso_publisher` | perfil; si falta `mkxiso` |
| `-c` | `[cert key [ca]]` | certificados CMS (lista entre comillas) | perfil/vacío |
| `-g` | `<gpg_key>` | clave PGP para firmar rootfs | perfil/vacío |
| `-G` | `<mbox>` | remitente PGP | perfil/vacío |
| `-h` | | ayuda | |
| `-m` | `[mode ..]` | buildmodes; `iso`, `netboot`, `bootstrap` y `bootstrap+iso` (combinables) | perfil; default `iso` |
| `-o` | `<out_dir>` | salida | `./out` |
| `-p` | `[package ..]` | paquetes extra (se añaden a la lista) | vacío |
| `-r` | | borrar `work_dir` al terminar correctamente | desactivado |
| `-v` | | salida verbosa | silenciosa por defecto |
| `-w` | `<work_dir>` | directorio de trabajo | `./work` |

Extensiones `mkxiso` (prefijo largo, no colisionan con archiso):

| Opción | Valores | Efecto |
|---|---|---|
| `--root-mode` | `auto` (default), `root`, `fakeroot`, `userns`, `none`, `strict` | estrategia de privilegios; ver §8 |
| `--scriptlet-mode` | `skip` (default), `auto`, `require` | política de `.INSTALL` en `xpm` (prioridad CLI > `MKXISO_SCRIPTLET_MODE` > `XPM_SCRIPTLET_MODE` > perfil) |
| `--alpm-hooks` / `--no-alpm-hooks` | booleano | ejecutar hooks ALPM; default `--no-alpm-hooks` |
| `--initramfs-mode` | `auto` (default), `archiso-mkinitcpio`, `prebuilt`, `none` | estrategia de initramfs live |
| `--live-kernel` | `arch` (default), `kavrion` (experimental con `--kavrion-live`, UEFI-only) | proveedor del kernel live |
| `--kavrion-live` | | adaptador experimental UEFI-only que añade entrada KBI Kavrion; `--kavrion-kernel-efi` y `--kavrion-initramfs` aportan assets |
| `--dry-run` / `--plan` | | valida perfil/host y muestra el plan sin escribir |
| `--check` | | valida herramientas/perfil y sale 0/1 |
| `--resume` | | reutiliza un `work_dir` coherente y salta etapas completadas |
| `--allow-rootless` | | permite build degradado sin root/chroot |
| `--keep-work` | | no borrar `work_dir` aunque se pase `-r` |
| `--offline` | | falla si se necesita red (repos `file://` únicamente) |
| `--offline-repo` | `<dir>` | sustituye repos remotos por un repo Arch local `file://` |
| `--ala` / `--snapshot` | `YYYY/MM/DD` | snapshot del Arch Linux Archive |
| `--mirror` / `--repo` | `URL` / `NAME=URL` | mirror Arch y repositorio extra |
| `--arch` | `x86_64` \| `aarch64` | arquitectura de salida |
| `--xpm-bin` | `<path>` | binario `xpm` |
| `--xpkg-bin` | `<path>` | binario `xpkg` |
| `--cache-dir` | `<dir>` | caché compartida de xpm (default `<work>/xpm-cache`) |
| `--kavrion-repo` / `--build-kavrion` / `--no-kavrion` | | repo Kavrion local o desactivar overlay |
| `--prebuilt-root` / `--rootfs-dir` / `--skip-packages` / `--kernel` / `--initramfs` | `<path>` / booleano | root o assets preconstruidos, o saltar `xpm` |
| `--gpg-homedir` / `--sign-gpg` / `--gpg-sender` | `<path>` / `<key>` / `<mbox>` | homedir y firma GPG externa |
| `--verity` | | árbol dm-verity y root hash |
| `--secure-boot`, `--sign-pe-cert`, `--sign-pe-key`, `--shim-efi` | | firma PE/shim opcional |
| `--sign-gpg`, `--sign-rootfs`/`--no-sign-rootfs`, `--sign-iso`/`--no-sign-iso`, `--cms-cert`/`--cms-key`/`--cms-ca` | | firmas GPG/CMS externas |
| `--persistence-label` / `--ext4-size` / `--no-sbom` | | persistencia, tamaño ext4 y SBOM |
| `--source-date-epoch` | `<epoch>` | fija `SOURCE_DATE_EPOCH` explícito |
| `--no-checksums` | | omite `.sha256` (no recomendado) |
| `--version` | | imprime versión de `mkxiso` |

La lista completa de opciones y valores está en `README.md`.

Variables de entorno: `SOURCE_DATE_EPOCH` (como archiso), `MKXISO_XPM_BIN`,
`XPM_BIN`, `MKXISO_XPKG_BIN`, `XPKG_BIN`, `XPM_AUR_BIN`,
`MKXISO_SCRIPTLET_MODE` (principal) y `XPM_SCRIPTLET_MODE` (fallback),
`MKXISO_LOG`, `MKXISO_ROOT_MODE`, `MKXISO_OFFLINE`, `MKXISO_CACHE_DIR`,
`KAVRION_WORKSPACE`, `KAVRION_REPO_OUT`, `KAVRION_REPO_PATH`,
`KAVRION_KERNEL_EFI`/`KAVRION_ONLINE_KERNEL_EFI`,
`KAVRION_ONLINE_INITRAMFS`/`KAVRION_INITRAMFS`, `GRUB_SBAT`, `GRUB_LIB_DIR`.
Precedencia de `SOURCE_DATE_EPOCH`: CLI `--source-date-epoch` > entorno
`SOURCE_DATE_EPOCH` > `work_dir/build_date` > `<perfil>/source-date-epoch` >
hora actual. El perfil se evalúa DESPUÉS de fijar `SOURCE_DATE_EPOCH`.
La caché de xpm se resuelve como `--cache-dir` > `MKXISO_CACHE_DIR` >
`<work>/xpm-cache`.

### 3.2 Códigos de salida

- `0`: éxito; artefacto final publicado.
- `1`: error de ejecución (validación de perfil, paquete no encontrado,
  comando externo fallido, firma/checksum, tool ausente en etapa requerida).
- `2`: uso inválido (opciones/argumentos, buildmode no soportado en esta
  versión, combinación de bootmodes inválida).
- `3`: precondición de privilegios no satisfecha para una etapa requerida
  (`root`/`chroot` necesario y no disponible con la estrategia elegida).

Logs: stdout para progreso/info; stderr para warnings/errores; nunca imprimir
contenido de claves privadas ni variables de entorno sensibles. `-v` muestra
las líneas de comando de las herramientas externas sanitizadas.

### 3.3 Idempotencia y limpieza

- Un `work_dir` existente se reutiliza solo si el perfil y `build_date` son
  coherentes; si no, error salvo `--reset` (extensión futura o borrado
  explícito por el usuario).
- `-r` borra `work_dir` solo al finalizar con éxito y si no es `/` ni una ruta
  protegida; con `--keep-work` se ignora.
- Un trap `EXIT/INT/TERM` debe desmontar cualquier montaje creado por el
  runner y eliminar archivos temporales `.partial` sin dejar procesos vivos.
- Los artefactos de salida se publican con rename atómico; los checksums y
  firmas se generan tras el rename final.

---

## 4. Contrato de perfil

### 4.1 Compatibilidad archiso

`mkxiso` acepta los campos de `profiledef.sh` de archiso 92 con la semántica
descrita en `RESEARCH.md` §1.3–1.6. Además:

- Acepta `packages_file` como alias de `packages` (con warning de
  deprecación). Precedencia: `packages` explícito > `packages_file` >
  `packages.${arch}` > `packages`. Debe quedar al menos un paquete.
- `arch` por defecto `uname -m`; se soportan `x86_64` y `aarch64`.
- `bootmodes`: `bios.syslinux`, `uefi.grub`, `uefi.systemd-boot`; no se
  permiten `uefi.grub` y `uefi.systemd-boot` juntos. Los aliases deprecados se
  remapean con warning (o se rechazan si se prefiere strict; recomendado
  aceptar con warning como archiso).
- `kernel_params_<arch>` se sustituye en todos los cfg de arranque.
- `%ARCHISO_LABEL%`, `%ARCHISO_UUID%`, `%INSTALL_DIR%`, `%KERNEL_PARAMS%`,
  `%ARCH%`, `%ARCHISO_SEARCH_FILENAME%` (solo GRUB) mantienen el mismo
  significado y valor que en archiso 92.
- `file_permissions`: mismo formato `uid:gid:mode`, validación de path
  traversal, warning si falta el archivo, recursivo con `/` final. Se aplica
  tras el último overlay (ver §6.6), no antes.
- `airootfs/`: copiado con ownership/mode normalizados a root:root 0755/0644
  antes de aplicar `file_permissions`, como archiso. Los archivos existentes
  del perfil tienen prioridad garantizada mediante la segunda pasada de
  overlay.
- `profile/airootfs/root/customize_airootfs.sh`: se acepta por compatibilidad
  solo en modo root/chroot; se ejecuta después de paquetes y antes de
  finalizers; emite warning de deprecación. En rootless se omite con error si
  `root_mode=require` no está satisfecho; por defecto warning y continúa.
- `profile/airootfs/etc/passwd`: se copia `/etc/skel` a homes UID 1000..59999
  y se ajusta ownership como archiso; requiere root o fakeroot para ownership
  (en rootless se ajusta modo y se registra warning de ownership).
- `profile/grub/loopback.cfg`: se procesa como en archiso (aunque no se use
  grub como bootmode, se copia a `/boot/grub/loopback.cfg` si existe).
- `profile/pacman.conf`: si el perfil no define `xpm_conf`, se usa como
  entrada para derivar la configuración de `xpm` (ver §5.2). Si tampoco hay
  `pacman.conf` en el perfil, se usa el `-C` de CLI o `/etc/xpm.conf`.

### 4.2 Extensiones Kavrion / mkxiso

Se declaran en `profiledef.sh` como variables Bash/arrays (mismo mecanismo que
archiso). Todas son opcionales.

| Variable | Tipo | Default | Descripción |
|---|---|---|---|
| `package_backend` | string | `xpm` | Único backend soportado en MVP: `xpm`. `pacman` rechazado por política (puede existir adaptador futuro). |
| `package_bootstrap` | array de strings | `('filesystem' 'bash')` | Paquetes de la fase A instalados con `--scriptlets=skip` antes de la lista principal. |
| `xpm_conf` | path | vacío | Config TOML de xpm base (relativa al perfil si no es absoluta). Si vacío, se deriva de `pacman_conf` o de `-C`. |
| `package_repos` | array de `nombre=url` o `nombre|url` | vacío | Repos adicionales/locales antepuestos a la config. `url` puede ser `file://...`; se resuelve relativa al perfil si no tiene esquema. |
| `local_repo_paths` | array de rutas | vacío | Directorios de repositorios locales (estilo `kavrion-repo/repo`) que contienen `<repo>.db` y `<repo>.files`; se añaden como repos `file://` con prioridad y `sig_level` configurable. |
| `local_repo_names` | array de strings | derivados del nombre del `.db` | Nombres de repositorios locales; si falta, se infiere el primer `*.db` del directorio (excluyendo `*.files*`). |
| `package_siglevel` | `required|optional|never` | `required` | `sig_level` global/por repo derivado; para repos locales sin firma usar `never` explícito. |
| `package_database_siglevel` | `required|optional|never` | `optional` | `database_sig_level` de Arch/remotos. |
| `local_repo_sig_level`, `local_repo_database_sig_level`, `kavrion_repo_sig_level`, `kavrion_repo_database_sig_level` | siglevel | heredado | Siglevels por origen. |
| `kavrion_overlay` | `yes|no|online` | `yes` | Overlay Kavrion local o directo `online` (kernel/scripts/binarios sin repo local). |
| `kavrion_live_kernel`, `kavrion_live_initramfs` | path | vacío | KBI/EFI (`kernel.efi`) e `initramfs.cpio` del adaptador experimental `--kavrion-live` (UEFI-only). |
| `arch_repositories`, `arch_mirror`, `arch_mirrors`, `ala_date` | string/bool/lista | vacío | Repos Arch oficiales, mirror simple/lista y snapshot ALA `YYYY/MM/DD`. |
| `xpm_gpg_dir` | path | `<rootfs>/etc/xpm/gnupg` | Directorio del keyring nativo en el rootfs; también se usa para el keyring de build si se prepara. |
| `keyring_keys` | array de rutas | vacío | Claves públicas ASCII/binary adicionales a importar en el keyring nativo (por ejemplo `x-repo.pub`). Nunca claves privadas. |
| `keyring_packages` | array de paquetes | vacío | Paquetes que aportan `/usr/share/pacman/keyrings/archlinux.gpg` (normalmente `archlinux-keyring`); se importan al keyring nativo si están presentes en el rootfs. |
| `keyring_trust_x` | bool | `0` | Si `1`, marca el fingerprint de la primera clave de `keyring_keys` como trusted (`ownertrust 6`), como `x-repo-key`. |
| `initramfs_mode` | `archiso-mkinitcpio|prebuilt|none` | `archiso-mkinitcpio` | Estrategia de initramfs live. |
| `live_kernel_package` | string | `linux` | Paquete que aporta el kernel live (debe aportar `/usr/lib/modules/<kver>/vmlinuz` y `pkgbase`); `kavrion-kernel` solo con `--kavrion-live` (adaptador experimental UEFI-only). |
| `live_kernel_pkgbase` | string | `linux` | `pkgbase` esperado (`/usr/lib/modules/*/pkgbase`). |
| `live_kernel_image` | path relativo | `/boot/vmlinuz-<pkgbase>` | Kernel a copiar al ISO/ESP tras `mkinitcpio`. |
| `live_initramfs_image` | path relativo | `/boot/initramfs-<pkgbase>.img` | Initramfs generado a copiar. |
| `live_initramfs_config` | path relativo | `/etc/mkinitcpio.conf.d/archiso.conf` | Drop-in de hooks usado por mkinitcpio. |
| `live_initramfs_prebuilt` | path | vacío | Si `initramfs_mode=prebuilt`, ruta al initramfs prebuilt (relativa al perfil). |
| `live_kernel_prebuilt` | path | vacío | Si `initramfs_mode=prebuilt`, ruta al kernel prebuilt. |
| `live_initramfs_preset` | path relativo | vacío | Preset opcional a instalar en `/etc/mkinitcpio.d/<name>.preset`; si vacío se confía en el preset por defecto del paquete (v92 releng) o se genera uno mínimo. |
| `root_strategy` | `auto|root|fakeroot|userns|strict` | `auto` | Estrategia de privilegios; `strict` exige root real para cualquier etapa que lo necesite. |
| `scriptlets` | `skip|auto|require` | `skip` | Política para `.INSTALL` de paquetes. |
| `alpm_hooks` | bool | `0` | Ejecutar `.hook` de ALPM; default off para builds de imagen. |
| `finalizers` | array de ids | `default` | Lista ordenada de finalizers a ejecutar (ver §6.8). `default` expande el conjunto estándar. |
| `cleanup_extra` | array de paths | vacío | Rutas relativas al rootfs a eliminar en la limpieza final (p. ej. cachés específicas de un perfil). |
| `target_image` | path | vacío | Imagen objetivo prebuilt a copiar dentro del rootfs (por ejemplo `x-target.tar.zst`); se copia a `target_image_dest`. |
| `target_image_dest` | path absoluto en rootfs | `/root/x-target.tar.zst` | Destino de `target_image` dentro del rootfs live. |
| `squashfs_uncompressed_paths` | array de globs/subpaths | vacío | Atajos para añadir `-action uncompressed@subpathname(<path>)` a mksquashfs (equivalente a `x-full`). |
| `grub_ia32` | bool | `1` | Generar `BOOTIA32.EFI` en `uefi.grub` si existe `/usr/lib/grub/i386-efi`. |
| `efi_label` | string | `ARCHISO_EFI` | Etiqueta FAT de `efiboot.img`. |
| `sign_rootfs_pgp` | bool | derivado de `-g` | Firma PGP del rootfs. |
| `cms_certs` | array | derivado de `-c` | Certificado, clave y CA opcional para CMS. |
| `iso_uuid_override` | string | vacío | Solo tests/determinismo forzado; normalmente se calcula de `SOURCE_DATE_EPOCH`. |

Reglas de validación de extensiones:

- Nombres de variables desconocidos no se evalúan como configuración; el
  parser debe limitarse a variables permitidas/declaradas o documentar el
  riesgo de `source profiledef.sh` (ver §11).
- `local_repo_paths`: cada ruta debe existir; debe contener al menos un
  `<name>.db` y opcionalmente `<name>.files`; si falta `.files`, warning (xpm
  lo trata best-effort pero el repo local debe generarlo).
- `keyring_keys`: deben existir y no ser claves privadas; solo material
  público/trust.
- `initramfs_mode=archiso-mkinitcpio` exige que el rootfs contenga
  `mkinitcpio`, hooks `archiso*` y la configuración `live_initramfs_config`.
  Si falta, error con diagnóstico (ver §7.4).
- `live_kernel_package=kavrion-kernel` requiere `--kavrion-live` (adaptador
  experimental UEFI-only que añade KBI+initramfs y entrada de arranque); el live
  Kavrion completo (ISO9660/SquashFS/loop + initramfs live + KBI UEFI) es el
  próximo hito y no se presenta como completo en el MVP.

### 4.3 Perfil mínimo válido

```text
profile/
├── profiledef.sh         # variables permitidas
├── packages.x86_64       # o packages
├── grub/grub.cfg         # si uefi.grub
├── syslinux/*.cfg        # si bios.syslinux
├── efiboot/loader/...    # si uefi.systemd-boot
├── airootfs/
│   └── etc/mkinitcpio.conf.d/archiso.conf   # si archiso-mkinitcpio
└── pacman.conf | xpm.conf
```

Para un live Arch mínimo también debe incluir en `packages.x86_64`:
`base`, `linux`, `linux-firmware`, `mkinitcpio`, `mkinitcpio-archiso`,
`systemd`, `archlinux-keyring` (o repositorios con claves preparadas), y el
bootloader correspondiente (`grub` para uefi.grub/BIOS; `syslinux` para
bios.syslinux; `systemd` provee `systemd-boot`).

---

## 5. Backend de paquetes `xpm`

### 5.1 Principios

- `mkxiso` no invoca `pacman`, `pacstrap` ni `mkarchiso`.
- Todas las transacciones usan `xpm` con un `--config` propio generado en
  `work_dir/` (`package.conf` en TOML o `pacman.conf` en sintaxis pacman),
  `--root <rootfs>`, `--dbpath <rootfs>/var/lib/xpm`,
  `--cachedir <work>/xpm-cache` (o `--cache-dir`/`MKXISO_CACHE_DIR`),
  `--no-confirm`, `--no-color`,
  `--no-shell-integration`, `--no-alpm-hooks` (por defecto) y la política de
  scriptlets del perfil (default `skip`).
- El rootfs destino debe tener los directorios esperados antes de instalar
  (`var/lib/xpm`, `var/cache/xpm`, `etc/xpm/gnupg`, `var/log`, `tmp`).
- Los repositorios locales se tratan igual que remotos: se llama a `xpm sync`
  (que lee `file://<dir>/<name>.db` y `.files`) antes de `install`.

### 5.2 Resolución de configuración xpm

Orden de construcción de la config efectiva. La regla crítica es que `xpm`
solo interpreta sintaxis `pacman.conf` si el basename del archivo pasado a
`--config` es exactamente `pacman.conf`; nunca se renombra un `pacman.conf` a
`xpm.conf`/`package.conf`.

1. Si `xpm_conf` existe: se parsea/copia como TOML base y la config efectiva se
   escribe en `work_dir/package.conf` (TOML).
2. Si no hay `xpm_conf` y existe `pacman_conf` (perfil o `-C`, o un `-C` con
   basename `pacman.conf`): la config efectiva se escribe en
   `work_dir/pacman.conf` en sintaxis pacman, preservando `[options]`/repos e
   `Include`; se le añaden/sobrescriben:
   - `[options]` con `Architecture = <arch>`, `RootDir`, `DBPath`, `CacheDir`,
     `LogFile`, `GPGDir` (los valores de root/db/cache/gpg/log se pasan
     además por CLI a `xpm`), `HookDir` neutro, `SigLevel` del perfil;
   - los repositorios locales/extra con `Server = file://...` y `SigLevel`.
   `xpm --config work_dir/pacman.conf` los parsea con `from_pacman`; si el
   archivo original contiene `Include = /etc/pacman.d/mirrorlist`, `mkxiso`
   copia el mirrorlist al `work_dir` y reescribe el `Include` a una ruta
   absoluta existente en el host, o exige `xpm_conf` explícito si no puede
   resolverlo (recomendado en perfiles nuevos).
3. Si no hay ninguno: usar `/etc/xpm.conf` si existe como TOML copiado a
   `work_dir/package.conf`; si no, error de perfil.
4. Prepend de repositorios en este orden (en TOML para `package.conf`, en
   secciones `[name]` para `pacman.conf`):
   1. `local_repo_paths` (orden declarado) como repo `name=<name>` con
      `server=["file://<abs>/<dir>"]` (o `Server = file://<abs>/<dir>`);
      `sig_level`/`database_sig_level` = `package_siglevel`/
      `package_database_siglevel` o `never` si el perfil lo declara
      explícitamente para repos locales sin firma.
   2. `package_repos` declarados (nombre/url).
   3. Repos de `xpm_conf`/`pacman.conf` (orden original).
5. `SOURCE_DATE_EPOCH` no afecta a la config.
6. En `work_dir/package.conf` (TOML) escribir explícitamente `root_dir`,
   `db_path`, `cache_dir`, `log_file`, `gpg_dir`, `parallel_downloads`
   (heredado o `min(8,nproc)`), `check_space=false` (el espacio se valida en
   preflight), `color=false`, `shell_integration=false`, `alpm_hooks` del
   perfil, `scriptlet_mode` del perfil, `sig_level`/`database_sig_level` del
   perfil. En el caso `pacman.conf`, los equivalentes se pasan por CLI a cada
   invocación de `xpm` (`--root`, `--dbpath`, `--cachedir`, `--no-alpm-hooks`,
   `--scriptlets`, etc.) y los repos locales se añaden como secciones.

### 5.3 Keyring de build y del rootfs

- El keyring nativo se prepara en `<rootfs>/etc/xpm/gnupg` (y una copia de
  build en `work_dir/gnupg` si se necesita verificar antes de que exista el
  rootfs). Solo material público:
  1. Importar `/usr/share/pacman/keyrings/archlinux.gpg` del rootfs (si existe)
     o del host (`/usr/share/pacman/keyrings/archlinux.gpg`) con
     `gpg --batch --homedir <dir> --import`.
  2. Importar `/usr/share/pacman/keyrings/archlinux-trusted` con
     `--import-ownertrust` si existe.
  3. Importar cada `keyring_keys` con `gpg --batch --homedir <dir> --import`.
  4. Si `keyring_trust_x=1`, obtener el fingerprint de la primera clave con
     `gpg --with-colons --show-keys` y escribir `<fpr>:6:` en
     `--import-ownertrust`; verificar con `--list-keys`.
  5. Dejar el homedir GnuPG válido (`pubring.kbx` generado por gpg 2.x, o
     `trustedkeys.gpg`/`pubring.gpg` si se necesita compatibilidad); `xpm`
     resuelve el keyring en el `gpg_dir` efectivo (`trustedkeys.gpg` o
     `pubring.gpg` en `keyring_path()`, y acepta layouts `pubring.kbx` según
     su documentación de firma).
- Modo 0700 en el directorio; tras empaquetado con `-all-root` será root.
- No usar `pacman-key`; no copiar claves privadas del host.
- Si `package_siglevel=required` y no hay material de clave para un repo
  remoto, fallar en preflight con diagnóstico claro (no degradar a `never`).
- El keyring debe quedar dentro del rootfs live si el perfil lo necesita
  (`keyring_keys`/`keyring_packages`), para que el instalador o servicios del
  live puedan verificar sin red.

### 5.4 Fases de instalación de paquetes

Para cada build (iso):

1. `xpm --config <work>/<package.conf|pacman.conf> --root <rootfs>
   --dbpath ... --cachedir ... --no-confirm --no-color
   --no-shell-integration --no-alpm-hooks --scriptlets=skip sync`
   (si `--offline`, solo repos `file://`; si un repo remoto está configurado,
   `sync` fallará con error claro).
2. **Fase A (bootstrap mínimo)**: instalar `filesystem` y `bash` con
   `--scriptlets=skip`, `--needed`, usando `xpm install`. El objetivo es
   disponer de `/bin/sh`, jerarquía FHS y base para extraer el resto. Si el
   perfil necesita otro paquete base para el chroot (p. ej. `coreutils`,
   `grep`, `sed`, `gawk`, `findutils`), incluirlo en `packages` o en una lista
   de bootstrap opcional `package_bootstrap` (extensión recomendada:
   `package_bootstrap=('filesystem' 'bash')` por defecto; ampliable).
3. **Fase B (resto)**: instalar la lista de `packages` + `-p` CLI (y los
   paquetes locales que se pasen) con `--needed` y la política de scriptlets
   del perfil. Si `scriptlets=auto`/`require`, xpm intentará ejecutar
   `.INSTALL` en chroot; el `root_runner` debe haber montado `/proc`, `/sys`,
   `/dev`, `/run`, `/tmp` según §8. Si `scriptlets=skip` (default), no se
   ejecutan; los efectos necesarios los cubren los finalizers.
4. **Verificación post-instalación**: `xpm --root <rootfs> query` (o lectura
   del DB local) para comprobar que cada paquete solicitado está presente y
   construir el `pkglist`; opcional `xpm check` para verificar archivos
   extraídos.
5. Si un paquete tiene `.pacnew` por conflicto con el overlay previo, la
   segunda pasada de overlay (§6.6) y la limpieza eliminan los `.pacnew` y
   garantizan la versión del perfil.

Nota sobre Kavrion: para builds del sistema instalado (target) `xpm` aplica la
política si `/etc/kavrion/profile` o el paquete `kavrion-kernel-policy` está
presente. En el staging live el perfil puede definir `XPM_KAVRION=0` o la
política puede bloquear `linux` (necesario para el live Arch); el perfil live
debe declarar el entorno adecuado. `mkxiso` no debe exportar `XPM_KAVRION=1`
implícitamente; pasará `XPM_KAVRION=0` para el live Arch salvo que el perfil
declare `live_kernel_package=kavrion-kernel` con `--kavrion-live` (adaptador
experimental UEFI-only).

---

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

#### 8.1 `archiso-mkinitcpio` (default actual)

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

#### 8.4 Modo `kavrion`: adaptador experimental y próximo hito

- `--kavrion-live` es un adaptador experimental UEFI-only: valida y coloca el
  KBI/EFI Kavrion (`kernel.efi`) y su `initramfs.cpio` en el medio y añade una
  entrada de arranque UEFI (GRUB/systemd-boot). `--live-kernel kavrion` y
  `live_kernel_package=kavrion-kernel` requieren `--kavrion-live` y se rechazan
  sin él (validación explícita).
- El live Kavrion completo es el próximo hito y requiere soporte en el kernel
  de ISO9660/SquashFS/loop, un initramfs live que entienda
  `archisobasedir`/`archisosearchuuid`/overlay y soporte KBI UEFI; hasta
  entonces el live usa el kernel Arch `linux` + `mkinitcpio-archiso` oculto con
  `quiet`. El target instalado sigue siendo responsabilidad del instalador (KBI
  + initramfs oficial), no del initramfs live de la ISO.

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

---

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

El perfil decide; para un live Arch mínimo con instalador de X (Kavrion):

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

---

## 9. Reproducibilidad, firmas y artefactos

- `SOURCE_DATE_EPOCH` se exporta y se usa para:
  - `build_date` y `iso_uuid` (`%F-%H-%M-%S-00` UTC);
  - `clock-epoch` y `version`/etiquetas del perfil;
  - `hash_seed` ext4 (`uuidgen --sha1 --namespace ... --name "$epoch ext4 hash seed"`);
  - `mksquashfs -mkfs-time`/`-inode-time` (fallback `-repro-time` o `-repro`),
    `mkfs.fat --invariant` (si se habilita), y variables de entorno de
    xorriso/GRUB cuando aplique.
- Ordenación determinista de listas de paquetes/archivos y de argumentos;
  `LC_ALL=C.UTF-8`, `umask 0022`.
- `mksquashfs`: usar `-all-root`, `-noappend`, compresión y opciones del perfil;
  evitar incluir `work_dir`/`out_dir`/rutas del host; limpiar mtimes
  inconsistentes o fijar `-mkfs-time`/`-inode-time` (fallback `-repro-time`).
- `efiboot.img`: usar `mkfs.fat --invariant` y `-i <hex-volid>` derivado del
  epoch si se busca hash repetible; documentar que esto difiere de archiso 92
  (que no lo hace) y validar que el firmware arranca.
- GRUB standalone: `grub-mkstandalone` puede incluir timestamps en el PE;
  no garantizado bit-a-bit; validar con build doble y documentar como
  reproducibilidad "de contenido" si el PE difiere. No usar `--disable-shim-lock`
  sin decisión explícita: el perfil UEFI GRUB lo requiere para permitir firma
  posterior (comportamiento archiso 92).
- Firmas:
  - `-g <key>`: exportar clave pública a `work/pubkey.gpg` para initramfs si
    se usa GPG; firmar `airootfs.sfs`/`.erofs` con `gpg --batch --no-armor
    --no-include-key-block --detach-sign` a `<imagen>.sig`; opcional firmar la
    ISO completa a `<iso>.sig` (extensión documentada).
  - `-c cert key [ca]`: CMS sobre rootfs (`<imagen>.cms.sig`) y artefactos
    netboot (`.ipxe.sig`) según archiso; para initramfs live, pasar
    certificados al hook archiso solo si se implementa la misma vía
    (`ARCHISO_TLS_FD`/`ARCHISO_TLSCA_FD`) o documentar que no aplica en el
    MVP.
  - `sha256` de ISO y `sha512` del rootfs siempre se generan; los `.sig` son
    opcionales y no bloquean el MVP.
- Artefacto de build `build-info.json` (sin secretos): epoch, uuid, versión
  mkxiso, perfil (hash de archivos), versiones de herramientas, lista de
  paquetes, tamaño de imágenes, modo root, bootmodes.

---

## 10. Seguridad y manejo de errores

- **Perfil como código**: `profiledef.sh` se ejecuta en un proceso Bash
  controlado. Riesgo: un perfil malicioso ejecuta código en el build host.
  Mitigaciones: el perfil es entrada de confianza del usuario; documentar; no
  ejecutar como root si se puede evitar; usar `root_strategy=fakeroot` por
  defecto; validar variables y rutas; nunca pasar secretos en el entorno del
  perfil.
- **Path traversal/symlinks**: toda ruta de `file_permissions`, `airootfs`,
  `target_image`, `cleanup_extra` y `local_repo_paths` se normaliza con
  `realpath` y debe quedar dentro del rootfs/work permitido; rechazar `..`,
  symlinks que escapan y rutas absolutas no declaradas.
- **Keyring**: solo claves públicas/ownertrust; nunca importar claves privadas
  del host; directorio `0700`; no registrar material de clave en logs.
- **Secretos**: no aceptar contraseñas/credenciales en perfil/CLI; no
  incluirlas en `build-info.json`; los instaladores de target gestionan sus
  propias credenciales fuera de `mkxiso`.
- **Paquetes**: `xpm` verifica firmas/SHA según config; `mkxiso` no debe
  degradar `required` a `never` silenciosamente. Si un repo local no está
  firmado, el perfil debe declarar `sig_level="never"` explícitamente y
  `mkxiso` lo registra como warning.
- **Montajes y chroot**: solo en `root`; validar `rootfs` no vacío y no `/`;
  desmontar en trap; comprobar que ningún proceso quede vivo (`fuser`/`lsof`
  opcional) antes de borrar.
- **Errores**: mensajes accionables con etapa, comando fallido (sin secretos),
  ruta de log; no continuar tras fallo de paquete, initramfs o xorriso.
- **Limpieza**: no borrar rutas del usuario; `-r` solo sobre `work_dir`
  resuelto y con guardas (`work_dir` no `/`, no `$HOME`, no workspace root).

---

## 11. Plan de pruebas y validación

### 11.1 Validación estática (sin QEMU)

- `bash -n` y `shellcheck` de scripts (si existen).
- `mkxiso --check`/`--dry-run` sobre perfiles: valida campos, archivos,
  herramientas, bootmodes, initramfs config.
- Post-build sobre artefactos:
  - `file`/`blkid` de la ISO; tamaño y `sha256sum -c`.
  - `xorriso -indev ISO -report_el_torito plain`: catálogo El Torito, entradas
    BIOS/UEFI, partición adjunta.
  - `isoinfo`/`xorriso -osirrox` o `bsdtar -tf` para listar árbol ISO:
    presencia de `<install_dir>/{version,grubenv,pkglist.<arch>.txt}`,
    `<install_dir>/<arch>/{airootfs.sfs|airootfs.erofs,airootfs.sha512}`,
    `<install_dir>/boot/<arch>/{vmlinuz-*,initramfs-*.img}`,
    `/boot/<uuid>.uuid`, `/boot/grub/grub.cfg`, `/boot/grub/grubenv`,
    `/boot/syslinux/syslinux.cfg`, `/EFI/BOOT/BOOTX64.EFI`,
    `/loader/loader.conf` y entradas, según bootmodes.
  - Validar `efiboot.img` con `mdir -i` y verificar archivos requeridos
    (GRUB: `EFI/BOOT/BOOTX64.EFI`; systemd-boot: kernel/initramfs/entries).
  - `unsquashfs -ll`/`unsquashfs` del rootfs: comprobar `/usr/bin/xinstall`
    (o helper del perfil), `/etc/xpm.conf`, `/etc/xpm/gnupg`, `/etc/os-release`
    con `IMAGE_ID`/`IMAGE_VERSION`, `/etc/machine-id`=`uninitialized`,
    `/usr/lib/clock-epoch` epoch, `/version`, ausencia de `/boot/*`, ausencia
    de `.pacnew`/`.pacsave`, presencia de `initramfs` generado y hooks.
  - `airootfs.sha512` coincide con el hash real de la imagen; `pkglist`
    contiene los paquetes exigidos (kernel, xpm, instalador).

### 11.2 Pruebas de arranque en QEMU

Host verificado: `qemu-system-x86_64`, `qemu-img`, `/dev/kvm` accesible,
OVMF en `/usr/share/edk2/x64/OVMF_CODE.4m.fd`/`OVMF_VARS.4m.fd`.

Matriz mínima:

| Test | Firmware | Medio | Objetivo |
|---|---|---|---|
| UEFI GRUB | OVMF 4m (pflash code+vars) | ISO cdrom | Menú GRUB aparece; entrada live arranca; `archisosearchuuid` encuentra medio |
| UEFI systemd-boot (si se implementa) | OVMF 4m | ISO cdrom | Carga kernel/initramfs desde ESP; live arranca |
| BIOS syslinux | SeaBIOS (`-machine q35`, sin pflash) | ISO cdrom | Menú isolinux; live arranca |
| Arranque directo kernel/initramfs | OVMF o SeaBIOS | ISO + `-kernel/-initrd` extraídos con xorriso | Aísla fallos del initramfs del bootloader; útil para CI rootless |
| Live shell | UEFI/BIOS | ISO | Serial `console=ttyS0`; login root (perfil autologin), prompt; comprobar `findmnt /run/archiso/bootmnt`, `xpm --version`, `xinstall --help`/`x --help`, `/run/archiso/cowspace` si hay escritura |
| Autoinstall | UEFI (Kavrion target es UEFI-only) | ISO + disco `cidata` + disco destino qcow2 | Cmdline `kavrion.auto=1`/`xauto=1`; `autoinstall.sh` lee JSON; instalación completa; `KAVRION_INSTALL_DONE`; poweroff opcional |
| Instalación → reinicio target | UEFI/OVMF | Disco qcow2 instalado sin ISO | `systemd-boot` + KBI `kavrion-*.efi` + initramfs oficial + raíz ext4; `Multi-User System` y login por serial; verificar `kavrion-kernel`/KBI |
| Instalación Arch/offline (si aplica) | UEFI/BIOS | ISO + repo offline | Verifica el live Arch y el instalador con xpm; útil para aislar fallos de target |

Detalles de harness:

- Crear disco destino con `qemu-img create -f qcow2 disk.qcow2 20G/40G`.
- Copiar `OVMF_VARS.4m.fd` a un archivo de estado por test; no reutilizar
  vars entre tests.
- Serial a archivo (`-serial file:...`) o socket Unix (patrón
  `equislinux/x/tests/e2e-autoinstall.py`) para automatizar expectativas sin
  display. Añadir `console=ttyS0`, `console=ttyS0,115200` según perfil.
- Seed `cidata`: `qemu-img create -f raw cidata.img 64M; mkfs.vfat -n cidata
  cidata.img; mcopy -i cidata.img x-install.json ::x-install.json` (y
  `x-install.env` opcional); adjuntar como disco virtio.
- Para red en QEMU: `-nic user,model=virtio-net-pci` (slirp) para instalaciones
  online; `-nic none` para offline. Verificar `ping`/DNS solo si el test lo
  requiere.
- Para bootloader pero sin interacción de teclado: usar VNC/serial si el
  bootloader está configurado con serial (syslinux `SERIAL`/GRUB serial);
  alternativa robusta: arrancar `-kernel/-initrd` extraídos con
  `xorriso -osirrox` y `-append "archisobasedir=... archisosearchuuid=..."` y
  validar por separado el bootloader con un test de presencia/menú (VNC o
  `sendkey` por monitor HMP).
- Timeouts razonables para KVM (por ejemplo 180–300 s para live y 300–600 s
  para instalación según red) con posibilidad de `--keep` para depurar.
- `no reboot` para evitar que QEMU reinicie en bucles; comprobar el log de
  consola y el código de salida.

### 11.3 Medición de tamaño y rendimiento

- Registrar `stat -c %s` de la ISO, rootfs image, `efiboot.img`, target image
  y duración por etapa en `build-info.json`/log.
- Umbrales orientativos (no bloqueantes en MVP): live mínimo Arch+Kavrion sin
  escritorio < 1.5 GiB; ISO con escritorio/prebuilt tipo `x-full` ~4–5 GiB
  (referencia medida: `x-full` 4.17 GB con target Hyprland + NVIDIA);
  comprobar que `airootfs.sfs` no incluye `work_dir`, cachés ni logs.
- Test de arranque con presupuesto de tiempo (opcional) para evitar
  regresiones de initramfs/servicios; el harness `x-full` usa 90 s para
  instalación offline en KVM, como cota superior de referencia.

### 11.4 Scripts de smoke propuestos (contratos)

- `tests/validate-static.sh <iso>`: ejecuta las comprobaciones de §11.1 y sale
  0/1 con diagnóstico.
- `tests/boot-live.sh --iso <iso> --mode uefi|bios --timeout <s>`: arranca
  ISO, espera login/prompt y ejecuta comandos de verificación, guarda log.
- `tests/e2e-autoinstall.sh --iso <iso> --mode uefi --profile core`: crea
  discos, arranca con `kavrion.auto=1`, espera fin de instalación, apaga,
  arranca disco instalado y verifica `Multi-User System`/login; opción
  `--offline` usa repo local/Arch offline.
- `tests/measure-size.sh <iso>`: imprime tabla de tamaños y valida presupuesto
  opcional.
- Los tests deben ser ejecutables sin root en el host (QEMU/KVM no requiere
  root si `/dev/kvm` es accesible y las OVMF vars se copian a `tests/.run`).

---

## 12. Compatibilidad, migración y límites

### 12.1 Perfiles: oficiales en `mkxiso` y legado en `repos/kernel-packaging/iso`

Los perfiles oficiales viven en `mkxiso/profile/` (online,
`kavrion_overlay="online"`) y `mkxiso/profile-full/` (full Hyprland), con
branding X + Kavrion, keyring, autoinstalación y shell fallback. El perfil
`repos/kernel-packaging/iso` es legado y se conserva como referencia histórica;
para que fuese construible con `mkxiso` (o archiso) habría que corregir en él
(fuera del alcance de `mkxiso/docs`):

1. Añadir `airootfs/etc/mkinitcpio.conf.d/archiso.conf` con
   `HOOKS=(base udev microcode modconf memdisk archiso archiso_loop_mnt
   archiso_pxe_common archiso_pxe_nbd archiso_pxe_http archiso_pxe_nfs block
   filesystems keyboard)` y compresión; opcionalmente preset `archiso`. En
   mkinitcpio 42 el drop-in `/etc/mkinitcpio.conf.d/archiso.conf` es el punto
   que usa el perfil releng 92 (sin hook `kms`).
2. Añadir `airootfs/etc/passwd` con `root:x:0:0:root:/root:/usr/bin/zsh`,
   `airootfs/etc/shadow` con `root::...`, incluir `zsh` (y opcionalmente
   `grml-zsh-config`) en `packages.x86_64`, y un `.zlogin`/`.bash_profile`
   que lance `xinstall` o `.automated_script.sh` en tty1 (o cambiar `.zlogin`
   por `.bash_profile` si se mantiene bash). Alternativa: usar
   `airootfs/root/.bash_profile` que ejecute `.automated_script.sh` y
   `xinstall` como archiso/releng.
3. Añadir `syslinux/*.cfg` (mínimo `syslinux.cfg`, `archiso_head.cfg`,
   `archiso_sys.cfg`, `archiso_sys-linux.cfg`, `archiso_tail.cfg` y
   `splash.png` si se usa) o retirar `bios.syslinux` de `bootmodes` hasta
   tenerlos.
4. Corregir `ConditionKernelCommandLine` de `kavrion-autoinstall.service` para
   que acepte `kavrion.auto=1` **o** `xauto=1` (dos unidades o lógica sin
   exigir ambas), o usar `x-autoinstall`-style `ConditionPathExists` +
   comprobación dentro del script; validar que el servicio arranca con la
   entrada GRUB actual.
5. Añadir inicialización de keyring en el live: servicio oneshot tipo
   `x-keyring.service`/`x-repo-key` (importar `archlinux.gpg` y
   `/etc/pacman.d/x-repo.pub` en `/etc/xpm/gnupg`, ownertrust) y empaquetar
   `/etc/pacman.d/x-repo.pub`; o al menos asegurar que el instalador pueda
   crear el keyring desde `/usr/share/pacman/keyrings` sin depender de
   `X_KAVRION_INSECURE`. El `xpm.conf` live no debería usar `never` para
   repos Arch si se quiere verificar firmas.
6. Cambiar `packages_file` por `packages` (o mantener el alias si `mkxiso` lo
   soporta; archiso lo ignora).
7. Si se mantiene `uefi.grub`, corregir la ruta del shell en `grub.cfg`
   (`/shellx64.efi` según mkarchiso/archiso) o copiar el shell a la ruta
   esperada por el perfil; no es bloqueante de arranque.
8. Añadir una estrategia de repos Arch offline para tests deterministas
   (`KAVRION_ARCH_REPO_URL`/repo local) o aceptar que el live/instalador
   requieren red.
9. Próximo hito live Kavrion completo: añadir soporte kernel
   ISO9660/SquashFS/loop, initramfs live y KBI UEFI; `--kavrion-live` cubre
   solo el adaptador experimental UEFI-only actual.

### 12.2 Diferencias explícitas respecto a archiso 92

- Backend de paquetes `xpm` en lugar de `pacman`/`pacstrap`; no se ejecuta
  `pacman` ni `pacstrap`.
- `airootfs` se aplica en dos pasadas (pre-paquetes y post-paquetes) para
  garantizar prioridad del perfil frente a `.pacnew` de `xpm`; archiso copia
  solo antes de paquetes.
- Scriptlets/hooks ALPM desactivados por defecto; finalizers explícitos.
- `mksquashfs` usa `-all-root` y opciones de reproducibilidad por defecto;
  `mkfs.fat` puede usar `--invariant`/`-i`.
- `packages_file` se acepta como alias.
- La firma PE (`--secure-boot`, `--sign-pe-*`), el shim (`--shim-efi`) y
  `--disable-shim-lock` están implementados como opciones con claves externas;
  quedan pendientes las claves de producción y la validación en hardware
  Secure Boot real.
- No se implementan en MVP: stubble aarch64, multiarch completa,
  `customize_airootfs.sh` como vía recomendada, `erofs` sin herramienta.

### 12.3 Criterios de aceptación del MVP (resumen)

- `mkxiso -w work -o out <profile>` produce una ISO arrancable en OVMF (UEFI
  GRUB o systemd-boot) y SeaBIOS (syslinux) con el kernel live Arch y rootfs
  squashfs; los perfiles oficiales son `mkxiso/profile` (online) y
  `mkxiso/profile-full` (Hyprland), mientras `repos/kernel-packaging/iso` es
  legado.
- El live monta `/run/archiso/bootmnt` y llega a login root; `xpm`, `xinstall`
  y helpers están presentes.
- Los perfiles oficiales (`mkxiso/profile` y `mkxiso/profile-full`) ejecutan
  autoinstall con `cidata` en QEMU/OVMF y el disco instalado arranca hasta
  `Multi-User System` con `systemd-boot` + KBI Kavrion; el perfil legado
  `repos/kernel-packaging/iso` queda como referencia histórica.
- `mkxiso --dry-run` y `mkxiso --check` detectan perfiles incompletos antes de
  construir (por ejemplo falta `archiso.conf` o `syslinux/`).
- Build repetible con `SOURCE_DATE_EPOCH` fijo (hash estable o diferencias
  documentadas y acotadas), checksums verificados, sin secretos en work/out.
- Funciona en el host sin root al menos hasta donde permitan las etapas
  (con `--root-mode=fakeroot`/`prebuilt` o informando claramente de que se
  requiere root para initramfs/scriptlets).


---

## 13. Estado implementado (2026-12-20)

Esta especificación se mantiene como contrato de diseño; el estado real del
código y de la validación local está documentado en `README.md`. Resumen de
cambios respecto al MVP descrito arriba:

- Modos implementados: `iso`, `netboot`, `bootstrap` y `bootstrap+iso`;
  `--dry-run`/`--plan`, `--check`, `--resume`, `--allow-rootless`,
  `--keep-work`, `--keep-work` y códigos de salida 0/1/2/3.
- Arquitecturas: `x86_64` y `aarch64`; `bios.syslinux` se omite con aviso en
  arquitecturas no x86; GRUB EFI soporta `x86_64-efi`, `i386-efi` y
  `arm64-efi`; systemd-boot soporta `BOOTx64.EFI`, `BOOTIA32.EFI` y
  `BOOTAA64.EFI`.
- Perfil: campos archiso completos (`iso_file`, `packages`/`packages_file`,
  `bootstrap_packages`, `kernel_params_<arch>`, `airootfs_image_*`,
  `bootstrap_tarball_compression`, `file_permissions`, `bootmodes`,
  `buildmodes`), extensiones Kavrion de repos/keyring/initramfs/finalizers/
  overlays/hooks/firmas/Secure Boot/verity/persistencia y validación estricta.
- Rootfs: `xpm` como único backend; `pacman.conf` se convierte a TOML
  (incluidos `Include`), keyring nativo, repos oficiales/ALA/snapshot/offline,
  caché compartida, checkpoints `run-once`, ownership rootless con fakeroot,
  finalizers con alternativa `--root` o chroot en user namespace, overlays
  Kavrion/Hyprland, `pkglist` y SBOM SPDX.
- Imágenes: `squashfs` con `-mkfs-time`/`-inode-time` (fallback `-repro-time`),
  `erofs` con `-T`/`-U`, `ext4+squashfs` con seed determinista;
  SHA-256/SHA-512, GPG/CMS, dm-verity (`*.verity`, `*.roothash`).
- Arranque/ISO: `mkinitcpio-archiso` (validación de hooks), kernel/initramfs
  prebuilt o `none`, KBI/initramfs Kavrion experimental (`--kavrion-live`),
  memtest/microcódigo/shell UEFI, `loopback.cfg`, `grubenv` 1024 bytes,
  `.uuid`, `.disk/info`, ESP FAT `--invariant`, ISO9660/Joliet/RockRidge,
  El Torito BIOS/UEFI, GPT híbrido, fechas fijadas y verificación El Torito.
- Firmas y reproducibilidad: claves externas GPG/CMS/PE (`sbsign`), shim
  opcional, homedir temporal eliminado al finalizar, `SOURCE_DATE_EPOCH`
  aplicado a imagen/FAT/ISO/tar; doble build bit-idéntico verificado.
- Tests: suite local con 785 passed / 0 failed / 0 skipped (`bash
  tests/test.sh`; perfil, config, modos, imágenes, firmas, reproducibilidad,
  resume, rootless, KBI, aarch64, `qemu-harness.sh` y `validate-static.sh`),
  sin CI remota ni root.
- ISO final: `out/kavrion-online/kavrion-2026.12.20-x86_64.iso` (SHA-256
  `82243b58d2250a49b7fc25ee6b1905a849e3af086358465d6a7964bdd640b8a0`,
  `SOURCE_DATE_EPOCH=1797724800`) es reproducible bit a bit y está validado en
  QEMU/OVMF con autoinstalación `core`, E2E interactivo full/Hyprland y
  arranque del sistema instalado.
- Límites vigentes y próximo hito: el live Kavrion completo requiere soporte de
  ISO9660/SquashFS/loop en el kernel, initramfs live y KBI UEFI (`--kavrion-live`
  es un adaptador experimental UEFI-only; el live actual usa el kernel Arch
  `linux` + `mkinitcpio-archiso` oculto con `quiet`); el arranque real de la
  ISO online depende de mirrors/repo con los paquetes del perfil; quedan
  pendientes las claves públicas del repo Kavrion, el release firmado de
  producción y la validación en hardware. `repos/kernel-packaging/iso` es
  legado; los perfiles oficiales son `mkxiso/profile` y `mkxiso/profile-full`.
