import SwiftUI

struct RepoView: View {
    @Environment(AppState.self) private var app
    @State var model: RepoModel
    @State private var tab: Tab = .changes
    @State private var newBranchName = ""
    @State private var showingNewBranch = false
    @State private var showingTokenSignIn = false
    @State private var watcher: RepoWatcher?
    @Environment(\.focusMode) private var focusMode

    enum Tab: String, CaseIterable {
        case changes = "Changes", history = "History", pulls = "Pull Requests", issues = "Issues"
        case stashes = "Stashes", worktrees = "Worktrees"

        var isPro: Bool { self == .pulls || self == .issues || self == .worktrees }

        var icon: String {
            switch self {
            case .changes: "square.and.pencil"
            case .history: "clock.arrow.circlepath"
            case .pulls: "arrow.triangle.pull"
            case .issues: "smallcircle.filled.circle"
            case .stashes: "tray.full"
            case .worktrees: "square.stack.3d.up"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Focus mode clears everything around the content, so the selected pane
            // gets the whole window. The operation banner stays: a merge or rebase
            // in progress is too important to hide.
            if !focusMode.wrappedValue {
                if Theme.isFlat { flatHeader }
                RepoTabBar(selection: $tab, count: count(for:))
                    .tourStop(.tabs)
                Divider()
                if model.app.hasRejectedSignIn(for: model.ref), let account = model.resolved.account {
                    ReconnectBanner(account: account)
                    Divider()
                }
                if model.isGitButlerWorkspace {
                    GitButlerBanner(model: model)
                    Divider()
                }
            }
            if let operation = model.operation {
                OperationBanner(model: model, operation: operation) {
                    tab = .changes
                    model.selectedChangeID = model.status.conflicted.first?.id
                }
                Divider()
            }
            // Empty states only take the height they need, so the content has to claim the rest.
            // Otherwise the whole stack shrinks and floats in the middle of the window.
            Group {
                switch tab {
                case .changes: ChangesView(model: model)
                case .history: HistoryView(model: model)
                case .pulls: ProGate(feature: .pullRequests) { PullRequestsView(model: model) }
                case .issues: ProGate(feature: .issues) { IssuesView(model: model) { tab = .changes } }
                case .stashes: StashesView(model: model)
                case .worktrees: ProGate(feature: .worktrees) { WorktreesView(model: model) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !focusMode.wrappedValue {
                Divider()
                RepoStatusBar(model: model)
            }
        }
        .ignoresSafeArea(.container, edges: Theme.isFlat ? .top : [])
        .background(Theme.canvas)
        .overlay(alignment: .bottomTrailing) {
            if let notice = model.notice {
                NoticeToast(notice: notice) { model.notice = nil }
                    .padding(.trailing, 16).padding(.bottom, 40)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: notice.id) {
                        AccessibilityNotification.Announcement("\(notice.title) \(notice.detail)").post()
                        try? await Task.sleep(for: .seconds(4))
                        if model.notice?.id == notice.id { model.notice = nil }
                    }
            }
        }
        .animation(.snappy(duration: 0.25), value: model.notice)
        .navigationTitle(model.ref.name)
        .navigationSubtitle(model.status.branch ?? "detached HEAD")
        .toolbar {
            // The flat style draws these in its own header instead (see `flatHeader`).
            if !Theme.isFlat {
                ToolbarItem { AccountMenu(model: model).tourStop(.account) }
                ToolbarItem { BranchPicker(model: model) { showingNewBranch = true }.tourStop(.branch) }
                ToolbarItem { checksMenu }
                ToolbarItem { syncButton.tourStop(.sync) }
            }
        }
        .task {
            await model.refresh()
            await model.loadGitHub()
            guard !Task.isCancelled else { return }
            watcher = RepoWatcher(path: model.repo.url.path) { [model] in model.scheduleRefresh() }
        }
        .onChange(of: Tour.shared.step) {
            // The tour shows the parts it points at: the right tab, and the tab bar out of focus mode.
            guard let step = Tour.shared.step else { return }
            if focusMode.wrappedValue { focusMode.wrappedValue = false }
            if let required = step.requiredTab, tab != required {
                withAnimation(.snappy(duration: 0.2)) { tab = required }
            }
        }
        .onDisappear {
            watcher?.stop()
            watcher = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refresh() }
        }
        .background {
            Button("Refresh") { Task { await model.refresh() } }
                .keyboardShortcut("r")
                .hidden()
            // The tab bar is gone in focus mode, so the sections stay reachable from the keyboard.
            ForEach(Array(Tab.allCases.enumerated()), id: \.element) { index, target in
                Button(target.rawValue) { withAnimation(.snappy(duration: 0.2)) { tab = target } }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                    .hidden()
            }
            if focusMode.wrappedValue {
                Button("Exit Focus Mode") {
                    withAnimation(.snappy(duration: 0.2)) { focusMode.wrappedValue = false }
                }
                .keyboardShortcut(.escape, modifiers: [])
                .hidden()
            }
        }
        .alert("Git error", isPresented: Binding(
            get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil; model.errorOffersOrgAccess = false } }
        )) {
            if model.errorOffersOrgAccess, let url = model.app.gitHubConnectionURL {
                Button("Use an Access Token…") { showingTokenSignIn = true }
                Button("Review Access on GitHub") { NSWorkspace.shared.open(url) }
            }
            Button("OK") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .confirmationDialog("\(model.status.branch ?? "This branch") and \(model.status.upstream ?? "the remote") have both changed",
                            isPresented: $model.divergentPull) {
            Button("Merge") { Task { await model.pull(strategy: .merge) } }
            Button("Rebase") { Task { await model.pull(strategy: .rebase) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("""
            You have \(model.status.ahead) commit\(model.status.ahead == 1 ? "" : "s") that aren't on the remote, \
            and the remote has \(model.status.behind) you don't have.

            Merge keeps both histories and joins them with a merge commit. \
            Rebase replays your commits on top of the remote's, for a straight history.

            To skip this question, set pull.rebase in git (for example git config pull.rebase false).
            """)
        }
        .alert("Push as \(model.pushWarning?.account.title ?? "")?", isPresented: Binding(
            get: { model.pushWarning != nil }, set: { if !$0 { model.pushWarning = nil } }
        ), presenting: model.pushWarning) { _ in
            Button("Push Anyway", role: .destructive) { Task { await model.push(force: true) } }
            Button("Cancel", role: .cancel) {}
        } message: { warning in
            Text("Unpushed commits were authored as \(warning.foreignEmails.joined(separator: ", ")), which isn't an email on \(warning.account.title).")
        }
        .sheet(isPresented: $model.showingAddRemote) {
            AddRemoteSheet(model: model)
                .flatPresentation()
        }
        .sheet(isPresented: $showingTokenSignIn) {
            SignInSheet(startWithToken: true) { _ in Task { await model.fetch() } }
                .flatPresentation()
        }
        .sheet(isPresented: $showingNewBranch) {
            NewBranchSheet(name: $newBranchName, base: model.status.branch) {
                let name = newBranchName
                newBranchName = ""
                Task { await model.createBranch(name) }
            }
                .flatPresentation()
        }
    }

    @ViewBuilder private var checksMenu: some View {
        if Licensing.shared.isPro, let checks = model.headChecks, checks.state != .none {
            ChecksMenu(checks: checks, branch: model.status.branch)
        }
    }

    /// The flat style's stand-in for the window toolbar: the repository's name and branch,
    /// then the same controls drawn as solid chips.
    private var flatHeader: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.ref.name)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 10, weight: .medium))
                    Text(model.status.branch ?? "detached HEAD")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .contextMenu { if let branch = model.status.branch { CopyBranchNameButton(name: branch) } }
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            AccountMenu(model: model).chip().tourStop(.account)
            BranchPicker(model: model) { showingNewBranch = true }.chip().tourStop(.branch)
            checksMenu.chip()
            syncButton.chip().tourStop(.sync)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
    }

    private func count(for tab: Tab) -> Int {
        switch tab {
        case .changes: model.status.staged.count + model.status.unstaged.count + model.status.conflicted.count
        case .stashes: model.stashes.count
        case .worktrees: max(model.worktrees.count - 1, 0)
        case .pulls: model.pullRequests.count
        case .issues: model.issues.count
        case .history: 0
        }
    }

    private var syncButton: some View {
        Menu {
            Group {
                Button("Fetch", systemImage: "arrow.clockwise") { Task { await model.fetch() } }
                Button("Pull", systemImage: "arrow.down") { Task { await model.pull() } }
                Button("Push", systemImage: "arrow.up") { Task { await model.push() } }
                Divider()
                Button("Force Push (with Lease)", systemImage: "exclamationmark.arrow.triangle.2.circlepath") {
                    Task { await model.forcePush() }
                }
                .help("Overwrites the remote branch unless someone else pushed to it since your last fetch")
            }
            .disabled(model.remotes.isEmpty)
            Divider()
            Button("Add Remote…", systemImage: "plus") { model.showingAddRemote = true }
        } label: {
            if let activity = model.activity {
                Label(activity, systemImage: "hourglass")
            } else if model.remotes.isEmpty {
                Label("Add Remote", systemImage: "plus")
            } else {
                Label(syncTitle, systemImage: syncIcon)
            }
        } primaryAction: {
            if model.remotes.isEmpty {
                model.showingAddRemote = true
            } else {
                Task { await model.sync() }
            }
        }
        .labelStyle(.titleAndIcon)
        .disabled(model.isBusy || (model.isGitButlerWorkspace && !model.remotes.isEmpty))
        .help(model.isGitButlerWorkspace ? "GitButler manages this branch. Sync it from GitButler"
              : model.remotes.isEmpty ? "Connect this repository to a remote" : "Fetch, pull or push")
    }

    private var syncTitle: String {
        let status = model.status
        if status.upstream == nil { return "Publish" }
        if status.behind > 0 && status.ahead > 0 { return "↓\(status.behind) ↑\(status.ahead)" }
        if status.behind > 0 { return "Pull ↓\(status.behind)" }
        if status.ahead > 0 { return "Push ↑\(status.ahead)" }
        return "Fetch"
    }

    private var syncIcon: String {
        let status = model.status
        if status.upstream == nil || status.ahead > 0 && status.behind == 0 { return "arrow.up.circle" }
        if status.behind > 0 { return "arrow.down.circle" }
        return "arrow.clockwise"
    }
}

private struct NewBranchSheet: View {
    @Binding var name: String
    let base: String?
    let onCreate: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            TextField("Branch name", text: $name)
                .onSubmit(create)
            if let base {
                Text("Branches from \(base)").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 380)
        .sheetActions(cancel: { dismiss() }) {
            Button("Create Branch", action: create).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                .prominentButton()
        }
        .navigationTitle("New Branch")
    }

    private func create() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        name = name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "-")
        onCreate()
        dismiss()
    }
}

private struct ChecksMenu: View {
    let checks: CheckSummary
    let branch: String?
    @State private var isOpen = false
    @State private var hoveredIndex: Int?

    var body: some View {
        Button { isOpen.toggle() } label: {
            ChecksBadge(checks: checks)
        }
        .help("Checks on \(branch ?? "HEAD"): \(checks.description)")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text("Checks on \(branch ?? "HEAD")")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(checks.description)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                Rectangle().fill(Theme.line).frame(height: 1)

                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(checks.items.enumerated()), id: \.offset) { index, item in
                        let isHovering = hoveredIndex == index
                        Button {
                            if let url = item.url { NSWorkspace.shared.open(url) }
                            isOpen = false
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: item.state == .success ? "checkmark.circle.fill"
                                      : item.state == .failure ? "xmark.circle.fill" : "clock.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(item.state == .success ? Theme.added
                                                     : item.state == .failure ? Theme.removed : Theme.modified)
                                Text(item.name)
                                    .font(.system(size: 13))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                if item.url != nil {
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                isHovering ? Theme.accent.opacity(0.18) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .disabled(item.url == nil)
                        .onHover { hoveredIndex = $0 ? index : (hoveredIndex == index ? nil : hoveredIndex) }
                    }
                }
                .padding(6)
            }
            .frame(minWidth: 260, maxWidth: 340)
            .background(Theme.panel)
            .flatPresentation()
        }
    }
}

struct AccountMenu: View {
    @Environment(AppState.self) private var app
    let model: RepoModel
    @State private var avatar: NSImage?
    @State private var isOpen = false
    @State private var hoveredID: String?

    var body: some View {
        let resolved = model.resolved
        Button { isOpen.toggle() } label: {
            HStack(spacing: 6) {
                if let account = resolved.account {
                    if Theme.isFlat {
                        AvatarView(account: account, size: 18)
                    } else if let avatar {
                        // Toolbar menu labels ignore frame/clipShape, so the image must already be 18pt and round.
                        Image(nsImage: avatar)
                    } else {
                        Image(systemName: "person.crop.circle")
                    }
                    Text(account.login)
                } else {
                    Image(systemName: "person.crop.circle.badge.questionmark")
                    Text("No account")
                }
            }
        }
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Account for \(model.ref.name)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 6)

                VStack(alignment: .leading, spacing: 2) {
                    accountOptionRow(
                        id: "auto",
                        title: automaticDescription,
                        selected: model.ref.accountOverride == nil
                    ) {
                        app.setOverride(nil, for: model.repoID)
                        isOpen = false
                    }

                    ForEach(app.accounts) { account in
                        accountOptionRow(
                            id: account.id.uuidString,
                            title: account.title,
                            account: account,
                            selected: model.ref.accountOverride == account.id
                        ) {
                            app.setOverride(account.id, for: model.repoID)
                            isOpen = false
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 8)

                if let account = resolved.account {
                    Rectangle().fill(Theme.line).frame(height: 1)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Commits as")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("\(account.commitName) <\(account.commitEmail)>")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        if let signing = account.signing, !signing.key.isEmpty {
                            Text("Signed with \(signing.format.title)")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }

                Rectangle().fill(Theme.line).frame(height: 1)

                SettingsLink {
                    HStack {
                        Text("Manage Accounts & Folder Rules…")
                            .font(.system(size: 13))
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        hoveredID == "settings" ? Theme.accent.opacity(0.18) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .onHover { hoveredID = $0 ? "settings" : (hoveredID == "settings" ? nil : hoveredID) }
                .padding(6)
            }
            .frame(minWidth: 290, maxWidth: 360)
            .background(Theme.panel)
            .flatPresentation()
        }
        .help(resolved.account.map { "\($0.title): \(resolved.explanation)" } ?? resolved.explanation)
        .task(id: resolved.account?.avatarURL) { avatar = await Self.roundAvatar(resolved.account?.avatarURL) }
    }

    private func accountOptionRow(
        id: String,
        title: String,
        account: Account? = nil,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isHovering = hoveredID == id
        return Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .opacity(selected ? 1 : 0)
                    .frame(width: 14)
                if let account {
                    AvatarView(account: account, size: 16)
                }
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                isHovering ? Theme.accent.opacity(0.18) : Color.clear,
                in: RoundedRectangle(cornerRadius: 7)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .onHover { hoveredID = $0 ? id : (hoveredID == id ? nil : hoveredID) }
    }

    private static func roundAvatar(_ url: URL?, side: CGFloat = 18) async -> NSImage? {
        guard let url = url.flatMap({ URL(string: $0.absoluteString + "&s=\(Int(side * 3))") }),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let source = NSImage(data: data) else { return nil }
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSBezierPath(ovalIn: rect).addClip()
            source.draw(in: rect)
            return true
        }
    }

    /// Describes what "automatic" would resolve to without the override.
    private var automaticDescription: String {
        var ref = model.ref
        ref.accountOverride = nil
        let automatic = app.resolveAccount(for: ref)
        guard let account = automatic.account else { return "Automatic (none)" }
        return "Automatic: \(account.title) (\(automatic.explanation.lowercased()))"
    }
}

struct AvatarView: View {
    let account: Account
    var size: CGFloat = 20
    @Environment(AppState.self) private var app: AppState?

    var body: some View {
        AsyncImage(url: account.avatarURL.map { URL(string: $0.absoluteString + "&s=\(Int(size * 3))") ?? $0 }) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            // One person often has several accounts with the same first letter, so the letter comes
            // from the label (Work → W) and the colour from the account's place in the list.
            let tint = Theme.lanes[Account.badgeIndex(of: account.id, in: app?.accounts ?? [account]) % Theme.lanes.count]
            Text(account.badgeInitial)
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(Theme.isFlat ? Theme.canvas : tint)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(tint.opacity(Theme.isFlat ? 1 : 0.22))
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

/// Shown on the GitHub tabs when they can't load. Offers to add a remote if that's what's missing.
struct GitHubUnavailableView: View {
    let title: String
    let systemImage: String
    let reason: String
    let model: RepoModel

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(reason)
        } actions: {
            if model.remotes.isEmpty {
                Button("Add Remote…") { model.showingAddRemote = true }
                    .prominentButton()
            }
        }
    }
}

private struct AddRemoteSheet: View {
    @Bindable var model: RepoModel
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var urlMode = false
    @State private var typedURL = ""
    @State private var pickedURL: String?
    @State private var problem: String?
    @State private var adding = false

    private var account: Account? { model.resolved.account }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }
    private var chosenURL: String {
        urlMode ? typedURL.trimmingCharacters(in: .whitespaces) : pickedURL ?? ""
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TextField("Name", text: $name)
                    .frame(maxWidth: 220)
                Spacer()
                SegmentedControl(title: "Source", selection: $urlMode,
                                 options: [(false, "From account"), (true, "URL")])
                .labelsHidden()
                .frame(width: 200)
                .disabled(account == nil)
            }
            .padding(12)

            if urlMode {
                Form {
                    TextField("Repository URL", text: $typedURL, prompt: Text("https://github.com/owner/repo.git"))
                    Text("SSH URLs work too. They're fetched over HTTPS with this repository's account.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .formStyle(.grouped)
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                AccountRepoPicker(account: account, cloneURL: $pickedURL)
            }

            Divider()
            HStack {
                if let problem {
                    Text(problem).foregroundStyle(Theme.removed).font(.caption).lineLimit(2)
                } else if let account {
                    Text("Uses \(account.title)").foregroundStyle(.secondary).font(.caption).lineLimit(1)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add Remote", action: add)
                    .keyboardShortcut(.defaultAction)
                    .prominentButton()
                    .disabled(trimmedName.isEmpty || chosenURL.isEmpty || adding)
            }
            .padding(12)
        }
        .frame(width: 620, height: 520)
        .onAppear {
            name = model.remotes.contains { $0.name == "origin" } ? "upstream" : "origin"
            urlMode = account == nil
        }
    }

    private func add() {
        problem = model.remoteProblem(name: trimmedName, url: chosenURL)
        guard problem == nil else { return }
        adding = true
        Task {
            do {
                try await model.addRemote(name: trimmedName, url: chosenURL)
                dismiss()
            } catch {
                problem = error.localizedDescription
            }
            adding = false
        }
    }
}

/// The repository's sections. Uses a sliding selection pill matching the sidebar.
private struct RepoTabBar: View {
    @Binding var selection: RepoView.Tab
    let count: (RepoView.Tab) -> Int
    @Namespace private var activePill

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 3) {
                ForEach(RepoView.Tab.allCases, id: \.self) { tab in
                    Button {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                            selection = tab
                        }
                    } label: {
                        label(for: tab)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(
                Theme.isFlat ? Theme.chip.opacity(0.8) : Color.primary.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 11)
            )
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.isFlat ? 16 : 12)
        .padding(.vertical, 6)
        .background(Theme.isFlat ? Theme.canvas : Theme.panel)
    }

    private func label(for tab: RepoView.Tab) -> some View {
        let selected = tab == selection
        return HStack(spacing: 6) {
            Image(systemName: tab.icon)
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
            Text(tab.rawValue)
                .font(.system(size: 13, weight: selected ? .semibold : .medium))
            if tab.isPro && !Licensing.shared.isPro { ProBadge() }
            if count(tab) > 0 {
                Text("\(count(tab))")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background((selected ? Theme.accent : Color.secondary).opacity(0.16), in: Capsule())
            }
        }
        .lineLimit(1)
        .foregroundStyle(selected ? .primary : .secondary)
        .padding(.horizontal, 11)
        .frame(height: 30)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 8.5)
                    .fill(Theme.accent.opacity(0.22))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8.5)
                            .strokeBorder(Theme.accent.opacity(0.55), lineWidth: 1.1)
                    )
                    .shadow(color: Theme.accent.opacity(0.12), radius: 3, y: 1)
                    .matchedGeometryEffect(id: "repoTabPill", in: activePill)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 8.5))
    }
}

/// The strip along the bottom of the window: where HEAD is and how it relates to the remote.
private struct RepoStatusBar: View {
    let model: RepoModel

    private var changes: Int {
        model.status.staged.count + model.status.unstaged.count + model.status.conflicted.count
    }

    var body: some View {
        let status = model.status
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Circle().fill(Theme.head).frame(width: 7, height: 7)
                Text(status.branch ?? "detached HEAD").foregroundStyle(.primary)
                    .contextMenu { if let branch = status.branch { CopyBranchNameButton(name: branch) } }
            }
            if let upstream = status.upstream {
                Text(upstream).foregroundStyle(.tertiary)
                if status.behind > 0 { Text("↓\(status.behind)").foregroundStyle(Theme.modified) }
                if status.ahead > 0 { Text("↑\(status.ahead)").foregroundStyle(Theme.accent) }
            } else {
                Text("no upstream").foregroundStyle(.tertiary)
            }
            Spacer(minLength: 8)
            if let activity = model.activity {
                Text(activity)
            } else if !status.conflicted.isEmpty {
                Text("\(status.conflicted.count) conflicted").foregroundStyle(Theme.conflict)
            } else if changes > 0 {
                Text("\(changes) changed").foregroundStyle(Theme.modified)
            } else {
                Text("clean").foregroundStyle(Theme.added)
            }
            if let oid = status.oid {
                Text(oid.prefix(7))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.05), in: Capsule())
            }
        }
        .font(.system(size: 11.5).monospaced())
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, Theme.isFlat ? 16 : 12)
        .frame(height: 28)
        .background(Theme.isFlat ? Theme.canvas : Theme.panel)
    }
}

/// Explains that GitButler owns the checked-out branch and offers a way out.
private struct GitButlerBanner: View {
    let model: RepoModel

    private var gitButlerApp: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.gitbutler.app")
            ?? ["/Applications/GitButler.app"].map(URL.init(fileURLWithPath:))
                .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.stack.3d.up.fill").foregroundStyle(Theme.conflict).font(.title3)
            VStack(alignment: .leading, spacing: 1) {
                Text("Managed by GitButler").font(.headline)
                Text("“\(model.status.branch ?? "")” is GitButler's workspace branch. Push and pull from GitButler, or switch to one of your branches to use GitOS.")
                    .font(.callout).foregroundStyle(.secondary)
                    // A fixed vertical size here made the window's minimum height enormous (text wrapped
                    // word-by-word at the narrowest layout), pushing all content off-screen.
                    .lineLimit(2)
                    .help("GitOS won't pull, push or publish GitButler's workspace branch.")
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            if let app = gitButlerApp {
                Button("Open GitButler") {
                    NSWorkspace.shared.open([model.repo.url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
                }
            }
            Menu("Switch Branch") {
                ForEach(model.branches.filter { !$0.isCurrent && !$0.name.hasPrefix("gitbutler/") }) { branch in
                    Button(branch.upstream.map { "\(branch.name)  →  \($0)" } ?? branch.name) {
                        Task { await model.switchBranch(branch.name) }
                    }
                }
            }
            .fixedSize()
            .disabled(model.isBusy)
            .help(model.status.hasChanges ? "Switching may fail while there are uncommitted changes" : "Leave GitButler's workspace")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.conflict.opacity(0.1))
    }
}

/// Shown when GitHub refuses the token of the account this repository uses.
private struct ReconnectBanner: View {
    let account: Account
    @State private var showingSignIn = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.modified)
            Text("GitHub no longer accepts the sign-in for @\(account.login), so fetch, pull and push won't work.")
                .lineLimit(2)
            Spacer(minLength: 8)
            Button("Reconnect…") { showingSignIn = true }
                .help("Sign in again as @\(account.login). Your browser must be signed in to that account.")
        }
        .font(.callout)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Theme.panel)
        .sheet(isPresented: $showingSignIn) {
            SignInSheet { _ in }
                .flatPresentation()
        }
    }
}

/// Bottom-corner confirmation that fades on its own; click to dismiss early.
private struct NoticeToast: View {
    let notice: RepoModel.Notice
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(Theme.added)
            VStack(alignment: .leading, spacing: 1) {
                Text(notice.title).fontWeight(.medium)
                Text(notice.detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.isFlat ? AnyShapeStyle(Theme.panel) : AnyShapeStyle(.regularMaterial),
                    in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.added.opacity(0.45)) }
        .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
        .accessibilityElement(children: .combine)
        .onTapGesture(perform: dismiss)
    }
}
