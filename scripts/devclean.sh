#!/bin/bash
# devclean — limpeza segura de DerivedData e caches de desenvolvimento no macOS.
#
# Por padrão faz DRY-RUN (só mostra o que removeria). Use --apply para apagar.
# Compatível com o bash 3.2 que vem no macOS.
#
# Uso:
#   devclean.sh                      mostra o que seria removido
#   devclean.sh --apply              remove de fato
#   devclean.sh --apply --days 0     remove TODO o DerivedData e caches, sem filtro de idade
#   devclean.sh --apply --if-low 30  só roda se houver menos de 30 GB livres
#   devclean.sh --docker             inclui prune de imagens/cache de build antigos (nunca volumes)
#   devclean.sh --gradle-deps        inclui ~/.gradle/caches/modules-2 (rebaixa tudo depois)
#   devclean.sh --worktree-days N    worktrees git só saem se paradas há N dias (padrão 7)
#   devclean.sh --root PASTA         onde procurar repositórios git (repetível; padrão ~/Developer)
#   devclean.sh --no-worktrees       não mexe em worktrees
#   devclean.sh --sim-days N         remove simuladores desligados e sem uso há N dias (padrão: desligado)
#   devclean.sh --keep-versions N    versões do Claude Code que ficam (padrão 2)
#   devclean.sh --branches           limpeza normal + branches LOCAIS já mesclados (nunca mexe no remoto)
#   devclean.sh --repo PASTA         SÓ as branches deste projeto; não toca em mais nada (repetível)
#   devclean.sh --branch-days N      só branches paradas há N dias (padrão 14)
#   devclean.sh --branch-gone        inclui branches cujo remoto foi apagado (PR com squash)
#   devclean.sh --gc                 roda git gc nos repositórios depois (com --branches)
#   devclean.sh --install-agent      agenda execução DIÁRIA via launchd (10:17)
#   devclean.sh --agent-if-low N     com --install-agent: só limpa se houver menos de N GB livres (padrão 100)
#   devclean.sh --uninstall-agent    remove o agendamento

set -u

APPLY=0
DAYS=7            # DerivedData, caches do Claude e do SwiftPM: remove itens sem uso há N dias
GRADLE_DAYS=30    # Gradle: versões antigas, distribuições, JDKs e daemon
GRADLE_DEPS=0     # 1 = também apaga as dependências baixadas (modules-2)
TOOLS_DAYS=30     # pip, uv, Bun, Yarn, Cargo e logs: remove itens sem uso há N dias
WORKTREE_DAYS=7   # worktrees git: só remove as paradas há N dias
WORKTREES=1       # 0 = não mexe em worktrees
ROOTS=()          # pastas onde procurar repositórios git
IF_LOW=0          # 0 = sempre roda; N = só roda se houver menos de N GB livres
SIM_DAYS=0        # 0 = não mexe em simuladores; N = remove os desligados e parados há N dias
KEEP_VERSIONS=2   # versões do Claude Code que ficam (as mais novas)
AGENT_IF_LOW=100  # limite de GB livres usado pelo agente diário
BRANCHES=0        # 1 = limpa branches locais já mesclados (nunca roda sozinho: precisa de --branches)
BRANCH_DAYS=14    # só branches cuja última atualização tem pelo menos N dias
BRANCH_GONE=0     # 1 = inclui branches cujo remoto foi apagado (merge com squash)
GC=0              # 1 = git gc nos repositórios depois de limpar branches
REPOS=()          # --repo: age SÓ nas branches destes projetos (nenhum cache é tocado)
BACKUP_DAYS=30    # por quantos dias o backup de uma branch removida fica em refs/devclean/backup
DOCKER=0
FORCE=0
LABEL="dev.vinicius.devclean"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/devclean.log"
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
FREED_KB=0

usage() { sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }

while [ $# -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1 ;;
    --days) DAYS="${2:?faltou o número de dias}"; shift ;;
    --gradle-days) GRADLE_DAYS="${2:?faltou o número de dias}"; shift ;;
    --if-low) IF_LOW="${2:?faltou o número de GB}"; shift ;;
    --docker) DOCKER=1 ;;
    --gradle-deps) GRADLE_DEPS=1 ;;
    --sim-days) SIM_DAYS="${2:?faltou o número de dias}"; shift ;;
    --keep-versions) KEEP_VERSIONS="${2:?faltou o número}"; shift ;;
    --agent-if-low) AGENT_IF_LOW="${2:?faltou o número de GB}"; shift ;;
    --worktree-days) WORKTREE_DAYS="${2:?faltou o número de dias}"; shift ;;
    --no-worktrees) WORKTREES=0 ;;
    --branches) BRANCHES=1 ;;
    --repo) REPOS+=("${2:?faltou a pasta do projeto}"); BRANCHES=1; shift ;;
    --branch-days) BRANCH_DAYS="${2:?faltou o número de dias}"; shift ;;
    --branch-gone) BRANCH_GONE=1 ;;
    --gc) GC=1 ;;
    --root) ROOTS+=("${2:?faltou a pasta}"); shift ;;
    --force) FORCE=1 ;;
    --install-agent) MODE=install ;;
    --uninstall-agent) MODE=uninstall ;;
    -h|--help) usage ;;
    *) echo "Opção desconhecida: $1" >&2; exit 2 ;;
  esac
  shift
done

# ---------- agente launchd ----------
if [ "${MODE:-}" = install ]; then
  mkdir -p "$(dirname "$PLIST")" "$(dirname "$LOG")"
  cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$SELF</string>
    <string>--apply</string>
    <string>--if-low</string>
    <string>$AGENT_IF_LOW</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict><key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string></dict>
  <key>StartCalendarInterval</key>
  <dict><key>Hour</key><integer>10</integer><key>Minute</key><integer>17</integer></dict>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict>
</plist>
EOF
  launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null
  launchctl bootstrap "gui/$(id -u)" "$PLIST" && echo "Agente instalado: roda todo dia às 10:17 se houver menos de ${AGENT_IF_LOW} GB livres. Log: $LOG"
  exit 0
fi
if [ "${MODE:-}" = uninstall ]; then
  launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null
  rm -f "$PLIST" && echo "Agente removido."
  exit 0
fi

# ---------- utilidades ----------
size_kb() { [ -e "$1" ] && du -sk "$1" 2>/dev/null | cut -f1 || echo 0; }

human() {
  awk -v k="$1" 'BEGIN{
    if (k >= 1048576) printf "%.1f GB", k/1048576;
    else if (k >= 1024) printf "%.0f MB", k/1024;
    else printf "%d KB", k }'
}

free_gb() { df -Pk "$HOME" | awk 'NR==2{printf "%d", $4/1048576}'; }

# Só apaga caminhos dentro do HOME e nunca o próprio HOME.
safe_rm() {
  case "$1" in
    "$HOME"/?*) ;;
    *) echo "  RECUSADO (fora do HOME): $1" >&2; return 1 ;;
  esac
  rm -rf -- "$1"
}

# remove_item <caminho>: soma o tamanho e apaga (ou só lista, no dry-run)
remove_item() {
  local p="$1" kb
  kb=$(size_kb "$p")
  FREED_KB=$((FREED_KB + kb))
  if [ "$APPLY" -eq 1 ]; then
    safe_rm "$p" && echo "  removido  $(human "$kb")  $p"
  else
    echo "  removeria $(human "$kb")  $p"
  fi
}

# clean_children <dir> <dias>: remove filhos diretos sem modificação há mais de N dias (0 = todos)
clean_children() {
  local dir="$1" days="$2" p
  [ -d "$dir" ] || return 0
  if [ "$days" -eq 0 ]; then
    while IFS= read -r -d '' p; do remove_item "$p"; done \
      < <(find "$dir" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)
  else
    # "Em uso" = algo até 2 níveis abaixo foi modificado dentro da janela.
    # (A pasta do projeto no DerivedData quase não muda de data a cada build.)
    while IFS= read -r -d '' p; do
      [ -n "$(find "$p" -maxdepth 2 -mtime -"$days" -print 2>/dev/null | head -n 1)" ] && continue
      remove_item "$p"
    done < <(find "$dir" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)
  fi
}

# clean_glob <dir> <dias> <padrão>...: como clean_children, mas só nos filhos
# cujo nome casa com um dos padrões. dias=0 ignora a idade.
clean_glob() {
  local dir="$1" days="$2"; shift 2
  [ -d "$dir" ] || return 0
  local pat p
  for pat in "$@"; do
    while IFS= read -r -d '' p; do
      if [ "$days" -gt 0 ]; then
        [ -n "$(find "$p" -maxdepth 2 -mtime -"$days" -print 2>/dev/null | head -n 1)" ] && continue
      fi
      remove_item "$p"
    done < <(find "$dir" -mindepth 1 -maxdepth 1 -name "$pat" -print0 2>/dev/null)
  done
}

# clean_old_files <dir> <dias>: remove ARQUIVOS (não pastas) sem modificação há mais de N dias.
# Serve para logs, onde a pasta é recriada o tempo todo mas os arquivos antigos são lixo.
clean_old_files() {
  local dir="$1" days="$2" p
  [ -d "$dir" ] || return 0
  while IFS= read -r -d '' p; do remove_item "$p"; done \
    < <(find "$dir" -type f -mtime +"$days" -print0 2>/dev/null)
}

# app_running <padrão>: o app está aberto? (casa com o caminho do .app)
app_running() { pgrep -f "$1" >/dev/null 2>&1; }

# clean_app_caches <rótulo> <padrão do processo> <dir>...: caches do Chromium de um app,
# pulando se o app estiver aberto (a menos que --force).
clean_app_caches() {
  local label="$1" pattern="$2" d; shift 2
  if app_running "$pattern" && [ "$FORCE" -eq 0 ]; then
    echo "  $label está aberto, pulando (use --force para ignorar)."
    return 0
  fi
  for d in "$@"; do clean_children "$d" "$DAYS"; done
}

# clean_whole <caminho>: remove a pasta inteira
clean_whole() { [ -e "$1" ] && remove_item "$1"; }

# clean_sparkle: pacotes de atualização baixados pelo Sparkle (WhatsApp, Slack, etc.).
# Ficam em ~/Library/Caches/<app>/org.sparkle-project.Sparkle e são lixo depois de instalados.
# Pula o que teve atividade no último dia (uma atualização pode estar em andamento).
clean_sparkle() {
  local base="$HOME/Library/Caches" p
  [ -d "$base" ] || return 0
  while IFS= read -r -d '' p; do
    [ -n "$(find "$p" -maxdepth 3 -mtime -1 -print 2>/dev/null | head -n 1)" ] && continue
    remove_item "$p"
  done < <(find "$base" -mindepth 2 -maxdepth 2 -type d -name 'org.sparkle-project.Sparkle' -print0 2>/dev/null)
}

# clean_old_versions <dir> <manter> <dias>: em pastas cujos filhos são versões (2.1.345),
# mantém as <manter> mais novas e remove as demais, desde que paradas há <dias> dias.
# Só considera nomes no formato de versão: qualquer outra coisa é ignorada.
clean_old_versions() {
  local dir="$1" keep="$2" days="$3" n=0 name p
  [ -d "$dir" ] || return 0
  while IFS= read -r name; do
    n=$((n + 1))
    [ "$n" -le "$keep" ] && continue
    p="$dir/$name"
    [ -n "$(find "$p" -maxdepth 0 -mtime -"$days" -print 2>/dev/null)" ] && continue
    remove_item "$p"
  done < <(find "$dir" -mindepth 1 -maxdepth 1 -print 2>/dev/null | sed 's|.*/||' | grep -E '^[0-9]+(\.[0-9]+)*$' \
            | awk '{ k = ""; m = split($0, a, "."); for (i = 1; i <= m; i++) k = k sprintf("%06d.", a[i] + 0); print k "\t" $0 }' \
            | sort -r | cut -f2)
}

# clean_idle_simulators <dias>: simuladores DESLIGADOS e sem atividade há <dias> dias.
# Remove pelo simctl (nunca apagando a pasta à mão). Os que estão ligados ficam.
clean_idle_simulators() {
  local days="$1" udid dir kb
  command -v xcrun >/dev/null 2>&1 || { echo "  xcrun não encontrado, pulando."; return 0; }
  while IFS= read -r udid; do
    dir="$HOME/Library/Developer/CoreSimulator/Devices/$udid"
    [ -d "$dir" ] || continue
    [ -n "$(find "$dir" -maxdepth 3 -mtime -"$days" -print 2>/dev/null | head -n 1)" ] && continue
    kb=$(size_kb "$dir")
    FREED_KB=$((FREED_KB + kb))
    if [ "$APPLY" -eq 1 ]; then
      if xcrun simctl delete "$udid" >/dev/null 2>&1; then echo "  removido  $(human "$kb")  simulador $udid"
      else echo "  mantido   simulador $udid — o simctl recusou"; fi
    else
      echo "  removeria $(human "$kb")  simulador $udid"
    fi
  done < <(xcrun simctl list devices 2>/dev/null | grep '(Shutdown)' \
            | sed -n 's/.*(\([0-9A-Fa-f-]\{36\}\)).*/\1/p')
}

report() { # report <rótulo> <caminho>: só informa o tamanho, nunca apaga
  [ -e "$2" ] && printf '  %-10s %s\n' "$(human "$(size_kb "$2")")" "$1"
}

section() { printf '\n== %s ==\n' "$1"; }

# ---------- Branches locais já mesclados ----------
# Só roda com --branches (ou --repo). Nunca toca no remoto (sem push, sem fetch).
# Uma branch só é apagada se TODAS as condições valerem:
#   1. NÃO é a atual, nem está em nenhuma worktree, nem é protegida (main, master, develop, release/*…);
#   2. o commit dela já está dentro da branch base (origin/main ou main): nenhum commit se perde;
#      OU (só com --branch-gone) o remoto dela foi apagado, o que acontece em PRs com squash;
#   3. ela não foi atualizada nos últimos BRANCH_DAYS dias (uma branch recém-criada fica).
# Antes de apagar, o commit é guardado em refs/devclean/backup por BACKUP_DAYS dias, para o
# "git gc" não levá-lo embora. Cada remoção mostra o hash: git branch <nome> <hash>.

# Ref da branch base: origin/main (o que realmente foi mesclado) ou main local.
branch_base() { # <repo>
  local repo="$1" head b
  head=$(git -C "$repo" symbolic-ref --short -q refs/remotes/origin/HEAD 2>/dev/null)
  if [ -n "$head" ] && git -C "$repo" rev-parse -q --verify "refs/remotes/$head" >/dev/null 2>&1; then
    echo "$head"; return 0
  fi
  for b in main master; do
    if git -C "$repo" rev-parse -q --verify "refs/remotes/origin/$b" >/dev/null 2>&1; then echo "origin/$b"; return 0; fi
    if git -C "$repo" rev-parse -q --verify "refs/heads/$b" >/dev/null 2>&1; then echo "$b"; return 0; fi
  done
  return 0
}

branch_protected() { # <nome>
  case "$1" in
    main|master|develop|development|dev|trunk|staging|production|release/*|hotfix/*) return 0 ;;
  esac
  return 1
}

# Parada há pelo menos BRANCH_DAYS dias? Usa o reflog (quando a ref mudou pela última vez),
# porque uma branch nova criada de um commit antigo teria um commit antigo mesmo sendo nova.
branch_idle() { # <repo> <nome>
  local ts now
  ts=$(git -C "$1" reflog show --date=unix --format=%gd "refs/heads/$2" 2>/dev/null | head -n 1 | sed -n 's/.*@{\([0-9]*\)}.*/\1/p')
  [ -n "$ts" ] || ts=$(git -C "$1" log -1 --format=%ct "refs/heads/$2" 2>/dev/null)
  [ -n "$ts" ] || return 1
  now=$(date +%s)
  [ $(( (now - ts) / 86400 )) -ge "$BRANCH_DAYS" ]
}

# Backups: refs/devclean/backup/<epoch>-<hash>/<nome da branch>
expire_backups() { # <repo>
  local ref ts limit
  limit=$(( $(date +%s) - BACKUP_DAYS * 86400 ))
  while IFS= read -r ref; do
    ts="${ref#refs/devclean/backup/}"; ts="${ts%%-*}"
    case "$ts" in ''|*[!0-9]*) continue ;; esac
    [ "$ts" -lt "$limit" ] && git -C "$1" update-ref -d "$ref" 2>/dev/null
  done < <(git -C "$1" for-each-ref --format='%(refname)' refs/devclean/backup 2>/dev/null)
  return 0
}

branches_of_repo() { # <repo>
  local repo="$1" base basename checked merged line b track kind sha n=0 kept=0
  case "$repo" in "$HOME"/?*) ;; *) return 0 ;; esac   # nunca fora do HOME
  base=$(branch_base "$repo")
  echo "  $repo"
  if [ -z "$base" ]; then echo "    sem main/master para comparar, pulando"; return 0; fi
  basename="${base#origin/}"
  [ "$APPLY" -eq 1 ] && expire_backups "$repo"
  checked=$'\n'"$(git -C "$repo" worktree list --porcelain 2>/dev/null | sed -n 's|^branch refs/heads/||p')"$'\n'
  merged=$'\n'"$(git -C "$repo" branch --merged "$base" --format='%(refname:short)' 2>/dev/null)"$'\n'
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    b="${line%|*}"; track="${line##*|}"
    [ "$b" = "$basename" ] && continue
    branch_protected "$b" && continue
    case "$checked" in *$'\n'"$b"$'\n'*) continue ;; esac   # atual ou em alguma worktree
    kind=""
    case "$merged" in *$'\n'"$b"$'\n'*) kind="mesclada em $base" ;; esac
    if [ -z "$kind" ] && [ "$BRANCH_GONE" -eq 1 ] && [ "$track" = "[gone]" ]; then kind="remoto apagado"; fi
    [ -n "$kind" ] || continue
    if ! branch_idle "$repo" "$b"; then
      echo "    mantida   $b — atualizada há menos de ${BRANCH_DAYS} dias"
      kept=$((kept + 1)); continue
    fi
    sha=$(git -C "$repo" rev-parse --short "refs/heads/$b" 2>/dev/null)
    if [ "$APPLY" -eq 1 ]; then
      if ! git -C "$repo" update-ref "refs/devclean/backup/$(date +%s)-$sha/$b" "refs/heads/$b" 2>/dev/null; then
        echo "    mantida   $b — não consegui guardar o backup"
      elif git -C "$repo" branch -D "$b" >/dev/null 2>&1; then
        echo "    removida  $b ($kind) — recuperar: git branch $b $sha"
        n=$((n + 1))
      else
        echo "    mantida   $b — o git recusou"
      fi
    else
      echo "    removeria $b ($kind) [$sha]"
      n=$((n + 1))
    fi
  done < <(git -C "$repo" for-each-ref --format='%(refname:short)|%(upstream:track)' refs/heads 2>/dev/null)
  [ "$n" -eq 0 ] && [ "$kept" -eq 0 ] && echo "    nada para limpar"
  BRANCH_TOTAL=$((BRANCH_TOTAL + n))

  if [ "$GC" -eq 1 ]; then
    local before after
    before=$(size_kb "$repo/.git")
    if [ "$APPLY" -eq 1 ]; then
      git -C "$repo" worktree prune 2>/dev/null
      git -C "$repo" gc --quiet 2>/dev/null   # o backup em refs/devclean protege as branches removidas
      after=$(size_kb "$repo/.git")
      [ "$before" -gt "$after" ] && FREED_KB=$((FREED_KB + before - after))
      echo "    git gc: $(human "$before") → $(human "$after")"
    else
      echo "    rodaria git gc (.git hoje: $(human "$before"))"
    fi
  fi
  return 0
}

run_branches() {
  local repo root gitdir full
  section "Branches locais (mescladas, paradas há ${BRANCH_DAYS}+ dias; o remoto nunca é tocado)"
  export GIT_OPTIONAL_LOCKS=0
  BRANCH_TOTAL=0
  if [ "${#REPOS[@]}" -gt 0 ]; then
    for repo in "${REPOS[@]}"; do
      # caminho absoluto: "--repo ." precisa casar com a trava do HOME
      full=$(cd "$repo" 2>/dev/null && pwd) || full=""
      if [ -z "$full" ] || [ ! -d "$full/.git" ]; then
        echo "  $repo — não é a pasta principal de um repositório git" >&2; BAD_REPO=1; continue
      fi
      case "$full" in "$HOME"/?*) ;; *) echo "  $full — fora do HOME, recusado" >&2; BAD_REPO=1; continue ;; esac
      branches_of_repo "$full"
    done
  else
    [ "${#ROOTS[@]}" -eq 0 ] && ROOTS=("$HOME/Developer")
    FOUND=0
    for root in "${ROOTS[@]}"; do
      [ -d "$root" ] || continue
      while IFS= read -r -d '' gitdir; do
        FOUND=1
        branches_of_repo "$(dirname "$gitdir")"
      done < <(find "$root" -maxdepth 5 \( -name node_modules -o -name Pods -o -name .build \) -prune -o \
                    -type d -name .git -print0 -prune 2>/dev/null)
    done
    [ "$FOUND" -eq 0 ] && echo "  nenhum repositório encontrado em: ${ROOTS[*]} (use --root PASTA ou --repo PASTA)"
  fi
  echo "  Total de branches: ${BRANCH_TOTAL}. Branches só locais e não mescladas nunca são tocadas."
  [ "$BRANCH_GONE" -eq 1 ] && echo "  Dica: rode 'git fetch --prune' no projeto antes, para o git saber quais remotos foram apagados."
  return 0
}

summary() {
  section "Resumo"
  if [ "$APPLY" -eq 1 ]; then
    echo "  Liberado: ~$(human "$FREED_KB") — livre agora: $(free_gb) GB"
  else
    echo "  Seria liberado: ~$(human "$FREED_KB") — rode com --apply para executar."
  fi
}

# ---------- gatilho por espaço livre ----------
if [ "$IF_LOW" -gt 0 ]; then
  FREE=$(free_gb)
  if [ "$FREE" -ge "$IF_LOW" ]; then
    echo "$(date '+%F %T') Espaço livre: ${FREE} GB (limite ${IF_LOW} GB). Nada a fazer."
    exit 0
  fi
fi

echo "devclean — $(date '+%F %T') — modo: $([ "$APPLY" -eq 1 ] && echo APPLY || echo DRY-RUN) — livre: $(free_gb) GB"

# --repo: só as branches dos projetos pedidos. Nenhuma outra limpeza roda.
if [ "${#REPOS[@]}" -gt 0 ]; then
  command -v git >/dev/null 2>&1 || { echo "git não encontrado." >&2; exit 1; }
  BAD_REPO=0
  run_branches
  summary
  exit "$BAD_REPO"
fi

# ---------- Xcode ----------
section "Xcode: DerivedData (sem uso há ${DAYS} dias)"
if pgrep -x Xcode >/dev/null 2>&1 && [ "$FORCE" -eq 0 ]; then
  echo "  Xcode está aberto, pulando (use --force para ignorar)."
else
  clean_children "$HOME/Library/Developer/Xcode/DerivedData" "$DAYS"
fi

section "Xcode: caches auxiliares"
clean_children "$HOME/Library/Developer/Xcode/DocumentationCache" "$DAYS"
clean_children "$HOME/Library/Caches/com.apple.dt.Xcode" "$DAYS"
clean_children "$HOME/Library/Developer/CoreSimulator/Caches" "$DAYS"

section "Simuladores"
if command -v xcrun >/dev/null 2>&1; then
  if [ "$APPLY" -eq 1 ]; then xcrun simctl delete unavailable && echo "  simuladores obsoletos removidos"
  else echo "  rodaria: xcrun simctl delete unavailable"; fi
else
  echo "  xcrun não encontrado, pulando."
fi

# ---------- gerenciadores de pacote ----------
section "SwiftPM e CocoaPods (sem uso há ${DAYS} dias)"
clean_children "$HOME/Library/Caches/org.swift.swiftpm" "$DAYS"
clean_children "$HOME/Library/Caches/CocoaPods" "$DAYS"

# O ~/.gradle/caches/modules-2 recebe escrita a cada build, então uma regra de idade
# sobre os filhos de caches/ nunca o alcança. Por isso o Gradle vai em partes.
section "Gradle: build cache (recriado no próximo build)"
clean_glob "$HOME/.gradle/caches" 0 'build-cache*' 'transforms*' 'jars-*' 'journal-*' 'kotlin-dsl*' 'kotlin-profile*'

section "Gradle: versões antigas e daemon (sem uso há ${GRADLE_DAYS} dias)"
clean_glob "$HOME/.gradle/caches" "$GRADLE_DAYS" '[0-9]*'
clean_children "$HOME/.gradle/wrapper/dists" "$GRADLE_DAYS"
clean_children "$HOME/.gradle/jdks" "$GRADLE_DAYS"
clean_children "$HOME/.gradle/daemon" "$GRADLE_DAYS"
clean_children "$HOME/.gradle/native" "$GRADLE_DAYS"

section "Gradle: dependências (modules-2)"
if [ "$GRADLE_DEPS" -eq 1 ]; then
  clean_children "$HOME/.gradle/caches/modules-2" 0
else
  echo "  $(human "$(size_kb "$HOME/.gradle/caches/modules-2")") — use --gradle-deps para incluir (rebaixa tudo depois)."
fi

section "npm"
if command -v npm >/dev/null 2>&1; then
  before=$(size_kb "$HOME/.npm/_cacache")
  if [ "$APPLY" -eq 1 ]; then
    npm cache clean --force >/dev/null 2>&1
    after=$(size_kb "$HOME/.npm/_cacache")
    FREED_KB=$((FREED_KB + before - after))
    echo "  cache do npm limpo ($(human "$before") → $(human "$after"))"
  else
    FREED_KB=$((FREED_KB + before))
    echo "  limparia o cache do npm ($(human "$before"))"
  fi
fi

section "Homebrew"
if command -v brew >/dev/null 2>&1; then
  if [ "$APPLY" -eq 1 ]; then brew cleanup --prune=30 >/dev/null 2>&1 && echo "  brew cleanup --prune=30 executado"
  else brew cleanup --prune=30 -n 2>/dev/null | tail -n 3; fi
fi

# ---------- app do Claude ----------
section "Ferramentas de linguagem: pip, uv, Bun, Yarn e Cargo (sem uso há ${TOOLS_DAYS} dias)"
clean_children "$HOME/Library/Caches/pip" "$TOOLS_DAYS"
clean_children "$HOME/.cache/pip" "$TOOLS_DAYS"
clean_children "$HOME/.cache/uv" "$TOOLS_DAYS"
clean_children "$HOME/.bun/install/cache" "$TOOLS_DAYS"
clean_children "$HOME/Library/Caches/Yarn" "$TOOLS_DAYS"
clean_children "$HOME/.cargo/registry/cache" "$TOOLS_DAYS"
clean_children "$HOME/.cargo/registry/src" "$TOOLS_DAYS"
clean_children "$HOME/.cargo/git/checkouts" "$TOOLS_DAYS"

section "Logs e relatórios de crash (arquivos com mais de ${TOOLS_DAYS} dias)"
clean_old_files "$HOME/Library/Logs" "$TOOLS_DAYS"

section "Editores e apps: caches do Chromium (sem uso há ${DAYS} dias)"
APPS="$HOME/Library/Application Support"
clean_app_caches "VS Code" "Visual Studio Code.app" \
  "$APPS/Code/Cache" "$APPS/Code/CachedData" "$APPS/Code/CachedExtensionVSIXs" \
  "$APPS/Code/Code Cache" "$APPS/Code/GPUCache"
clean_app_caches "Cursor" "Cursor.app" \
  "$APPS/Cursor/Cache" "$APPS/Cursor/CachedData" "$APPS/Cursor/CachedExtensionVSIXs" \
  "$APPS/Cursor/Code Cache" "$APPS/Cursor/GPUCache"
clean_app_caches "Slack" "Slack.app" \
  "$APPS/Slack/Cache" "$APPS/Slack/Code Cache" "$APPS/Slack/GPUCache" \
  "$APPS/Slack/Service Worker/CacheStorage"
clean_app_caches "Chrome" "Google Chrome.app" "$HOME/Library/Caches/Google/Chrome"

section "App do Claude: caches do Chromium (sem uso há ${DAYS} dias)"
CLAUDE_DIR="$HOME/Library/Application Support/Claude"
for d in "Cache" "Code Cache" "GPUCache" "DawnGraphiteCache" "DawnWebGPUCache"; do
  clean_children "$CLAUDE_DIR/$d" "$DAYS"
done

# ---------- Atualizadores e versões antigas ----------
section "Pacotes de atualização baixados (Sparkle)"
clean_sparkle

section "Claude Code: versões antigas (ficam as ${KEEP_VERSIONS} mais novas)"
clean_old_versions "$HOME/.local/share/claude/versions" "$KEEP_VERSIONS" 3

if [ "$SIM_DAYS" -gt 0 ]; then
  section "Simuladores desligados e sem uso há ${SIM_DAYS} dias"
  clean_idle_simulators "$SIM_DAYS"
fi

# ---------- Git worktrees de execuções de agentes ----------
# Uma worktree só é removida se TODAS as condições valerem:
#   1. não está bloqueada (git worktree lock);
#   2. não tem alterações nem arquivos novos fora do .gitignore;
#   3. não tem commits que existam só nela (tudo já está em algum remoto);
#   4. não tem arquivo ignorado que só exista nela (.env, chaves…), fora o que é recriável;
#   5. nada foi modificado nela nos últimos WORKTREE_DAYS dias.
# A remoção usa "git worktree remove" SEM --force, que recusa por conta própria
# se achar algo que valha guardar. Os branches continuam no repositório.

# Arquivos ignorados pelo git (.env, chaves, notas) não aparecem no "git status" e somem junto com
# a worktree. Esta lista diz o que é recriável; qualquer outra coisa ignorada segura a worktree.
regenerable() { # <caminho relativo>
  local name="${1%/}"; name="${name##*/}"
  case "$name" in
    node_modules|Pods|.build|build|dist|out|target|DerivedData|.gradle|.kotlin|.next|.nuxt|.svelte-kit|.turbo|.vite|.parcel-cache|.expo|.dart_tool|.swiftpm|xcuserdata|.venv|venv|__pycache__|.pytest_cache|.mypy_cache|.ruff_cache|.cache|coverage) return 0 ;;
    .DS_Store|.eslintcache|next-env.d.ts|*.tsbuildinfo|*.pyc|*.log) return 0 ;;
  esac
  return 1
}

# Primeiro arquivo ignorado que só existe nesta worktree (vazio = nenhum).
# Uma cópia idêntica à do projeto principal não conta: nada se perde.
precious_ignored() { # <repo> <worktree>
  local entry rel
  while IFS= read -r -d '' entry; do
    case "$entry" in '!! '*) rel="${entry:3}" ;; *) continue ;; esac
    regenerable "$rel" && continue
    [ -f "$2/$rel" ] && [ ! -L "$2/$rel" ] && cmp -s "$2/$rel" "$1/$rel" && continue
    echo "$rel"; return 0
  done < <(git -C "$2" status --porcelain -z --ignored --untracked-files=normal 2>/dev/null)
}

# Avalia uma worktree e remove (ou só lista) se passar nas checagens.
evaluate_worktree() { # <repo> <worktree> <branch> <locked>
  local repo="$1" wt="$2" branch="$3" locked="$4" kb why="" state ahead ignored
  case "$wt" in "$HOME"/?*) ;; *) return 0 ;; esac   # nunca fora do HOME
  [ -d "$wt" ] || return 0
  if [ "$locked" -eq 1 ]; then
    why="bloqueada (git worktree lock)"
  elif ! state=$(git -C "$wt" status --porcelain --untracked-files=normal 2>/dev/null); then
    why="o git não conseguiu ler o estado"
  elif [ -n "$state" ]; then
    why="alterações não commitadas"
  elif ! ahead=$(git -C "$wt" log --oneline -n 1 HEAD --not --remotes 2>/dev/null); then
    why="o git não conseguiu ler os commits"
  elif [ -n "$ahead" ]; then
    why="commits que não estão em nenhum remoto"
  elif ignored=$(precious_ignored "$repo" "$wt") && [ -n "$ignored" ]; then
    why="arquivo ignorado pelo git que só existe aqui: $ignored"
  elif [ -n "$(find "$wt" -maxdepth 2 -mtime -"$WORKTREE_DAYS" -print 2>/dev/null | head -n 1)" ]; then
    why="atividade nos últimos ${WORKTREE_DAYS} dias"
  fi
  if [ -n "$why" ]; then
    echo "  mantida   $wt  [$branch] — $why"
    return 0
  fi
  kb=$(size_kb "$wt")
  if [ "$APPLY" -eq 1 ]; then
    if git -C "$repo" worktree remove "$wt" 2>/dev/null; then
      FREED_KB=$((FREED_KB + kb))
      echo "  removida  $(human "$kb")  $wt  [$branch]"
    else
      echo "  mantida   $wt  [$branch] — o git recusou a remoção"
    fi
  else
    FREED_KB=$((FREED_KB + kb))
    echo "  removeria $(human "$kb")  $wt  [$branch]"
  fi
}

# Lê "git worktree list --porcelain" de um repositório e avalia cada worktree vinculada.
worktrees_of_repo() { # <repo>
  local repo="$1" line wt="" branch="" locked=0 first=1
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) wt="${line#worktree }"; branch=""; locked=0 ;;
      "branch "*)   branch="${line#branch refs/heads/}" ;;
      "detached")   branch="(detached)" ;;
      "locked"*)    locked=1 ;;
      "")
        if [ -n "$wt" ]; then
          # o primeiro bloco é sempre a worktree principal: nunca se mexe nela
          if [ "$first" -eq 1 ]; then first=0; else evaluate_worktree "$repo" "$wt" "$branch" "$locked"; fi
          wt=""
        fi ;;
    esac
  done < <(git -C "$repo" worktree list --porcelain 2>/dev/null; echo)
  [ "$APPLY" -eq 1 ] && git -C "$repo" worktree prune 2>/dev/null
  return 0
}

if [ "$WORKTREES" -eq 1 ] && command -v git >/dev/null 2>&1; then
  section "Git worktrees (paradas há ${WORKTREE_DAYS} dias, limpas e sem commits fora do remoto)"
  export GIT_OPTIONAL_LOCKS=0   # status não pode tomar o lock do índice de um agente em execução
  [ "${#ROOTS[@]}" -eq 0 ] && ROOTS=("$HOME/Developer")
  FOUND=0
  for root in "${ROOTS[@]}"; do
    [ -d "$root" ] || continue
    # repositório principal = pasta com um DIRETÓRIO .git (worktrees vinculadas têm um arquivo .git)
    while IFS= read -r -d '' gitdir; do
      FOUND=1
      worktrees_of_repo "$(dirname "$gitdir")"
    done < <(find "$root" -maxdepth 5 \( -name node_modules -o -name Pods -o -name .build \) -prune -o \
                  -type d -name .git -print0 -prune 2>/dev/null)
  done
  [ "$FOUND" -eq 0 ] && echo "  nenhum repositório encontrado em: ${ROOTS[*]} (use --root PASTA)"
  echo "  Os branches continuam no repositório; só a cópia de trabalho é removida."
fi

if [ "$BRANCHES" -eq 1 ] && command -v git >/dev/null 2>&1; then run_branches; fi

# ---------- Docker / Colima (opt-in) ----------
if [ "$DOCKER" -eq 1 ]; then
  section "Docker (imagens e cache de build antigos; volumes são preservados)"
  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    docker system df
    if [ "$APPLY" -eq 1 ]; then
      docker builder prune -af --filter "until=168h"
      docker image prune -af --filter "until=720h"
      command -v colima >/dev/null 2>&1 && colima ssh -- sudo fstrim -a >/dev/null 2>&1
    else
      echo "  rodaria: docker builder prune (7 dias) e docker image prune (30 dias)"
    fi
  else
    echo "  daemon do Docker não está rodando (rode 'colima start' antes), pulando."
  fi
fi

# ---------- só relatório (nunca apaga) ----------
section "Só relatório — decida manualmente"
report "Xcode Archives (builds para a App Store)" "$HOME/Library/Developer/Xcode/Archives"
report "iOS DeviceSupport" "$HOME/Library/Developer/Xcode/iOS DeviceSupport"
report "CoreSimulator (dados dos simuladores)" "$HOME/Library/Developer/CoreSimulator"
report "Android SDK (system images)" "$HOME/Library/Android/sdk/system-images"
report "Emuladores Android (AVDs) — use Wipe Data no Device Manager" "$HOME/.android/avd"
report "VM do app Claude (gerenciada pelo app, não apague)" "$HOME/Library/Application Support/Claude/vm_bundles"
report "Maven (~/.m2/repository)" "$HOME/.m2/repository"
report "Kotlin/Native (~/.konan)" "$HOME/.konan"
report "Lixeira" "$HOME/.Trash"
report "Backups de iPhone e iPad" "$HOME/Library/Application Support/MobileSync/Backup"
report "Runtimes de simulador (/Library)" "/Library/Developer/CoreSimulator"
report "Docker Desktop" "$HOME/Library/Containers/com.docker.docker"
report "Hugging Face" "$HOME/.cache/huggingface"
report "Modelos Whisper" "$HOME/whisper-models"
report "Histórico do Claude Code" "$HOME/.claude/projects"
report "Versões de Node (nvm)" "$HOME/.nvm/versions"
report "Toolchains do Rust" "$HOME/.rustup/toolchains"
report "Colima (disco da VM Docker)" "$HOME/.colima"
report "Ollama (modelos)" "$HOME/.ollama"
# shellcheck disable=SC2088  # o til é texto do rótulo, não um caminho
report "~/.cache" "$HOME/.cache"

echo "  Para a lista completa do que ainda não é coberto: devclean-audit.sh"

summary
