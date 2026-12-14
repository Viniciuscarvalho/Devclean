#!/bin/bash
# devclean-audit — mostra onde está o espaço que o DevClean ainda NÃO cobre.
#
# SÓ LEITURA: não apaga, não move e não altera nada.
# Compatível com o bash 3.2 do macOS.
#
# Uso:
#   devclean-audit.sh            lista o que passa de 100 MB
#   devclean-audit.sh -m 500     só o que passa de 500 MB
#   devclean-audit.sh --big      inclui busca por arquivos acima de 1 GB na home (mais lento)
#
# Legenda:
#   N  seguro e recriável: candidato a entrar na limpeza recorrente
#   M  decisão sua: dados, modelos ou ambientes que custam tempo para refazer
#   C  o DevClean já limpa (aparece só para você ver quanto sobra)

set -u

MIN_MB=100
BIG=0
while [ $# -gt 0 ]; do
  case "$1" in
    -m) MIN_MB="${2:?faltou o valor em MB}"; shift ;;
    --big) BIG=1 ;;
    -h|--help) sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Opção desconhecida: $1" >&2; exit 2 ;;
  esac
  shift
done
case "$MIN_MB" in ''|*[!0-9]*) echo "O limite precisa ser um número em MB." >&2; exit 2 ;; esac
MIN_KB=$((MIN_MB * 1024))

RESULTS=""   # linhas: kb|classe|rótulo|caminhos|dica
KNOWN=""     # um grupo de caminhos (separados por ':') por linha
TAB="$(printf '\t')"

# ---------- utilidades ----------
human() {
  awk -v k="$1" 'BEGIN{
    if (k >= 1048576) printf "%.1f GB", k/1048576;
    else if (k >= 1024) printf "%.0f MB", k/1024;
    else printf "%d KB", k }'
}

expand() { case "$1" in "~"*) printf '%s' "$HOME${1#\~}" ;; *) printf '%s' "$1" ;; esac; }
tilde()  { case "$1" in "$HOME"/*) printf '%s' "~${1#$HOME}" ;; *) printf '%s' "$1" ;; esac; }

# Soma o tamanho de uma lista de caminhos separados por ':'
kb_of() {
  local total=0 p k arr
  IFS=':' read -r -a arr <<< "$1"
  for p in "${arr[@]}"; do
    p="$(expand "$p")"
    [ -e "$p" ] || continue
    k=$(du -sk "$p" 2>/dev/null | tail -n 1 | cut -f1)
    total=$((total + ${k:-0}))
  done
  echo "$total"
}

# Situação de um caminho frente à lista de candidatos:
#   0 = coberto (é um candidato ou está dentro de um)
#   2 = parcial (contém candidatos, mas tem mais coisa além deles)
#   1 = desconhecido
is_known() {
  local e="$1" line p arr partial=0
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    IFS=':' read -r -a arr <<< "$line"
    for p in "${arr[@]}"; do
      p="$(expand "$p")"
      [ "$p" = "$e" ] && return 0
      case "$e" in "$p"/*) return 0 ;; esac
      case "$p" in "$e"/*) partial=1 ;; esac
    done
  done <<< "$KNOWN"
  [ "$partial" -eq 1 ] && return 2
  return 1
}

section() { printf '\n== %s ==\n' "$1"; }

echo "devclean-audit — $(date '+%F %T') — limite: ${MIN_MB} MB (só leitura)"
df -h "$HOME" 2>/dev/null | awk 'NR==2{print "Disco: " $3 " usados, " $4 " livres (" $5 " cheio)"}'
echo "Medindo candidatos conhecidos… pode levar alguns minutos."

# ---------- candidatos: CLASSE|rótulo|caminhos separados por ':'|dica ----------
while IFS='|' read -r cls label paths hint; do
  [ -z "${cls:-}" ] && continue
  KNOWN="$KNOWN$paths"$'\n'
  kb=$(kb_of "$paths")
  if [ "$kb" -ge "$MIN_KB" ]; then
    RESULTS="$RESULTS$kb|$cls|$label|$paths|$hint"$'\n'
  fi
done <<'EOF'
N|Logs de apps e relatórios de crash|~/Library/Logs|apague o que tem mais de 30 dias
N|Cache do VS Code|~/Library/Application Support/Code/Cache:~/Library/Application Support/Code/CachedData:~/Library/Application Support/Code/CachedExtensionVSIXs:~/Library/Application Support/Code/Code Cache:~/Library/Application Support/Code/GPUCache|feche o editor antes
N|Cache do Cursor|~/Library/Application Support/Cursor/Cache:~/Library/Application Support/Cursor/CachedData:~/Library/Application Support/Cursor/CachedExtensionVSIXs:~/Library/Application Support/Cursor/Code Cache:~/Library/Application Support/Cursor/GPUCache|feche o editor antes
N|Cache do Slack|~/Library/Application Support/Slack/Cache:~/Library/Application Support/Slack/Code Cache:~/Library/Application Support/Slack/GPUCache:~/Library/Application Support/Slack/Service Worker/CacheStorage|feche o app antes
N|Cache do Chrome|~/Library/Caches/Google/Chrome|recriado ao navegar
N|Cache do pip|~/Library/Caches/pip:~/.cache/pip|pip cache purge
N|Cache do uv|~/.cache/uv|uv cache clean
N|Cache do Bun|~/.bun/install/cache|bun pm cache rm
N|Cache do Yarn|~/Library/Caches/Yarn|yarn cache clean
N|Registro e fontes do Cargo|~/.cargo/registry/cache:~/.cargo/registry/src:~/.cargo/git/checkouts|rebaixado no próximo cargo build
N|Caches do CoreSimulator|~/Library/Developer/CoreSimulator/Caches|recriado pelos simuladores
N|Navegadores do Playwright e Puppeteer|~/Library/Caches/ms-playwright:~/.cache/puppeteer|baixe de novo com npx playwright install (por isso só opt-in)
M|Simuladores (dados por dispositivo)|~/Library/Developer/CoreSimulator/Devices|xcrun simctl list devices; xcrun simctl delete <UDID> nos que não usa
M|Runtimes de simulador (fora da home)|/Library/Developer/CoreSimulator|xcrun simctl runtime list; remova pelo Xcode em Settings > Components
M|Xcode Archives|~/Library/Developer/Xcode/Archives|mantenha os que ainda vai enviar à App Store
M|iOS DeviceSupport|~/Library/Developer/Xcode/iOS DeviceSupport|recriado ao conectar o aparelho (leva alguns minutos)
M|Backups de iPhone e iPad|~/Library/Application Support/MobileSync/Backup|Finder > aparelho > Gerenciar Backups
M|Lixeira|~/.Trash|esvazie a Lixeira
M|Disco da VM Docker (Colima)|~/.colima|docker system prune -a, ou colima delete --data (apaga tudo)
M|Docker Desktop|~/Library/Containers/com.docker.docker|Docker Desktop > Troubleshoot > Clean / Purge data
M|Modelos do Ollama|~/.ollama|ollama list; ollama rm <modelo>
M|Modelos de transcrição (Whisper)|~/whisper-models|mantenha só os que usa
M|Hugging Face|~/.cache/huggingface|huggingface-cli delete-cache
M|Histórico do Claude Code|~/.claude/projects:~/.claude/shell-snapshots:~/.claude/todos|"cleanupPeriodDays": 30 em ~/.claude/settings.json
M|Histórico do Codex e do Gemini|~/.codex/sessions:~/.gemini/tmp|sessões antigas podem ir
M|Backups e temporários na home|~/.amazon-q.dotfiles.bak|confira e apague o que já foi migrado
M|Pastas soltas na home|~/SourcePackages|SourcePackages é cache do SwiftPM e pode ir
M|Versões de Node (nvm)|~/.nvm/versions|nvm ls; nvm uninstall <versão>
M|Toolchains do Rust|~/.rustup/toolchains|rustup toolchain list; rustup toolchain uninstall
M|Repositório do Maven|~/.m2/repository|rebaixa dependências no próximo build
M|Emuladores e imagens do Android|~/.android/avd:~/Library/Android/sdk/system-images|avdmanager delete avd -n <nome>
M|Cache do Dart e Flutter|~/.pub-cache|dart pub cache clean
C|Xcode DerivedData|~/Library/Developer/Xcode/DerivedData|o DevClean já limpa
C|Gradle|~/.gradle|o DevClean já limpa (modules-2 só com --gradle-deps)
C|npm|~/.npm|o DevClean já limpa
C|SwiftPM e CocoaPods|~/Library/Caches/org.swift.swiftpm:~/Library/Caches/CocoaPods|o DevClean já limpa
C|Homebrew|~/Library/Caches/Homebrew|o DevClean já limpa
C|App do Claude (caches)|~/Library/Application Support/Claude/Cache:~/Library/Application Support/Claude/Code Cache:~/Library/Application Support/Claude/GPUCache|o DevClean já limpa
EOF

print_group() { # $1 = classe
  printf '%s' "$RESULTS" | sort -t'|' -k1,1 -rn | awk -F'|' -v c="$1" '$2 == c' |
  while IFS='|' read -r kb cls label paths hint; do
    printf '  %9s  %s\n' "$(human "$kb")" "$label"
    printf '             %s\n' "$(printf '%s' "$paths" | sed 's/:/, /g')"
    [ -n "$hint" ] && printf '             → %s\n' "$hint"
  done
}

total_of() { printf '%s' "$RESULTS" | awk -F'|' -v c="$1" '$2 == c { s += $1 } END { printf "%d", s }'; }

N_KB=$(total_of N); M_KB=$(total_of M); C_KB=$(total_of C)

section "N — seguro e recriável: candidatos à limpeza recorrente ($(human "$N_KB"))"
if [ "$N_KB" -gt 0 ]; then print_group N; else echo "  nada acima do limite."; fi

section "M — decisão sua ($(human "$M_KB"))"
if [ "$M_KB" -gt 0 ]; then print_group M; else echo "  nada acima do limite."; fi

section "C — o DevClean já cobre ($(human "$C_KB") ainda ocupados)"
if [ "$C_KB" -gt 0 ]; then print_group C; else echo "  nada acima do limite."; fi

# ---------- descoberta: o que não está na lista ----------
# Pastas "parciais" (ex.: ~/.cache, que tem uv e huggingface na lista mas também
# outras coisas) são abertas para mostrar o que sobra dentro delas.
discover() { # $1 = pasta, $2 = quantas linhas, $3 = recuo, $4 = profundidade
  local dir="$1" n="$2" indent="${3:-}" depth="${4:-0}"
  [ -d "$dir" ] || return 0
  if [ "$dir" = "$HOME" ]; then
    find "$dir" -mindepth 1 -maxdepth 1 ! -name Library ! -name 'iCloud Drive*' -print0 2>/dev/null
  else
    find "$dir" -mindepth 1 -maxdepth 1 -print0 2>/dev/null
  fi | xargs -0 -n 1 -P 6 du -sk 2>/dev/null | sort -rn | head -n "$n" |
  while IFS="$TAB" read -r kb path; do
    [ "$kb" -ge "$MIN_KB" ] || continue
    is_known "$path"; rc=$?
    case "$rc" in
      0) tag="listado" ;;
      2) tag="parcial" ;;
      *) tag="NOVO   " ;;
    esac
    printf '%s  %9s  %s  %s\n' "$indent" "$(human "$kb")" "$tag" "$(tilde "$path")"
    if [ "$rc" -eq 2 ] && [ "$depth" -lt 2 ]; then
      discover "$path" 6 "$indent    " $((depth + 1))
    fi
  done
}

section "Maiores pastas na home (NOVO = fora da lista; parcial = tem itens listados e outros não)"
discover "$HOME" 25
section "Library/Caches"
discover "$HOME/Library/Caches" 12
section "Library/Application Support"
discover "$HOME/Library/Application Support" 12
section "Library/Containers e Group Containers"
discover "$HOME/Library/Containers" 8
discover "$HOME/Library/Group Containers" 8

# ---------- worktrees git vinculadas ----------
# Pergunta ao próprio git, então acha worktrees onde quer que estejam
# (dentro do repositório, em ~/.codex, numa pasta de agentes...).
ROOT="${DEVCLEAN_ROOT:-$HOME/Developer}"
if [ -d "$ROOT" ] && command -v git >/dev/null 2>&1; then
  section "Worktrees git vinculadas (repositórios em $(tilde "$ROOT"); nada é apagado)"
  export GIT_OPTIONAL_LOCKS=0
  WT_LIST=""
  while IFS= read -r -d '' gitdir; do
    repo="$(dirname "$gitdir")"
    first=1; wt=""
    while IFS= read -r line; do
      case "$line" in
        "worktree "*) wt="${line#worktree }" ;;
        "")
          if [ -n "$wt" ]; then
            if [ "$first" -eq 1 ]; then   # o primeiro bloco é a worktree principal
              first=0
            elif [ -d "$wt" ]; then
              kb=$(du -sk "$wt" 2>/dev/null | cut -f1)
              WT_LIST="$WT_LIST${kb:-0}|$wt"$'\n'
            fi
            wt=""
          fi ;;
      esac
    done < <(git -C "$repo" worktree list --porcelain 2>/dev/null; echo)
  done < <(find "$ROOT" -maxdepth 5 \( -name node_modules -o -name Pods -o -name .build \) -prune -o \
                -type d -name .git -print0 -prune 2>/dev/null)

  if [ -z "$WT_LIST" ]; then
    echo "  nenhuma worktree vinculada."
  else
    WT_TOTAL=$(printf '%s' "$WT_LIST" | awk -F'|' '{ s += $1 } END { printf "%d", s }')
    echo "  $(printf '%s' "$WT_LIST" | grep -c .) worktree(s), $(human "$WT_TOTAL") no total. As maiores:"
    printf '%s' "$WT_LIST" | sort -t'|' -k1,1 -rn | head -n 15 |
      while IFS='|' read -r kb path; do
        printf '  %9s  %s\n' "$(human "$kb")" "$(tilde "$path")"
      done
    echo "  → devclean.sh --apply remove sozinho as que estão limpas, sem commits fora do remoto e paradas há 7 dias"
  fi
fi

# ---------- Time Machine ----------
if command -v tmutil >/dev/null 2>&1; then
  section "Snapshots locais do Time Machine"
  SNAPS=$(tmutil listlocalsnapshots / 2>/dev/null | grep -c 'com.apple')
  echo "  ${SNAPS} snapshot(s) local(is)."
  if [ "${SNAPS:-0}" -gt 0 ]; then
    echo "  → o macOS libera sozinho quando falta espaço, mas o espaço livre mostrado fica menor até lá."
    echo "  → para liberar agora: sudo tmutil thinlocalsnapshots / 50000000000 4"
  fi
fi

# ---------- arquivos grandes (opcional) ----------
if [ "$BIG" -eq 1 ]; then
  section "Arquivos acima de 1 GB na home"
  find "$HOME" \( -path "$HOME/Library" -o -path "$HOME/.Trash" -o -path "$HOME/iCloud Drive*" -o -name node_modules \) -prune -o \
       -type f -size +1G -print0 2>/dev/null |
    xargs -0 -n 1 du -k 2>/dev/null | sort -rn | head -n 20 |
    while IFS="$TAB" read -r kb path; do
      printf '  %9s  %s\n' "$(human "$kb")" "$(tilde "$path")"
    done
fi

echo
echo "Nada foi apagado. Para limpar o que já está coberto: devclean.sh --apply"
