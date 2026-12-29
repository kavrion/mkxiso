# 05 — Reproducibilidad, seguridad, validación, migración y estado

[← Índice de SPEC](../SPEC.md) · [Anterior: privilegios y dependencias](04-privilegios-dependencias.md) · [Referencia factual: RESEARCH](../RESEARCH.md) · [Planificación: PROJECTION](../PROJECTION.md)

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

### 12.1 Perfiles: oficiales en `mkxiso` y legado en `repos/packaging/iso`

Los perfiles oficiales viven en `mkxiso/profile/` (online,
`kavrion_overlay="online"`) y `mkxiso/profile-full/` (full Hyprland), con
branding X + Kavrion, keyring, autoinstalación y shell fallback. El perfil
`repos/packaging/iso` es legado y se conserva como referencia histórica;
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
9. Live Kavrion completo (cerrado el 2026-12-22): el kernel incorpora
   ISO9660/SquashFS/loop y el medio usa initramfs live + KBI UEFI; los perfiles
   oficiales ya no dependen de `mkinitcpio-archiso` ni de `linux` y este punto
   queda cubierto por `mkxiso/profile` y `mkxiso/profile-full`.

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

### 12.3 Criterios de aceptación del MVP (resumen histórico)

Criterios del MVP inicial con kernel live Arch (histórico); los perfiles
oficiales actuales arrancan el live Kavrion real con `systemd-boot` UEFI y
rootfs squashfs:

- `mkxiso -w work -o out <profile>` produce una ISO arrancable en OVMF (UEFI
  GRUB o systemd-boot) y SeaBIOS (syslinux) con el kernel live Arch y rootfs
  squashfs; los perfiles oficiales son `mkxiso/profile` (online) y
  `mkxiso/profile-full` (Hyprland), mientras `repos/packaging/iso` es
  legado.
- El live monta `/run/archiso/bootmnt` y llega a login root; `xpm`, `xinstall`
  y helpers están presentes.
- Los perfiles oficiales (`mkxiso/profile` y `mkxiso/profile-full`) ejecutan
  autoinstall con `cidata` en QEMU/OVMF y el disco instalado arranca hasta
  `Multi-User System` con `systemd-boot` + KBI Kavrion; el perfil legado
  `repos/packaging/iso` queda como referencia histórica.
- `mkxiso --dry-run` y `mkxiso --check` detectan perfiles incompletos antes de
  construir (por ejemplo falta `archiso.conf` o `syslinux/`).
- Build repetible con `SOURCE_DATE_EPOCH` fijo (hash estable o diferencias
  documentadas y acotadas), checksums verificados, sin secretos en work/out.
- Funciona en el host sin root al menos hasta donde permitan las etapas
  (con `--root-mode=fakeroot`/`prebuilt` o informando claramente de que se
  requiere root para initramfs/scriptlets).


---

## 13. Estado implementado (corte 2026-12-20; actualizado 2026-12-29)

Esta especificación se mantiene como contrato de diseño; el estado real del
código y de la validación local está documentado en
[`../../README.md`](../../README.md). Resumen de cambios respecto al MVP
descrito arriba:

- Modos implementados: `iso`, `netboot`, `bootstrap` y `bootstrap+iso`;
  `--dry-run`/`--plan`, `--check`, `--resume`, `--allow-rootless`,
  `--keep-work` y códigos de salida 0/1/2/3.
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
- Arranque/ISO: `mkinitcpio-archiso` (validación de hooks; modo archiso/legado),
  kernel/initramfs prebuilt o `none`, live Kavrion real con
  `initramfs_mode="kavrion"`, `--kavrion-live`, KBI + initramfs live
  (ISO9660/SquashFS/loop + overlay, systemd-boot UEFI) en los perfiles
  oficiales, memtest/microcódigo/shell UEFI, `loopback.cfg`, `grubenv` 1024
  bytes, `.uuid`, `.disk/info`, ESP FAT `--invariant`, ISO9660/Joliet/RockRidge,
  El Torito BIOS/UEFI, GPT híbrido, fechas fijadas y verificación El Torito.
- Firmas y reproducibilidad: claves externas GPG/CMS/PE (`sbsign`), shim
  opcional, homedir temporal eliminado al finalizar, `SOURCE_DATE_EPOCH`
  aplicado a imagen/FAT/ISO/tar; doble build bit-idéntico verificado.
- Tests: en la oleada 2026-12-29 no se re-ejecutó `mkxiso/tests/test.sh`; la
  última pasada histórica dio 785 passed / 1 failed (caso 629 preexistente) /
  0 skipped. La validación vigente del workspace es 3006 tests con
  fmt/clippy/UEFI OK y `repos/packaging/tests/run.sh` OK. La suite local de
  `mkxiso` cubre perfil, config, modos, imágenes, firmas, reproducibilidad,
  resume, rootless, KBI, aarch64, `qemu-harness.sh` y `validate-static.sh`, sin
  CI remota ni root.
- ISO construida vigente (histórica, 2026-12-25; no re-ejecutada en la oleada
  2026-12-29): `out/kavrion-live-final69/kavrion-2026.12.20-x86_64.iso`
  (871.362.560 bytes, SHA-256
  `bb7c9166efcc76690623df12dda4ddad0a54dc50f8584d3664b7c623cb87e038`,
  `SOURCE_DATE_EPOCH=1797724800`, systemd 263-1), reproducible bit a bit en
  `out/kavrion-live-final70/`, con `libvirt-live-smoke.py --phase all` verde
  (`live`, `auto` core e `installed`) y `ps2-tui-smoke.py` completando el
  configurador. Queda como histórica la validación interactiva full/Hyprland
  con `final65` y la ISO online `out/kavrion-live-final65/`.
- Pendientes y límites vigentes: quedan publicar las claves públicas del repo
  Kavrion y el repositorio `[x]` firmado, el release firmado de producción, la
  validación en hardware físico UEFI/Secure Boot/TPM y repetir el E2E
  interactivo full/Hyprland con el live actual. `repos/packaging/iso` es
  legado; los perfiles oficiales son `mkxiso/profile` y `mkxiso/profile-full`.
