#!/bin/bash
# Teste de fumaça do scripts/devclean.sh numa HOME falsa. Não toca no seu disco de verdade.
# Uso: tests/smoke.sh        (sai com 0 se tudo passar)
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/devclean.sh"

TMP="$(cd "$(mktemp -d)" && pwd -P)"   # caminho real: no macOS /var é link para /private/var
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"
mkdir -p "$HOME"
export GIT_CONFIG_GLOBAL="$HOME/.gitconfig"   # nunca escreve na configuração de git de quem roda o teste

# Ferramentas que agem fora da HOME falsa (brew, simctl, npm…) viram stubs:
# rodar o teste no seu Mac não pode limpar nada de verdade.
mkdir -p "$TMP/bin"
for tool in brew xcrun npm docker colima; do printf '#!/bin/sh\nexit 0\n' > "$TMP/bin/$tool"; chmod +x "$TMP/bin/$tool"; done
export PATH="$TMP/bin:$PATH"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); echo "  ok    $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FALHA $1"; }
exists()  { [ -e "$1" ]; }
check_kept()    { if exists "$1"; then ok "mantido: ${1#"$HOME"/}"; else fail "foi removido: ${1#"$HOME"/}"; fi; }
check_removed() { if exists "$1"; then fail "deveria ter sido removido: ${1#"$HOME"/}"; else ok "removido: ${1#"$HOME"/}"; fi; }

mk() { mkdir -p "$(dirname "$1")"; dd if=/dev/zero of="$1" bs=1k count="${2:-4}" 2>/dev/null; }
days_ago() { date -d "$1 days ago" +%Y%m%d%H%M 2>/dev/null || date -v-"$1"d +%Y%m%d%H%M; }   # GNU ou BSD
age() { find "$1" -exec touch -t "$(days_ago "$2")" {} + ; }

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

  # ---------- branches locais ----------
  has_branch() { git -C "$1" rev-parse -q --verify "refs/heads/$2" >/dev/null 2>&1; }
  check_branch_kept()    { if has_branch "$1" "$2"; then ok "branch mantida: $2"; else fail "branch foi removida: $2"; fi; }
  check_branch_removed() { if has_branch "$1" "$2"; then fail "branch deveria ter sido removida: $2"; else ok "branch removida: $2"; fi; }

  B="$HOME/Code/projb"
  git init -q "$B"; echo a > "$B/a"; git -C "$B" add a; git -C "$B" commit -qm um
  git init -q --bare "$TMP/remotob.git"
  git -C "$B" remote add origin "$TMP/remotob.git"; git -C "$B" push -q origin main 2>/dev/null
  for n in feita atual emworktree develop release/1.0; do git -C "$B" branch "$n"; done   # já mescladas (mesmo commit da main)
  git -C "$B" worktree add -q "$HOME/Code/wt-b" emworktree
  git -C "$B" checkout -q atual
  git -C "$B" checkout -q -b naomesclada main; echo x > "$B/x"; git -C "$B" add x; git -C "$B" commit -qm extra
  git -C "$B" checkout -q -b apagada main; echo y > "$B/y"; git -C "$B" add y; git -C "$B" commit -qm extra2
  git -C "$B" push -q -u origin apagada 2>/dev/null
  git -C "$B" push -q origin --delete apagada 2>/dev/null
  git -C "$B" fetch -q --prune origin 2>/dev/null                                          # upstream virou [gone]
  git -C "$B" checkout -q atual

  C="$HOME/Code/projc"
  git init -q "$C"; echo a > "$C/a"; git -C "$C" add a; git -C "$C" commit -qm um
  git -C "$C" branch feita-c

  # sem --branches nada é tocado
  "$SCRIPT" --apply --root "$HOME/Code" >/dev/null 2>&1
  check_branch_kept "$B" feita
  # dry-run não apaga
  "$SCRIPT" --branches --branch-days 0 --root "$HOME/Code" >/dev/null 2>&1
  check_branch_kept "$B" feita
  # branch recente (padrão 14 dias) fica
  "$SCRIPT" --apply --branches --root "$HOME/Code" >/dev/null 2>&1
  check_branch_kept "$B" feita
  # --repo limita a um projeto; mescladas saem, o resto fica
  "$SCRIPT" --apply --repo "$B" --branch-days 0 >/dev/null 2>&1
  check_branch_removed "$B" feita
  check_branch_kept    "$B" atual            # branch atual
  check_branch_kept    "$B" emworktree       # em outra worktree
  check_branch_kept    "$B" develop          # protegida
  check_branch_kept    "$B" release/1.0      # protegida
  check_branch_kept    "$B" naomesclada      # tem commit que não está na main
  check_branch_kept    "$B" apagada          # remoto apagado, mas sem --branch-gone
  check_branch_kept    "$B" main
  check_branch_kept    "$C" feita-c          # outro projeto, fora do --repo
  # --branch-gone inclui o remoto apagado, mas continua poupando a não mesclada sem [gone]
  "$SCRIPT" --apply --repo "$B" --branch-days 0 --branch-gone --gc >/dev/null 2>&1
  check_branch_removed "$B" apagada
  check_branch_kept    "$B" naomesclada
  check_branch_kept    "$B" atual
  # sem --repo, varre a raiz e limpa o outro projeto
  "$SCRIPT" --apply --branches --branch-days 0 --root "$HOME/Code" >/dev/null 2>&1
  check_branch_removed "$C" feita-c
  check_branch_kept    "$C" main

  # ---------- regressões do 1.5.1 ----------
  echo "regressões 1.5.1"
  OLD="2026-01-01T10:00:00"
  R="$HOME/Code/projr"
  git init -q "$R"; printf '.env\nnode_modules/\n.claude/\n' > "$R/.gitignore"; echo a > "$R/a"
  git -C "$R" add .; git -C "$R" commit -qm um
  git init -q --bare "$TMP/remotor.git"
  git -C "$R" remote add origin "$TMP/remotor.git"; git -C "$R" push -q origin main 2>/dev/null
  echo IGUAL=1 > "$R/.env"

  # 1. --repo age SÓ no projeto: caches de fora ficam
  mk "$DD/Outro-xyz/Build/o.o"; age "$DD/Outro-xyz" 40; mk "$G/build-cache-9/x"
  git -C "$R" branch pronta
  (cd "$R" && "$SCRIPT" --apply --repo . --branch-days 0 >/dev/null 2>&1)
  check_kept "$DD/Outro-xyz"
  check_kept "$G/build-cache-9"
  check_branch_removed "$R" pronta           # 2. e "--repo ." funciona

  # --repo que não é repositório avisa e sai com erro
  if "$SCRIPT" --repo "$HOME/Library" >/dev/null 2>&1; then fail "--repo inválido saiu com 0"; else ok "--repo inválido sai com erro"; fi

  # 3. branch com remoto apagado + gc: o commit continua recuperável.
  #    Criada sem checkout e com objetos velhos: o gc apagaria sem o backup.
  SQ=$(echo squash | GIT_AUTHOR_DATE=$OLD GIT_COMMITTER_DATE=$OLD git -C "$R" commit-tree "$(git -C "$R" rev-parse 'HEAD^{tree}')" -p HEAD)
  GIT_COMMITTER_DATE=$OLD git -C "$R" branch squash "$SQ"
  git -C "$R" push -q -u origin squash 2>/dev/null; git -C "$R" push -q origin --delete squash 2>/dev/null
  git -C "$R" fetch -q --prune origin 2>/dev/null
  age "$R/.git/objects" 40
  "$SCRIPT" --apply --repo "$R" --branch-gone --gc >/dev/null 2>&1
  check_branch_removed "$R" squash
  if git -C "$R" branch squash "$SQ" 2>/dev/null; then ok "branch recuperada pelo hash depois do gc"; else fail "commit perdido depois do gc"; fi

  # backup com mais de 30 dias expira; o recente fica
  git -C "$R" update-ref "refs/devclean/backup/1000000000-aaa/velha" "$SQ"
  "$SCRIPT" --apply --repo "$R" --branch-days 0 >/dev/null 2>&1
  if git -C "$R" rev-parse -q --verify refs/devclean/backup/1000000000-aaa/velha >/dev/null; then fail "backup antigo não expirou"; else ok "backup antigo expirou"; fi
  if [ -n "$(git -C "$R" for-each-ref refs/devclean/backup)" ]; then ok "backup recente mantido"; else fail "backup recente sumiu"; fi

  # 4. worktree com arquivo ignorado que só existe nela fica
  for n in env copia deps pasta; do git -C "$R" worktree add -q "$HOME/Code/wt-$n" -b "wt-$n"; done
  echo SEGREDO=1 > "$HOME/Code/wt-env/.env"                    # diferente do principal
  echo IGUAL=1   > "$HOME/Code/wt-copia/.env"                  # cópia idêntica do principal
  mk "$HOME/Code/wt-deps/node_modules/x/index.js"              # recriável
  mk "$HOME/Code/wt-pasta/.claude/notas.md"                    # pasta ignorada desconhecida
  for n in env copia deps pasta; do age "$HOME/Code/wt-$n" 30; done
  "$SCRIPT" --apply --root "$HOME/Code" >/dev/null 2>&1
  check_kept    "$HOME/Code/wt-env/.env"
  check_kept    "$HOME/Code/wt-pasta/.claude/notas.md"
  check_removed "$HOME/Code/wt-copia"
  check_removed "$HOME/Code/wt-deps"

  # git ilegível não pode passar por "limpa"
  git -C "$R" worktree add -q "$HOME/Code/wt-quebrada" -b wt-quebrada
  echo lixo > "$(git -C "$HOME/Code/wt-quebrada" rev-parse --git-dir)/index"; age "$HOME/Code/wt-quebrada" 30
  if "$SCRIPT" --root "$HOME/Code" 2>/dev/null | grep -q "removeria.*wt-quebrada"; then fail "worktree ilegível tratada como limpa"; else ok "worktree ilegível mantida"; fi
else
  echo "git não encontrado: pulando os testes de worktree"
fi

echo
echo "passou: $PASS   falhou: $FAIL"
[ "$FAIL" -eq 0 ]
