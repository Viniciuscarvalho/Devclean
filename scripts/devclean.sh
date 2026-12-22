#!/bin/bash
# devclean — limpeza de caches de desenvolvimento pela linha de comando.
#
# As regras vivem num lugar só: Sources/DevCleanCore. Este arquivo apenas encontra a CLI
# e repassa as opções, para comandos e agendamentos antigos continuarem funcionando.
#   scripts/devclean.sh --help
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HELPER="Contents/Helpers/devclean"

for bin in "${DEVCLEAN_BIN:-}" \
           "$ROOT/.build/release/devclean-cli" \
           "/Applications/DevClean.app/$HELPER" \
           "$HOME/Applications/DevClean.app/$HELPER"; do
  if [ -n "$bin" ] && [ -x "$bin" ]; then exec "$bin" "$@"; fi
done

echo "A CLI do DevClean não foi encontrada. Escolha um:" >&2
echo "  - instale o DevClean.app 1.6 ou mais novo em /Applications (ela vem dentro dele)" >&2
echo "  - no repositório: swift build -c release --product devclean-cli" >&2
exit 127
