# 02 — Contrato de perfil y backend xpm

[← Índice de SPEC](../SPEC.md) · [Anterior: propósito/arquitectura/CLI](01-proposito-arquitectura-cli.md) · [Siguiente: pipeline S0–S12 →](03-pipeline.md)

## 4. Contrato de perfil

### 4.1 Compatibilidad archiso

`mkxiso` acepta los campos de `profiledef.sh` de archiso 92 con la semántica
descrita en [`RESEARCH.md` §1.3–1.6](../research/01-mkarchiso-92.md). Además:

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
| `kavrion_live_kernel`, `kavrion_live_initramfs` | path | vacío | KBI/EFI (`kernel.efi`) e `initramfs.cpio` del live Kavrion (`--kavrion-live`, UEFI-only). |
| `arch_repositories`, `arch_mirror`, `arch_mirrors`, `ala_date` | string/bool/lista | vacío | Repos Arch oficiales, mirror simple/lista y snapshot ALA `YYYY/MM/DD`. |
| `xpm_gpg_dir` | path | `<rootfs>/etc/xpm/gnupg` | Directorio del keyring nativo en el rootfs; también se usa para el keyring de build si se prepara. |
| `keyring_keys` | array de rutas | vacío | Claves públicas ASCII/binary adicionales a importar en el keyring nativo (por ejemplo `x-repo.pub`). Nunca claves privadas. |
| `keyring_packages` | array de paquetes | vacío | Paquetes que aportan `/usr/share/pacman/keyrings/archlinux.gpg` (normalmente `archlinux-keyring`); se importan al keyring nativo si están presentes en el rootfs. |
| `keyring_trust_x` | bool | `0` | Si `1`, marca el fingerprint de la primera clave de `keyring_keys` como trusted (`ownertrust 6`), como `x-repo-key`. |
| `initramfs_mode` | `kavrion|archiso-mkinitcpio|prebuilt|none` | `archiso-mkinitcpio` en la especificación original; `kavrion` en los perfiles oficiales actuales | Estrategia de initramfs live. |
| `live_kernel_package` | string | `linux` | Paquete que aporta el kernel live (debe aportar `/usr/lib/modules/<kver>/vmlinuz` y `pkgbase`); `kavrion-kernel` requiere `--kavrion-live` (UEFI-only, live Kavrion real). |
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
- `live_kernel_package=kavrion-kernel` requiere `--kavrion-live` (ruta UEFI-only
  que añade KBI+initramfs live y entrada de arranque); el live Kavrion completo
  (ISO9660/SquashFS/loop + initramfs live + KBI UEFI) quedó cerrado y validado
  el 2026-12-22 y es la ruta oficial de `mkxiso/profile` y
  `mkxiso/profile-full`.

### 4.3 Perfil mínimo válido

Perfil mínimo del contrato archiso/mkinitcpio inicial (los perfiles oficiales
actuales usan `initramfs_mode="kavrion"`, KBI/initramfs live y no incluyen
`linux`/`mkinitcpio-archiso`; ver [`../../README.md`](../../README.md)):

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
presente. En el staging live con kernel Arch el perfil puede definir
`XPM_KAVRION=0` o la política puede bloquear `linux` (necesario para el live
Arch); con el live Kavrion actual el perfil declara
`live_kernel_package="kavrion-kernel"` e `initramfs_mode="kavrion"`.
`mkxiso` no debe exportar `XPM_KAVRION=1` implícitamente; pasará
`XPM_KAVRION=0` para el staging salvo que el perfil declare
`live_kernel_package=kavrion-kernel` con `--kavrion-live`.
