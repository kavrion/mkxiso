# Investigación verificada para mkxiso

Fecha de corte: 2026-12-16 (instantánea histórica de investigación).

Este documento reúne hechos comprobados en fuentes locales en la fecha de corte
(sin ejecutar operaciones git ni modificar el workspace fuera de
`mkxiso/docs/`). Sirve como base factual para [`SPEC.md`](SPEC.md) y
[`PROJECTION.md`](PROJECTION.md). Los perfiles oficiales actuales viven en
`mkxiso/profile/` (online) y `mkxiso/profile-full/` (Hyprland). Las referencias
al live Kavrion como «próximo hito» describen el plan de la fecha de corte: el
live Kavrion completo (ISO9660/SquashFS/loop + initramfs live + KBI UEFI) se
cerró y validó el 2026-12-22; el estado vigente está en
[`../README.md`](../README.md).

Este archivo es el índice; el detalle está dividido por bloques en
[`research/`](research/) y conserva la numeración original de secciones
(`§1`–`§7`).

Fuentes principales:

- Paquete `archiso 92-1` extraído: `usr/bin/mkarchiso`,
  `usr/share/doc/archiso/*`, `usr/share/archiso/configs/{baseline,releng}`.
- Checkout de referencia `equislinux/x` y `equislinux/x-full`.
- Workspace: `repos/packaging`, `repos/xpm`, `repos/xpkg`.
- Inventario y sondas del host de build.

## Archivos

| Archivo | Contenido | Secciones |
|---|---|---|
| [`research/01-mkarchiso-92.md`](research/01-mkarchiso-92.md) | Comportamiento verificado de `mkarchiso 92`: paquete, CLI, contrato de perfil, pipeline ISO, imágenes de airootfs, bootmodes, reproducibilidad, firmas, validaciones y ejecución sin root. | 1 |
| [`research/02-perfiles-equislinux.md`](research/02-perfiles-equislinux.md) | Perfil histórico `equislinux/x` y enfoque de imagen objetivo offline de `equislinux/x-full`. | 2 |
| [`research/03-activos-workspace.md`](research/03-activos-workspace.md) | Perfil ISO legado en `repos/packaging/iso`, `tools/build-packages.sh`, instalador/scripts de `repos/packaging`, capacidades de `xpm`/`xpkg` e initramfs Kavrion frente al live Arch. | 3 |
| [`research/04-host-y-matriz.md`](research/04-host-y-matriz.md) | Inventario de herramientas verificadas, sondas de privilegios/rootless y matriz de operaciones root/chroot frente a rootless. | 4–5 |
| [`research/05-gaps-legado-y-referencias.md`](research/05-gaps-legado-y-referencias.md) | Gaps verificados del perfil ISO legado (`repos/packaging/iso`, histórico) y referencias de archivos inspeccionados. | 6–7 |

## Orden de lectura

1. `01`: cómo se comporta `mkarchiso 92`, que sirve de referencia contractual.
2. `02`: perfiles históricos de equislinux/x y x-full.
3. `03`: activos reales del workspace en la fecha de corte y límites de
   `xpm`/`xpkg`/initramfs.
4. `04`: herramientas del host, privilegios y matriz rootless.
5. `05`: gaps del perfil legado y referencias inspeccionadas (histórico).

## Convenciones

- Esta es una instantánea histórica: las afirmaciones de estado se refieren a
  la fecha de corte; el estado vigente vive en [`../README.md`](../README.md).
- Los hechos técnicos de archiso 92 y de las herramientas se conservan sin
  cambios; las rutas de repositorio usan los nombres actuales
  (`repos/<nombre>`, con los packages `kernel-*` manteniendo su nombre).
- Enlaces relativos a este repositorio; no se enlazan rutas locales de la
  máquina.
