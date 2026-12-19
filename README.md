# mkxiso

Generador de ISO live de Kavrion / X Linux escrito en Bash. Es un prototipo
independiente: no envuelve `mkarchiso` ni llama a `pacman`/`pacstrap`; usa
`xpm` para instalar los paquetes del sistema live y `xpkg` solo para consumir o
construir el repositorio local de Kavrion.

Estado actual: prototipo funcional y validado con tests automáticos. Construye
una ISO híbrida BIOS + UEFI (SYSLINUX + GRUB EFI, y opcionalmente
`uefi.systemd-boot`) con raíz squashfs, initramfs, microcódigo, memtest, shell
UEFI, overlay de perfil, overlay de Kavrion y metadatos archiso-compatibles.

## Estructura

```
mkxiso/
├── mkxiso                     # CLI ejecutable
├── README.md                  # este documento
├── lib/
│   ├── common.sh              # logging, errores, plantillas, rutas
│   ├── cli.sh                 # parseo de opciones y ayuda
│   ├── profile.sh             # carga y validación de profiledef.sh
│   ├── rootfs.sh              # overlay, xpm, Kavrion, limpieza, squashfs
│   ├── boot.sh                # kernel/initramfs, GRUB, SYSLINUX, systemd-boot, ESP
│   └── iso.sh                 # xorriso -as mkisofs
├── profile/
│   ├── profiledef.sh
│   ├── packages.x86_64
│   ├── xpm.conf
│   ├── grub/{grub.cfg,loopback.cfg}
│   ├── syslinux/syslinux.cfg
│   ├── efiboot/loader/{loader.conf,entries/*.conf}
│   └── airootfs/              # hostname, motd, autologin, archiso.conf, shell files
└── tests/
    └── test.sh                # tests unitarios y end-to-end sin root
```

## Requisitos del host

- Bash 5, coreutils, sed, awk, findutils, `realpath`, `sha512sum`.
- `xorriso`, `mksquashfs` (squashfs-tools), `mkfs.fat` (dosfstools), `mmd` y
  `mcopy` (mtools).
- Para `uefi.grub`: `grub-mkstandalone`, módulos en
  `/usr/lib/grub/x86_64-efi` y metadatos SBAT en `/usr/share/grub/sbat.csv`.
  Si existe `/usr/lib/grub/i386-efi` se genera además `BOOTIA32.EFI`.
- Para `bios.syslinux`: `isolinux.bin`, `isohdpfx.bin`, `*.c32`, `memdisk` en
  `/usr/lib/syslinux/bios` del host o en `usr/lib/syslinux/bios` dentro de la
  raíz live (paquete `syslinux`).
- Para `uefi.systemd-boot`: `systemd-bootx64.efi` en la raíz live
  (`usr/lib/systemd/boot/efi`) o en el host.
- `bsdtar` para detectar microcódigo embebido en el initramfs. Si falta, se
  asume que hay que copiar microcódigo externo.
- `xpm` en `PATH` o `XPM_BIN` cuando se instalan paquetes.
- `xpm` y `xpkg` para el overlay de Kavrion: `XPM_BIN`/`XPKG_BIN`, o los
  binarios de `repos/xpm/target/release` y `repos/xpkg/target/release`, o el
  bundle de `cache`.
- `arch-chroot` (o `chroot`) y `mkinitcpio` dentro de la raíz live solo son
  necesarios al ejecutar como root para finalizers/initramfs.

## Uso

```bash
cd /ruta/a/mkxiso

# Construcción normal (perfil incluido, consume el repo Kavrion del workspace
# si existe, instala paquetes con xpm y genera initramfs si se ejecuta root)
./mkxiso -v -w ./work -o ./out profile

# Limpiar el directorio de trabajo al terminar
./mkxiso -r -w ./work -o ./out profile

# Construcción rootless con raíz preconstruida y sin overlay Kavrion
./mkxiso --prebuilt-root /ruta/a/rootfs --no-kavrion -w ./work -o ./out profile

# Construcción rootless con initramfs/kernel preconstruidos para pruebas
./mkxiso --no-kavrion --initramfs ./initramfs-linux.img --kernel ./vmlinuz-linux \
  -C ./xpm-offline.conf -p "bash zsh" -w ./work -o ./out ./mi-perfil

# Consumir un repo Kavrion concreto (solo lectura) o construirlo en el work
./mkxiso --kavrion-repo /ruta/a/kavrion-repo/repo -w ./work -o ./out profile
./mkxiso --build-kavrion -w ./work -o ./out profile
```

La salida es `<out>/<iso_name>-<iso_version>-<arch>.iso` y se imprime su
tamaño en bytes. El directorio de trabajo debe estar vacío (se permite
únicamente un `build_date` previo) para evitar mezclar builds.

### Opciones

| Opción | Descripción |
|---|---|
| `-w <dir>` | Directorio de trabajo (por defecto `./work`). |
| `-o <dir>` | Directorio de salida (por defecto `./out`). |
| `-r` | Elimina el directorio de trabajo al terminar (también en fallo). |
| `-v` | Salida verbose; muestra configuración, comandos y etapa. |
| `-m <modo>` | Modo(s) de build; solo `iso` está implementado. |
| `-C <file>` | Configuración de xpm para la instalación (sustituye `xpm_conf`). |
| `-p <pkgs>` | Paquetes extra separados por espacios o repitiendo la opción. |
| `-L <label>` | Etiqueta de volumen ISO (máximo 32 caracteres imprimibles). |
| `-P <publisher>` | Publisher de la ISO. |
| `-A <application>` | Application ID de la ISO. |
| `-D <dir>` | `install_dir` dentro de la ISO (`[a-z0-9]`, máximo 30). |
| `-h` | Ayuda. |
| `--skip-packages` | No ejecuta la fase de paquetes con xpm. |
| `--prebuilt-root DIR` | Copia una raíz live ya instalada. Alias: `--rootfs-dir`. |
| `--rootfs-dir DIR` | Alias de `--prebuilt-root`. |
| `--initramfs FILE` | Usa un `initramfs-linux.img` preconstruido. |
| `--kernel FILE` | Usa un `vmlinuz-linux` preconstruido. |
| `--no-kavrion` | Omite el repositorio y overlay local de Kavrion. |
| `--kavrion-repo DIR` | Consume un repo local existente (`kavrion.db` y `kavrion.files`). |
| `--build-kavrion` | Ejecuta `tools/build-packages.sh` con salida en el work. |

Variables de entorno relevantes: `SOURCE_DATE_EPOCH`, `XPM_BIN`, `XPKG_BIN`,
`KAVRION_WORKSPACE`, `KAVRION_REPO_OUT`, `KAVRION_REPO_PATH`,
`KAVRION_KERNEL_EFI`, `KAVRION_SKIP_BUILD`, `GRUB_SBAT`,
`XPM_SCRIPTLET_MODE` (`auto`, `skip`, `require`).

## Esquema del perfil

El perfil es compatible con archiso en lo esencial. `profiledef.sh` se carga
con `source` y admite:

| Variable | Uso |
|---|---|
| `iso_name` | Nombre base del archivo ISO. |
| `iso_label` | Volume ID de ISO 9660 (1..32 imprimibles). |
| `iso_publisher` | Publisher de la ISO. |
| `iso_application` | Application ID de la ISO. |
| `iso_version` | Versión; por defecto fecha UTC derivada de `SOURCE_DATE_EPOCH`. |
| `install_dir` | Directorio de instalación dentro de la ISO. |
| `buildmodes` | Solo `('iso')`. |
| `bootmodes` | `bios.syslinux`, `uefi.grub`, `uefi.systemd-boot`; los UEFI son mutuamente excluyentes. |
| `packages_file` / `packages` | Archivo de paquetes o lista inline; por defecto `packages.<arch>` o `packages`. |
| `arch` | Por defecto `uname -m`; el prototipo solo admite `x86_64`. |
| `xpm_conf` | Configuración de xpm de build; por defecto `xpm.conf`. |
| `airootfs_image_type` | Solo `squashfs`. |
| `airootfs_image_tool_options` | Array de opciones para `mksquashfs`. |
| `bootstrap_tarball_compression` | Se lee por compatibilidad; no se usa en modo `iso`. |
| `file_permissions` | Mapa `["/ruta"]="uid:gid:modo"`; barra final = recursivo. |
| `kernel_params_<arch>` | Parámetros sustituidos en `%KERNEL_PARAMS%`. |
| `kavrion_overlay` | `yes` (por defecto) o `no`. |

El perfil incluido en `profile/` está derivado del perfil de
`repos/kernel-packaging/iso` con estos ajustes:

- `xpm.conf` sustituye a `pacman.conf` como configuración de build.
- `packages.x86_64` añade `mkinitcpio`, `zsh` y los paquetes base del live.
- `grub/grub.cfg` corrige la búsqueda por `%ARCHISO_SEARCH_FILENAME%`, añade
  microcódigo condicional, `%KERNEL_PARAMS%` y rutas UEFI de memtest/shell.
- `grub/loopback.cfg`, `syslinux/syslinux.cfg` y `efiboot/loader/*` permiten
  los tres bootmodes.
- `airootfs/etc/mkinitcpio.conf.d/archiso.conf` configura los hooks archiso.
- `airootfs/root/` incluye `.automated_script.sh`, `.zlogin`, `.bash_profile`,
  `.bashrc` y `.zshrc`.
- `airootfs/etc/` incluye hostname, motd y autologin de `tty1`/`ttyS0`.
- `file_permissions` fija shadow, `/root`, scripts y symlinks de `x`/`xinstall`.

## Etapas del pipeline

1. **Validación**: opciones CLI, perfil, archivos de bootmodes, paquetes,
   configuración xpm, herramientas del host y privilegios requeridos. Los
   errores indican la causa y terminan con código distinto de cero.
2. **Work dir y fechas**: resuelve `SOURCE_DATE_EPOCH` (entorno, `build_date`
   o ahora), lo exporta, escribe `work/build_date`, calcula `ISO_UUID` UTC y
   `SEARCH_FILENAME=/boot/<uuid>.uuid`. `TZ=UTC` y `LC_ALL=C.UTF-8`.
3. **Raíz live**:
   - `--prebuilt-root` copia la raíz indicada conservando modos y symlinks.
   - Si no, se copia `profile/airootfs` con `--no-preserve=ownership,mode`
     (normalización rootless de modos) y se instalan paquetes con xpm.
4. **Paquetes con xpm**:
   - Genera `work/xpm.conf` desde `xpm_conf` sustituyendo `root_dir`,
     `db_path`, `cache_dir`, `log_file`, `shell_integration=false`,
     `alpm_hooks=false`, `color=false`, `architecture=x86_64`; añade el repo
     `kavrion` si se preparó.
   - `xpm sync`.
   - Fase bootstrap: `xpm install filesystem bash` con `--noscriptlet
     --no-alpm-hooks --needed`.
   - Fase principal: `xpm install` de la lista del perfil más `-p`, con
     `--no-alpm-hooks --needed`; los scriptlets se ejecutan como root en modo
     `auto` y se omiten en rootless.
   - Como root ejecuta finalizers en chroot (`update-ca-trust`, `ldconfig`,
     `systemd-sysusers`, `systemd-tmpfiles --create`). En rootless se avisa y
     se omiten.
5. **Overlay Kavrion** (si está activo):
   - Busca repo en `--kavrion-repo`, `KAVRION_REPO_OUT`, o
     `cache/kavrion-repo/repo` del workspace (solo lectura), o lo construye con
     `tools/build-packages.sh` en `work/kavrion-repo` con `--build-kavrion`.
   - Copia `xpm` y `xpkg` a `/usr/bin`, `scripts/` e `installer/` a
     `/usr/share/kavrion`, crea symlinks `/usr/bin/x` y `/usr/bin/xinstall`,
     copia el repo a `/root/kavrion/repo`, escribe `/etc/xpm.conf` live, instala
     `kavrion-autoinstall.service` y enlaza `kavrion-autoinstall.service` y
     `NetworkManager.service` en `multi-user.target.wants`.
6. **Usuarios y permisos**: aplica `/etc/skel` a usuarios con UID 1000..59999
   (home seguro, modo 0750, chown solo como root) y aplica `file_permissions`.
   En rootless los `chmod` se aplican; los `chown` se omiten y la imagen usa
   `mksquashfs -all-root`.
7. **Initramfs y limpieza**:
   - Usa `/boot/vmlinuz-linux` e `/boot/initramfs-linux.img` de la raíz, o
     `--kernel`/`--initramfs`. Como root puede ejecutar `mkinitcpio -P` en
     chroot si falta el initramfs. En rootless es obligatorio aportar
     initramfs (o una raíz preconstruida con `/boot`).
   - Copia `/boot` fuera de la raíz antes de limpiar.
   - Limpia caches xpm/pacman, logs, tmp, archivos `*.pacnew/*.pacsave`, deja
     `/etc/machine-id` como `uninitialized`, escribe `/version`, añade
     `IMAGE_ID`/`IMAGE_VERSION` a `os-release`, toca `usr/lib/clock-epoch`,
     genera `pkglist.<arch>.txt` con `xpm query` si existe base local xpm.
8. **Squashfs**: `mksquashfs` con `airootfs_image_tool_options`, timestamp
   explícito `-mkfs-time` (si la versión lo soporta, sin duplicar
   `SOURCE_DATE_EPOCH`), `-all-root` en rootless, y `airootfs.sha512`.
9. **Payload de arranque**:
   - Copia kernel/initramfs, microcódigo externo si el initramfs no lo embebe,
     memtest, shell UEFI y licencias.
   - Sustituye `%INSTALL_DIR%`, `%ARCH%`, `%ARCHISO_LABEL%`, `%ARCHISO_UUID%`,
     `%KERNEL_PARAMS%` y `%ARCHISO_SEARCH_FILENAME%`.
   - UEFI GRUB: `grub-mkstandalone` con módulos, `--sbat`,
     `--disable-shim-lock`, configuración embebida de búsqueda del volumen y
     `BOOTx64.EFI` (+ `BOOTIA32.EFI` si hay `i386-efi`).
   - UEFI systemd-boot: renderiza `loader.conf`/entradas, copia
     `systemd-bootx64.efi` y kernel/initramfs al ESP.
   - BIOS SYSLINUX: renderiza `syslinux.cfg` y copia binarios `.c32`,
     `isolinux.bin`, `isohdpfx.bin`, `memdisk` y `lpxelinux.0`.
   - ESP FAT con `mkfs.fat` (etiqueta `ARCHISO_EFI`, FAT32 si >= 36 MiB) y
     `mcopy -s`.
   - `grubenv` completo, `grubenv` limitado en `<install_dir>`, y
     `/boot/<uuid>.uuid`.
10. **ISO**: `xorriso -no_rc -as mkisofs` con ISO9660 nivel 3, Joliet,
    RockRidge, metadatos de volumen, El Torito BIOS/UEFI, partición EFI
    adjunta, GPT (`-appended_part_as_gpt` o `-isohybrid-gpt-basdat`), `-no-pad`
    si la raíz supera 900 MiB y `SOURCE_DATE_EPOCH` exportado. Salida temporal
    y `mv` final; el trap elimina temporales y el work según `-r`.

## Rootless frente a root

| Capacidad | Rootless | Root |
|---|---|---|
| Instalar paquetes con xpm en la raíz | Sí | Sí |
| Scriptlets `.INSTALL` de paquetes | Se omiten | Se ejecutan (`auto`) |
| Finalizers (`ca-trust`, `ldconfig`, `sysusers`, `tmpfiles`) | Se omiten con aviso | Chroot con `arch-chroot`/`chroot` |
| Generar initramfs con `mkinitcpio -P` | No; usar `--initramfs` o raíz preconstruida | Sí |
| `chown` de `file_permissions` | Se omite; squashfs con `-all-root` | Se aplica |
| `chmod` de `file_permissions` | Sí | Sí |
| Montaje de `/proc`, `/sys`, `/dev` en la raíz | No hace falta | Lo gestiona `arch-chroot` |

No se invoca `fakeroot`: el pipeline es compatible con ejecución sin
privilegios usando `cp --no-preserve=ownership,mode` y `mksquashfs -all-root`.
Una futura integración con fakeroot o uid/gid mapping permitiría conservar
propietarios no root declarados en `file_permissions` en builds rootless.

## Limitaciones conocidas

- Solo `arch=x86_64`, `buildmodes=('iso')` y `airootfs_image_type=squashfs`.
  No hay `netboot`, `bootstrap`, `erofs` ni `ext4+squashfs`.
- El kernel live es el paquete Arch `linux` con initramfs generado por
  `mkinitcpio` + `mkinitcpio-archiso`. El kernel Kavrion (KBI/UKI) no se usa
  como kernel del medio live; el sistema instalado sí arranca `kavrion-kernel`.
- En rootless no se ejecutan scriptlets, hooks ALPM ni finalizers de chroot, y
  no se puede generar el initramfs Arch con `mkinitcpio`; hace falta aportar
  `--initramfs`/`--prebuilt-root`.
- La configuración de ejemplo `profile/xpm.conf` y el `/etc/xpm.conf` live usan
  `sig_level = "never"`/`database_sig_level = "never"` para funcionar sin
  keyring de root en el prototipo. Para producción hay que configurar keyring y
  firma en el perfil.
- Rootless no conserva uid/gid distintos de root en `file_permissions` y los
  symlinks no reciben `chmod` real (no-op en Linux).
- El overlay Kavrion requiere un repo local existente
  (`cache/kavrion-repo/repo`, `--kavrion-repo`) o `--build-kavrion`, que a su
  vez necesita los artefactos del kernel y los binarios `xpm`/`xpkg`. Si no se
  encuentra, el build falla con error; usar `--no-kavrion` para omitirlo.
- `--build-kavrion` usa `KAVRION_SKIP_BUILD=1` por defecto y escribe el repo en
  el work directory; con `-r` se elimina al terminar. Para conservarlo, usar
  `--kavrion-repo` o `KAVRION_REPO_OUT`.
- El directorio de trabajo no se reanuda: debe estar vacío salvo `build_date`.
  Un fallo conserva el work para depuración salvo que se pase `-r`.
- `systemd-boot` y `syslinux` recurren a binarios del host con aviso si no
  están en la raíz live. `grub-mkstandalone` puede avisar de diferencia de
  nivel SBAT global entre el binario y `sbat.csv` del host.
- No hay firma de ISO/rootfs, Secure Boot propio, cloud-init ni pruebas de
  arranque en QEMU/OVMF dentro de esta suite.
- La reproducibilidad es experimental: `SOURCE_DATE_EPOCH` se respeta en
  mksquashfs/xorriso y fechas generadas, pero no se ha demostrado una ISO
  bit-a-bit idéntica entre hosts/versiones de herramientas.
- La limpieza conserva `/var/lib/xpm/local` (necesaria para el live/instalador)
  y puede conservar el journal de transacciones de xpm; elimina la caché de
  sync y la caché de paquetes.

## Tests

```bash
cd /ruta/a/mkxiso
./tests/test.sh
```

`tests/test.sh` se ejecuta como usuario normal, usa un directorio temporal y no
modifica `repos/`, `cache/`, `.local/` ni `packaging-normal/`. Cubre:

- `bash -n` de todos los scripts.
- CLI: ayuda, opciones desconocidas, perfil ausente y modo de build inválido.
- Carga de perfil, lista de paquetes, deduplicación y `-p`.
- Sustitución de plantillas, incluidos caracteres especiales de `sed`.
- Validación de rutas y rechazo de perfiles inválidos (install_dir, bootmode,
  tipo de imagen, `grub.cfg` ausente, `file_permissions` inseguro, label largo,
  xpm config ausente).
- End-to-end con raíz sintética preconstruida y los bootmodes BIOS + GRUB EFI:
  ISO, árbol ISO, ESP FAT, squashfs + sha512, plantillas renderizadas,
  `machine-id`, `os-release`, `version`, `grubenv`, archivo `.uuid`, permisos,
  volumen y El Torito.
- End-to-end del overlay Kavrion usando el repo del workspace (si existe),
  verificando binarios, symlinks, scripts, instalador, `/etc/xpm.conf`,
  servicio y NetworkManager.
- End-to-end de instalación real con xpm contra `cache/offline-repo` (si
  existe), verificando bootstrap, paquetes instalados, pkglist y limpieza de
  cachés.
- End-to-end de `uefi.systemd-boot`.
- End-to-end de `-r` eliminando el work directory.

Resultado actual en este host: 87 tests, 0 fallos, 0 omitidos.

No validado por la suite:

- Arranque real de la ISO en QEMU/OVMF o BIOS.
- Instalación completa con los 50 paquetes del perfil incluido usando mirrors
  online (el repo offline del workspace no contiene `linux`,
  `mkinitcpio-archiso`, `grub`, `syslinux` ni los demás paquetes del live).
- Generación de initramfs real con `mkinitcpio-archiso` y finalizers de chroot
  como root.
- Firma, Secure Boot, TPM y arranque del sistema instalado.

## Próximos pasos

1. Probar el perfil incluido con mirrors Arch online y root en un host limpio;
   generar initramfs real y arrancar la ISO en QEMU/OVMF y BIOS.
2. Añadir un modo de test/dry-run que valide el plan sin construir y ampliar
   la suite con comprobación de arranque (QEMU + expect/serial).
3. Integrar fakeroot o user namespaces para conservar uid/gid no root en
   builds rootless y ejecutar finalizers/`mkinitcpio` sin root real.
4. Soporte de repos offline/ALA, caché de paquetes compartida y firma de
   paquetes/base de datos configurable por perfil.
5. Evaluar `erofs`, `netboot` y UKI/kernel Kavrion como kernel live.
6. Firmas de ISO/rootfs, Secure Boot y verificación de reproducibilidad
   bit-a-bit con `SOURCE_DATE_EPOCH` fijado.
