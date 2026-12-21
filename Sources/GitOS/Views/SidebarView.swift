import SwiftUI

/// Modern card-based sidebar with larger typography, icon-driven controls,
/// visual status/sync bars, collapsible sections, and custom folders.
struct SidebarView: View {
    @Environment(AppState.self) private var app
    @State private var searchQuery = ""
    @State private var statusFilter: SidebarStatusFilter = .all
    @State private var newFolderName = ""
    @State private var renamingFolder: RepoFolder?
    @State private var renameFolderText = ""
    @State private var dropTargetSectionID: String?
    @FocusState private var searchFocused: Bool
    @Namespace private var selectionNamespace
    @Namespace private var filterNamespace

    private func openNewFolderPrompt(movingRepoID: RepoRef.ID? = nil) {
        newFolderName = ""
        app.pendingCustomFolderRepoID = movingRepoID
        app.showingNewCustomFolder = true
    }

    private var isFiltering: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || statusFilter != .all
    }

    private var sections: [SidebarSection] {
        app.sidebarSections(searchQuery: searchQuery, statusFilter: statusFilter)
    }

    private func count(for filter: SidebarStatusFilter) -> Int {
        guard filter != .all else { return app.repos.count }
        return app.repos.filter {
            filter.matches($0, summary: app.summaries[$0.id], existsOnDisk: $0.existsOnDisk)
        }.count
    }

    private func isCollapsed(_ sectionID: String) -> Bool {
        !isFiltering && app.collapsedSidebarSections.contains(sectionID)
    }

    var body: some View {
        @Bindable var app = app
        VStack(spacing: 0) {
            if Theme.isFlat {
                sidebarHeader
            }
            commandDeck
            repoCardsScroll
        }
        .background(Theme.solid ? Theme.panel : Color.clear)
        .tourStop(.sidebar)
        .toolbar {
            if !Theme.isFlat {
                ToolbarItemGroup {
                    headerActionButtons
                    addMenu
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 6) {
                if AppUpdater.shared.showsPrompt {
                    UpdatePrompt(updater: AppUpdater.shared)
                }
                SidebarAccountFooter()
            }
            .background {
                if Theme.solid {
                    Theme.panel
                } else {
                    Rectangle().fill(.regularMaterial)
                }
            }
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Theme.isFlat ? Theme.line : Color.primary.opacity(0.08))
                    .frame(height: 1)
            }
        }
        .ignoresSafeArea(.container, edges: Theme.isFlat ? .top : [])
        .alert("New Custom Folder", isPresented: $app.showingNewCustomFolder) {
            TextField("Folder name", text: $newFolderName)
            Button("Create") {
                if let folder = app.createCustomFolder(named: newFolderName),
                   let repoID = app.pendingCustomFolderRepoID {
                    app.moveRepo(repoID, toCustomFolder: folder.id)
                }
                app.pendingCustomFolderRepoID = nil
                newFolderName = ""
            }
            Button("Cancel", role: .cancel) {
                app.pendingCustomFolderRepoID = nil
                newFolderName = ""
            }
        } message: {
            Text("Organize repositories into a custom sidebar folder.")
        }
        .alert("Rename Folder", isPresented: Binding(
            get: { renamingFolder != nil },
            set: { if !$0 { renamingFolder = nil } }
        )) {
            TextField("Folder name", text: $renameFolderText)
            Button("Rename") {
                if let folder = renamingFolder {
                    app.renameCustomFolder(folder.id, to: renameFolderText)
                }
                renamingFolder = nil
            }
            Button("Cancel", role: .cancel) { renamingFolder = nil }
        }
    }

    // MARK: - Header & Command Deck

    private var sidebarHeader: some View {
        HStack(spacing: 10) {
            GitOSMark(size: 22)
                .tourStop(.finish)
            // A narrow sidebar wrapped the title one letter per line; drop it there instead.
            ViewThatFits(in: .horizontal) {
                Text("GitOS")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
            Spacer()
            headerActionButtons
            addMenu
                .labelStyle(.iconOnly)
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
        }
        .padding(.horizontal, 14)
        .padding(.top, 46)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var headerActionButtons: some View {
        @Bindable var app = app
        HStack(spacing: 10) {
            Button {
                Task { await app.sync.fetchAll() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(app.sync.isFetching ? Theme.accent : .secondary)
            }
            .buttonStyle(.borderless)
            .disabled(app.sync.isFetching)
            .accessibilityLabel("Fetch all repositories")
            .help("Fetch all repositories (⌥⌘F)")

            Button {
                app.showingRepoHealth = true
            } label: {
                Image(systemName: "stethoscope")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(count(for: .issues) > 0 ? Theme.modified : .secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Repository health and cleanup")
            .help("Repository health & cleanup")

            Button {
                openNewFolderPrompt()
            } label: {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("New custom folder")
            .help("New custom folder")

            Menu {
                Picker("Group by", selection: $app.preferences.sidebarGrouping) {
                    ForEach(SidebarGrouping.allCases, id: \.self) { grouping in
                        Text(grouping.title).tag(grouping)
                    }
                }
            } label: {
                Image(systemName: app.preferences.sidebarGrouping == .none
                      ? "square.grid.2x2"
                      : "rectangle.3.group.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(app.preferences.sidebarGrouping == .none ? Color.secondary : Theme.accent)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Group repositories by \(app.preferences.sidebarGrouping.title)")
            .help("Group by: \(app.preferences.sidebarGrouping.title)")
        }
    }

    private var commandDeck: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Search…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .focused($searchFocused)
                    .onExitCommand {
                        searchQuery = ""
                        searchFocused = false
                    }
                    .onSubmit {
                        if let first = sections.first?.repos.first {
                            app.selectedRepoID = first.id
                        }
                    }
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                } else {
                    Button {
                        app.showingQuickSwitcher = true
                    } label: {
                        Image(systemName: "command.square")
                            .font(.system(size: 14))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Quick Switcher")
                    .help("Quick Switcher (⌘K or ⌘P)")
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(Theme.isFlat ? Theme.chip : Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 10))

            if !app.repos.isEmpty {
                iconFilterBar
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, Theme.isFlat ? 0 : 8)
        .padding(.bottom, 10)
    }

    private var iconFilterBar: some View {
        HStack(spacing: 4) {
            ForEach(SidebarStatusFilter.allCases, id: \.self) { filter in
                let filterCount = count(for: filter)
                let issueCount = count(for: .issues)
                if filter != .issues || issueCount > 0 || statusFilter == .issues {
                    let selected = statusFilter == filter
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                            statusFilter = filter
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: icon(for: filter))
                                .font(.system(size: 12, weight: .semibold))
                            if filter != .all && filterCount > 0 {
                                Text("\(filterCount)")
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(Theme.accent.opacity(0.18))
                                    .matchedGeometryEffect(id: "filterPill", in: filterNamespace)
                            }
                        }
                        .foregroundStyle(selected ? Theme.accent : .secondary)
                        .contentShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(filter.title)
                    .help("\(filter.title) (\(filterCount))")
                }
            }
        }
        .padding(3)
        .background(Theme.isFlat ? Theme.chip.opacity(0.75) : Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 9))
    }

    private func icon(for filter: SidebarStatusFilter) -> String {
        switch filter {
        case .all: "square.grid.2x2"
        case .dirty: "pencil.circle"
        case .aheadBehind: "arrow.up.arrow.down.circle"
        case .issues: "exclamationmark.triangle"
        }
    }

    // MARK: - Modern Card List

    private var repoCardsScroll: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                Color.clear.frame(height: 0).id("sidebar-top")
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(sections) { section in
                        let collapsed = isCollapsed(section.id)
                        VStack(alignment: .leading, spacing: 6) {
                            SidebarSectionHeaderView(
                                section: section,
                                isCollapsed: collapsed,
                                canCollapse: !isFiltering,
                                isDropTarget: dropTargetSectionID == section.id,
                                onToggleCollapse: {
                                    guard !isFiltering else { return }
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                        app.toggleSectionCollapsed(section.id)
                                    }
                                }
                            )
                            .contextMenu {
                                if case .customFolder(let folder) = section.kind {
                                    Button("Rename Folder…") {
                                        renamingFolder = folder
                                        renameFolderText = folder.name
                                    }
                                    Button("Delete Folder", role: .destructive) {
                                        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                                            app.deleteCustomFolder(folder.id)
                                        }
                                    }
                                }
                            }
                            .dropDestination(for: String.self) { items, _ in
                                handleDrop(items, onto: section)
                            } isTargeted: { targeted in
                                updateDropTarget(targeted, section: section)
                            }

                            if !collapsed {
                                if case .customFolder = section.kind, section.repos.isEmpty {
                                    HStack(spacing: 6) {
                                        Image(systemName: "arrow.down.doc")
                                            .font(.caption)
                                        Text("Drop here")
                                            .font(.system(size: 12))
                                    }
                                    .foregroundStyle(.tertiary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10)
                                            .strokeBorder(
                                                dropTargetSectionID == section.id ? Theme.accent.opacity(0.6) : Color.primary.opacity(0.12),
                                                style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                                            )
                                    )
                                    .dropDestination(for: String.self) { items, _ in
                                        handleDrop(items, onto: section)
                                    } isTargeted: { targeted in
                                        updateDropTarget(targeted, section: section)
                                    }
                                }

                                ForEach(section.repos) { repo in
                                    SidebarRepoCard(
                                        repo: repo,
                                        resolved: app.resolveAccount(for: repo),
                                        summary: app.summaries[repo.id],
                                        isSelected: app.selectedRepoID == repo.id,
                                        selectionNamespace: selectionNamespace,
                                        onSelect: {
                                            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                                                app.selectedRepoID = repo.id
                                            }
                                        },
                                        onTogglePin: { togglePinAnimated(repo, scrollProxy: scrollProxy) }
                                    )
                                    .transition(.asymmetric(
                                        insertion: .move(edge: .top).combined(with: .opacity),
                                        removal: .opacity.combined(with: .scale(scale: 0.96))
                                    ))
                                    .draggable(repo.id.uuidString) {
                                        Label(repo.name, systemImage: "folder")
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                                    }
                                    .contextMenu { repoContextMenu(for: repo, scrollProxy: scrollProxy) }
                                    .dropDestination(for: String.self) { items, _ in
                                        handleDrop(items, onto: section)
                                    } isTargeted: { targeted in
                                        updateDropTarget(targeted, section: section)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
        }
        .overlay {
            if app.repos.isEmpty {
                ContentUnavailableView {
                    Label("No Repositories", systemImage: "tray")
                } description: {
                    Text("Add a folder, clone from GitHub, or scan.")
                } actions: {
                    HStack(spacing: 8) {
                        Button("Add…") { app.addRepositoryViaPanel() }
                        Button("Scan…") { app.showingScanFolder = true }
                    }
                    .controlSize(.small)
                }
            } else if sections.isEmpty {
                ContentUnavailableView {
                    Label("No Matches", systemImage: "magnifyingglass")
                } actions: {
                    Button("Reset") {
                        searchQuery = ""
                        statusFilter = .all
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Menus & Helpers

    private var addMenu: some View {
        Menu {
            Button("Add Local Repository…") { app.addRepositoryViaPanel() }
            Button("Clone Repository…") { app.showingClone = true }
            Button("Scan Folder for Repositories…") { app.showingScanFolder = true }
            Divider()
            Button("New Custom Folder…") {
                openNewFolderPrompt()
            }
            Divider()
            Button("Repository Health & Cleanup…") { app.showingRepoHealth = true }
        } label: {
            Label("Add Repository", systemImage: "plus")
        }
        .accessibilityLabel("Add, clone, or scan repositories")
        .help("Add, clone, or scan repositories")
    }

    private func togglePinAnimated(_ repo: RepoRef, scrollProxy: ScrollViewProxy) {
        let willPin = !repo.isPinned
        withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
            app.togglePin(repo.id)
            if willPin {
                scrollProxy.scrollTo("sidebar-top", anchor: .top)
            }
        }
    }

    @ViewBuilder
    private func repoContextMenu(for repo: RepoRef, scrollProxy: ScrollViewProxy) -> some View {
        Button(repo.isPinned ? "Unpin" : "Pin",
               systemImage: repo.isPinned ? "pin.slash" : "pin") {
            togglePinAnimated(repo, scrollProxy: scrollProxy)
        }
        Menu("Move to Folder", systemImage: "folder") {
            ForEach(app.customFolders) { folder in
                Button {
                    app.moveRepo(repo.id, toCustomFolder: folder.id)
                } label: {
                    if repo.customFolderID == folder.id {
                        Label(folder.name, systemImage: "checkmark")
                    } else {
                        Text(folder.name)
                    }
                }
            }
            if repo.customFolderID != nil {
                Divider()
                Button("Remove from Folder") {
                    app.moveRepo(repo.id, toCustomFolder: nil)
                }
            }
            if !app.customFolders.isEmpty { Divider() }
            Button("New Folder…") {
                openNewFolderPrompt(movingRepoID: repo.id)
            }
        }
        Divider()
        if !repo.existsOnDisk {
            Button("Locate Folder…", systemImage: "folder.badge.questionmark") {
                app.relocateRepository(repo.id)
            }
        } else {
            if let editor = ExternalApp.preferred(bundleID: app.preferences.preferredEditorBundleID, kind: .editor) {
                Button("Open in \(editor.name)", systemImage: "chevron.left.forwardslash.chevron.right") {
                    ExternalApp.open(repo.url, with: editor)
                }
            }
            if let terminal = ExternalApp.preferred(bundleID: app.preferences.preferredTerminalBundleID, kind: .terminal) {
                Button("Open in \(terminal.name)", systemImage: "terminal") {
                    ExternalApp.open(repo.url, with: terminal)
                }
            }
            Menu("Open in", systemImage: "arrow.up.forward.app") {
                let editors = ExternalApp.installed(kind: .editor)
                let terminals = ExternalApp.installed(kind: .terminal)
                if !editors.isEmpty {
                    Section("Editors") {
                        ForEach(editors) { editor in
                            Button(editor.name) { ExternalApp.open(repo.url, with: editor) }
                        }
                    }
                }
                if !terminals.isEmpty {
                    Section("Terminals") {
                        ForEach(terminals) { terminal in
                            Button(terminal.name) { ExternalApp.open(repo.url, with: terminal) }
                        }
                    }
                }
                Divider()
                Button("Choose Application…") { openInChosenApp(repo.url) }
            }
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([repo.url]) }
        }
        Divider()
        Button("Remove from GitOS", role: .destructive) { app.removeRepository(repo.id) }
    }

    private func updateDropTarget(_ targeted: Bool, section: SidebarSection) {
        if case .pinned = section.kind { return }
        if targeted {
            dropTargetSectionID = section.id
        } else if dropTargetSectionID == section.id {
            dropTargetSectionID = nil
        }
    }

    private func handleDrop(_ items: [String], onto section: SidebarSection) -> Bool {
        let targetFolderID: UUID?
        switch section.kind {
        case .customFolder(let folder):
            targetFolderID = folder.id
        case .account, .folder, .all:
            targetFolderID = nil
        case .pinned:
            return false
        }
        var moved = false
        for raw in items {
            if let repoID = UUID(uuidString: raw) {
                app.moveRepo(repoID, toCustomFolder: targetFolderID)
                moved = true
            }
        }
        return moved
    }

    private func openInChosenApp(_ url: URL) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Open"
        guard panel.runModal() == .OK, let appURL = panel.url else { return }
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
    }
}

// MARK: - Section Header

private struct SidebarSectionHeaderView: View {
    let section: SidebarSection
    let isCollapsed: Bool
    var canCollapse = true
    var isDropTarget = false
    let onToggleCollapse: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: onToggleCollapse) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                    .opacity(canCollapse ? 1 : 0.35)
                    .frame(width: 12)
                switch section.kind {
                case .pinned:
                    Image(systemName: "pin.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accent)
                case .customFolder:
                    Image(systemName: "folder.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accent)
                case .account(let account):
                    if let account {
                        AvatarView(account: account, size: 15)
                    } else {
                        Image(systemName: "person.crop.circle.badge.questionmark")
                            .font(.system(size: 12))
                    }
                case .folder:
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                case .all:
                    EmptyView()
                }
                Text(section.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 4)
                Text("\(section.repos.count)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                isDropTarget
                    ? Theme.accent.opacity(0.18)
                    : (hovering && canCollapse ? Color.primary.opacity(0.05) : Color.clear),
                in: RoundedRectangle(cornerRadius: 7)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canCollapse)
        .onHover { hovering = $0 }
        .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")
    }
}

// MARK: - Modern Repo Card

private struct SidebarRepoCard: View {
    let repo: RepoRef
    let resolved: ResolvedAccount
    let summary: RepoSummary?
    let isSelected: Bool
    let selectionNamespace: Namespace.ID
    let onSelect: () -> Void
    let onTogglePin: () -> Void

    @State private var hovering = false

    private var missing: Bool { !repo.existsOnDisk }

    var body: some View {
        HStack(spacing: 11) {
            RepoTile(
                name: repo.name,
                icon: RepoIconStore.shared.icon(for: repo, account: resolved.account),
                size: 30
            )
            .opacity(missing ? 0.45 : 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(repo.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(missing ? .secondary : .primary)
                    .lineLimit(1)

                if missing {
                    Image(systemName: "folder.badge.questionmark")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.modified)
                        .help("Folder missing on disk")
                } else if let branch = summary?.branch, !branch.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 10, weight: .medium))
                        Text(branch)
                            .lineLimit(1)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 4)

            Button(action: onTogglePin) {
                Image(systemName: repo.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(repo.isPinned ? Theme.accent : .secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hovering || repo.isPinned ? 1 : 0)
            .accessibilityLabel(repo.isPinned ? "Unpin repository" : "Pin repository")
            .help(repo.isPinned ? "Unpin repository" : "Pin repository")
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 9)
        .background {
            ZStack {
                if hovering && !isSelected {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.primary.opacity(0.055))
                }
                if isSelected {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Theme.accent.opacity(0.22))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(Theme.accent.opacity(0.6), lineWidth: 1.25)
                        )
                        .shadow(color: Theme.accent.opacity(0.15), radius: 4, y: 1)
                        .matchedGeometryEffect(id: "repoSelectionPill", in: selectionNamespace)
                }
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture(perform: onSelect)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Select Repository", onSelect)
        .onHover { hovering = $0 }
    }
}

// MARK: - Footer

private struct SidebarAccountFooter: View {
    @Environment(AppState.self) private var app

    var body: some View {
        SettingsLink {
            HStack(spacing: 10) {
                if let account = app.account(id: app.defaultAccountID) {
                    AvatarView(account: account, size: 24)
                    Text(account.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                } else {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "gearshape")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                Theme.isFlat ? Theme.chip.opacity(0.7) : Color.primary.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 10)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .accessibilityLabel("Accounts and Settings")
        .help("Accounts & Settings")
    }
}
