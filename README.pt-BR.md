<div align="center">

<img src="Resources/AppIcon.svg" width="120" alt="Ícone do DevClean">

# DevClean

**Um app de barra de menu (e CLI) que devolve espaço em disco para quem desenvolve no macOS.**
DerivedData, Gradle, simuladores, `node_modules`, worktrees de agentes e mais: medido, explicado e
removido só quando é seguro.

[![CI](https://github.com/Viniciuscarvalho/devclean/actions/workflows/ci.yml/badge.svg)](https://github.com/Viniciuscarvalho/devclean/actions/workflows/ci.yml)
[![Licença: MIT](https://img.shields.io/badge/licen%C3%A7a-MIT-blue.svg)](LICENSE)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black)
![Swift 5.9](https://img.shields.io/badge/Swift-5.9-orange)
[![Release](https://img.shields.io/github/v/release/Viniciuscarvalho/devclean?display_name=tag)](https://github.com/Viniciuscarvalho/devclean/releases)

[English](README.md) · Português (BR)

</div>

---

## Por quê

O Mac de quem desenvolve enche em silêncio: builds do Xcode, simuladores, Gradle, caches de pacotes,
VMs de Docker, worktrees de agentes de IA. Ferramentas que "limpam tudo" dão medo, e limpar na mão
dá trabalho. O DevClean segue três regras:

1. **Mostrar antes de apagar.** Cada categoria tem tamanho, explicação e uma caixa de seleção.
2. **Só o que dá para recriar.** O que pode guardar dados seus (VMs, emuladores, modelos, archives)
   aparece só como informação e nunca é apagado.
3. **Provar que não está em uso.** Atividade recente, app aberto, commits não enviados e alterações não
   commitadas mantêm o item protegido.

## Escolha seu caminho

<details open>
<summary><b>🅰️ Só quero o app</b> (recomendado)</summary>

1. Baixe o **`DevClean-<versão>.zip`** no [último release](https://github.com/Viniciuscarvalho/devclean/releases/latest).
2. Descompacte e arraste o **DevClean.app** para **/Applications**.
3. O app ainda não é notarizado, então o macOS bloqueia a primeira abertura. Remova a quarentena uma vez:

   ```bash
   xattr -dr com.apple.quarantine /Applications/DevClean.app
   open /Applications/DevClean.app
   ```

   Ou: tente abrir e vá em **Ajustes do Sistema → Privacidade e Segurança → Abrir Mesmo Assim**.
4. Um ícone de disco com o espaço livre aparece na barra de menu. Clique nele.

Opcional: marque **Abrir no login**. Só funciona a partir de `/Applications`.

Para conferir o download: `shasum -a 256 -c DevClean-<versão>.zip.sha256`

</details>

<details>
<summary><b>🅱️ Quero compilar do código-fonte</b></summary>

Precisa de macOS 13+ e Xcode (ou o toolchain do Swift 5.9+).

```bash
git clone https://github.com/Viniciuscarvalho/devclean.git
cd devclean
scripts/update.sh
```

O `scripts/update.sh` compila, troca o `/Applications/DevClean.app` e abre o app. Só para compilar:

```bash
scripts/build-app.sh          # gera build/DevClean.app (assinatura ad-hoc)
```

Para atualizar depois é igual: `git pull && scripts/update.sh`.

</details>

<details>
<summary><b>🅲 Só quero a linha de comando</b> (sem app)</summary>

```bash
unzip devclean-cli-<version>.zip          # do release mais recente
sudo mv devclean /usr/local/bin/

devclean                 # SIMULAÇÃO: mostra o que seria removido e não apaga nada
devclean --apply         # remove de verdade
```

Se o macOS bloquear: `xattr -d com.apple.quarantine /usr/local/bin/devclean`. Já tem o app? A mesma ferramenta
vem dentro dele: `/Applications/DevClean.app/Contents/Helpers/devclean`. Num clone, `scripts/devclean.sh` a executa.

Mantenha limpo automaticamente (todo dia às 10:17, só com menos de 100 GB livres):

```bash
devclean --install-agent
devclean --install-agent --agent-if-low 60    # outro limite
devclean --uninstall-agent
```

</details>

> **Dica: comece sempre pela simulação.** O `scripts/devclean.sh` sem opções não altera nada.

## O que ele limpa

| Categoria | Padrão | Observações |
|---|:---:|---|
| DerivedData do Xcode | ✅ | Pulado com o Xcode aberto; projetos com build recente ficam |
| Cache de documentação e CoreSimulator | ✅ | |
| Simuladores indisponíveis | ✅ | `xcrun simctl delete unavailable` |
| **Simuladores parados** (30 dias, desligados) | ⬜ | Opcional, removidos pelo `simctl delete` |
| SwiftPM, CocoaPods | ✅ | |
| Gradle: build cache, transforms, jars | ✅ | |
| Gradle: versões antigas, wrappers, JDKs, daemon | ✅ | Só o que está parado há 30+ dias |
| Gradle: dependências (`modules-2`) | ⬜ | Opcional: tudo é baixado de novo |
| npm, Homebrew | ✅ | |
| pip, uv, Bun, Yarn, Cargo | ✅ | Parados há 30+ dias |
| Logs e relatórios de crash | ✅ | Com mais de 30 dias |
| Caches de VS Code, Cursor, Slack, Chrome | ✅ | Feche o app antes |
| Caches do app do Claude | ✅ | Nunca mexe em sessões nem configurações |
| **Pacotes de atualização (Sparkle)** | ✅ | WhatsApp, Slack e outros; parados há 1+ dia |
| **Versões antigas do Claude Code** | ✅ | Mantém as 2 mais novas |
| **Projetos**: `node_modules`, `Pods`, `build`, `target`, `.next`, … | ✅ | Só ao lado de um arquivo-marcador e só projetos parados |
| **Worktrees do git** de execuções de agentes | ✅ | Só limpas, enviadas e paradas ([regras](#modelo-de-segurança)) |
| **Branches locais** já mescladas | ✅ | Por projeto; só local, paradas há 14+ dias, nunca a atual ([detalhes](#branches-locais)) |

**Só informação, nunca apagado:** Xcode Archives, DeviceSupport, dados e runtimes de simulador, Android
SDK e AVDs, discos do Colima e do Docker Desktop, modelos do Ollama e do Hugging Face, Maven, nvm, rustup,
backups de iPhone, a Lixeira e a VM do app desktop do Claude. Cada um indica o jeito oficial de reduzir.

## Um passeio pelo app

<details>
<summary><b>Categorias e filtro de idade</b></summary>

Cada linha mostra o que seria liberado com o filtro atual (**qualquer idade / 7 dias / 30 dias**).
Desmarque o que quer manter, aperte **Limpar** e confirme. Linhas bloqueadas por um app aberto (como o
Xcode) pedem que você o feche antes.

</details>

<details>
<summary><b>Projetos: ache <code>node_modules</code>, <code>Pods</code>, <code>build</code>…</b></summary>

Adicione as pastas onde ficam seus projetos (por exemplo `~/Developer`) e aperte **Varrer**. O DevClean
percorre até 6 níveis e lista os tipos de artefato com tamanhos. Um artefato só é oferecido quando:

- um arquivo-marcador prova que ele pertence a um projeto de verdade (`package.json` → `node_modules`,
  `Podfile` → `Pods`, `settings.gradle` → `build`, `Cargo.toml` → `target`, `.xcodeproj` → `DerivedData`, …), e
- o projeto está parado há mais tempo que o filtro de idade (pastas de artefato são ignoradas ao medir
  a atividade).

`.venv` e `dist` vêm desmarcados.

</details>

<details>
<summary><b>Worktrees do git deixadas por agentes de IA</b></summary>

Ferramentas de agentes costumam deixar uma worktree por execução. O DevClean as encontra com
`git worktree list` e só remove uma se **tudo** isto valer: não está bloqueada, não tem arquivos
alterados ou novos (fora do .gitignore), não tem commits que existam só localmente, não tem arquivo
ignorado que só exista nela (um `.env`, uma chave; cópia idêntica à do projeto principal ou `node_modules`
não contam) e nada nela mudou recentemente. Usa `git worktree remove` sem `--force`, nunca toca na worktree principal e seus branches
continuam.

</details>

<details id="branches-locais">
<summary><b>Branches locais já mescladas</b></summary>

Uma branch em si pesa poucos bytes; o peso real são os objetos que ela mantém vivos e os objetos soltos que
o `git gc` compacta. Então isto é mais higiene, com um `--gc` opcional para recuperar espaço.

Escolha um projeto (app: marque na lista *Branches locais*; CLI: `--repo CAMINHO`). Uma branch só é apagada
se **tudo** isto valer: não é a atual nem está em alguma worktree, não é protegida (`main`, `master`,
`develop`, `release/*`, `hotfix/*`…), o commit dela já está dentro de `origin/main` (nenhum commit se perde)
e ela não mudou nos últimos 14 dias. Branches remotas nunca são tocadas, sem `fetch` nem `push`. Cada remoção
mostra o hash para recuperar com `git branch <nome> <hash>`.

PR com squash não conta como "mesclada" para o git. Ative `--branch-gone` (no app, uma caixa) para remover
também branches cujo remoto foi apagado; rode `git fetch --prune` no projeto antes. Antes de apagar, o
commit é guardado em `refs/devclean/backup` por 30 dias, então o hash funciona mesmo depois do `--gc`. O app
lista as branches removidas, com um botão que copia os comandos para recuperar.

</details>

<details>
<summary><b>Crescimento do disco: quando e o que encheu</b></summary>

Aperte **Ativar monitoramento** uma vez. O DevClean instala uma tarefa leve do launchd que registra, a
cada hora e só na tomada, o tamanho das pastas que costumam crescer. Depois o app mostra:

- um gráfico do espaço livre ao longo do tempo,
- as pastas que mais cresceram nas últimas 24 horas,
- um ícone de alerta na barra de menu se 10 GB ou mais sumirem em uma hora.

Ele só lê tamanhos de pastas e grava seus próprios registros em `~/.devclean/history`.

</details>

<details>
<summary><b>Memória e processos</b></summary>

Mostra o swap em uso e os maiores consumidores de memória, agrupados por nome (vários processos `claude`
viram uma linha). Quando algo está rodando, aparece um botão, sempre com confirmação, para parar os
daemons do Gradle, desligar os simuladores iOS, fechar o emulador Android, parar o Colima ou descarregar
um modelo do Ollama. Nenhum deles apaga arquivos.

</details>

## Modelo de segurança

```mermaid
flowchart TD
    A[Item candidato] --> B{Dentro da sua HOME<br/>ou de uma pasta de projetos escolhida?}
    B -- não --> X[Recusado]
    B -- sim --> C{Pode guardar dados seus?<br/>VMs, emuladores, modelos, archives}
    C -- sim --> I[Só informação: mostra o tamanho, nunca apaga]
    C -- não --> D{Em uso?<br/>atividade recente ou app aberto}
    D -- sim --> K[Mantido]
    D -- não --> E{Artefato de projeto?}
    E -- sim --> F{Arquivo-marcador prova o projeto?}
    F -- não --> K
    F -- sim --> G[Oferecido]
    E -- não --> G
    G --> H[Você confirma] --> R[Removido]
```

- A CLI faz simulação por padrão; o app pede confirmação.
- Nada fora de `$HOME` (ou das pastas que você escolher) é apagado, e nunca a própria `$HOME`.
- Sem rede e sem telemetria. Só chama ferramentas que você já tem (`git`, `xcrun`, `docker`).
- As regras estão em [CONTRIBUTING.md](CONTRIBUTING.md#safety-rules) e vivem num lugar só, `Sources/DevCleanCore`,
  usado pelo app e pela CLI. Os testes unitários e o `tests/smoke.sh` as exercitam numa `$HOME` falsa.

## O disco está enchendo rápido? Comece aqui

<details>
<summary><b>"Perdi 30 GB de um dia para o outro"</b></summary>

```bash
scripts/devclean-watch.sh now -t 24 -M     # o que foi criado ou alterado nas últimas 24 h
scripts/devclean-watch.sh install          # histórico por hora: da próxima vez você vê quando foi
scripts/devclean-watch.sh history          # linha do tempo do espaço livre (▼ marca quedas grandes)
scripts/devclean-watch.sh diff -t 24       # pastas que mais cresceram
```

Dê **Acesso Total ao Disco** ao Terminal (Ajustes do Sistema → Privacidade e Segurança) para ver tudo.

</details>

<details>
<summary><b>"O swap está enorme e o Mac lento"</b></summary>

O swap mostrado pelo macOS pode continuar alto muito depois do pico de memória que o causou; reiniciar
zera. Depois veja os maiores consumidores na seção **Memória e processos** do app. Causas típicas:
emulador Android, simuladores iOS, daemons do Gradle, uma VM de Docker (Colima) e modelos locais rodando
juntos.

</details>

<details>
<summary><b>"Docker ou Colima usa mais de 15 GB"</b></summary>

O disco da VM fica em `~/.colima`. Com a VM ligada: `docker system prune -a`. O DevClean nunca apaga isso,
mas `scripts/devclean.sh --docker --apply` remove imagens e cache de build antigos (nunca volumes).

</details>

<details>
<summary><b>"Xcode e simuladores estão comendo o disco"</b></summary>

DerivedData e simuladores indisponíveis são limpos automaticamente. Para o resto, liste com
`xcrun simctl list devices`, ative **Simuladores parados há 30 dias** (opcional) ou apague à mão com
`xcrun simctl delete <UDID>`. Runtimes antigos saem pelo Xcode → Settings → Components.

</details>

<details>
<summary><b>"O que mais existe que o DevClean não cobre?"</b></summary>

```bash
scripts/devclean-audit.sh            # só leitura; marca pastas novas e parcialmente cobertas
scripts/devclean-audit.sh --big      # lista também arquivos acima de 1 GB na sua home
```

</details>

## Referência da linha de comando

<details>
<summary><b>Opções do <code>scripts/devclean.sh</code></b></summary>

| Opção | Significado |
|---|---|
| *(nenhuma)* | Simulação |
| `--apply` | Apaga de verdade |
| `--days N` | Idade para DerivedData, Xcode, SwiftPM, CocoaPods, editores (padrão 7; `0` = qualquer idade) |
| `--gradle-days N` | Idade para versões do Gradle, wrappers, JDKs, daemon (padrão 30) |
| `--gradle-deps` | Remove também o `modules-2` do Gradle |
| `--if-low GB` | Só roda se houver menos de `GB` livres |
| `--docker` | Remove imagens e cache de build antigos do Docker (nunca volumes) |
| `--sim-days N` | Remove simuladores desligados e parados há `N` dias (desligado por padrão) |
| `--keep-versions N` | Versões do Claude Code que ficam (padrão 2) |
| `--worktree-days N` | Worktrees precisam estar paradas há `N` dias (padrão 7) |
| `--root PASTA` | Onde procurar repositórios git (repetível; padrão `~/Developer`) |
| `--no-worktrees` | Não mexe em worktrees |
| `--branches` | A limpeza normal **mais** as branches **locais** já mescladas (nunca o remoto) |
| `--repo PASTA` | **Só** as branches deste projeto; nenhum cache é tocado (repetível) |
| `--branch-days N` | Branches precisam estar paradas há `N` dias (padrão 14) |
| `--branch-gone` | Inclui branches cujo remoto foi apagado (squash) |
| `--gc` | Roda `git gc` nesses repositórios depois |
| `--force` | Limpa caches de apps que estão abertos |
| `--install-agent` / `--uninstall-agent` | Tarefa diária do launchd (10:17) |
| `--agent-if-low GB` | Limite usado pela tarefa diária (padrão 100) |

</details>

<details>
<summary><b>Comandos do <code>scripts/devclean-watch.sh</code></b></summary>

| Comando | Significado |
|---|---|
| `now [-t H] [-d N] [-m MB] [-M]` | O que foi criado nas últimas `H` horas; `-M` inclui arquivos modificados |
| `snapshot [--if-ac]` | Registra tamanhos de pastas e espaço livre agora |
| `history` | Linha do tempo do espaço livre e do swap |
| `diff [-t H] [-m MB]` | Pastas que mais cresceram entre dois registros |
| `install [H]` / `uninstall` | Agenda registros a cada `H` horas (padrão 2) |

</details>

## Perguntas frequentes

<details>
<summary><b>É seguro?</b></summary>

Foi feito para ser conservador, é testado numa pasta pessoal falsa no CI e está aberto para revisão. Mesmo
assim, ele apaga arquivos: rode a simulação primeiro e leia o que cada linha diz. Se um dia ele remover
algo que deveria ter mantido, [abra uma issue](https://github.com/Viniciuscarvalho/devclean/issues/new?template=bug_report.md);
esses casos têm prioridade máxima.

</details>

<details>
<summary><b>Por que o macOS diz que o app não pode ser aberto?</b></summary>

Os releases têm assinatura ad-hoc, mas não são notarizados (isso exige uma conta paga de desenvolvedor
Apple). Use o comando `xattr` dos passos de instalação ou **Abrir Mesmo Assim** nos Ajustes do Sistema.
Compilar do código-fonte evita o aviso.

</details>

<details>
<summary><b>Vai estar na Mac App Store?</b></summary>

Talvez nunca desta forma. A App Store exige sandbox, e o trabalho do DevClean é alcançar `~/Library`,
rodar `git`/`xcrun` e apagar fora do próprio container. Um download notarizado e um cask do Homebrew são
os próximos passos mais realistas.

</details>

<details>
<summary><b>Funciona em Mac Intel? E em macOS mais antigo?</b></summary>

O alvo é macOS 13+. Desde a 1.6 o download é universal (Apple silicon e Intel). O CI compila os
dois, mas a parte Intel ainda não foi testada num Mac Intel de verdade.

</details>

<details>
<summary><b>Como desinstalar?</b></summary>

```bash
scripts/devclean.sh --uninstall-agent           # tarefa de limpeza diária, se você instalou
scripts/devclean-watch.sh uninstall             # tarefa de histórico por hora, se você ativou
rm -rf /Applications/DevClean.app ~/.devclean   # o app e o histórico
```

</details>

## Roteiro

- [ ] Localização em inglês do app e das mensagens dos scripts
- [ ] Download notarizado (Developer ID) e um DMG
- [ ] Cask do Homebrew (`brew install --cask devclean`)
- [ ] Capturas de tela neste README
- [ ] Mais alvos: Flutter / Dart, Unity, caches da JetBrains, Bazel
- [ ] Visão por simulador com tamanhos
- [ ] Confirmação num Mac Intel de verdade

Ideias e relatos de caches são bem-vindos: veja o [CONTRIBUTING.md](CONTRIBUTING.md).

## Contribuindo

Pull requests são bem-vindos. Leia o [CONTRIBUTING.md](CONTRIBUTING.md) antes, principalmente as
[regras de segurança](CONTRIBUTING.md#safety-rules). Rode `swift test` e `tests/smoke.sh` antes de abrir um PR.

## Licença

[MIT](LICENSE) © Vinicius Carvalho Marques
