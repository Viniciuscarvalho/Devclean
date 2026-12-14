#!/bin/bash
# Teste de fumaça do scripts/devclean.sh numa HOME falsa. Não toca no seu disco de verdade.
# Uso: tests/smoke.sh        (sai com 0 se tudo passar)
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/devclean.sh"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"
mkdir -p "$HOME"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); echo "  ok    $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FALHA $1"; }
exists()  { [ -e "$1" ]; }
check_kept()    { if exists "$1"; then ok "mantido: ${1#"$HOME"/}"; else fail "foi removido: ${1#"$HOME"/}"; fi; }
check_removed() { if exists "$1"; then fail "deveria ter sido removido: ${1#"$HOME"/}"; else ok "removido: ${1#"$HOME"/}"; fi; }

mk() { mkdir -p "$(dirname "$1")"; dd if=/dev/zero of="$1" bs=1k count="${2:-4}" 2>/dev/null; }
age() { find "$1" -exec touch -d "$2 days ago" {} + ; }

# ---------- fixtures ----------
# DerivedData: um projeto parado e um ativo (build recente dentro de Logs/)
DD="$HOME/Library/Developer/Xcode/DerivedData"
mk "$DD/Parado-abc/Build/o.o";  age "$DD/Parado-abc" 30
mk "$DD/Ativo-def/Build/o.o";   age "$DD/Ativo-def" 30
mk "$DD/Ativo-def/Logs/Build/hoje.log"                      # arquivo novo dentro do projeto

# Gradle: build cache sempre sai; modules-2 só com --gradle-deps; versão antiga sai
G="$HOME/.gradle/caches"
mk "$G/build-cache-1/x";  mk "$G/modules-2/files/y"; mk "$G/8.5/z"; age "$G/8.5" 60

# Sparkle: um antigo e um recente
SP="$HOME/Library/Caches/app.antigo/org.sparkle-project.Sparkle"
mk "$SP/Installation/a/update.zip"; age "$HOME/Library/Caches/app.antigo" 3
mk "$HOME/Library/Caches/app.novo/org.sparkle-project.Sparkle/Installation/b/update.zip"

# Versões do Claude Code: ficam as 2 mais novas; nome fora do padrão é ignorado
V="$HOME/.local/share/claude/versions"
for v in 2.1.99 2.1.100 2.1.345; do mk "$V/$v" 1; done
echo x > "$V/leia-me.txt"
age "$V/2.1.99" 10; age "$V/2.1.100" 10

# Fora do HOME: nunca pode ser tocado
OUT="$TMP/fora/importante.txt"
mk "$OUT"

# ---------- dry-run não apaga nada ----------
echo "dry-run"
"$SCRIPT" --no-worktrees >/dev/null 2>&1
check_kept "$DD/Parado-abc"
check_kept "$G/build-cache-1"
check_kept "$V/2.1.99"

# ---------- apply ----------
echo "apply"
"$SCRIPT" --apply --no-worktrees >/dev/null 2>&1
check_removed "$DD/Parado-abc"
check_kept    "$DD/Ativo-def"
check_removed "$G/build-cache-1"
check_removed "$G/8.5"
check_kept    "$G/modules-2"
check_removed "$SP"
check_kept    "$HOME/Library/Caches/app.novo/org.sparkle-project.Sparkle"
check_removed "$V/2.1.99"
check_kept    "$V/2.1.100"
check_kept    "$V/2.1.345"
check_kept    "$V/leia-me.txt"
check_kept    "$OUT"

echo "--gradle-deps"
"$SCRIPT" --apply --no-worktrees --gradle-deps >/dev/null 2>&1
check_removed "$G/modules-2/files"

# ---------- worktrees ----------
if command -v git >/dev/null 2>&1; then
  echo "worktrees"
  git config --global user.email t@t.t; git config --global user.name teste
  git config --global init.defaultBranch main
  git init -q --bare "$TMP/remoto.git"
  P="$HOME/Developer/proj"
  git init -q "$P"; echo a > "$P/a"; git -C "$P" add a; git -C "$P" commit -qm um
  git -C "$P" remote add origin "$TMP/remoto.git"; git -C "$P" push -q origin main 2>/dev/null
  W="$HOME/Developer/worktrees"
  git -C "$P" worktree add -q "$W/limpa" -b limpa
  git -C "$P" worktree add -q "$W/suja" -b suja
  git -C "$P" worktree add -q "$W/local" -b local
  git -C "$P" worktree add -q "$W/trancada" -b trancada
  git -C "$P" worktree lock "$W/trancada"
  echo mudanca > "$W/suja/a"                      # alteração não commitada
  echo b > "$W/local/b"; git -C "$W/local" add b; git -C "$W/local" commit -qm so-local   # commit só local
  for d in limpa suja local trancada; do age "$W/$d" 30; done
  "$SCRIPT" --apply --root "$HOME/Developer" >/dev/null 2>&1
  check_removed "$W/limpa"
  check_kept    "$W/suja"
  check_kept    "$W/local"
  check_kept    "$W/trancada"
  check_kept    "$P"
else
  echo "git não encontrado: pulando os testes de worktree"
fi

echo
echo "passou: $PASS   falhou: $FAIL"
[ "$FAIL" -eq 0 ]
