#!/bin/bash
# devclean-watch — descobre o que está comendo o disco e acompanha o crescimento ao longo do tempo.
#
# Não apaga nada do seu disco. A única coisa que grava são os próprios snapshots,
# em ~/.devclean/history. Compatível com o bash 3.2 do macOS.
#
# Uso:
#   devclean-watch.sh now [-t HORAS] [-d NÍVEL] [-m MB] [-M]
#       investiga o que foi CRIADO nas últimas HORAS (padrão 24). Com -M considera
#       também arquivos modificados (pega VMs e bancos que crescem sem ser recriados).
#   devclean-watch.sh snapshot [--if-ac]
#       registra o tamanho das pastas e o espaço livre agora
#   devclean-watch.sh history
#       linha do tempo do espaço livre e do swap: mostra QUANDO o disco encheu
#   devclean-watch.sh diff [-t HORAS] [-m MB]
#       o que mais cresceu entre o snapshot mais antigo das últimas HORAS e o mais recente
#   devclean-watch.sh install [HORAS]
#       agenda um snapshot a cada HORAS (padrão 2), só quando o Mac está na tomada
#   devclean-watch.sh uninstall
#       remove o agendamento

set -u

OS="$(uname -s)"
HIST="$HOME/.devclean/history"
LABEL="dev.vinicius.devclean.watch"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/devclean-watch.log"
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

# Pastas cujos filhos diretos entram em cada snapshot.
PARENTS=(
  "$HOME" "$HOME/Library" "$HOME/Library/Application Support" "$HOME/Library/Caches"
  "$HOME/Library/Containers" "$HOME/Library/Group Containers" "$HOME/Library/Logs"
  "$HOME/Library/Developer" "$HOME/Library/Developer/Xcode"
  "$HOME/Library/Developer/CoreSimulator" "$HOME/Library/Developer/CoreSimulator/Devices"
  "$HOME/Developer" "$HOME/.cache" "$HOME/.gradle" "$HOME/.claude" "$HOME/.codex"
  "/Library" "/Applications" "/private/var" "/private/var/vm" "/opt" "/usr/local"
)

usage() { sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }
die() { echo "$*" >&2; exit 2; }
isnum() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }
section() { printf '\n== %s ==\n' "$1"; }

human() {
  awk -v k="$1" 'BEGIN{
    s = (k < 0) ? "-" : ""; a = (k < 0) ? -k : k;
    if (a >= 1048576) printf "%s%.1f GB", s, a/1048576;
    else if (a >= 1024) printf "%s%.0f MB", s, a/1024;
    else printf "%s%d KB", s, a }'
}

signed() {
  awk -v k="$1" 'BEGIN{
    s = (k > 0) ? "+" : ((k < 0) ? "-" : ""); a = (k < 0) ? -k : k;
    if (a >= 1048576) printf "%s%.1f GB", s, a/1048576;
    else if (a >= 1024) printf "%s%.0f MB", s, a/1024;
    else printf "%s%d KB", s, a }'
}

tilde() { case "$1" in "$HOME"/*) printf '%s' "~${1#$HOME}" ;; *) printf '%s' "$1" ;; esac; }

hours_ago() { # <horas> <formato do date>
  if [ "$OS" = Darwin ]; then date -v-"$1"H "+$2"; else date -d "$1 hours ago" "+$2"; fi
}

free_kb() { df -Pk "$HOME" 2>/dev/null | awk 'NR==2{print $4}'; }

swap_used_mb() {
  sysctl vm.swapusage 2>/dev/null | awk '{
    for (i = 1; i <= NF; i++) if ($i == "used") { v = $(i + 2); sub(/M.*/, "", v); printf "%d", v } }'
}

# Dicas pelo caminho: o que costuma ser aquilo e o que fazer.
hint_for() {
  case "$1" in
    *DerivedData*)           echo "build do Xcode: o devclean limpa" ;;
    *CoreSimulator*)         echo "simuladores: xcrun simctl delete unavailable" ;;
    *colima*)                echo "VM Docker: docker system prune -a (com a VM ligada)" ;;
    *com.docker.docker*)     echo "Docker Desktop" ;;
    *.ollama*)               echo "modelos do Ollama: ollama list" ;;
    *huggingface*)           echo "modelos do Hugging Face" ;;
    *worktrees*) echo "worktrees de agentes: o devclean remove as seguras" ;;
    *node_modules*)          echo "dependências npm" ;;
    *.gradle*)               echo "cache do Gradle: o devclean limpa" ;;
    */Library/Logs*|*/private/var/log*) echo "logs: algo pode estar em loop; veja o maior arquivo" ;;
    */private/var/vm*)       echo "swap e sleepimage: falta de memória RAM" ;;
    */private/var/folders*)  echo "temporários do sistema e dos apps" ;;
    */Library/Updates*)      echo "atualização do macOS baixada" ;;
    */.claude*|*/.codex*)    echo "histórico de sessões de agentes" ;;
    *Caches*|*.cache*)       echo "cache: em geral recriável" ;;
  esac
}

# ---------- varredura de arquivos novos ----------
# Saída: blocos de 512 bytes|caminho (espaço realmente alocado, não o tamanho lógico)
scan_new() { # <raiz> <desde> <b|m>
  if [ "$OS" = Darwin ]; then
    find "$1" -xdev -type f "-newer${3}t" "$2" -exec stat -f '%b|%N' {} + 2>/dev/null
  else
    find "$1" -xdev -type f "-newer${3}t" "$2" -printf '%b|%p\n' 2>/dev/null
  fi
}

scan_big() { # <raiz> <minutos> <MB>
  if [ "$OS" = Darwin ]; then
    find "$1" -xdev -type f -mmin -"$2" -size +"$3"M -exec stat -f '%b|%N' {} + 2>/dev/null
  else
    find "$1" -xdev -type f -mmin -"$2" -size +"$3"M -printf '%b|%p\n' 2>/dev/null
  fi
}

# Agrupa por pasta até N níveis abaixo da raiz. Saída: kb|arquivos|pasta
aggregate() { # <raiz> <nível>
  awk -F'|' -v root="$1" -v depth="$2" '
    {
      blocks = $1
      path = $0; sub(/^[0-9]+\|/, "", path)
      if (index(path, root "/") != 1) next
      rel = substr(path, length(root) + 2)
      n = split(rel, parts, "/")
      k = depth; if (k > n - 1) k = n - 1
      key = root
      for (i = 1; i <= k; i++) key = key "/" parts[i]
      sum[key] += blocks * 512; cnt[key]++
    }
    END { for (key in sum) printf "%.0f|%d|%s\n", sum[key] / 1024, cnt[key], key }'
}

# ---------- now ----------
cmd_now() {
  local hours=24 depth=4 min_mb=100 tf="" since verb r d agg lines kb n key h sw vmkb
  while [ $# -gt 0 ]; do
    case "$1" in
      -t) hours="${2:?faltou HORAS}"; shift ;;
      -d) depth="${2:?faltou NÍVEL}"; shift ;;
      -m) min_mb="${2:?faltou MB}"; shift ;;
      -M) tf=m ;;
      *) die "Opção desconhecida: $1" ;;
    esac
    shift
  done
  isnum "$hours" && isnum "$depth" && isnum "$min_mb" || die "-t, -d e -m precisam ser números."
  [ "$hours" -ge 1 ] || die "-t precisa ser 1 ou mais."

  since="$(hours_ago "$hours" '%Y-%m-%d %H:%M:%S')"
  if [ -z "$tf" ]; then
    if find / -maxdepth 0 -newerBt '2000-01-01 00:00:00' >/dev/null 2>&1; then tf=B; else tf=m; fi
  fi
  if [ "$tf" = B ]; then verb="criados"; else verb="criados ou modificados"; fi

  echo "devclean-watch — $(date '+%F %T') — últimas ${hours} h (desde ${since})"

  section "Disco"
  df -h "$HOME" 2>/dev/null | awk 'NR==2{print "  " $3 " usados, " $4 " livres (" $5 " cheio)"}'

  sw="$(swap_used_mb)"
  if [ -n "$sw" ]; then
    section "Memória virtual (swap)"
    echo "  em uso: $(human $((sw * 1024)))"
    vmkb=$(du -sk /private/var/vm 2>/dev/null | cut -f1)
    [ -n "$vmkb" ] && echo "  arquivos em /private/var/vm: $(human "$vmkb")"
    if [ "$sw" -ge 4096 ]; then
      echo "  → swap alto vem de falta de RAM: modelos locais (Ollama), VMs (Colima) e vários agentes ao mesmo tempo."
      echo "  → ele devolve o espaço sozinho quando a pressão de memória cai ou ao reiniciar."
    fi
  fi

  if command -v tmutil >/dev/null 2>&1; then
    section "Snapshots locais do Time Machine"
    n=$(tmutil listlocalsnapshots / 2>/dev/null | grep -c 'com.apple')
    echo "  ${n} snapshot(s). O macOS libera sozinho quando falta espaço, mas o espaço livre fica menor até lá."
    [ "${n:-0}" -gt 0 ] && echo "  → liberar agora: sudo tmutil thinlocalsnapshots / 50000000000 4"
  fi

  if command -v lsof >/dev/null 2>&1; then
    lines="$(lsof -nP +L1 2>/dev/null | awk 'NR > 1 && $7 ~ /^[0-9]+$/ && $7 >= 104857600 {
        name = ""; for (i = 10; i <= NF; i++) name = name (i > 10 ? " " : "") $i
        printf "%.0f|%s|%s|%s\n", $7 / 1024, $1, $2, name }' | sort -t'|' -k1,1 -rn | head -n 10)"
    if [ -n "$lines" ]; then
      section "Arquivos apagados que ainda ocupam espaço (abertos por um processo)"
      printf '%s\n' "$lines" | while IFS='|' read -r kb proc pid name; do
        printf '  %9s  %s (pid %s)  %s\n' "$(human "$kb")" "$proc" "$pid" "$name"
      done
      echo "  → o espaço só volta quando o processo fecha o arquivo: encerre o app ou reinicie o serviço."
    fi
  fi

  section "Locais do sistema"
  for r in "/Library/Updates" "/macOS Install Data" "/private/var/folders" "/private/var/log" \
           "/private/var/vm" "/cores" "/Library/Caches" "/Library/Logs" "/Library/Developer"; do
    [ -e "$r" ] || continue
    kb=$(du -sk "$r" 2>/dev/null | tail -n 1 | cut -f1)
    [ "${kb:-0}" -ge $((min_mb * 1024)) ] || continue
    printf '  %9s  %s\n' "$(human "$kb")" "$r"
    h="$(hint_for "$r")"; [ -n "$h" ] && printf '             → %s\n' "$h"
  done

  echo >&2
  echo "Varrendo arquivos ${verb} desde ${since}… pode levar alguns minutos." >&2

  agg=""
  local roots="$HOME"
  for r in /Library /private/var /opt /usr/local /Applications /Users/Shared; do
    [ -d "$r" ] && roots="$roots"$'\n'"$r"
  done
  while IFS= read -r r; do
    d="$depth"; [ "$r" != "$HOME" ] && [ "$d" -gt 3 ] && d=3
    lines="$(scan_new "$r" "$since" "$tf" | aggregate "$r" "$d")"
    [ -n "$lines" ] && agg="$agg$lines"$'\n'
  done <<< "$roots"

  local total_kb total_n
  total_kb=$(printf '%s' "$agg" | awk -F'|' '{ s += $1 } END { printf "%.0f", s }')
  total_n=$(printf '%s' "$agg" | awk -F'|' '{ s += $2 } END { printf "%.0f", s }')
  section "Arquivos ${verb} nas últimas ${hours} h: $(human "${total_kb:-0}") em ${total_n:-0} arquivos"
  if [ "${total_n:-0}" -eq 0 ]; then
    echo "  nada encontrado. Se isso parece errado, tente -M (usa a data de modificação)."
  else
    printf '%s' "$agg" | sort -t'|' -k1,1 -rn | head -n 30 | while IFS='|' read -r kb n key; do
      [ -n "$kb" ] && [ "$kb" -ge $((min_mb * 1024)) ] || continue
      printf '  %9s  %7s arq.  %s\n' "$(human "$kb")" "$n" "$(tilde "$key")"
      h="$(hint_for "$key")"; [ -n "$h" ] && printf '             → %s\n' "$h"
    done
  fi

  local big=""
  while IFS= read -r r; do
    lines="$(scan_big "$r" $((hours * 60)) "$min_mb")"
    [ -n "$lines" ] && big="$big$lines"$'\n'
  done <<< "$roots"
  section "Maiores arquivos tocados nas últimas ${hours} h (a partir de ${min_mb} MB)"
  if [ -z "$big" ]; then
    echo "  nenhum."
  else
    printf '%s' "$big" | grep . | sort -t'|' -k1,1 -rn | head -n 15 | while IFS='|' read -r blocks path; do
      printf '  %9s  %s\n' "$(human $((blocks / 2)))" "$(tilde "$path")"
    done
  fi

  echo
  echo "Dica: se 'Dados do Sistema' não bate com o que apareceu aqui, dê Acesso Total ao Disco ao Terminal"
  echo "(Ajustes do Sistema > Privacidade e Segurança) e rode de novo. Para acompanhar ao longo do tempo:"
  echo "  $0 install"
}

# ---------- snapshot ----------
measure_children() { # <pasta>: kb<TAB>caminho de cada filho direto
  local parent="$1"
  if [ "$parent" = "$HOME" ]; then
    find "$parent" -mindepth 1 -maxdepth 1 ! -name Library ! -name 'iCloud Drive*' -print0
  else
    find "$parent" -mindepth 1 -maxdepth 1 ! -name 'Mobile Documents' ! -name CloudStorage -print0
  fi 2>/dev/null | xargs -0 -n 1 -P 6 du -sk 2>/dev/null
}

cmd_snapshot() {
  local ifac=0 out parent sw
  while [ $# -gt 0 ]; do
    case "$1" in
      --if-ac) ifac=1 ;;
      *) die "Opção desconhecida: $1" ;;
    esac
    shift
  done
  if [ "$ifac" -eq 1 ] && [ "$OS" = Darwin ] && command -v pmset >/dev/null 2>&1; then
    pmset -g batt 2>/dev/null | head -n 1 | grep -q "AC Power" || exit 0
  fi
  mkdir -p "$HIST" || die "Não consegui criar $HIST"
  out="$HIST/$(date '+%Y%m%d-%H%M%S').tsv"
  sw="$(swap_used_mb)"
  {
    printf '#free_kb\t%s\n' "$(free_kb)"
    printf '#swap_mb\t%s\n' "${sw:-0}"
    for parent in "${PARENTS[@]}"; do
      [ -d "$parent" ] || continue
      measure_children "$parent"
    done
  } > "$out"
  find "$HIST" -maxdepth 1 -name '*.tsv' -mtime +30 -delete 2>/dev/null
  echo "Snapshot salvo: $(tilde "$out") — livre: $(human "$(free_kb)")"
}

# ---------- history ----------
cmd_history() {
  local f base ts free sw prev="" d mark
  ls "$HIST"/*.tsv >/dev/null 2>&1 || die "Sem snapshots ainda. Rode: $0 snapshot (ou $0 install)."
  printf '  %-12s %11s %12s %10s\n' "quando" "livre" "variação" "swap"
  for f in "$HIST"/*.tsv; do
    [ -f "$f" ] || continue
    base="$(basename "$f" .tsv)"
    ts="${base:6:2}/${base:4:2} ${base:9:2}:${base:11:2}"
    free="$(grep -m1 '^#free_kb' "$f" | cut -f2)"; free="${free:-0}"
    sw="$(grep -m1 '^#swap_mb' "$f" | cut -f2)"; sw="${sw:-0}"
    d=""; mark=""
    if [ -n "$prev" ]; then
      d="$(signed $((free - prev)))"
      [ $((free - prev)) -le -5242880 ] && mark="  ▼ queda grande"
    fi
    printf '  %-12s %11s %12s %10s%s\n' "$ts" "$(human "$free")" "$d" "$(human $((sw * 1024)))" "$mark"
    prev="$free"
  done
  echo
  echo "Para ver quem cresceu entre dois pontos: $0 diff -t HORAS"
}

# ---------- diff ----------
cmd_diff() {
  local hours=24 min_mb=200 from="" to="" files cutoff f base ff ft
  while [ $# -gt 0 ]; do
    case "$1" in
      -t) hours="${2:?faltou HORAS}"; shift ;;
      -m) min_mb="${2:?faltou MB}"; shift ;;
      --from) from="${2:?faltou o arquivo}"; shift ;;
      --to) to="${2:?faltou o arquivo}"; shift ;;
      *) die "Opção desconhecida: $1" ;;
    esac
    shift
  done
  isnum "$hours" && isnum "$min_mb" || die "-t e -m precisam ser números."

  if [ -z "$from" ] || [ -z "$to" ]; then
    files="$(ls "$HIST"/*.tsv 2>/dev/null)"
    [ -n "$files" ] || die "Sem snapshots ainda. Rode: $0 snapshot (ou $0 install)."
    to="$(printf '%s\n' "$files" | tail -n 1)"
    cutoff="$(hours_ago "$hours" '%Y%m%d-%H%M%S')"
    from=""
    while IFS= read -r f; do
      base="$(basename "$f" .tsv)"
      if [[ "$base" > "$cutoff" || "$base" == "$cutoff" ]]; then from="$f"; break; fi
    done <<< "$files"
    [ -n "$from" ] || from="$to"
  fi
  if [ "$from" = "$to" ]; then
    echo "Só há um snapshot na janela de ${hours} h. Rode de novo mais tarde, ou use -t com um valor maior."
    exit 0
  fi

  ff="$(grep -m1 '^#free_kb' "$from" | cut -f2)"; ft="$(grep -m1 '^#free_kb' "$to" | cut -f2)"
  echo "de $(basename "$from" .tsv) para $(basename "$to" .tsv)"
  echo "Espaço livre: $(human "${ff:-0}") → $(human "${ft:-0}") ($(signed $((${ft:-0} - ${ff:-0}))))"

  section "O que mais cresceu (a partir de ${min_mb} MB)"
  awk -F'\t' -v minkb=$((min_mb * 1024)) '
    FNR == NR { if ($0 !~ /^#/) old[$2] = $1; next }
    { if ($0 !~ /^#/) nw[$2] = $1 }
    END {
      n = 0
      for (p in nw)  all[p] = 1
      for (p in old) all[p] = 1
      for (p in all) { d[p] = (p in nw ? nw[p] : 0) - (p in old ? old[p] : 0); paths[++n] = p }
      for (i = 1; i <= n; i++) {
        p = paths[i]; best = 0
        # esconde a pasta-pai quando um filho já explica quase todo o crescimento
        for (j = 1; j <= n; j++) {
          q = paths[j]
          if (index(q, p "/") == 1 && d[q] > best) best = d[q]
        }
        if (d[p] >= minkb && best < 0.8 * d[p]) printf "%.0f\t%.0f\t%s\n", d[p], (p in nw ? nw[p] : 0), p
      }
    }' "$from" "$to" | sort -t"$(printf '\t')" -k1,1 -rn | head -n 25 |
  while IFS="$(printf '\t')" read -r delta now path; do
    printf '  %10s  (agora %s)  %s\n' "$(signed "$delta")" "$(human "$now")" "$(tilde "$path")"
    h="$(hint_for "$path")"; [ -n "$h" ] && printf '             → %s\n' "$h"
  done
}

# ---------- agendamento ----------
cmd_install() {
  local hours="${1:-2}"
  isnum "$hours" && [ "$hours" -ge 1 ] || die "HORAS precisa ser um número maior que 0."
  mkdir -p "$(dirname "$PLIST")" "$(dirname "$LOG")" "$HIST"
  cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$SELF</string>
    <string>snapshot</string>
    <string>--if-ac</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict><key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string></dict>
  <key>StartInterval</key><integer>$((hours * 3600))</integer>
  <key>RunAtLoad</key><true/>
  <key>LowPriorityIO</key><true/>
  <key>Nice</key><integer>10</integer>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict>
</plist>
EOF
  launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null
  launchctl bootstrap "gui/$(id -u)" "$PLIST" \
    && echo "Agendado: um snapshot a cada ${hours} h, só na tomada, em baixa prioridade. Log: $LOG"
  echo "Veja o histórico com: $0 history"
}

cmd_uninstall() {
  launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null
  rm -f "$PLIST" && echo "Agendamento removido. Os snapshots continuam em $HIST."
}

# ---------- despacho ----------
cmd="${1:-now}"
[ $# -gt 0 ] && shift
case "$cmd" in
  now|snapshot|history|diff|install|uninstall) "cmd_$cmd" "$@" ;;
  -h|--help|help) usage ;;
  *) die "Comando desconhecido: $cmd (use --help)" ;;
esac
