import SwiftUI

/// Raycast/Linear-style quick switcher for jumping between repositories and common actions (`⌘K` / `⌘P`).
struct QuickSwitcherView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings

    let onRunAction: (@escaping () -> Void) -> Void
    let onNewFolder: () -> Void
    let onToggleFocus: () -> Void

    @State private var query = ""
    @State private var selectedID: String?
    @FocusState private var searchFocused: Bool

    private enum ItemKind {
        case repo(RepoRef)
        case action(icon: String, shortcut: String?, () -> Void)
    }

    private struct Item: Identifiable {
        let id: String
        let title: String
        let subtitle: String?
        let kind: ItemKind
    }

    private var items: [Item] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let orderedRepos = app.repos.filter(\.isPinned) + app.repos.filter { !$0.isPinned }

        let repoItems: [Item] = orderedRepos.compactMap { repo in
            let resolved = app.resolveAccount(for: repo)
            if !q.isEmpty {
                let matchesRepo = repo.name.localizedCaseInsensitiveContains(q)
                    || repo.path.localizedCaseInsensitiveContains(q)
                let matchesAccount = resolved.account?.login.localizedCaseInsensitiveContains(q) == true
                    || resolved.account?.label.localizedCaseInsensitiveContains(q) == true
                let matchesBranch = app.summaries[repo.id]?.branch?.localizedCaseInsensitiveContains(q) == true
                if !matchesRepo && !matchesAccount && !matchesBranch { return nil }
            }
            let branch = app.summaries[repo.id]?.branch
            let folder = repo.parentPath.abbreviatingWithTildeInPath
            let subtitle = branch.map { "\($0) · \(folder)" } ?? folder
            return Item(id: "repo-\(repo.id.uuidString)", title: repo.name, subtitle: subtitle, kind: .repo(repo))
        }

        let actions: [Item] = [
            Item(id: "act-clone", title: "Clone Repository…", subtitle: "Clone from GitHub or URL",
                 kind: .action(icon: "arrow.down.circle", shortcut: "⇧⌘O") { app.showingClone = true }),
            Item(id: "act-add", title: "Add Local Repository…", subtitle: "Pick an existing git folder",
                 kind: .action(icon: "plus.rectangle.on.folder", shortcut: "⌘O") { app.addRepositoryViaPanel() }),
            Item(id: "act-scan", title: "Scan Folder for Repositories…", subtitle: "Batch import repositories",
                 kind: .action(icon: "folder.badge.gearshape", shortcut: nil) { app.showingScanFolder = true }),
            Item(id: "act-health", title: "Repository Health & Cleanup…", subtitle: "Clean merged/stale branches and missing folders",
                 kind: .action(icon: "stethoscope", shortcut: nil) { app.showingRepoHealth = true }),
            Item(id: "act-folder", title: "New Custom Folder…", subtitle: "Organize sidebar repositories",
                 kind: .action(icon: "folder.badge.plus", shortcut: nil) { onNewFolder() }),
            Item(id: "act-fetch", title: "Fetch All Repositories", subtitle: "Sync every repository now",
                 kind: .action(icon: "arrow.clockwise", shortcut: "⌥⌘F") { Task { await app.sync.fetchAll() } }),
            Item(id: "act-focus", title: "Toggle Focus Mode", subtitle: "Hide or show the sidebar",
                 kind: .action(icon: "sidebar.left", shortcut: "⇧⌘F") { onToggleFocus() }),
            Item(id: "act-settings", title: "Open Settings…", subtitle: "Accounts, themes, and external apps",
                 kind: .action(icon: "gearshape", shortcut: "⌘,") { openSettings() }),
        ].filter { q.isEmpty || $0.title.localizedCaseInsensitiveContains(q) || ($0.subtitle?.localizedCaseInsensitiveContains(q) == true) }

        return repoItems + actions
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                TextField("Jump to repository or command…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($searchFocused)
                    .onSubmit { runSelected() }
                    .onExitCommand { dismiss() }
                    .onKeyPress(.upArrow) {
                        moveSelection(-1)
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        moveSelection(1)
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        dismiss()
                        return .handled
                    }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Text("ESC")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            Divider()

            ScrollViewReader { proxy in
                List(items, selection: $selectedID) { item in
                    row(for: item)
                        .tag(item.id)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedID = item.id
                            run(item)
                        }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .onChange(of: selectedID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            .overlay {
                if items.isEmpty {
                    Text("No matching repositories or commands")
                        .foregroundStyle(.secondary)
                }
            }

            Divider()
            HStack(spacing: 14) {
                Label("Navigate", systemImage: "arrow.up.arrow.down")
                Label("Open", systemImage: "return")
                Spacer()
                Text("\(items.count) result\(items.count == 1 ? "" : "s")")
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(width: 560, height: 400)
        .task {
            selectedID = items.first?.id
            try? await Task.sleep(for: .milliseconds(50))
            searchFocused = true
        }
        .onChange(of: query) {
            selectedID = items.first?.id
        }
        .onKeyPress(.upArrow) {
            moveSelection(-1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            moveSelection(1)
            return .handled
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
    }

    @ViewBuilder
    private func row(for item: Item) -> some View {
        HStack(spacing: 10) {
            switch item.kind {
            case .repo(let repo):
                let resolved = app.resolveAccount(for: repo)
                RepoTile(name: repo.name, icon: RepoIconStore.shared.icon(for: repo, account: resolved.account))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(item.title).fontWeight(.medium)
                        if repo.isPinned {
                            Image(systemName: "pin.fill").font(.caption2).foregroundStyle(Theme.accent)
                        }
                        if !repo.existsOnDisk {
                            Image(systemName: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(Theme.modified)
                        }
                    }
                    if let subtitle = item.subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                }
                Spacer()
                if let summary = app.summaries[repo.id] {
                    SummaryBadges(summary: summary)
                }
                if let account = resolved.account {
                    AvatarView(account: account, size: 16)
                }
            case .action(let icon, let shortcut, _):
                Image(systemName: icon)
                    .font(.body)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 24, height: 24)
                    .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).fontWeight(.medium)
                    if let subtitle = item.subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let shortcut {
                    Text(shortcut)
                        .font(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 3)
    }

    private func moveSelection(_ delta: Int) {
        let current = items
        guard !current.isEmpty else { return }
        guard let selectedID, let idx = current.firstIndex(where: { $0.id == selectedID }) else {
            self.selectedID = current.first?.id
            return
        }
        let next = max(0, min(current.count - 1, idx + delta))
        self.selectedID = current[next].id
    }

    private func runSelected() {
        guard let id = selectedID ?? items.first?.id,
              let item = items.first(where: { $0.id == id }) else { return }
        run(item)
    }

    private func run(_ item: Item) {
        switch item.kind {
        case .repo(let repo):
            app.selectedRepoID = repo.id
            dismiss()
        case .action(_, _, let action):
            onRunAction(action)
            dismiss()
        }
    }
}
