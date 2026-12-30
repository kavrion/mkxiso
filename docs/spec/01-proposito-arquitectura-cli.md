# 01 — Propósito, arquitectura e interfaz CLI

[← Índice de SPEC](../SPEC.md) · [Siguiente: perfil y xpm →](02-perfil-xpm.md)

> Nota de estado (2026-12-30): este documento conserva el contrato de diseño
> original del MVP; el live Kavrion real (ISO9660/SquashFS/loop + initramfs
> live + KBI UEFI) se incorporó y validó el 2026-12-22. El estado vigente y la
> validación local están en [`../../README.md`](../../README.md).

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
  `mkxiso/profile` y `mkxiso/profile-full`; `repos/packaging/iso`
  legado).
- Aceptar las opciones CLI y los campos de perfil de archiso donde tenga
  sentido, con extensiones explícitas para Kavrion/`xpm`/imagen offline.
- Construir ISO con:
  - kernel live Arch (`linux`) + initramfs generado con `mkinitcpio` y hooks
    `mkinitcpio-archiso` en el MVP inicial; desde 2026-12-22 los perfiles
    oficiales usan el live Kavrion real (`initramfs_mode="kavrion"`,
    `live_kernel_package="kavrion-kernel"`, KBI/initramfs live y UEFI-only);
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

### 1.3 No-objetivos del MVP (corte inicial)

- No construir paquetes (`xpkg`/`makepkg`/`tools/build-packages.sh` son
  responsabilidad de otros flujos). `mkxiso` consume repositorios ya
  construidos o repositorios remotos configurados.
- (Histórico del MVP inicial) No implementar un live con kernel Kavrion hasta
  que el kernel tenga squashfs/ISO9660/loop y un initramfs live; esa etapa
  quedó cerrada el 2026-12-22 y el live Kavrion real es la ruta oficial de los
  perfiles `profile/` y `profile-full/`.
- No gestionar claves de producción ni validar Secure Boot en hardware real;
  la firma PE/shim se hace con claves externas y el perfil/CLI aportan
  ganchos (`--disable-shim-lock`, `--sbat`, `--secure-boot`, `--sign-pe-*`,
  `--shim-efi`, checksums/firmas opcionales).
- No reemplazar el instalador (`xinstall`/`xfull-install`) ni el formato de
  sistema objetivo.
- No soportar otras arquitecturas que no sean nativas en el MVP inicial
  (después se añadió `aarch64`; el diseño mantiene los nombres de arquitectura
  de archiso para no bloquearlo).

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
| `--initramfs-mode` | `auto` (default), `kavrion`, `archiso-mkinitcpio`, `prebuilt`, `none` | estrategia de initramfs live (`kavrion` es la usada por los perfiles oficiales) |
| `--live-kernel` | `arch` o `kavrion` (perfil por defecto; UEFI-only) | proveedor del kernel live (`kavrion` requiere `--kavrion-live`) |
| `--kavrion-live` | | ruta de producción UEFI-only que añade KBI/initramfs live y la entrada `X (Kavrion) live`; `--kavrion-kernel-efi` y `--kavrion-initramfs` aportan assets |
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
`KAVRION_ONLINE_INITRAMFS`/`KAVRION_INITRAMFS`, `KAVRION_ONLINE_VERSION`,
`GRUB_SBAT`, `GRUB_LIB_DIR`.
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
