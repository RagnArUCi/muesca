# Muesca

App propia para macOS que convierte el notch del MacBook en una "isla dinámica"
útil. Alternativa de autoría propia a NotchBox (com.tinfine.NotchBox), sin
funciones de pago.

## Qué hace

| Función | Detalle |
|---|---|
| **Música en vivo** | Detecta al instante lo que suena en *cualquier* app o web (Spotify, Música, YouTube en Brave/Safari/Chrome, Podcasts, VLC…). Carátula, título, artista, app de origen, barra de progreso con arrastre, anterior/play/siguiente. Con el notch plegado muestra carátula + onda animada teñida con el color de la carátula. |
| **Mini reproductor de YouTube** | Botón "Mini" en el reproductor del notch (o ⌥⌘M) cuando suena un vídeo de YouTube en Brave/Chrome/Safari/Edge/Arc: lo abre en una minipantalla bajo el notch, en el mismo segundo, y pausa el navegador. Fijable encima de todo (todas las pantallas y Spaces), movible, redimensionable 16:9, y "volver al navegador" en el punto exacto. Si se suelta el fijado y queda detrás de otras ventanas, "Ver mini" en el notch, ⌥⌘M o el menú de la barra lo traen al frente; "Poner en mini" (o ⌥⌘M) cambia al vídeo que suene en el navegador. Bloquea los anuncios de YouTube (Ajustes › Música) y, al cerrarlo, la pestaña del navegador queda en el segundo donde ibas, pausada. La primera vez YouTube pide iniciar sesión dentro del mini. |
| **Bandeja (shelf)** | Arrastra archivos, imágenes o texto hacia el notch (se abre solo como un imán), quedan guardados y los sacas arrastrando a donde quieras. Mover todo al Escritorio, vaciar, abrir, mostrar en Finder. |
| **AirDrop** | Suelta archivos en la zona AirDrop del notch para enviarlos. |
| **Portapapeles** | Historial (texto, enlaces, imágenes, archivos, colores), búsqueda, filtros, fijar, vista previa, clic para copiar o arrastrar para pegar. Ignora contraseñas de gestores (tipos ocultos de nspasteboard.org). |
| **Notas y fragmentos** | Notas con autoguardado; fragmentos reutilizables por grupos (clic = copiar, arrastrar = soltar). |
| **Herramientas** | Temporizador, Pomodoro (encadena fases), cronómetro con vueltas, contador de agua diario, "días que faltan". El temporizador activo se ve en el notch plegado. |
| **Calendario y hora** | Eventos de hoy y mañana (EventKit), reloj 12/24 h. |
| **Batería** | % e icono en la cabecera; aviso en vivo al enchufar/desenchufar. |
| **Traductor** | Framework Translation de Apple: local, sin claves ni coste. |
| **Asistente IA** | Claude (API de Anthropic, streaming). Clave en el Llavero. |
| **Espejo** | Cámara en espejo; se apaga al salir de la pestaña. |
| **Apps** | Favoritas + buscador de aplicaciones. |
| **Web** | Mini navegador con marcadores (agente móvil para que quepa). |

Atajos globales (sin permiso de Accesibilidad): ⌥⌘N notch, ⌥⌘V portapapeles,
⌥⌘K IA, ⌥⌘T traductor, ⌥⌘Espacio play/pausa, ⌥⌘M mini reproductor.

Esquema de URL para Atajos/Raycast/scripts: `muesca://open[/pestaña]`,
`muesca://close`, `muesca://toggle[/pestaña]`, `muesca://play-pause`,
`muesca://next`, `muesca://previous`, `muesca://settings`, `muesca://snapshot`, `muesca://login/on|off` (abrir al iniciar sesión), `muesca://quit` (salir guardando), `muesca://menubar/on|off` (mostrar/ocultar el icono de la barra de menús), `muesca://mini` (abrir/cerrar mini reproductor; `?url=<youtube>&t=<seg>` para uno concreto), `muesca://mini-status`, `muesca://mini-login` y `muesca://yt-lookup` (diagnóstico).
Pestañas: home, shelf, clipboard, notes, tools, translate, ai, mirror, apps, web.

## Construir e instalar

Solo hace falta Command Line Tools (no Xcode):

```bash
Scripts/build-app.sh release run
```

Compila, ensambla `build/Muesca.app`, la copia a `~/Applications/Muesca.app` y la
lanza. `install` en vez de `run` instala sin lanzar; `debug` compila más rápido.

Datos del usuario: `~/Library/Application Support/Muesca/` (JSON + imágenes del
portapapeles + archivos creados por la bandeja). El icono de la barra de menús se
puede ocultar (Ajustes › General, o «Ocultar este icono» en su menú); sin él, los
Ajustes se abren con el engranaje del notch o volviendo a abrir la app. Ajustes: `UserDefaults` del
dominio `com.ragnaruci.muesca`. Clave de IA: Llavero, servicio
`com.ragnaruci.muesca`, cuenta `anthropic`.

## Arquitectura

```
Sources/Muesca/
  App/        AppDelegate (arranque, barra de menús, atajos, URL, pantalla completa)
              NotchWindowController (panel por pantalla, hover/arrastre/cierre)
              NotchViewModel (pestañas, tamaños, actividades en vivo)
  Services/   NowPlaying, Clipboard, Shelf, Notes, Tools, Battery, Calendar, AI, Apps
  Views/      NotchRootView (forma + plegado), ExpandedView (cabecera) y una vista por pestaña
  Support/    Persistence (Store + Pref), HotKeys (Carbon), Local (sustituto de @State)
Helper/NowPlayingBridge.m   dylib que lee MediaRemote desde /usr/bin/perl
Scripts/build-app.sh        build + bundle + firma ad-hoc + instalación
```

Ver `AGENTS.md` para las decisiones no obvias antes de tocar nada.

## Licencia

MIT. Ver [LICENSE](LICENSE).
