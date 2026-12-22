#!/bin/bash
# Compila o DevClean e monta o DevClean.app (assinatura ad-hoc, uso local).
# UNIVERSAL=1 gera um binário para Apple Silicon e Intel (exige o Xcode completo).
set -euo pipefail
VERSION="${VERSION:-1.6.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
cd "$(dirname "$0")/.."

build() {
  if [ "${UNIVERSAL:-0}" = 1 ]; then swift build -c release --arch arm64 --arch x86_64 "$@"
  else swift build -c release "$@"; fi
}
build
BIN_DIR="$(build --show-bin-path)"

rm -rf build/DevClean.app
mkdir -p build/DevClean.app/Contents/MacOS
cp "$BIN_DIR/DevClean" build/DevClean.app/Contents/MacOS/DevClean

# A CLI vai junto. Fica em Helpers com outro nome: em MacOS/ colidiria com o DevClean
# em discos que não diferenciam maiúsculas.
mkdir -p build/DevClean.app/Contents/Helpers
cp "$BIN_DIR/devclean-cli" build/DevClean.app/Contents/Helpers/devclean

# Icone: regenera o .icns a partir do .iconset quando o iconutil existir
# (assim basta editar Resources/AppIcon.svg e rodar make-icon.sh).
mkdir -p build/DevClean.app/Contents/Resources
if command -v iconutil >/dev/null 2>&1 && [ -d Resources/AppIcon.iconset ]; then
  iconutil -c icns Resources/AppIcon.iconset -o Resources/AppIcon.icns
fi
cp Resources/AppIcon.icns build/DevClean.app/Contents/Resources/AppIcon.icns

# Script de monitoramento (scripts/devclean-watch.sh): o app o copia para ~/.devclean/bin ao ativar o "Crescimento do disco".
cp scripts/devclean-watch.sh build/DevClean.app/Contents/Resources/devclean-watch.sh
chmod +x build/DevClean.app/Contents/Resources/devclean-watch.sh

cat > build/DevClean.app/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>DevClean</string>
  <key>CFBundleDisplayName</key><string>DevClean</string>
  <key>CFBundleIdentifier</key><string>dev.vinicius.devclean</string>
  <key>CFBundleExecutable</key><string>DevClean</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - build/DevClean.app/Contents/Helpers/devclean
codesign --force --sign - build/DevClean.app
echo "Pronto: $(pwd)/build/DevClean.app"
echo "Copie para /Applications e abra. Ele aparece so na barra de menu (sem icone no Dock)."
echo "Se o Finder ainda mostrar o icone antigo: touch /Applications/DevClean.app"
