# Backlog de Producto: AULA Studio (KeyboardAULA)

> ✅ **Backlog completado el 2026-12-12 (13/13).** Última validación de hardware (2.4G) esa misma fecha. Ver [Development.md](Development.md) y el registro en [Hardware-Protocol-Notes.md](Hardware-Protocol-Notes.md).

Backlog unificado para el soporte y evolución de la aplicación nativa macOS para teclados **AULA F75Max** (y modelos afines con pantalla TFT 128×128).

---

## 🎯 Épica 1: Motor de Pantalla y Procesamiento de GIFs (Display Engine)

- [x] **EP1-1: Downsampling inteligente de fotogramas (> 255 frames)** ✅ 2026-12-12 — auditoría y corrección de la acumulación de delays (independiente de fallos de decode, leftover plegado en el último frame), índices monótonos con primero/último incluidos; tests en `DisplayEncoderTests` (GIF 300 frames → 255, suma de delays preservada dentro del clamp 30–500 ms).
  - *Problema:* El firmware del teclado admite un máximo de 255 fotogramas por animación. Actualmente `DisplayEncoder` descarta los fotogramas después del 255, dejando animaciones largas cortadas por la mitad.
  - *Solución:* Implementar un algoritmo de salto uniforme de fotogramas (downsampling de framerate) con recálculo acumulativo del `delayMilliseconds` para que el GIF completo se reproduzca de principio a fin dentro del límite de 255 frames.
  - *Prioridad:* **Alta (P1)**

- [x] **EP1-2: Biblioteca de GIFs / Favoritos y Presets locales** ✅ 2026-12-12 — `GifLibraryStore`: copias en Application Support, miniaturas, favoritos y metadatos JSON; panel «Mis GIFs» en Display con carga en 1 clic.
  - *Problema:* Cada subida requiere buscar el archivo en Finder desde cero.
  - *Solución:* Añadir una pestaña/panel de "Mis GIFs" donde se guarden miniaturas de los GIFs subidos recientemente o marcados como favoritos para transferirlos con 1 solo clic.
  - *Prioridad:* **Alta (P1)**

- [x] **EP1-3: Editor de Encuadre Manual (Pan & Zoom)** ✅ 2026-12-12 — `CropTransform` (zoom 1–4×, pan acotado sin revelar bordes descubiertos) en `DisplayEncoder` con tests de rect puro; slider de zoom y arrastre en la preview (Stretch ignora el recorte, documentado).
  - *Problema:* Imágenes no cuadradas solo se ajustan en modo *Fit*, *Fill* (centrado fijo) o *Stretch*.
  - *Solución:* Controles visuales en la previsualización para recortar, acercar (zoom) y mover el área visible de la imagen o GIF antes de enviarlo a los 128×128 píxeles.
  - *Prioridad:* **Media (P2)**

- [x] **EP1-4: Control manual de velocidad y ajuste de delays (Playback Speed)** ✅ 2026-12-12 — `PlaybackSpeed` (0.5×/1×/1.5×/2×) y `normalizedDelayMilliseconds` (clamp 30–500 ms) con tests; picker en la UI con nota sobre la normalización del mínimo de 30 ms.
  - *Problema:* Algunos GIFs creados en web tienen delays de 0 o 10 ms que el firmware ralentiza o congela.
  - *Solución:* Deslizador de velocidad (0.5x, 1.0x, 1.5x, 2.0x) y normalizador de tiempos de fotograma (mínimo 30 ms según especificación de hardware).
  - *Prioridad:* **Media (P2)**

---

## ⚡ Épica 2: Soporte Inalámbrico y Driver 2.4G Dongle

- [x] **EP2-1: Implementación del Driver para Receptor 2.4G (`05AC:024F`)** ✅ 2026-12-12 — **validado en hardware real por el propietario**: iluminación aplicada por 2.4G (CLI `aulactl dongle rgb` estático rojo + pestaña Lighting de la app) y consulta de batería respondiendo (91%). `AulaDongleProtocol` (builders 32 B + checksum), `DongleKeyboardDriver` cableado en `KeyboardControl` para iluminación/ajustes/batería; pantalla y reloj siguen solo por USB-C (no documentados en 2.4G).
  - *Problema:* La aplicación actualmente solo envía configuraciones sobre el cable USB-C. Al conectar el receptor inalámbrico USB, la configuración se desactiva.
  - *Solución:* Implementar `DongleDriver` usando los endpoints documentados (`0xFF59` command page y `0xFF60` data page con reportes de 32 bytes y checksum).
  - *Funciones posibles sobre 2.4G:*
    - Consulta de nivel de batería en tiempo real (`20 01 ...`).
    - Control de iluminación RGB (modos 0-19, color, velocidad, brillo).
    - Ajuste de reposo (*sleep*) y modo juego.
  - *Prioridad:* **Alta (P1)**

- [x] **EP2-2: Notificaciones de batería baja del sistema** ✅ 2026-12-12 — `BatteryAlertMonitor` (umbral 15 %, histéresis 5 %, disparo único con re-armado, tests con polls scriptados) cableado en la app: sondeo por el dongle cada 60 s, aviso persistente en menú de barra + toast por debajo del 15 %. La consulta de batería 2.4G está validada en hardware (91 %); el disparo concreto <15 % no se observó en físico durante la prueba (batería alta), lógica cubierta por tests.
  - *Solución:* Monitor en segundo plano vía menú de barra de macOS con alerta al descender del 15% de batería.
  - *Prioridad:* **Baja (P3)**

---

- [ ] **EP2-3: Subida de pantalla por 2.4G (investigación — requiere captura)**
  - *Problema:* La pantalla y el reloj solo funcionan por USB-C. Por el dongle 2.4G no hay protocolo documentado de subida de imágenes (secuencia begin/chunk/end): los reportes son de 32 B (`0xFF59`/`0xFF60`) frente a los chunks de 4096 B de `0xFF68` en USB-C. Sin una captura real no se puede implementar sin inventar el protocolo.
  - *Solución:* Capturar el tráfico USB en Windows con el software oficial de AULA/Epomaker subiendo un GIF con el teclado en modo 2.4G (el «Phase 4 capture plan» de `Docs/Hardware-Protocol-Notes.md`), documentar los layouts verificados y entonces implementar la subida por dongle en `DongleKeyboardDriver` con golden tests, igual que el resto de comandos 2.4G ya validados.
  - *Prioridad:* **Media (P2)** — bloqueado por la captura del propietario; USB-C cubre el caso de uso hoy (`aulactl screen <gif>`).

## 🎨 Épica 3: Interfaz de Usuario y Localización (UI / UX)

- [x] **EP3-1: Localización completa al Español** ✅ 2026-12-12 — catálogos `.xcstrings` en/es: AULAStudio 340 claves, AulaKit 70, AulaDesignSystem 14; literales SwiftUI verificados contra `.stringsdata` del compilador. Fuera de alcance deliberado: CLI `aulactl`, nombres técnicos `HIDUsage` y glifos en pantalla del teclado.
  - *Problema:* Toda la interfaz y cadenas de estado están en inglés.
  - *Solución:* Sistema de localización `.xcstrings` / strings nativas con soporte para Español e Inglés.
  - *Prioridad:* **Alta (P1)**

- [x] **EP3-2: Secciones pendientes en la navegación (Completar Placeholders)** ✅ 2026-12-12 (solo Profiles, como pedía el backlog) — `ProfileStore` + `ProfilesView`: snapshots de iluminación y ajustes persistidos en JSON, built-ins Default/Gaming, CRUD completo. El snapshot incluye también fit, velocidad, recorte y último GIF de Display vía `DisplayPreferences` (2026-12-12). Keymap/Macros/Firmware siguen como placeholder.
  - *Problema:* Las pestañas `Keymap`, `Macros`, `Profiles` y `Firmware` son vistas estáticas de *Upcoming feature*.
  - *Solución:* Implementar al menos la sección de **Perfiles (Profiles)** para guardar configuraciones de color y pantalla según la tarea del usuario.
  - *Prioridad:* **Media (P2)**

---

## 🖥️ Épica 4: Widgets y Datos del Sistema en Pantalla (System Widgets)

- [x] **EP4-1: Widget dinámico de Monitoreo de Sistema (CPU / RAM / Batería)** ✅ 2026-12-12 — generador puro `SystemWidgetRenderer` (tests de píxeles) + panel en Display con sampler real (CPU por ticks Mach, memoria por `vm_statistics64`, batería del teclado o del Mac). Temperatura: `nil` (sin API pública limpia; no se fabrica el dato).
  - *Solución:* Generador de fotogramas en vivo que renderice métricas del Mac (uso de procesador, memoria libre, temperatura) en un lienzo de 128×128 y lo envíe periódicamente a la pantalla del teclado.
  - *Prioridad:* **Media (P2)**

- [x] **EP4-2: Diseños de Reloj Personalizados (Custom Watchfaces)** ✅ 2026-12-12 — `WatchfaceRenderer` analógico y digital (CoreGraphics, fecha inyectada, tests deterministas) con preview y envío desde el panel de Display. El envío a la pantalla física comparte la ruta ya verificada de subida de GIFs.
  - *Solución:* Diseños analógicos y digitales personalizados renderizados por software.
  - *Prioridad:* **Baja (P3)**

---

## 🐞 Bugs y Casos de Borde Identificados

- [x] **BUG-1: Recuperación de estado en cancelación/desconexión abrupta de cable durante upload** ✅ 2026-12-12 — cleanup exactly-once en el catch: un único intento acotado (2 s, detached e inmune a la cancelación del caller) del `displayUploadFinish` ya verificado, sin enmascarar el error original; tests del seam (sin intento antes de empezar/tras finish, una sola vez pese a cancelación, time-bounded). La desconexión física real queda sin verificar (sin hardware en este entorno).
  - *Detalle:* Si se extrae el cable USB durante la transferencia de los 4096-byte chunks, `WiredKeyboardDriver` captura el error pero no emite el paquete de cierre `displayUploadEnd(slot:)`, pudiendo requerir reconexión física para que el microcontrolador salga del modo buffer.
  - *Solución:* Agregar un bloque de `cleanup` con timeout resiliente en el defer del driver.
  - *Prioridad:* **Alta (P1)**

- [x] **BUG-2: Clamp de delay para GIFs muy veloces** ✅ 2026-12-12 — se mantiene el mínimo de 30 ms documentado del firmware (no se inventa un mínimo menor); `normalizedDelayMilliseconds` + nota en la UI sobre la normalización a 30 ms.
  - *Detalle:* En `DisplayEncoder.delayByte`, el rango está restringido rígidamente a `30...500` ms en saltos de 2 ms. Animaciones de alta velocidad (ej. 20 ms) se ralentizan un 50%.
  - *Solución:* Ajustar el umbral mínimo seguro permitido por el hardware o alertar en la UI sobre la normalización del framerate.
  - *Prioridad:* **Media (P2)**

- [x] **BUG-3: Persistencia de estado de ventana e importación** ✅ 2026-12-12 — se persisten último GIF (relativo a la biblioteca), FitMode, velocidad y recorte en UserDefaults y se restauran al aparecer Display.
  - *Detalle:* Si cierras y vuelves a abrir la app, la pantalla del visor de GIFs se reinicia a vacío.
  - *Solución:* Recordar el último GIF seleccionado o cargado en la sesión anterior.
  - *Prioridad:* **Baja (P3)**
