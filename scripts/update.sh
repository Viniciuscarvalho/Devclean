#!/bin/bash
# Atualiza o DevClean: fecha o app, compila, troca o /Applications/DevClean.app e abre de novo.
# Rode de dentro do repositório:  ./scripts/update.sh
#
# Usa "mv" (não "cp") para não sobrar uma segunda cópia em build/, que o Spotlight
# indexaria e mostraria como app duplicado.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "1/4 Fechando o DevClean…"
pkill -x DevClean 2>/dev/null || true
sleep 1

echo "2/4 Compilando…"
./scripts/build-app.sh

echo "3/4 Trocando a versão em /Applications…"
rm -rf /Applications/DevClean.app
mv build/DevClean.app /Applications/DevClean.app
touch /Applications/DevClean.app   # força o Finder a recarregar o ícone

echo "4/4 Abrindo…"
open /Applications/DevClean.app

echo
echo "Pronto. Se o Spotlight ainda mostrar cópias antigas, confira com:"
echo "  mdfind \"kMDItemFSName == 'DevClean.app'\""
