# AGENTS.md — Muesca

Reglas y hallazgos para cualquier IA (o persona) que retome este proyecto.
Léelo entero antes de cambiar código. Español en código, UI y commits; los
comentarios explican el *por qué*.

## Hallazgos que costaron una iteración (no los "arregles")

1. **MediaRemote no responde a apps normales desde macOS 15.4.** Un binario propio
   recibe `nil` de `MRMediaRemoteGetNowPlayingInfo`. `/usr/bin/perl` está en la
   lista blanca de Apple, así que la app lanza `perl -e` que carga
   `NowPlayingBridge.dylib` con `DynaLoader` y llama a `muesca_run`. Verificado en
   macOS 27.2 (2026-11-25): devuelve título, carátula y app de origen (Brave,
   Spotify). Si un día Apple cierra esta vía, la alternativa es AppleScript a
   Spotify/Música (pierde las webs). No sustituir por AppleScript "porque es más
   simple": el usuario quiere que detecte *todo* lo que suena.
2. **`@State` no compila con Command Line Tools en el SDK de macOS 27**: pasó a
   ser una macro cuyo plugin (`SwiftUIMacros`) solo trae Xcode. Usa `@Local`
   (`Support/Local.swift`), que envuelve un `@StateObject`. Lo mismo aplicaría a
   `@Observable`/`@Entry` si fallan: preferir `ObservableObject` + `@Published`.
3. **Ventana**: `NSPanel` sin bordes, `.nonactivatingPanel`, nivel `.mainMenu + 3`,
   tamaño fijo del notch desplegado. Plegado → `ignoresMouseEvents = true` (los
   clics atraviesan); desplegado → recibe ratón. El hover se detecta con monitores
   de eventos globales+locales (`mouseMoved`, `leftMouseDragged`…), **no** con un
   timer. Los monitores globales de ratón no necesitan permiso de Accesibilidad.
4. **Arrastre al notch**: durante `leftMouseDragged` se compara
   `NSPasteboard(name: .drag).changeCount` con el del `mouseDown`; solo cambia si
   se arrastra contenido (no al mover una ventana). Si el puntero entra en la zona
   imán (`dragRect`) el notch se abre en la Bandeja antes de soltar.
5. **Captura de pantalla**: el proceso de Claude no tiene permiso de grabación, así
   que `screencapture` falla. Para verificar el diseño: `open muesca://open/<tab>`
   y `open muesca://snapshot` → PNG en `~/Library/Application Support/Muesca/`.
   Ojo: en esas capturas algunos SF Symbols salen en blanco (artefacto de
   `cacheDisplay`); en pantalla sí se ven (comprobado con `ImageRenderer`).
6. **Pantalla completa**: se detecta buscando una ventana de capa 0 (no nuestra)
   con el marco exacto de la pantalla en `CGWindowListCopyWindowInfo`; se evalúa al
   cambiar de Space o de app activa, con 0,35 s de espera para que se asiente.
7. **Notch físico**: ancho = `screen.frame.width - auxiliaryTopLeftArea.width -
   auxiliaryTopRightArea.width`; alto = `safeAreaInsets.top`. Sin notch se dibuja
   uno de 190 pt del alto de la barra de menús.

8. **Mini reproductor de YouTube** (`App/MiniPlayer.swift`): la URL del vídeo se
   pide al navegador por AppleScript (permiso de Automatización, una vez). En
   WKWebView el reproductor incrustado (`/embed`) NO funciona (error 150/153 o se
   queda sin empezar con cualquier origen/Referer), y ni la página normal ni la
   móvil arrancan sin sesión: YouTube muestra "Accede para confirmar que no eres un
   bot" a un WebView nuevo. Se usa `/watch` con agente de Safari + CSS que deja solo
   el reproductor, y si aparece el muro (`playabilityStatus.status ==
   LOGIN_REQUIRED` o ese texto) el mini ofrece iniciar sesión una vez; las cookies
   persisten en `WKWebsiteDataStore.default()`. Un MP4 normal sí se reproduce (ojo:
   tarda ~5 s en arrancar; medir antes da falsos negativos). Diagnóstico:
   `muesca://mini-status` → `mini-status.json`.
   Trampa de AppleScript: dentro de `tell application "Brave Browser"`, la palabra
   `tab` es la clase "pestaña", no el tabulador; usar `character id 9`. Por eso el
   primer intento decía "No encontré una pestaña" aunque Brave sí devolvía el vídeo
   (2026-11-25). Cada búsqueda deja registro en `youtube-lookup.txt`.
9. **Ocultar el icono de la barra de menús** (`Pref.showMenuBarIcon`): asignar
   `NSStatusItem.isVisible` hace que AppKit escriba su autosave en UserDefaults, lo
   que dispara `UserDefaults.didChangeNotification` → `defaultsChanged()` otra vez →
   recursión infinita y crash (2026-11-26). Y el getter de `isVisible` no cambia al
   instante, así que compararlo no basta: se guarda el último valor aplicado
   (`appliedMenuBarIcon`) y se asigna en `DispatchQueue.main.async`. Sin icono, la
   salida a Ajustes es el engranaje del notch o reabrir la app
   (`applicationShouldHandleReopen`). Desde el proceso de Claude no se pueden contar
   las ventanas de la barra de menús (sin permiso de grabación): verificar a ojo.
10. **Mini sin fijar se perdía** (2026-12-07): al soltar el fijado queda en nivel
   `.normal`; un clic en otra app lo manda detrás y, como Muesca no tiene Dock ni
   ⌘⇥, no había forma de volver a él (y el botón "Mini" del notch se ocultaba con
   el mini abierto). Ahora `MiniPlayer.show()` lo trae al frente: botón "Ver mini"
   del notch, ítem del menú de la barra y ⌥⌘M (`toggleFromShortcut`: abre → trae al
   frente si está tapado → cierra si ya está delante o fijado).
11. **Varias instancias del navegador** (2026-12-16): `tell application id
   "com.brave.Browser"` habla con UNA sola instancia; si hay otro Brave abierto (uno
   lanzado por Playwright/pruebas, con `--disable-field-trial-config`…) contesta
   ese y el mini dice "No encontré una pestaña de YouTube". Por eso
   `YouTubeService` usa ScriptingBridge (`SBApplication(processIdentifier:)`) y
   pregunta a cada `NSRunningApplication` del bundle; guarda el PID de la pestaña
   para "volver al navegador" (`replaceTab`). Diagnóstico sin abrir el mini:
   `open muesca://yt-lookup` → `youtube-lookup.txt` (pestañas por PID + resultado).
   Además, con el mini abierto el notch muestra "Poner en mini" (cargar el vídeo
   nuevo) junto a "Ver mini", y ⌥⌘M carga el vídeo del navegador si está sonando.
12. **Anuncios en el mini** (`Services/AdBlock.swift`, ajuste `miniAdBlock`): un
   script al inicio del documento borra `adPlacements`/`playerAds`/`adSlots` de la
   respuesta del reproductor, más un plan B que salta el anuncio que se cuele. **No
   añadir `WKContentRuleList`** (bloqueo de dominios o CSS): se probó y no aporta en
   YouTube; las mediciones son muy ruidosas porque YouTube ralentiza un vídeo que se
   recarga muchas veces seguidas — medir con vídeos distintos y con/sin bloqueo.
   Prueba sin sonido: `open "muesca://mini?url=<youtube>&muted=1"` y
   `muesca://mini-status` (campo `ads`; "Patrocinado" en `txt` = anuncio en pantalla).
13. **Posición del mini → pestaña del navegador** (2026-12-16): al cerrar el mini
   (X, ⌥⌘M, cambiar de vídeo) la pestaña de origen pasa a `watch?v=…&t=<seg>` sin
   traer el navegador al frente, y si YouTube arranca solo en los 8 s siguientes se
   pausa (`pauseIfAutoplays`). Al salir de Muesca se usa la última posición guardada
   cada 5 s (`syncOnQuit`, síncrono). Por eso `build-app.sh` cierra con
   `muesca://quit` antes de `pkill`: SIGTERM no ejecuta `applicationWillTerminate`.

## Reglas

- Nada de sondeo innecesario: batería por `IOPSNotificationCreateRunLoopSource`,
  música por notificaciones de MediaRemote (agrupadas 120 ms en el helper). La
  única consulta periódica es `NSPasteboard.changeCount` cada 0,4 s (entero en
  memoria; macOS no avisa de cambios).
- Privacidad: el portapapeles ignora `org.nspasteboard.ConcealedType` y afines.
  La clave de Anthropic va al Llavero, nunca a UserDefaults ni a disco.
- Permisos (cámara, calendario, recordatorios) se piden al usar la función, nunca
  al arrancar.
- IA: HTTP directo a `https://api.anthropic.com/v1/messages`, cabecera
  `anthropic-version: 2026-10-21`, streaming SSE, `output_config.effort = low`,
  fallbacks de servidor (`server-side-fallback-2026-07-01`, `fallbacks: "default"`)
  en Opus 5.x/Fable/Sonnet 5.5. Modelo por defecto `claude-opus-5-5`.
- Build: siempre con `Scripts/build-app.sh` (firma ad-hoc obligatoria; sin firma
  macOS niega cámara, EventKit y login item).

## Cómo comprobar un cambio

```bash
Scripts/build-app.sh release run
open "muesca://open/home"; sleep 1; open "muesca://snapshot"
```

y abrir el PNG resultante. Para la música: `pgrep -lf NowPlayingBridge` debe
mostrar el proceso perl; `muesca://play-pause` alterna la reproducción.

## Estado y pendientes

- Vista de recordatorios (`CalendarService` ya los lee y completa; falta la UI).
- HUD propio de volumen/brillo (requiere ocultar el del sistema).
- Notificaciones de apps en el notch.
- Firma con Developer ID + notarización para distribuirla.
- Sin probar de punta a punta: AirDrop, cámara y la vuelta de la posición del mini a
  la pestaña real del navegador.

`CONTEXTO.md` (notas de la máquina de desarrollo) es solo local: está en `.gitignore`
porque este repositorio es público. No meter ahí nada que haga falta para compilar, ni
aquí nombres de clientes, rutas personales o datos del equipo.
