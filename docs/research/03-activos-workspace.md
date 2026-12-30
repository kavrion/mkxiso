# 03 — Activos actuales del workspace

[← Índice de RESEARCH](../RESEARCH.md) · [Anterior: perfiles equislinux](02-perfiles-equislinux.md) · [Siguiente: inventario del host y matriz rootless →](04-host-y-matriz.md)

## 3. Activos actuales del workspace

> Nota de lectura (instantánea 2026-12-16): los hechos de esta sección
> describen el workspace en la fecha de corte; el estado del live Kavrion y
> del instalador cambió después (live Kavrion real cerrado el 2026-12-22). Las
> rutas usan los nombres actuales de repositorio (`repos/<nombre>`).

### 3.1 Perfil ISO legado en `repos/packaging/iso` (histórico)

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

### 3.2 `repos/packaging/tools/build-packages.sh`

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

### 3.3 Instalador y scripts de `repos/packaging` (antes `kernel-packaging`)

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

- `repos/packaging/initramfs/init.c` + `init.ld` + `build.sh` producen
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
- Nota de actualización (2026-12-30): estas limitaciones describen la
  instantánea de 2026-12-16; el kernel incorpora después ISO9660/SquashFS/loop
  y el live Kavrion real se cerró el 2026-12-22 (ISO9660 + SquashFS + loop +
  overlay + initramfs live + KBI UEFI).
