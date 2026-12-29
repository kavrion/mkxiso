# mkxiso — Proyección de esfuerzo, fases y riesgos

Fecha de corte: 2026-12-16.

Nota: documento histórico de planificación (corte 2026-12-16); el estado
vigente y la validación actual están en [`../README.md`](../README.md) y
[`SPEC.md`](SPEC.md) §13 (en [`spec/05-repro-seguridad-validacion-migracion-estado.md`](spec/05-repro-seguridad-validacion-migracion-estado.md)).

Este documento planifica la implementación de `mkxiso` a partir de la
especificación (`SPEC.md`) y de los hechos verificados (`RESEARCH.md`). No
incluye código; el objetivo es acotar alcance, dependencias, riesgos y el MVP
recomendado.

Leyenda de esfuerzo:

- **S** (small): 0.5–1 día de trabajo efectivo.
- **M** (medium): 2–4 días.
- **L** (large): 5–10 días.

Los rangos asumen un desarrollador familiarizado con Arch/xpm y con acceso a
un host de pruebas con QEMU/KVM; si el host carece de root/chroot utilizable,
las tareas que dependen de initramfs/scriptlets pueden alargarse o requerir
un entorno adicional.

---

## 1. Resumen ejecutivo

### 1.1 Recomendación de MVP

Construir **primero un MVP de ISO con kernel live Arch (`linux`)** y backend
`xpm` sobre `xpm`/`xpkg` ya existentes en el workspace, con:

- perfiles compatibles archiso (con extensión `xpm.conf`/repos locales),
- rootfs `squashfs`,
- bootmodes `uefi.grub` y `bios.syslinux` (los que usan los perfiles actuales
  de `equislinux/x` y `repos/packaging/iso`),
- estrategia de initramfs `archiso-mkinitcpio` con `mkinitcpio-archiso` (root o
  chroot funcional) y vía de escape `prebuilt`,
- limpieza/metadata/checksums reproducibles,
- validación estática + smoke QEMU/OVMF/SeaBIOS,
- corrección de los gaps del perfil `repos/packaging/iso` como prerrequisito
  paralelo (fuera de `mkxiso/docs`).

Dejar para fases posteriores: `uefi.systemd-boot` (M), bootstrap/netboot (M
cada uno), firmas GPG/CMS (M), `erofs`/`ext4+squashfs` (M), imagen objetivo
offline prebuilt como modo de primera clase (S–M, aunque el perfil puede
transportarla con `airootfs`/`target_image` desde el MVP) y live con kernel
Kavrion (L, bloqueado por trabajo de kernel/initramfs).

### 1.2 Estimación total

| Alcance | Esfuerzo estimado |
|---|---|
| MVP (ISO Arch live + xpm + squashfs + grub/syslinux + tests básicos + checksums) | **10–16 días** (~2–3 semanas) |
| MVP + `uefi.systemd-boot` + `prebuilt` initramfs + reproducibilidad fuerte + perfil corregido y e2e autoinstall | **15–22 días** (~3–4.5 semanas) |
| Completo con netboot, bootstrap, firmas GPG/CMS, `ext4+squashfs`/`erofs`, hardening/CI | **25–38 días** (~5–7.5 semanas) |
| Live con kernel Kavrion (squashfs/ISO9660/loop/initramfs live) | **L adicional, 10–25+ días entre kernel y mkxiso** (fuera del MVP, dependiente de otros repos) |

Nota: el rango del MVP es mayor que un script simple porque las mayores
incertidumbres son la generación del initramfs en rootless/chroot y la
validación real de arranque en UEFI/BIOS, no el ensamblado xorriso.

---

## 2. Supuestos y dependencias

### 2.1 Activos existentes que se reutilizan

- `xpm 0.1.1` y `xpkg 0.1.0` compilados en `repos/{xpm,xpkg}/target/release/`.
- `repos/packaging/tools/build-packages.sh` produce el repo local
  `kavrion.db`/`kavrion.files` con `kavrion-kernel`, política, scripts y
  herramientas; `mkxiso` no lo reimplementa, solo consume `local_repo_paths`.
- `repos/packaging/installer/` (`xinstall`, `install.sh`,
  `autoinstall.sh`) y `scripts/` (`x setup`, `x kernel sync`).
- `repos/packaging/iso/` como perfil inicial, una vez corregidos sus
  gaps.
- `equislinux/x/airootfs/etc/mkinitcpio.conf.d/archiso.conf`, configs
  grub/syslinux, keyring service y `grub/loopback.cfg` como referencias
  directamente adaptables.
- `equislinux/x-full` como referencia de imagen objetivo offline y de harness
  QEMU sin red.
- Herramientas del host verificadas: `xorriso`, `mksquashfs`, `mkfs.fat`,
  `mtools`, `grub-mkstandalone`, `syslinux` assets, `mkinitcpio`,
  `qemu-system-x86_64`, OVMF, `/dev/kvm`, `fakeroot`, `unshare`.

### 2.2 Dependencias externas / bloqueos

- **Root/chroot para initramfs**: `mkinitcpio` en el rootfs necesita ejecutarse
  con las rutas del rootfs (chroot); el host actual no tiene sudo no
  interactivo y los `mount` en userns están denegados. Sin embargo, un chroot
  en userns funciona sin montajes; no está verificado que `mkinitcpio` funcione
  ahí (puede necesitar `/proc` o binarios del rootfs). Si no funciona, el MVP
  necesita bien un host con root para generar el initramfs, bien un initramfs
  prebuilt, o bien un `mkinitcpio` adaptado/invocado de forma específica.
- **Keyring y red**: no hay `/etc/pacman.d/gnupg` en el host y la DB local de
  pacman está vacía; el build debe preparar el keyring nativo desde
  `/usr/share/pacman/keyrings/archlinux.gpg` (presente) o desde el
  `archlinux-keyring` del rootfs, y necesita red o un mirror Arch local para
  `xpm sync/install`. Para CI determinista conviene un repo Arch local.
- **Perfil actual incompleto**: `repos/packaging/iso` falla la
  validación de archiso (falta `syslinux/` con `bios.syslinux`) y no arrancaría
  como live (falta `archiso.conf`, keyring live, lanzamiento del instalador).
  Es un prerrequisito de prueba, no una funcionalidad de `mkxiso`.
- **Kernel Kavrion**: no puede ser kernel live hasta que incorpore
  squashfs/ISO9660/loop y se defina un initramfs live; no bloquea el MVP con
  kernel Arch.
- **`mkfs.erofs` ausente**: no incluir `erofs` en el MVP; validarlo/error claro
  si un perfil lo pide.

---

## 3. Fases y milestones

### F0 — Descubrimiento y especificación (completado)

- Entregables: `RESEARCH.md`, `SPEC.md`, `PROJECTION.md`.
- Esfuerzo: 1–2 días (realizado).
- Dependencias: ninguna.
- Criterio de salida: hechos verificados y decisiones base documentadas.

### F1 — Núcleo de `mkxiso`: CLI, perfil, validación y runner de privilegios

- Objetivo: esqueleto ejecutable con `--check`/`--dry-run`, carga segura de
  perfil, normalización de defaults, validación de campos archiso + extensiones,
  detección de herramientas, `root_mode` (`auto|root|fakeroot|userns|none`),
  logging y códigos de salida.
- Entregables: `mkxiso`, `lib/cli.sh`, `lib/profile.sh`, `lib/host.sh`,
  `lib/root.sh`; tests unitarios de parseo/validación con perfiles fixture
  (válidos e inválidos, incluido el perfil actual con gaps).
- Esfuerzo: **M (3–4 días)**.
- Dependencias: F0. No requiere root.
- Criterio de salida: `mkxiso --check` detecta correctamente los gaps del perfil
  `repos/packaging/iso` (sin `archiso.conf`, sin `syslinux/`, etc.) y acepta
  un perfil mínimo de prueba; `--dry-run` no escribe fuera de `work_dir`/logs.

### F2 — Backend `xpm`: config, keyring y staging rootfs

- Objetivo: generar `work/xpm.conf`, resolver repos locales/remotos, preparar
  keyring público en el rootfs/work, crear rootfs normalizado, copiar overlay
  inicial, ejecutar `xpm sync` + fases A/B (`filesystem`, `bash`, lista de
  paquetes) con `--no-alpm-hooks --no-shell-integration` y política de
  scriptlets configurable, aplicar segunda pasada de overlay y
  `file_permissions`.
- Entregables: `lib/backend-xpm.sh`, `lib/rootfs.sh`, `lib/keyring.sh`,
  fixtures de perfil/repo local; tests con paquetes locales `.xp`/`.pkg.tar.zst`
  pequeños y, si hay red, un subconjunto Arch mínimo.
- Esfuerzo: **M (3–4 días)** (puede ser L si se prueba con el conjunto completo
  del live Arch y aparecen problemas de xattrs/capabilities o resolución).
- Dependencias: F1; `xpm` del workspace; keyring público del host/rootfs.
- Criterio de salida: staging rootfs con paquetes instalados correctamente
  verificado por `xpm query`; overlay del perfil prevalece; `file_permissions`
  aplicado; funciona en `fakeroot`/no-root con `scriptlets=skip` y en root si
  está disponible.
- Riesgos asociados: extracción rootless con xattrs/caps; `.pacnew` en
  conflictos de overlay; keyring ausente; resolución de `gcc-libs`/hardlinks
  en paquetes Arch reales (ver riesgos).

### F3 — Metadatos, limpieza y finalizers

- Objetivo: implementar `version`, `os-release`, `clock-epoch`, `machine-id`,
  `pkglist`, limpieza equivalente a archiso adaptada a `xpm`, y el motor de
  finalizers con alternativas host `--root` (`ldconfig -r`, `systemd-sysusers
  --root`, `systemd-tmpfiles --root`) y detección de finalizers que requieren
  chroot.
- Entregables: `lib/metadata.sh`, `lib/cleanup.sh`, `lib/finalizers.sh`;
  tests estáticos sobre rootfs fixture (sin root) y con root si disponible.
- Esfuerzo: **M (2–3 días)**.
- Dependencias: F2.
- Criterio de salida: rootfs de staging limpio (sin cachés/logs/boot,
  `machine-id=uninitialized`, `clock-epoch` correcto, `pkglist` completo);
  finalizers requeridos fallan con código 3 si no hay chroot, en lugar de
  generar ISO inválida; alternativas host funcionan en rootless.

### F4 — Initramfs live y copia de kernel

- Objetivo: estrategia `archiso-mkinitcpio` (validación de `archiso.conf`,
  detección de `pkgbase`/kver, copia de `vmlinuz` a `/boot` si falta, `depmod`,
  `mkinitcpio -P` mediante chroot runner, detección de ucodes) y estrategia
  `prebuilt`; tests con un rootfs Arch real o fixture de hooks.
- Entregables: `lib/initramfs.sh`, helper/smoke de generación; documentar la
  matriz de viabilidad rootless/chroot.
- Esfuerzo: **M–L (4–6 días)**, con alta incertidumbre por rootless/chroot.
- Dependencias: F2/F3; host root o userns-chroot funcional para `mkinitcpio`;
  paquetes `mkinitcpio` + `mkinitcpio-archiso` + kernel Arch en el rootfs.
- Criterio de salida: initramfs generado con hooks `archiso` (kernel Arch) y
  verificado con `bsdtar -tf` (presencia de `init`, hooks/archiso/loop, etc.);
  o, si no hay root, modo `prebuilt` produce un medio arrancable con initramfs
  prebuilt y el modo `archiso-mkinitcpio` falla con diagnóstico claro.
- Nota: este es el milestone con mayor riesgo técnico del MVP; conviene
  validarlo pronto con un rootfs Arch mínimo antes de pulir el resto.

### F5 — Boot payloads: syslinux, GRUB, ESP FAT y xorriso

- Objetivo: generación de `grubenv`/search UUID, templatizado de cfg,
  `grub-mkstandalone` + `grub-embed.cfg`, syslinux assets/config, `efiboot.img`
  con `mkfs.fat`/`mtools`, opciones xorriso exactas para BIOS/UEFI y
  ensamblado atómico de ISO.
- Entregables: `lib/boot-syslinux.sh`, `lib/boot-grub.sh`, `lib/iso.sh`;
  tests estáticos sobre `efiboot.img` (`mdir`) y xorriso (`-report_el_torito`).
- Esfuerzo: **M (3–4 días)** para `bios.syslinux` + `uefi.grub`; añadir
  `uefi.systemd-boot` **+1–2 días** si se incluye en el MVP extendido.
- Dependencias: F4 (necesita kernel/initramfs en `work/<arch>/boot`), F1
  (placeholders/perfil), host tools verificados.
- Criterio de salida: ISO con El Torito BIOS y UEFI correctos; `efiboot.img`
  contiene `EFI/BOOT/BOOTX64.EFI` y cfg/grubenv; smoke QEMU/OVMF arranca el
  menú GRUB y llega al kernel live; smoke SeaBIOS arranca syslinux; test directo
  `-kernel/-initrd` llega a shell del live.

### F6 — Validación QEMU/OVMF/SeaBIOS y autoinstall

- Objetivo: harness de pruebas reproducible sin root en el host: arranque
  live (UEFI/BIOS y kernel directo), login/shell por serial, autoinstall con
  `cidata`, arranque del disco instalado, medición de tamaños/tiempos.
- Entregables: `tests/{validate-static,boot-live,e2e-autoinstall,measure-size}.sh`
  (o equivalente Python), fixtures de `cidata`, documentación de uso.
- Esfuerzo: **M (3–4 días)**; el test de autoinstall completo depende del
  perfil corregido y de red/repo offline.
- Dependencias: F5, F2/F3, perfil corregido (ver §5), QEMU/KVM/OVMF
  disponibles; para autoinstall, repo Arch disponible o red.
- Criterio de salida: los smokes pasan de forma repetible; logs y tiempos
  registrados; `budget` de tamaño/tiempo definido; fallo con diagnóstico claro
  si el firmware/bootloader/initramfs no arranca.

### F7 — Reproducibilidad, checksums y firmas (opcional en MVP inicial)

- Objetivo: fijar `SOURCE_DATE_EPOCH` en todas las herramientas posibles,
  opciones deterministas de squashfs/FAT/xorriso, `build-info.json`, SHA-256
  de ISO, SHA-512 rootfs, GPG/CMS opcionales compatibles con archiso.
- Entregables: `lib/sign.sh`, `lib/repro.sh`, tests de doble build con epoch
  fijo (comparar hashes o documentar diferencias inevitables de herramientas),
  validación de firmas.
- Esfuerzo: **M (2–4 días)**; la firma CMS completa de netboot es **S–M
  adicional** y se puede diferir.
- Dependencias: F5/F6; claves de prueba solo en fixtures/entorno de test (no en
  el repo ni en docs).
- Criterio de salida: dos builds con mismo epoch/perfil producen el mismo
  `airootfs.sfs` (con `mksquashfs` determinista) y verifican checksums; la ISO
  es estable salvo diferencias documentadas (p. ej. PE de GRUB);
  `--no-checksums` documentado; sin secretos en artefactos.

### F8 — Modos auxiliares: bootstrap y netboot

- Objetivo: añadir `-m bootstrap` (tarball de root mínimo con
  `bootstrap_packages`, `bsdtar` + compresión configurable) y `-m netboot`
  (copia de `out/<install_dir>/{kernel,initramfs,airootfs.sfs,sha512,pkglist}`
  sin ISO, firmas opcionales).
- Entregables: `lib/build-bootstrap.sh`, `lib/build-netboot.sh`, tests.
- Esfuerzo: **M (2–3 días cada uno, ~4–6 días)**.
- Dependencias: F2/F3/F4; netboot puede compartir S1–S11; bootstrap no usa
  overlay ni bootmodes.
- Criterio de salida: bootstrap reproducible y con pkglist/version; netboot
  exporta artefactos esperados; validación de que no rompen el modo ISO.

### F9 — Imagen objetivo offline (estilo `x-full`) y perfil completo

- Objetivo: soporte de primera clase para `target_image`/payloads
  (transporte dentro de `airootfs`, exclusión de recompresión con
  `squashfs_uncompressed_paths`) y validación con un perfil tipo `x-full`
  (base+tools+repo offline+target). En paralelo, corregir el perfil
  `repos/packaging/iso` y el instalador para el e2e completo.
- Entregables: soporte de `target_image`/`squashfs_uncompressed_paths` en
  `lib/rootfs.sh`/`lib/image.sh`; perfil corregido fuera de `mkxiso` (no es
  entrega de este documento); tests e2e con repo offline.
- Esfuerzo: **S–M (1–3 días)** en `mkxiso`; la corrección del perfil y
  validación del instalador es **M (2–3 días)** adicional como trabajo paralelo
  en `repos/packaging`.
- Dependencias: F1–F6; repositorios locales de Arch/paquetes ya disponibles.
- Criterio de salida: ISO con `x-target.tar.zst` arranca live y el instalador
  offline completa la instalación y el disco instalado alcanza
  `Multi-User System`.

### F10 — Hardening, documentación de usuario y CI

- Objetivo: pruebas de regresión, shellcheck, perfiles fixture, documentación
  de CLI/perfil/limitaciones, detección de errores y logs, matriz CI local
  (sin root) con QEMU/OVMF.
- Entregables: suite de tests, manual de usuario corto, matriz de validación,
  checklist de release.
- Esfuerzo: **M (2–3 días)**.
- Dependencias: F1–F7.

### F11 — Futuro: live con kernel Kavrion

- Objetivo: permitir `live_kernel_package=kavrion-kernel` y boot del live con
  kernel Kavrion.
- Requisitos previos fuera de `mkxiso`: soporte en el kernel de squashfs,
  ISO9660 y loop; initramfs live capaz de localizar medio
  (`archisobasedir`/`archisosearchuuid`), montar squashfs/erofs/ISO y overlay
  o equivalente; bootloader/entrada que cargue `kernel.efi` + initramfs live.
- Esfuerzo: **L (10–25+ días)** repartido entre kernel, initramfs y `mkxiso`
  (adaptador `initramfs_mode=kavrion-live`, validación, tests QEMU).
- Dependencias: equipos de kernel/initramfs; no bloquea MVP ni release de ISO
  con kernel Arch.
- Criterio de salida: ISO live arrancada con kernel Kavrion hasta shell;
  idealmente misma interfaz de instalador offline/online que la ISO Arch.

---

## 4. Camino crítico y paralelización

Camino crítico del MVP:

```text
F1 (CLI/perfil) -> F2 (xpm/staging) -> F4 (initramfs live) -> F5 (boot/ISO)
                                              \-> F6 (QEMU/e2e)
F3 (metadata/finalizers) depende de F2 y alimenta F4/F5
Perfil corregido (prerrequisito de e2e) puede hacerse en paralelo a F2-F4
```

- **Paralelizable con F1/F2**: corregir el perfil `repos/packaging/iso`
  (archiso.conf, syslinux o quitar BIOS, zsh/.zshrc/.bash_profile, keyring
  service, `packages_file`, condición de autoinstall). Es un bloque independiente
  y desbloquea las pruebas reales.
- **Paralelizable con F5**: preparar repos Arch offline/locales y el harness
  `cidata`/QEMU.
- **No paralelizable fácilmente**: F4 (initramfs) y F5 (boot/ISO) comparten
  contrato de nombres de kernel/initramfs y `work/<arch>/boot`; conviene fijar
  ese contrato en F1/SPEC antes de empezar (ya definido en `SPEC.md` §8–9).
- **Riesgo de bloqueo**: si no hay forma de ejecutar `mkinitcpio` en el host
  sin root, el MVP puede seguir con `--initramfs-mode=prebuilt` para el smoke
  de QEMU, pero el generador de initramfs real debe validarse en un host/CI con
  root o chroot funcional; no dar por bueno un initramfs no generado.

---

## 5. Gaps actuales del perfil y acciones previas

Lista verificada en `RESEARCH.md` §6. Son cambios en el perfil/workspace, no en
`mkxiso` (salvo que se implementen como validaciones/errores):

| # | Gap | Impacto | Prioridad | Esfuerzo |
|---|---|---|---|---|
| G1 | Falta `iso/airootfs/etc/mkinitcpio.conf.d/archiso.conf` (y preset opcional) | El live Arch no monta ISO/squashfs | Bloqueante para arrancar | S (0.5 día) |
| G2 | Falta `iso/syslinux/*.cfg` con `bootmodes` incluyendo `bios.syslinux` | mkarchiso/mkxiso aborta validación; BIOS no arranca | Bloqueante si se mantiene BIOS | S (0.5–1 día, copiar/adaptar de `equislinux/x`) |
| G3 | Falta `zsh`, `airootfs/etc/passwd`/`shadow` y `.bash_profile`; `.zlogin` no se ejecuta con bash | El instalador no se lanza en tty1; login/autologin dudoso | Alto | S–M (0.5–1 día) |
| G4 | Sin servicio/keyring live (`x-keyring`/`pacman-init`, `x-repo.pub`) y `xpm.conf` live con `sig_level=never` para todo | Instalador depende de `X_KAVRION_INSECURE`/pacman-key; sin verificación de firmas en live | Alto | S–M (1 día) |
| G5 | `kavrion-autoinstall.service`: `ConditionKernelCommandLine=kavrion.auto=1 xauto=1` no coincide con la entrada GRUB que solo pasa `kavrion.auto=1` | Autoinstall no arranca vía servicio | Alto para e2e | S (0.25–0.5 día) |
| G6 | `packages_file` no es variable archiso | Funciona por default accidental; confuso | Bajo | S (minutos) |
| G7 | `grub.cfg` busca `/EFI/Shell_Full.efi` pero mkarchiso copia `/shellx64.efi` | Entrada de shell no aparece; cosmético | Bajo | S (minutos) |
| G8 | `build-iso.sh` requiere `mkarchiso` y root/CAP_SYS_ADMIN; host actual sin sudo no interactivo y mount en userns denegado | No hay build posible en este host hasta `mkxiso` o entorno con root | Bloqueante de ejecución local | Resuelto por `mkxiso` (F1–F6) |
| G9 | Live con `core`/`extra` online; sin repo Arch offline en el workspace | Tests e2e/autoinstall dependen de red o repo externo | Medio (para CI) | M (preparar repo offline con xpm, 1–2 días) |
| G10 | Kernel Kavrion sin squashfs/ISO9660/loop y sin initramfs live | El live debe usar kernel Arch; no hay live Kavrion | Fuera MVP | L (kernel/initramfs) |

Observación: G1/G2/G3/G4/G5 son también requisitos para que la ISO sea
arrancable con `mkarchiso`; aunque `mkxiso` implemente validaciones, no debe
sustituir la corrección del perfil ni ocultarla con defaults silenciosos.

---

## 6. Riesgos y mitigaciones

| Riesgo | Probabilidad | Impacto | Fase | Mitigación / disparador |
|---|---|---|---|---|
| `mkinitcpio` del rootfs no se puede ejecutar en rootless (chroot sin `/proc`, mount denegado en userns) | Alta en este host | Alto (bloquea live) | F4 | Probar chroot userns con `mkinitcpio -c`/`-r`; usar `prebuilt` para CI; exigir `--root-mode=root` con mensaje claro; validar en host con root antes de release. No usar `mkinitcpio` del host contra rootfs sin chroot. |
| Scriptlets/ALPM hooks de paquetes fallan sin root y dejan efectos incompletos | Alta | Medio | F2/F3 | Default `scriptlets=skip`, `--no-alpm-hooks`; finalizers explícitos idempotentes; probar rootfs resultante en QEMU; si un paquete crítico depende de scriptlet, documentar y añadir finalizer equivalente. |
| Xattrs/capabilities (`security.capability`, etc.) fallan al extraer sin root o no se preservan en squashfs sin root | Media | Medio–Alto (ping, herramientas con caps) | F2/F11 | Probar con paquetes reales que usan caps; opciones: `fakeroot`+root/userns combinado, `mksquashfs -xattrs-add`/pseudo, o exigir root; detectar error y abortar en vez de perder caps. Verificar `getcap`/`unsquashfs`. |
| Perfil actual incompleto (G1–G5) hace fallar el primer intento de ISO/e2e | Alta | Alto para calendario | F6/F9 | Tratar correcciones del perfil como tarea paralela de F1/F2; `mkxiso --check` debe listar G1/G2/G3 con mensajes exactos. |
| Keyring ausente / verificación de firmas en build o live | Media | Medio | F2 | Preparar keyring nativo desde `/usr/share/pacman/keyrings` + `keyring_keys`; probar con `gpg` sin root; fallar claro si `sig_level=required` sin claves; para local repos, `never` explícito y documentado. |
| Resolución/instalación de `xpm` con paquetes Arch reales (ciclo `gcc-libs`, hardlinks, `.pacnew`) | Media | Medio | F2 | Probar con conjunto Arch mínimo y con `base`/`linux`; usar `xpm` actual del workspace (0.1.1) y registrar bugs; no reimplementar resolución; permitir repo Arch offline para aislar red; tests de `xpm check`. |
| `xorriso`/efiboot/GRUB boot falla en firmware real aunque la estructura pase validación estática | Media | Alto | F5/F6 | Matriz QEMU UEFI/BIOS y arranque directo kernel; validar `-report_el_torito`, `mdir`, OVMF; probar GRUB standalone con `--disable-shim-lock`; revisar `search --file` y `cmdpath`; incluir fallback de arranque directo en tests. |
| Reproductibilidad incompleta (PE de GRUB, FAT volume ID, timestamps de paquetes) | Media | Medio | F7 | Fijar `SOURCE_DATE_EPOCH`; `mksquashfs -repro-time`; `mkfs.fat --invariant`/`-i`; documentar diferencias residuales; comparar hashes en doble build; no prometer bit-a-bit para todo. |
| Tamaño de ISO/tiempo de build excesivo (live Arch completo + repo offline + target) | Media | Medio | F5/F7 | Medir en cada fase; usar repos offline mínimos; `squashfs_uncompressed_paths` para imágenes ya comprimidas; presupuesto de tamaño; evitar incluir cachés/logs; medir QEMU boot. |
| `erofs` no disponible y perfiles que lo piden | Baja en nuestro perfil | Bajo | F3/F5 | Validación explícita y error; MVP squashfs; no fallback silencioso; documentar instalación de `erofs-utils`. |
| Firma GPG/CMS / Secure Boot mal interpretados como soporte completo | Baja | Medio | F7 | Separar firma de artefactos de Secure Boot; documentar `--disable-shim-lock`/`sbat`; no afirmar SB sin pruebas; mantener claves fuera del repo/docs. |
| Regresiones por diferencias de `xpm` rootless (`chroot` falla y en `auto` omite en silencio) | Media | Medio | F2/F3 | Forzar `scriptlets=skip` en builds no-root; no usar `auto` sin chroot; comprobar logs de warnings de xpm y fallar si el perfil exige scriptlets; finalizers cubren lo necesario. |
| Dependencia de rutas/entorno local en perfiles o scripts | Baja | Medio | F1/F9 | Validación de rutas; fixtures relativos; tests en workspace limpio; no copiar rutas locales a docs/artefactos. |

---

## 7. Decisiones abiertas

1. **Lenguaje/estructura de implementación**: se recomienda Bash 5 modular
   para el MVP; si se elige Rust, mantener el mismo contrato de CLI/perfil y
   separar módulos equivalentes. Decidir antes de F1.
2. **Alcance del primer MVP en bootmodes**: ¿solo `uefi.grub` + `bios.syslinux`
   (perfiles actuales) o incluir `uefi.systemd-boot` ya? Recomendación:
   empezar con los dos actuales y añadir systemd-boot en cuanto F5 esté verde
   (+1–2 días).
3. **Rootless vs root obligatorio para initramfs**: definir si el MVP
   documenta "root necesario para `archiso-mkinitcpio`" con escape `prebuilt`,
   o si se invierte en hacer funcionar `mkinitcpio` en userns-chroot. La
   decisión depende de la prueba de F4; recomendación: soportar ambos y no
   bloquear el pipeline.
4. **Overlay en dos pasadas**: recomendado y ya especificado; confirmar que no
   rompe perfiles que esperan que un paquete sobrescriba un archivo de
   `airootfs` (el perfil siempre debe ganar; documentarlo).
5. **Manejo de `packages_file`**: aceptar como alias con warning o ignorar
   como archiso; recomendación: aceptar alias con warning para no romper el
   perfil actual mientras se corrige.
6. **Keyring en live**: decidir si `mkxiso` prepara el keyring nativo en el
   rootfs automáticamente a partir de `keyring_packages`/`keyring_keys` y si
   `xpm.conf` live debe ser `required` o `never` para repos locales/Arch.
   Recomendación: preparar keyring público en el rootfs y dejar que el perfil
   declare `package_siglevel`; el perfil de `repos/packaging` debería migrar
   a keyring inicializado y `required` donde aplique.
7. **Reproducibilidad de GRUB/FAT**: decidir si se exige hash bit-a-bit de la
   ISO o "contenido reproducible con diferencias documentadas"; recomendación:
   exigir determinismo de rootfs/squashfs y checksums estables, documentar
   diferencias de PE GRUB/FAT hasta validar opciones.
8. **Firmas en MVP**: ¿incluir `-g`/`-c` desde el inicio o diferirlos? El
   pipeline debe dejar los ganchos; implementar `-g` (GPG rootfs) pronto es
   barato; CMS/netboot puede esperar a F8.
9. **`ext4+squashfs`/`erofs`**: no necesarios para el MVP; incluir en fase
   posterior si algún perfil los pide; `ext4+squashfs` es útil para pruebas
   de rootfs ext4, pero añade tiempo y 32 GiB temporales.
10. **Live Kavrion**: el adaptador `--kavrion-live` (experimental, UEFI-only)
    ya permite una entrada KBI/initramfs y `live_kernel_package=kavrion-kernel`
    exige ese adaptador; sigue siendo experimental porque el kernel aún no
    soporta ISO9660/SquashFS/loop. El live Kavrion completo (ISO9660/SquashFS/
    loop + initramfs live + KBI UEFI) era el próximo hito fuera de este MVP en la fecha de corte; quedó cerrado el 2026-12-22.

---

## 8. Checklist de aceptación del MVP

- [ ] `mkxiso --check` valida perfiles y detecta los gaps G1/G2/G3 con mensajes
      accionables; acepta un perfil mínimo corregido.
- [ ] `mkxiso -w work -o out <profile>` construye una ISO con `squashfs`,
      kernel live Arch, `vmlinuz-linux` + `initramfs-linux.img` (generado con
      `archiso` hooks o `prebuilt` declarado), `airootfs.sha512`, `version`,
      `pkglist.x86_64.txt`, `grubenv`, `/boot/<uuid>.uuid`.
- [ ] `efiboot.img` contiene `EFI/BOOT/BOOTX64.EFI`; xorriso reporta El Torito
      BIOS y UEFI correctos; `sha256sum` de la ISO creado y verificable.
- [ ] Smoke QEMU/OVMF con `uefi.grub` arranca el menú y llega a login/shell
      del live; smoke SeaBIOS con `bios.syslinux` arranca el menú y llega a
      login/shell.
- [ ] Smoke de arranque directo `-kernel/-initrd` (extraídos con xorriso)
      llega a shell; confirma que el fallo, si existe, está en bootloader o en
      initramfs de forma aislada.
- [ ] Live contiene `xpm`, `xinstall`/helpers, `/etc/xpm/gnupg` (si el perfil
      lo declara); `xpm --version` y `xinstall --help` funcionan.
- [ ] Con el perfil `repos/packaging/iso` corregido y repo Arch local/red:
      autoinstall con `cidata` completa, apaga, y el disco instalado arranca
      UEFI con `systemd-boot` + KBI Kavrion hasta `Multi-User System` y login
      por serial.
- [ ] `mkxiso` no invoca `pacman`, `pacstrap` ni `mkarchiso` en ningún flujo
      (verificable por test/auditoría de procesos o grep de código).
- [ ] Doble build con `SOURCE_DATE_EPOCH` fijo produce `airootfs.sfs`
      idéntico y checksums verificables; diferencias de ISO (si las hay)
      documentadas.
- [ ] En el host sin root: las etapas no privilegiadas (`fakeroot`/rootless,
      `mksquashfs -all-root`, `mkfs.fat`, `grub-mkstandalone`, `xorriso`)
      funcionan; las etapas que requieren chroot fallan con código 3 y mensaje
      claro, o se sustituyen por `--initramfs-mode=prebuilt` documentado.
- [ ] No se copian secretos, claves privadas, rutas locales ni credenciales en
      `work_dir`, `out_dir`, `build-info.json`, logs ni docs.

---

## 9. Conclusión

El diseño es viable sin `mkarchiso` y sin `pacman`: `xpm` ya ofrece resolución,
instalación local, repos `file://`, keyring nativo y control de scriptlets;
`xpkg` ya construye el repo local y los paquetes Kavrion. Las piezas que
`mkxiso` debe aportar son el contrato de perfil extendido, la orquestación
rootless/root, los finalizers explícitos, la generación/validación del
initramfs live, los boot payloads, la ESP FAT y el ensamblado xorriso.

El MVP debe atacar primero F1–F5 con kernel Arch y un perfil mínimo, y en
paralelo corregir los gaps del perfil `repos/packaging/iso` (G1–G5). La mayor
incertidumbre es la ejecución de `mkinitcpio` en un host sin root/chroot
completo; debe resolverse temprano en F4 con la vía `prebuilt` como escape y
con un test en entorno con root para el generador real. El live con kernel
Kavrion queda explícitamente fuera del MVP y depende de trabajo previo en el
kernel (squashfs/ISO9660/loop) y en un initramfs live.
