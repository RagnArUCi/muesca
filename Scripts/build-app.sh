#!/bin/bash
#
# Construye Muesca.app.
#
# SwiftPM da un ejecutable suelto; las APIs que usamos (SMAppService, EventKit,
# cámara, Llavero) exigen un bundle real con Info.plist, así que lo ensamblamos a
# mano. Funciona solo con Command Line Tools, sin Xcode.
#
# Uso:
#   Scripts/build-app.sh                 release → build/Muesca.app
#   Scripts/build-app.sh debug           compilación rápida
#   Scripts/build-app.sh release run     compila, instala en ~/Applications y relanza
#   Scripts/build-app.sh release install compila e instala sin relanzar

set -euo pipefail
CONFIG="${1:-release}"
ACTION="${2:-}"
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
APP="$ROOT/build/Muesca.app"

echo "▸ Compilando app ($CONFIG)…"
swift build -c "$CONFIG" --disable-sandbox 2>&1 | grep -v "search path '/Library/Developer/CommandLineTools/Developer" || true
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Muesca"
[ -f "$BIN" ] || { echo "✗ No está el binario en $BIN"; exit 1; }

echo "▸ Compilando puente de música (NowPlayingBridge.dylib)…"
mkdir -p "$ROOT/build"
clang -dynamiclib -fobjc-arc -O2 -arch arm64 -arch x86_64 -framework Foundation \
  "$ROOT/Helper/NowPlayingBridge.m" -o "$ROOT/build/NowPlayingBridge.dylib"

if [ ! -f "$ROOT/Resources/AppIcon.icns" ]; then
  echo "▸ Generando icono…"
  SET="$ROOT/build/AppIcon.iconset"; rm -rf "$SET"; mkdir -p "$SET"
  for sz in 16 32 128 256 512; do
    swift "$ROOT/Scripts/make-icon.swift" "$SET/icon_${sz}x${sz}.png" $sz
    swift "$ROOT/Scripts/make-icon.swift" "$SET/icon_${sz}x${sz}@2x.png" $((sz*2))
  done
  iconutil -c icns "$SET" -o "$ROOT/Resources/AppIcon.icns"
fi

echo "▸ Ensamblando bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Muesca"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/"
cp "$ROOT/build/NowPlayingBridge.dylib" "$APP/Contents/Resources/"

# Firma ad-hoc: sin ninguna firma macOS niega cámara/calendario y el login item.
echo "▸ Firmando (ad-hoc)…"
codesign --force --sign - "$APP/Contents/Resources/NowPlayingBridge.dylib"
codesign --force --deep --sign - "$APP"
echo "✓ $APP"

if [ "$ACTION" = "run" ] || [ "$ACTION" = "install" ]; then
  DEST="$HOME/Applications/Muesca.app"
  mkdir -p "$HOME/Applications"
  # Salida limpia primero (applicationWillTerminate: guarda datos y deja la pestaña
  # del navegador donde iba el mini). pkill solo si no se cerró en 3 s.
  if pgrep -x Muesca >/dev/null; then
    open -g "muesca://quit" 2>/dev/null || true
    for _ in 1 2 3 4 5 6; do pgrep -x Muesca >/dev/null || break; sleep 0.5; done
  fi
  pkill -x Muesca 2>/dev/null || true
  sleep 0.4
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  echo "✓ Instalada en $DEST"
  [ "$ACTION" = "run" ] && open "$DEST"
fi
