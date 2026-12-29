# mkxiso — Especificación técnica

Versión: 0.1 (diseño canónico para implementación).
Alcance: constructor propio de medios ISO de X (kernel Kavrion). No es un
wrapper de `mkarchiso`: define su propio pipeline, usa `xpm`/`xpkg` como
backend de paquetes y no depende de `pacman`/`pacstrap`/`mkarchiso` en tiempo
de ejecución.

Documento de referencia factual: [`RESEARCH.md`](RESEARCH.md). Planificación:
[`PROJECTION.md`](PROJECTION.md). Este archivo es el índice; el detalle está
dividido por bloques en [`spec/`](spec/) y conserva la numeración original de
secciones (`§1`–`§13`) para que las referencias sigan siendo localizables.

## Archivos

| Archivo | Contenido | Secciones |
|---|---|---|
| [`spec/01-proposito-arquitectura-cli.md`](spec/01-proposito-arquitectura-cli.md) | Propósito, alcance y no-objetivos; arquitectura, directorios de trabajo e invariantes; interfaz CLI, códigos de salida e idempotencia. | 1–3 |
| [`spec/02-perfil-xpm.md`](spec/02-perfil-xpm.md) | Contrato de perfil compatible archiso y extensiones Kavrion/mkxiso; backend de paquetes `xpm`, configuración, keyring y fases de instalación. | 4–5 |
| [`spec/03-pipeline.md`](spec/03-pipeline.md) | Pipeline de construcción ISO: etapas S0–S12 (preflight, perfil, workdir, overlay, paquetes, finalizers, metadata, initramfs, boot payloads, limpieza, imagen rootfs y ensamblado ISO). | 6 |
| [`spec/04-privilegios-dependencias.md`](spec/04-privilegios-dependencias.md) | Estrategia de privilegios root/rootless por etapa y dependencias del host, opcionales y paquetes mínimos del live. | 7–8 |
| [`spec/05-repro-seguridad-validacion-migracion-estado.md`](spec/05-repro-seguridad-validacion-migracion-estado.md) | Reproducibilidad, firmas y artefactos; seguridad y errores; plan de pruebas y validación; compatibilidad, migración y límites; estado implementado. | 9–13 |

## Orden de lectura

1. `01`: propósito, arquitectura, modelo de trabajo, invariantes y CLI.
2. `02`: contrato de perfil archiso + extensiones Kavrion y backend `xpm`.
3. `03`: pipeline completo S0–S12, bootmodes, xorriso y publicación.
4. `04`: privilegios root/rootless y dependencias del host.
5. `05`: reproducibilidad, firmas, seguridad, validación, migración y estado
   implementado.

## Convenciones

- El estado vigente y la validación local se mantienen en
  [`../README.md`](../README.md); el documento histórico de investigación está
  en [`RESEARCH.md`](RESEARCH.md) y la planificación inicial en
  [`PROJECTION.md`](PROJECTION.md).
- Las secciones conservan la numeración original `§1`–`§13`; si se añade o
  mueve contenido, actualiza la tabla anterior y los enlaces entrantes.
- Enlaces relativos a este repositorio; no se enlazan rutas locales de la
  máquina.
