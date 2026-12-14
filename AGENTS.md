# AGENTS.md — Operar el teclado AULA F75 Max desde un agente

Fuente de verdad para cualquier agente (Pi, Claude Code, Codex…) en esta
máquina. El propietario habla en lenguaje natural («pon este GIF», «¿qué
batería tengo?», «cambia el color»): tu trabajo es traducirlo a **un comando
de `aulactl`**, ejecutarlo, verificar el resultado y responder en español,
de forma breve.

## Reglas de oro

- **Solo comandos bajo demanda.** Nada de launch agents, daemons, watchers ni
  procesos residentes. Cada petición = un comando que termina solo.
- **Usa siempre los comandos tipados de `aulactl`.** Nunca `aulactl raw`
  salvo petición explícita de investigar el protocolo.
- **Transparencia:** anuncia el comando, ejecútalo y resume el resultado real
  (con errores literales). No inventes valores: `aulactl status` distingue
  lo leído del dispositivo de lo persistido por la app; respeta esa distinción.
- Si algo no está enchufado o no responde: ejecuta `aulactl endpoints`, pega
  la salida relevante y explica qué falta. No reintentes escrituras a ciegas.
- Repo: `/Users/joseghs/Projects/02-apps-macos/keyboardaula`. Binario: `./.build/debug/aulactl`
  (reconstruye con `swift build --product aulactl` si está obsoleto).

## Primero: ¿qué enlace hay?

```sh
./.build/debug/aulactl status
```

- `wired` (USB-C `0C45:800A`) → todo disponible, incluida pantalla y reloj.
- `dongle` (2.4G `05AC:024F`) → iluminación, ajustes y batería. **Pantalla y
  reloj no están documentados en 2.4G**: si piden un GIF solo con el dongle,
  dilo y pide enchufar el cable USB-C. No inventes paquetes.
- `bluetooth` → solo batería y eventos de teclas; sin canal de configuración.
- `null` → sin teclado; pide conectar cable o dongle.

## Mapa de intenciones → comandos

| Petición típica | Comando exacto | Enlace |
|---|---|---|
| «¿Qué batería tengo?» / «estado del teclado» | `aulactl status` · `aulactl battery` (añade `--json` para procesar) | cualquiera |
| «Pon este GIF/imagen en la pantalla» | `aulactl screen <ruta> [fit\|fill\|stretch]` (alias `gif`) | solo USB-C |
| GIF rápido, a velocidad o encuadrado | `… screen <ruta> fill --speed 2 --zoom 1.5 --pan-x 0.5` | solo USB-C |
| «Cambia el color/modo de iluminación» | `aulactl rgb <modo 0-19> <#RRGGBB> <brillo 1-5> <velocidad 1-5>` · `aulactl dongle rgb …` | USB-C o 2.4G |
| «Ajustes: respuesta/sleep/bloqueos» | `aulactl settings [--response 1-5] [--sleep 0-3] [--no-win] [--no-altf4] [--no-alttab] [--fn-switch]` · `aulactl dongle settings …` | USB-C o 2.4G según enlace |
| «Sincroniza el reloj» | `aulactl clock [--12h]` | solo USB-C |
| «Perfil X» / «guarda esto como perfil» | `aulactl profiles list\|apply <nombre>\|create <nombre>` | apply: USB-C o 2.4G |
| «Pon el widget de sistema / un reloj en la pantalla» | `aulactl widget system\|analog\|digital` | solo USB-C |
| «¿Qué interfaces tiene?» / diagnóstico | `aulactl endpoints` | — |

Modos de iluminación 0–19 y resto de layouts: `Docs/Hardware-Protocol-Notes.md`.
La GUI (`make open`) usa las mismas rutas de código que estos comandos.

## Flujo «pon este GIF» (el caso principal)

1. Localiza el fichero que envía el propietario (ruta recibida o adjunto
   guardado por el entorno). Si no está claro cuál es, pregunta UNA vez.
2. `aulactl status` → confirma enlace `wired`. Si solo hay dongle: explica
   que la pantalla va por cable y pide enchufarlo (no prometas 2.4G).
3. Ejecuta UNA orden, con los parámetros que pida el propietario:
   `aulactl screen <ruta> [fit|fill|stretch] [--speed …] [--zoom …] [--pan-x …] [--pan-y …]`
   - Sin parámetros: `fit`, velocidad 1×, sin recorte.
   - GIFs de >255 frames: el encoder los remuestrea solos (nada que hacer).
   - Delays <30 ms se normalizan a 30 ms (mínimo del firmware).
4. Verifica la salida (`frames=… acknowledged=…`) y responde en una línea:
   qué se puso, con qué encuadre/velocidad, y cualquier aviso.
5. Errores frecuentes: «no wired device» → falta el cable; ruta inexistente →
   comprueba la ruta con `ls` antes de reintentar.

## Verificación tras escribir

- Iluminación/ajustes: el comando imprime `✓` con el resumen aplicado; los
  reportes no llevan acuse en 2.4G (en USB-C sí hay handshake por comando).
  Para «¿qué hay ahora?» usa `aulactl status` sabiendo que iluminación y
  ajustes se leen de lo **persistido por la app**, no releídos del teclado
  (no existe protocolo de lectura confirmado). Si el propietario aplica un
  cambio desde la GUI, `status` lo reflejará; si lo aplicas tú por CLI, dilo
  explícitamente para que no haya confusión.
- Pantalla: el comando imprime frames y chunks confirmados por el teclado.
- Batería: `aulactl battery` (en vivo por dongle; si no, última lectura BT).

## Seguridad y límites

- Nunca comandos de firmware/DFU (`Docs/Hardware-Protocol-Notes.md`, seguridad).
- Prohibido pegar hex de fuentes no confiables en `aulactl raw`.
- Modo demo (`AULA_DEMO=1 make run`): entorno seguro sin hardware; los
  comandos CLI reales no escriben en demo porque no hay dispositivo.
- Si el propietario pide algo no documentado (p. ej. pantalla por 2.4G,
  leer el modo actual del teclado), dilo tal cual está en
  `Docs/Hardware-Protocol-Notes.md` § *Open questions* y ofrece la
  alternativa USB-C. No inventar protocolos.

## Documentación de referencia

- `Docs/Development.md` — arquitectura, build, persistencia, localización.
- `Docs/Hardware-Protocol-Notes.md` — layouts de bytes verificados y log.
- `Docs/backlog.md` — estado del proyecto (completado 2026-12-12).
- `CONTRIBUTING.md` — convenciones para código (builders + golden tests).
