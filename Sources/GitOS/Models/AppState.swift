import AppKit
import Foundation
import Observation

enum SidebarStatusFilter: String, CaseIterable, Sendable {
    case all
    case dirty
    case aheadBehind
    case issues

    var title: String {
        switch self {
        case .all: "All"
        case .dirty: "Dirty"
        case .aheadBehind: "Sync"
        case .issues: "Issues"
        }
    }

    func matches(_ repo: RepoRef, summary: RepoSummary?, existsOnDisk: Bool) -> Bool {
        switch self {
        case .all:
            return true
        case .dirty:
            return (summary?.changes ?? 0) > 0
        case .aheadBehind:
            return (summary?.ahead ?? 0) > 0 || (summary?.behind ?? 0) > 0
        case .issues:
            return !existsOnDisk || summary?.fetchError != nil
        }
    }
}

enum SidebarGrouping: String, Codable, CaseIterable, Sendable {
    case none
    case account
    case folder

    var title: String {
        switch self {
        case .none: "None"
        case .account: "GitHub Account"
        case .folder: "Parent Folder"
        }
    }
}

struct SidebarSection: Identifiable, Equatable, Sendable {
    enum Kind: Hashable, Sendable {
        case pinned
        case customFolder(RepoFolder)
        case all
        case account(Account?)
        case folder(String)
    }

    let id: String
    let title: String
    let kind: Kind
    let repos: [RepoRef]
}

struct Preferences: Codable, Equatable, Sendable {
    var backgroundFetch = true
    var fetchIntervalMinutes = 10
    var notifyNewCommits = true
    var showMenuBarExtra = true
    var aiModel = Claude.defaultModel
    var aiProvider = AIProvider.claudeCode
    var themeID = ThemePalette.gitOS.id
    var windowStyle = WindowStyle.glass
    /// Opt-in: `gitos credential` and `gitos env` hand this Mac's other git tools the folder's account.
    var shareAccountsWithGit = false
    var sidebarGrouping: SidebarGrouping = .account
    var preferredEditorBundleID: String?
    var preferredTerminalBundleID: String?
    var showCommitGraph = true

    init() {}

    // Decode field by field so preferences saved by older builds keep working.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Preferences()
        backgroundFetch = try c.decodeIfPresent(Bool.self, forKey: .backgroundFetch) ?? d.backgroundFetch
        fetchIntervalMinutes = try c.decodeIfPresent(Int.self, forKey: .fetchIntervalMinutes) ?? d.fetchIntervalMinutes
        notifyNewCommits = try c.decodeIfPresent(Bool.self, forKey: .notifyNewCommits) ?? d.notifyNewCommits
        showMenuBarExtra = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarExtra) ?? d.showMenuBarExtra
        aiModel = try c.decodeIfPresent(String.self, forKey: .aiModel) ?? d.aiModel
        aiProvider = try c.decodeIfPresent(AIProvider.self, forKey: .aiProvider) ?? d.aiProvider
        themeID = try c.decodeIfPresent(String.self, forKey: .themeID) ?? d.themeID
        windowStyle = (try? c.decodeIfPresent(WindowStyle.self, forKey: .windowStyle)) ?? d.windowStyle
        shareAccountsWithGit = try c.decodeIfPresent(Bool.self, forKey: .shareAccountsWithGit) ?? d.shareAccountsWithGit
        sidebarGrouping = (try? c.decodeIfPresent(SidebarGrouping.self, forKey: .sidebarGrouping)) ?? d.sidebarGrouping
        preferredEditorBundleID = try c.decodeIfPresent(String.self, forKey: .preferredEditorBundleID)
        preferredTerminalBundleID = try c.decodeIfPresent(String.self, forKey: .preferredTerminalBundleID)
        showCommitGraph = try c.decodeIfPresent(Bool.self, forKey: .showCommitGraph) ?? d.showCommitGraph
    }
}

/// Last known state of a repository, kept fresh by background sync for the sidebar and menu bar.
struct RepoSummary: Sendable {
    var branch: String?
    var ahead = 0
    var behind = 0
    var changes = 0
    var worktreeCount = 0
    var lastFetch: Date?
    var fetchError: String?
}

@Observable
@MainActor
final class AppState {
    static let shared = AppState()

    var accounts: [Account] = [] { didSet { save() } }
    var rules: [FolderRule] = [] { didSet { save() } }
    var repos: [RepoRef] = [] { didSet { save() } }
    var customFolders: [RepoFolder] = [] { didSet { save() } }
    var collapsedSidebarSections: Set<String> = [] { didSet { save() } }
    var defaultAccountID: UUID? { didSet { save() } }
    /// Accounts whose token GitHub has refused. Signing in again clears them.
    var rejectedAccountIDs: Set<UUID> = []
    /// The shared GitOS OAuth app. A Client ID is public, and Settings › GitHub can replace it.
    nonisolated static let builtInGitHubClientID = "Ov23liHw3HtFJTksW1a5"
    var githubClientID = AppState.builtInGitHubClientID { didSet { save() } }
    var selectedRepoID: RepoRef.ID? { didSet { save() } }
    var preferences = Preferences() {
        didSet {
            save()
            ThemeStore.shared.apply(preferences)
            // Changing the look, grouping, or external apps shouldn't restart background fetching.
            var previous = oldValue
            previous.themeID = preferences.themeID
            previous.windowStyle = preferences.windowStyle
            previous.sidebarGrouping = preferences.sidebarGrouping
            previous.preferredEditorBundleID = preferences.preferredEditorBundleID
            previous.preferredTerminalBundleID = preferences.preferredTerminalBundleID
            if previous != preferences { sync.preferencesChanged() }
        }
    }
    var summaries: [RepoRef.ID: RepoSummary] = [:]
    var lastError: String?
    var showingClone = false
    var showingQuickSwitcher = false
    var showingScanFolder = false
    var showingRepoHealth = false
    var showingNewCustomFolder = false
    var pendingCustomFolderRepoID: RepoRef.ID?

    var hasModalSheetOpen: Bool {
        showingClone || showingQuickSwitcher || showingScanFolder || showingRepoHealth || showingNewCustomFolder
    }
    @ObservationIgnored lazy var sync = BackgroundSync(app: self)
    @ObservationIgnored lazy var tokens = TokenRefresher(app: self)

    private var loading = false

    private struct Persisted: Codable {
        var accounts: [Account] = []
        var rules: [FolderRule] = []
        var repos: [RepoRef] = []
        var customFolders: [RepoFolder]?
        var collapsedSidebarSections: Set<String>?
        var defaultAccountID: UUID?
        var githubClientID = ""
        var selectedRepoID: UUID?
        // Optional so state files written before a field existed still decode.
        var preferences: Preferences?
    }

    private static var stateURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GitOS", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("state.json")
    }

    init() {
        load()
    }

    var selectedRepo: RepoRef? { repos.first { $0.id == selectedRepoID } }

    func account(id: UUID?) -> Account? {
        guard let id else { return nil }
        return accounts.first { $0.id == id }
    }

    // MARK: Account resolution

    func resolveAccount(for repo: RepoRef) -> ResolvedAccount {
        if let account = account(id: repo.accountOverride) {
            return ResolvedAccount(account: account, source: .override)
        }
        let rule = rules
            .filter { $0.matches(repo.path) && account(id: $0.accountID) != nil }
            .max { $0.folder.count < $1.folder.count }
        if let rule {
            return ResolvedAccount(account: account(id: rule.accountID), source: .folderRule(rule.folder))
        }
        if let account = account(id: defaultAccountID) {
            return ResolvedAccount(account: account, source: .defaultAccount)
        }
        return ResolvedAccount(account: nil, source: .none)
    }

    func gitContext(for repo: RepoRef) -> GitContext {
        guard let account = resolveAccount(for: repo).account else { return .none }
        return gitContext(for: account)
    }

    func gitContext(for account: Account) -> GitContext {
        GitContext(
            authorName: account.commitName,
            authorEmail: account.commitEmail,
            signing: account.signing,
            githubUser: account.login,
            githubToken: SecretStore.shared.get(account.id.uuidString)
        )
    }

    func setOverride(_ accountID: UUID?, for repoID: RepoRef.ID) {
        guard let index = repos.firstIndex(where: { $0.id == repoID }) else { return }
        repos[index].accountOverride = accountID
    }

    // MARK: Accounts

    /// Adds or refreshes an account from a freshly issued OAuth token.
    func signIn(grant: GitHubDeviceFlow.TokenGrant) async throws -> Account {
        let api = GitHubAPI(token: grant.accessToken)
        async let userRequest = api.user()
        async let emailsRequest = api.emails()
        let user = try await userRequest
        let emails = (try? await emailsRequest) ?? []

        let verified = emails.filter(\.verified).map(\.email)
        let primary = emails.first { $0.primary && $0.verified }?.email

        var account = accounts.first { $0.githubID == user.id } ?? Account(
            githubID: user.id,
            login: user.login,
            displayName: user.name ?? user.login,
            commitName: user.name ?? user.login,
            commitEmail: ""
        )
        account.login = user.login
        account.displayName = user.name ?? user.login
        account.avatarURL = user.avatarURL
        account.knownEmails = Array(Set(verified + [account.noreplyEmail])).sorted()
        if account.commitEmail.isEmpty { account.commitEmail = primary ?? account.noreplyEmail }

        account.tokenExpiresAt = grant.expiresAt
        try store(grant, for: account)
        if let index = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[index] = account
        } else {
            accounts.append(account)
        }
        if defaultAccountID == nil { defaultAccountID = account.id }
        if rejectedAccountIDs.remove(account.id) != nil {
            Task { await sync.fetchAll() }
        }
        return account
    }

    /// Saves the tokens for `account`. The refresh token is single-use, so each grant replaces it.
    func store(_ grant: GitHubDeviceFlow.TokenGrant, for account: Account) throws {
        try SecretStore.shared.set(grant.accessToken, for: account.id.uuidString)
        if let refreshToken = grant.refreshToken {
            try SecretStore.shared.set(refreshToken, for: account.refreshTokenKey)
        } else {
            SecretStore.shared.delete(account.refreshTokenKey)
        }
    }

    nonisolated static func isRejectedSignIn(_ error: Error) -> Bool {
        (error as? GitFailure)?.isRejectedCredential == true || (error as? GitHubError)?.statusCode == 401
    }

    /// The error's text, with advice when it looks like the repo needs a different account.
    func message(for error: Error, repo: RepoRef, owner: String?) -> String {
        if let login = resolveAccount(for: repo).account?.login,
           let hint = (error as? GitFailure)?.accountHint(login: login, owner: owner) {
            return hint
        }
        return error.localizedDescription
    }

    /// GitHub's page for this app, where organization access is requested.
    var gitHubConnectionURL: URL? {
        URL(string: "https://github.com/settings/connections/applications/\(Self.clientID(saved: githubClientID))")
    }

    func hasRejectedSignIn(for repo: RepoRef) -> Bool {
        resolveAccount(for: repo).account.map { rejectedAccountIDs.contains($0.id) } ?? false
    }

    /// Records a refused token and returns true. Without a saved token the failure came from
    /// the user's own git credentials, which GitOS can't fix by reconnecting.
    @discardableResult
    func noteRejectedSignIn(_ error: Error, for repo: RepoRef) -> Bool {
        guard Self.isRejectedSignIn(error),
              let account = resolveAccount(for: repo).account,
              SecretStore.shared.get(account.id.uuidString) != nil else { return false }
        rejectedAccountIDs.insert(account.id)
        Task { await tokens.refresh(account, force: true) }
        return true
    }

    func removeAccount(_ account: Account) {
        SecretStore.shared.delete(account.id.uuidString)
        SecretStore.shared.delete(account.refreshTokenKey)
        rejectedAccountIDs.remove(account.id)
        accounts.removeAll { $0.id == account.id }
        rules.removeAll { $0.accountID == account.id }
        for index in repos.indices where repos[index].accountOverride == account.id {
            repos[index].accountOverride = nil
        }
        if defaultAccountID == account.id { defaultAccountID = accounts.first?.id }
    }

    // MARK: Repositories

    func addRepositoryViaPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add Repository"
        panel.message = "Choose one or more local git repositories"
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task { for url in urls { await addRepository(at: url) } }
    }

    func addRepository(at url: URL) async {
        do {
            let root = try await GitRepository.topLevel(of: url)
            if let existing = repos.first(where: { $0.path == root.path }) {
                selectedRepoID = existing.id
                return
            }
            let ref = RepoRef(path: root.path)
            repos.append(ref)
            repos.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            selectedRepoID = ref.id
        } catch {
            lastError = "\(url.lastPathComponent) isn't a git repository."
        }
    }

    /// Folder a new clone for `account` should go in: its folder rule if it has one, else ~/Developer or home.
    func suggestedCloneFolder(for account: Account?) -> URL {
        if let account, let rule = rules.first(where: { $0.accountID == account.id }) {
            return URL(fileURLWithPath: rule.folder)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let developer = home.appendingPathComponent("Developer")
        return FileManager.default.fileExists(atPath: developer.path) ? developer : home
    }

    /// Clones with `account`'s credentials, adds the repo, and pins the account if folder rules wouldn't pick it.
    func clone(_ remoteURL: String, into parent: URL, name: String, account: Account?) async throws {
        let context = account.map { gitContext(for: $0) } ?? .none
        try await Git.run(["clone", "--", remoteURL, name], in: parent, context: context)
        let path = parent.appendingPathComponent(name).path
        var ref = RepoRef(path: path)
        if let account, resolveAccount(for: ref).account?.id != account.id {
            ref.accountOverride = account.id
        }
        repos.append(ref)
        repos.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        selectedRepoID = ref.id
    }

    func removeRepository(_ id: RepoRef.ID) {
        repos.removeAll { $0.id == id }
        if selectedRepoID == id { selectedRepoID = repos.first?.id }
    }

    func relocateRepository(_ id: RepoRef.ID, onRelocated: (@MainActor () -> Void)? = nil) {
        guard let initial = repos.first(where: { $0.id == id }) else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Select Repository Folder"
        panel.directoryURL = URL(fileURLWithPath: initial.parentPath)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let root = try await GitRepository.topLevel(of: url)
                guard let index = repos.firstIndex(where: { $0.id == id }) else { return }
                repos[index].path = root.path
                repos.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                onRelocated?()
                await sync.fetchAll()
            } catch {
                lastError = "\(url.lastPathComponent) isn't a git repository."
            }
        }
    }

    func addRepositories(at urls: [URL]) {
        let existingPaths = Set(repos.map(\.path))
        var added: [RepoRef] = []
        for url in urls {
            guard !existingPaths.contains(url.path) else { continue }
            added.append(RepoRef(path: url.path))
        }
        guard !added.isEmpty else { return }
        repos.append(contentsOf: added)
        repos.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if selectedRepoID == nil { selectedRepoID = added.first?.id }
    }

    /// Scans `root` (up to depth 3) for git repositories not already added to GitOS.
    nonisolated static func discoverRepositories(in root: URL, existingPaths: Set<String>, maxDepth: Int = 3) -> [URL] {
        let fm = FileManager.default
        let skippedNames: Set<String> = [".git", "node_modules", ".build", "DerivedData", "Pods", ".venv", "venv"]
        var found: [URL] = []

        func walk(_ dir: URL, depth: Int) {
            let gitDir = dir.appendingPathComponent(".git")
            if fm.fileExists(atPath: gitDir.path) {
                let standardized = dir.standardizedFileURL.path
                if !existingPaths.contains(standardized) {
                    found.append(dir.standardizedFileURL)
                }
                return
            }
            guard depth < maxDepth else { return }
            guard let children = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) else { return }

            for child in children {
                let name = child.lastPathComponent
                if skippedNames.contains(name) { continue }
                guard let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                      values.isDirectory == true,
                      values.isSymbolicLink != true else { continue }
                walk(child, depth: depth + 1)
            }
        }

        walk(root.standardizedFileURL, depth: 0)
        return found.sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }

    func togglePin(_ id: RepoRef.ID) {
        guard let index = repos.firstIndex(where: { $0.id == id }) else { return }
        repos[index].isPinned.toggle()
    }

    func toggleSectionCollapsed(_ sectionID: String) {
        if collapsedSidebarSections.contains(sectionID) {
            collapsedSidebarSections.remove(sectionID)
        } else {
            collapsedSidebarSections.insert(sectionID)
        }
    }

    @discardableResult
    func createCustomFolder(named name: String) -> RepoFolder? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let folder = RepoFolder(name: trimmed)
        customFolders.append(folder)
        return folder
    }

    func renameCustomFolder(_ id: RepoFolder.ID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = customFolders.firstIndex(where: { $0.id == id }) else { return }
        customFolders[index].name = trimmed
    }

    func deleteCustomFolder(_ id: RepoFolder.ID) {
        for index in repos.indices where repos[index].customFolderID == id {
            repos[index].customFolderID = nil
        }
        customFolders.removeAll { $0.id == id }
        collapsedSidebarSections.remove("custom-\(id.uuidString)")
    }

    func moveRepo(_ repoID: RepoRef.ID, toCustomFolder folderID: UUID?) {
        guard let index = repos.firstIndex(where: { $0.id == repoID }) else { return }
        repos[index].customFolderID = folderID
    }

    func sidebarSections(searchQuery: String, statusFilter: SidebarStatusFilter = .all) -> [SidebarSection] {
        Self.buildSidebarSections(
            repos: repos,
            accounts: accounts,
            customFolders: customFolders,
            grouping: preferences.sidebarGrouping,
            searchQuery: searchQuery,
            statusFilter: statusFilter,
            summaries: summaries,
            resolveAccount: { resolveAccount(for: $0).account }
        )
    }

    /// Groups and filters repositories into sidebar sections, placing pinned repos and custom folders first.
    nonisolated static func buildSidebarSections(
        repos: [RepoRef],
        accounts: [Account],
        customFolders: [RepoFolder] = [],
        grouping: SidebarGrouping,
        searchQuery: String,
        statusFilter: SidebarStatusFilter = .all,
        summaries: [RepoRef.ID: RepoSummary] = [:],
        existsOnDisk: (RepoRef) -> Bool = { $0.existsOnDisk },
        resolveAccount: (RepoRef) -> Account?
    ) -> [SidebarSection] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let folderNames = Dictionary(uniqueKeysWithValues: customFolders.map { ($0.id, $0.name) })
        let filtered = repos.filter { repo in
            guard statusFilter.matches(repo, summary: summaries[repo.id], existsOnDisk: existsOnDisk(repo)) else {
                return false
            }
            guard !query.isEmpty else { return true }
            if repo.name.localizedCaseInsensitiveContains(query)
                || repo.path.localizedCaseInsensitiveContains(query) {
                return true
            }
            if let folderID = repo.customFolderID,
               let folderName = folderNames[folderID],
               folderName.localizedCaseInsensitiveContains(query) {
                return true
            }
            if let account = resolveAccount(repo),
               account.login.localizedCaseInsensitiveContains(query)
                || account.label.localizedCaseInsensitiveContains(query) {
                return true
            }
            return false
        }

        var sections: [SidebarSection] = []
        let pinned = filtered.filter(\.isPinned)
        if !pinned.isEmpty {
            sections.append(SidebarSection(id: "pinned", title: "Pinned", kind: .pinned, repos: pinned))
        }

        let validFolderIDs = Set(customFolders.map(\.id))
        let unpinned = filtered.filter { !$0.isPinned }

        for folder in customFolders {
            let folderRepos = unpinned.filter { $0.customFolderID == folder.id }
            let showEmpty = query.isEmpty && statusFilter == .all
            if showEmpty || !folderRepos.isEmpty || (!query.isEmpty && folder.name.localizedCaseInsensitiveContains(query)) {
                sections.append(SidebarSection(
                    id: "custom-\(folder.id.uuidString)",
                    title: folder.name,
                    kind: .customFolder(folder),
                    repos: folderRepos
                ))
            }
        }

        let remaining = unpinned.filter { repo in
            guard let folderID = repo.customFolderID else { return true }
            return !validFolderIDs.contains(folderID)
        }
        guard !remaining.isEmpty else { return sections }

        switch grouping {
        case .none:
            let title = (pinned.isEmpty && customFolders.isEmpty) ? "Repositories" : "Other Repositories"
            sections.append(SidebarSection(id: "all", title: title, kind: .all, repos: remaining))

        case .account:
            var byAccountID: [UUID: [RepoRef]] = [:]
            var unassigned: [RepoRef] = []
            for repo in remaining {
                if let account = resolveAccount(repo) {
                    byAccountID[account.id, default: []].append(repo)
                } else {
                    unassigned.append(repo)
                }
            }
            for account in accounts {
                guard let groupRepos = byAccountID[account.id], !groupRepos.isEmpty else { continue }
                sections.append(SidebarSection(
                    id: "account-\(account.id.uuidString)",
                    title: account.title,
                    kind: .account(account),
                    repos: groupRepos
                ))
            }
            if !unassigned.isEmpty {
                sections.append(SidebarSection(
                    id: "account-none",
                    title: "No Account",
                    kind: .account(nil),
                    repos: unassigned
                ))
            }

        case .folder:
            var byFolder: [String: [RepoRef]] = [:]
            for repo in remaining {
                byFolder[repo.parentPath, default: []].append(repo)
            }
            let sortedFolders = byFolder.keys.sorted {
                $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
            }
            for folder in sortedFolders {
                guard let groupRepos = byFolder[folder] else { continue }
                let title = (folder as NSString).abbreviatingWithTildeInPath
                sections.append(SidebarSection(
                    id: "folder-\(folder)",
                    title: title,
                    kind: .folder(folder),
                    repos: groupRepos
                ))
            }
        }

        return sections
    }

    // MARK: Persistence

    nonisolated static func clientID(saved: String) -> String {
        saved.trimmingCharacters(in: .whitespaces).isEmpty ? builtInGitHubClientID : saved
    }

    private func load() {
        loading = true
        defer { loading = false }
        guard let data = try? Data(contentsOf: Self.stateURL),
              let state = try? JSONDecoder().decode(Persisted.self, from: data) else { return }
        accounts = state.accounts
        rules = state.rules
        repos = state.repos
        customFolders = state.customFolders ?? []
        collapsedSidebarSections = state.collapsedSidebarSections ?? []
        defaultAccountID = state.defaultAccountID
        githubClientID = Self.clientID(saved: state.githubClientID)
        selectedRepoID = state.selectedRepoID
        preferences = state.preferences ?? Preferences()
        ThemeStore.shared.apply(preferences)
    }

    private func save() {
        guard !loading else { return }
        let state = Persisted(accounts: accounts, rules: rules, repos: repos,
                              customFolders: customFolders,
                              collapsedSidebarSections: collapsedSidebarSections,
                              defaultAccountID: defaultAccountID,
                              githubClientID: githubClientID, selectedRepoID: selectedRepoID,
                              preferences: preferences)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(state).write(to: Self.stateURL, options: .atomic)
    }
}
