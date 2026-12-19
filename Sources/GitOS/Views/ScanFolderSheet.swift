import SwiftUI

/// Scans a chosen parent folder and lets the user batch-import discovered git repositories.
struct ScanFolderSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var rootURL: URL?
    @State private var discovered: [URL] = []
    @State private var selectedPaths: Set<String> = []
    @State private var scanning = false
    @State private var search = ""
    @State private var scanTask: Task<Void, Never>?

    private var filtered: [URL] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return discovered }
        return discovered.filter {
            $0.lastPathComponent.localizedCaseInsensitiveContains(q)
                || $0.path.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "folder.badge.gearshape")
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Scan Folder for Repositories").font(.headline)
                    Text(rootURL?.path.abbreviatingWithTildeInPath ?? "Choose a folder like ~/Developer or ~/Personal")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer()
                Button("Choose Folder…") { chooseFolder() }
            }
            .padding(14)

            Divider()

            if !discovered.isEmpty {
                HStack(spacing: 8) {
                    ModernSearchBar(prompt: "Filter found repositories…", text: $search)
                    Button("Select All") {
                        selectedPaths.formUnion(filtered.map(\.path))
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    Button("Deselect All") {
                        for url in filtered { selectedPaths.remove(url.path) }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }

            List(filtered, id: \.path) { url in
                let isSelected = selectedPaths.contains(url.path)
                Button {
                    if isSelected { selectedPaths.remove(url.path) }
                    else { selectedPaths.insert(url.path) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? Theme.accent : .secondary)
                        RepoTile(name: url.lastPathComponent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(url.lastPathComponent).fontWeight(.medium)
                            Text(url.deletingLastPathComponent().path.abbreviatingWithTildeInPath)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.head)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .overlay {
                if scanning {
                    ProgressView("Scanning for git repositories…")
                } else if rootURL == nil {
                    ContentUnavailableView("No Folder Selected", systemImage: "folder.badge.plus",
                                           description: Text("Choose a parent folder to discover repositories inside it."))
                } else if discovered.isEmpty {
                    ContentUnavailableView("No New Repositories Found", systemImage: "checkmark.circle",
                                           description: Text("Every git repository in this folder is already in GitOS."))
                }
            }

            Divider()

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if !selectedPaths.isEmpty {
                    Text("\(selectedPaths.count) selected")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("Import \(selectedPaths.count == 1 ? "Repository" : "Repositories")") {
                    let chosen = discovered.filter { selectedPaths.contains($0.path) }
                    app.addRepositories(at: chosen)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .prominentButton()
                .disabled(selectedPaths.isEmpty)
            }
            .padding(12)
        }
        .frame(width: 560, height: 460)
        .onAppear {
            if rootURL == nil {
                DispatchQueue.main.async { chooseFolder() }
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Scan Folder"
        panel.directoryURL = rootURL ?? FileManager.default.homeDirectoryForCurrentUser
        guard panel.runModal() == .OK, let url = panel.url else { return }
        rootURL = url
        scan(url)
    }

    private func scan(_ root: URL) {
        scanTask?.cancel()
        scanning = true
        let existing = Set(app.repos.map(\.path))
        scanTask = Task.detached(priority: .userInitiated) {
            let found = AppState.discoverRepositories(in: root, existingPaths: existing)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                discovered = found
                selectedPaths = Set(found.map(\.path))
                scanning = false
            }
        }
    }
}
