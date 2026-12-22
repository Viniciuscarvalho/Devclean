import AppKit
import DevCleanCore
import SwiftUI

/// Mede a altura do conteúdo para o scroll não colapsar nem estourar a tela.
/// Dentro do MenuBarExtra o ScrollView não recebe altura proposta, então
/// precisamos calculá-la e aplicar um teto.
private struct ContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct ContentView: View {
    @EnvironmentObject var model: CleanerModel
    @State private var confirming = false
    @State private var confirmingBranches = false
    @State private var contentHeight: CGFloat = 260

    private let maxScrollHeight: CGFloat = 380

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    categories
                    Divider()
                    agePicker
                    Divider()
                    projectsSection
                    growthSection
                    memorySection
                    infoSection
                }
                .padding(14)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: ContentHeightKey.self,
                                               value: geo.size.height)
                    }
                )
            }
            .frame(height: min(max(contentHeight, 140), maxScrollHeight))
            .onPreferenceChange(ContentHeightKey.self) { contentHeight = $0 }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                if let msg = model.message {
                    Text(msg).font(.caption).foregroundStyle(.secondary)
                }
                actionBar
                footer
            }
            .padding(14)
        }
        .frame(width: 380)
        .task {
            await model.refreshGrowth()
            await model.refreshMemory()
            await model.scanIfNeeded()
        }
    }

    // MARK: - Partes

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Espaço livre").font(.headline)
                Spacer()
                Text(CleanerModel.format(model.freeBytes)).font(.headline).monospacedDigit()
            }
            if let alert = model.dropAlert {
                Label(alert, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
            if model.totalBytes > 0 {
                let used = Double(model.totalBytes - model.freeBytes) / Double(model.totalBytes)
                ProgressView(value: min(max(used, 0), 1))
            }
        }
    }

    private var categories: some View {
        VStack(alignment: .leading, spacing: 10) {
            let visible = model.visibleRowIDs
            ForEach($model.rows) { $row in
                if visible.contains(row.id) { RowView(row: $row) }
            }
        }
    }

    private var agePicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Remover itens sem uso há mais de").font(.caption).foregroundStyle(.secondary)
            Picker("", selection: $model.days) {
                Text("Qualquer idade").tag(0)
                Text("7 dias").tag(7)
                Text("30 dias").tag(30)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var actionBar: some View {
        let plan = model.plan
        let label = CleanerModel.format(plan.estimatedBytes)
        return HStack {
            if confirming {
                Text("Apagar \(label)? Não dá para desfazer.")
                    .font(.caption)
                Spacer()
                Button("Cancelar") { confirming = false }
                Button("Apagar") {
                    confirming = false
                    Task { await model.clean() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            } else {
                if model.scanning || model.cleaning {
                    ProgressView().controlSize(.small)
                    Text(model.cleaning ? "Limpando…" : "Medindo…")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Limpar \(label)") { confirming = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(plan.isEmpty || model.scanning || model.cleaning)
            }
        }
    }

    private var projectsSection: some View {
        DisclosureGroup("Projetos (node_modules, Pods, build…)") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(model.projectRoots, id: \.self) { url in
                    HStack(spacing: 6) {
                        Image(systemName: "folder").foregroundStyle(.secondary)
                        Text(url.path)
                            .font(.caption).lineLimit(1).truncationMode(.head)
                        Spacer()
                        Button { model.removeProjectRoot(url) } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Parar de varrer esta pasta")
                    }
                }

                HStack(spacing: 8) {
                    Button("Adicionar pasta…") { model.addProjectRoot() }
                    Button("Varrer") { Task { await model.scanProjects() } }
                        .disabled(model.projectRoots.isEmpty || model.scanningProjects)
                    if model.scanningProjects {
                        ProgressView().controlSize(.small)
                        Text("Varrendo…").foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .controlSize(.small)

                if model.artifacts.isEmpty {
                    Text(model.projectRoots.isEmpty
                         ? "Escolha a pasta onde ficam seus projetos (ex.: ~/Developer)."
                         : (model.scannedOnce ? "Nada encontrado nesta varredura."
                                              : "Clique em Varrer para medir."))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(ProjectScanner.kinds) { kind in
                        let found = model.artifacts(ofKind: kind.id)
                        if !found.isEmpty {
                            HStack(spacing: 8) {
                                Toggle("", isOn: Binding(
                                    get: { model.kindSelected[kind.id] ?? false },
                                    set: { model.kindSelected[kind.id] = $0 }))
                                    .toggleStyle(.checkbox).labelsHidden()
                                Image(systemName: kind.symbol)
                                    .frame(width: 16).foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(kind.title).font(.caption)
                                    Text("\(found.count) em \(Set(found.map(\.projectName)).count) projeto(s) · \(kind.detail)")
                                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(CleanerModel.format(model.bytes(ofKind: kind.id)))
                                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                    Text("Só entram projetos parados além do filtro de idade acima.")
                        .font(.caption2).foregroundStyle(.secondary)
                }

                if !model.worktrees.isEmpty {
                    worktreeRow
                }

                if !model.branchRows.isEmpty {
                    branchesBlock
                }

                if !model.removedBranches.isEmpty {
                    removedBranchesBlock
                }
            }
            .padding(.top, 6)
        }
        .font(.caption)
    }

    private var removedBranchesBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            HStack {
                Text("Branches removidas agora").font(.caption)
                Spacer()
                Button("Copiar comandos para recuperar") { model.copyRestoreCommands() }
                    .controlSize(.small)
            }
            ForEach(model.removedBranches) { item in
                Text("\(item.name)  \(item.sha)")
                    .font(.caption2.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Text("Os commits ficam guardados por \(BranchScanner.backupDays) dias.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var branchesBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack(spacing: 6) {
                Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                    .frame(width: 16).foregroundStyle(.secondary)
                Text("Branches locais já mescladas").font(.caption)
                Spacer()
            }
            Text("Escolha os projetos. Só apaga branches locais (o remoto nunca é tocado), paradas há \(BranchScanner.minAgeDays)+ dias, já dentro da main. A atual, as de worktrees e as protegidas ficam.")
                .font(.caption2).foregroundStyle(.secondary)

            ForEach(model.branchRows) { entry in
                branchRow(entry)
            }

            Toggle("Incluir branches cujo remoto foi apagado (PR com squash)", isOn: $model.branchIncludeGone)
                .toggleStyle(.checkbox).font(.caption2)
            Toggle("Rodar git gc depois (compacta o .git)", isOn: $model.branchRunGC)
                .toggleStyle(.checkbox).font(.caption2)

            if confirmingBranches {
                HStack {
                    Text("Apagar \(model.selectedBranchCount) branch(es)? Os hashes aparecem depois, para recuperar.")
                        .font(.caption2)
                    Spacer()
                    Button("Cancelar") { confirmingBranches = false }
                    Button("Apagar") {
                        confirmingBranches = false
                        Task { await model.cleanBranches() }
                    }
                    .buttonStyle(.borderedProminent).tint(.red)
                }
                .controlSize(.small)
            } else {
                HStack {
                    if model.cleaningBranches {
                        ProgressView().controlSize(.small)
                        Text("Limpando branches…").font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Remover \(model.selectedBranchCount) branch(es)") { confirmingBranches = true }
                        .controlSize(.small)
                        .disabled(!model.canCleanBranches)
                }
            }
        }
    }

    private func branchRow(_ entry: RepoBranches) -> some View {
        let count = model.branchCount(entry)
        let names: [String] = entry.candidates(includeGone: model.branchIncludeGone).map { $0.name }
        return HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: Binding(
                get: { model.branchSelected.contains(entry.repo) },
                set: { model.toggleBranchRepo(entry, on: $0) }))
                .toggleStyle(.checkbox).labelsHidden()
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name).font(.caption)
                Text("\(count) para remover · base \(entry.base) · .git \(CleanerModel.format(entry.gitSize))")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                if !names.isEmpty {
                    Text(names.prefix(6).joined(separator: ", ") + (names.count > 6 ? "…" : ""))
                        .font(.caption2).foregroundStyle(.tertiary).lineLimit(2)
                }
            }
            Spacer()
        }
    }

    private var worktreeRow: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: $model.worktreesSelected)
                .toggleStyle(.checkbox).labelsHidden()
            Image(systemName: "arrow.triangle.branch")
                .frame(width: 16).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text("Worktrees de execuções").font(.caption)
                Text("\(model.eligibleWorktrees.count) removíveis · \(model.keptWorktrees) mantidas (alterações, commits fora do remoto, .env próprio ou recentes)")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Text(CleanerModel.format(model.worktreeBytes))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    // MARK: - Crescimento do disco

    private var growthSection: some View {
        DisclosureGroup("Crescimento do disco") {
            VStack(alignment: .leading, spacing: 8) {
                if !model.watcherInstalled {
                    Text("Ative o registro por hora para ver quando o espaço cai e quais pastas cresceram. Ele só mede tamanhos de pastas, na tomada, e não apaga nada.")
                        .font(.caption2).foregroundStyle(.secondary)
                    Button("Ativar monitoramento") { model.enableWatcher() }
                        .controlSize(.small)
                }
                if model.growth.count > 1,
                   let first = model.growth.first, let last = model.growth.last {
                    Sparkline(values: model.growth.map { Double($0.freeKB) })
                        .frame(height: 36)
                    Text("Livre: \(CleanerModel.format(first.freeKB * 1024)) → \(CleanerModel.format(last.freeKB * 1024)) em \(model.growth.count) registros")
                        .font(.caption2).foregroundStyle(.secondary)
                } else if model.watcherInstalled {
                    Text("Aguardando os primeiros registros (um por hora).")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if !model.growers.isEmpty {
                    Text("O que mais cresceu nas últimas 24 h").font(.caption).bold()
                    ForEach(model.growers) { grower in
                        HStack(spacing: 6) {
                            Text(shorten(grower.path))
                                .font(.caption2).lineLimit(1).truncationMode(.head)
                            Spacer()
                            Text("+" + CleanerModel.format(grower.deltaKB * 1024))
                                .font(.caption2).monospacedDigit()
                            Button { model.reveal(URL(fileURLWithPath: grower.path)) } label: {
                                Image(systemName: "magnifyingglass")
                            }
                            .buttonStyle(.borderless)
                            .help("Mostrar no Finder")
                        }
                    }
                }
            }
            .padding(.top, 6)
        }
        .font(.caption)
    }

    private func shorten(_ path: String) -> String {
        path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    // MARK: - Memória

    private var memorySection: some View {
        DisclosureGroup("Memória e processos") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Swap em uso").font(.caption)
                    Spacer()
                    Text("\(CleanerModel.format(Int64(model.memory.swapUsedMB * 1_048_576))) de \(CleanerModel.format(Int64(model.memory.swapTotalMB * 1_048_576)))")
                        .font(.caption).monospacedDigit()
                }
                if model.memory.swapUsedMB >= 4096 {
                    Text("Swap alto: a RAM está apertada. Ele só some ao reiniciar ou quando os processos que o causaram saem.")
                        .font(.caption2).foregroundStyle(.orange)
                }
                ForEach(model.memory.top) { proc in
                    HStack {
                        Text(proc.count > 1 ? "\(proc.name) ×\(proc.count)" : proc.name)
                            .font(.caption2).lineLimit(1)
                        Spacer()
                        Text(CleanerModel.format(proc.rssKB * 1024))
                            .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                if !model.memory.applicable.isEmpty {
                    Divider()
                    Text("Liberar memória (não apaga arquivos)").font(.caption).bold()
                    ForEach(model.memory.applicable) { action in
                        Button(action.title) { model.pendingAction = action }
                            .controlSize(.small)
                            .disabled(model.pendingAction != nil)
                    }
                }
                if let action = model.pendingAction {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(action.explain).font(.caption2)
                        HStack {
                            Button("Cancelar") { model.pendingAction = nil }
                            Button(action.title) { model.perform(action) }
                                .buttonStyle(.borderedProminent)
                        }
                        .controlSize(.small)
                    }
                }
            }
            .padding(.top, 6)
        }
        .font(.caption)
    }

    private var infoSection: some View {
        DisclosureGroup("Só informativo (o app nunca apaga)", isExpanded: $model.infosExpanded) {
            VStack(alignment: .leading, spacing: 6) {
                if model.measuringInfos {
                    ProgressView().controlSize(.small)
                }
                ForEach(model.infos.filter { $0.size > 0 }) { info in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(info.folder.title).font(.caption)
                            if let note = info.folder.note {
                                Text(note).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(CleanerModel.format(info.size)).font(.caption).monospacedDigit()
                        Button { model.reveal(URL(fileURLWithPath: info.folder.path)) } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .buttonStyle(.borderless)
                        .help("Mostrar no Finder")
                    }
                }
            }
            .padding(.top, 6)
        }
        .font(.caption)
    }

    private var footer: some View {
        HStack {
            Toggle("Abrir no login", isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.launchAtLogin = $0 }))
                .toggleStyle(.checkbox)
                .font(.caption)
            Spacer()
            Button {
                Task {
                    await model.refreshGrowth()
                    await model.refreshMemory()
                    await model.scan()
                }
            } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .help("Medir de novo")
                .disabled(model.scanning || model.cleaning)
            Button("Sair") { NSApplication.shared.terminate(nil) }
                .buttonStyle(.borderless)
                .font(.caption)
        }
    }
}

struct RowView: View {
    @EnvironmentObject var model: CleanerModel
    @Binding var row: CleanerModel.Row

    var body: some View {
        let blocker = model.blocker(row)
        HStack(spacing: 8) {
            Toggle("", isOn: $row.selected)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(blocker != nil)
            Image(systemName: row.target.symbol)
                .frame(width: 18)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.target.title)
                Text(blocker.map { "Feche o \($0) para limpar" } ?? row.target.detail)
                    .font(.caption)
                    .foregroundStyle(blocker == nil ? Color.secondary : Color.orange)
                    .lineLimit(1)
            }
            Spacer()
            Text(row.target.command != nil ? "—" : CleanerModel.format(model.bytes(row)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .opacity(blocker == nil ? 1 : 0.6)
    }
}


/// Linha simples do espaço livre ao longo do tempo.
struct Sparkline: View {
    let values: [Double]

    var body: some View {
        GeometryReader { geo in
            Path { path in
                guard values.count > 1, let lo = values.min(), let hi = values.max() else { return }
                let span = max(hi - lo, 1)
                for (index, value) in values.enumerated() {
                    let x = geo.size.width * CGFloat(index) / CGFloat(values.count - 1)
                    let y = geo.size.height * (1 - CGFloat((value - lo) / span))
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(Color.accentColor, lineWidth: 1.5)
        }
    }
}
