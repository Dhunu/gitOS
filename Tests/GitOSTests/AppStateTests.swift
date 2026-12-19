import Foundation
import Sparkle
import Testing
@testable import GitOS

struct AppStateTests {
    @Test func windowStyleDefaultsToGlassForOldOrUnknownPreferences() throws {
        let decode = { (json: String) in try JSONDecoder().decode(Preferences.self, from: Data(json.utf8)) }
        #expect(try decode(#"{"themeID":"monokai"}"#).windowStyle == .glass)
        #expect(try decode(#"{"windowStyle":"neon"}"#).windowStyle == .glass)
        #expect(try decode(#"{"windowStyle":"flat"}"#).windowStyle == .flat)
    }

    @Test func emptySavedClientIDUsesBuiltIn() {
        #expect(!AppState.builtInGitHubClientID.isEmpty)
        #expect(AppState.clientID(saved: "") == AppState.builtInGitHubClientID)
        #expect(AppState.clientID(saved: "  ") == AppState.builtInGitHubClientID)
    }

    @Test func gitHubRefusingTheTokenCountsAsARejectedSignIn() {
        let refused = """
        remote: Invalid username or token. Password authentication is not supported for Git operations.
        fatal: Authentication failed for 'https://github.com/twikappai-droid/twik-website.git/'
        """
        #expect(GitFailure(command: "pull", message: refused, exitCode: 128).isRejectedCredential)
        #expect(!GitFailure(command: "pull", message: "fatal: repository not found", exitCode: 128).isRejectedCredential)
        #expect(!GitFailure(command: "pull", message: "Could not resolve host: github.com", exitCode: 128).isRejectedCredential)
    }

    @Test func expiringTokenResponseKeepsTheRefreshTokenAndExpiry() throws {
        let json = #"{"access_token":"gho_a","expires_in":28800,"refresh_token":"ghr_b","refresh_token_expires_in":15897600,"scope":"repo","token_type":"bearer"}"#
        let response = try JSONDecoder().decode(GitHubDeviceFlow.TokenResponse.self, from: Data(json.utf8))
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(response.grant(now: now) == .init(accessToken: "gho_a", refreshToken: "ghr_b",
                                                  expiresAt: now.addingTimeInterval(28_800)))
    }

    @Test func nonExpiringTokenResponseHasNoExpiry() throws {
        let json = #"{"access_token":"gho_a","scope":"repo","token_type":"bearer"}"#
        let grant = try JSONDecoder().decode(GitHubDeviceFlow.TokenResponse.self, from: Data(json.utf8)).grant()
        #expect(grant?.refreshToken == nil)
        #expect(grant?.expiresAt == nil)
    }

    @Test func refusedRefreshHasNoGrant() throws {
        let json = #"{"error":"bad_refresh_token","error_description":"The refresh token passed is incorrect or expired."}"#
        #expect(try JSONDecoder().decode(GitHubDeviceFlow.TokenResponse.self, from: Data(json.utf8)).grant() == nil)
    }

    @Test func tokensRenewBeforeTheyExpireAndNonExpiringOnesNever() {
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(!TokenRefresher.isDue(expiresAt: nil, now: now))
        #expect(!TokenRefresher.isDue(expiresAt: now.addingTimeInterval(3_600), now: now))
        #expect(TokenRefresher.isDue(expiresAt: now.addingTimeInterval(600), now: now))
        #expect(TokenRefresher.isDue(expiresAt: now.addingTimeInterval(-600), now: now))
    }

    @Test func accountsSavedBeforeExpiryTrackingStillLoad() throws {
        let saved = try JSONEncoder().encode(Account(githubID: 1, login: "a", displayName: "a", commitName: "a", commitEmail: ""))
        var fields = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        fields.removeValue(forKey: "tokenExpiresAt")
        let account = try JSONDecoder().decode(Account.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(account.tokenExpiresAt == nil)
    }

    @Test func rejectedAPICallsCountAsARejectedSignIn() {
        #expect(AppState.isRejectedSignIn(GitHubError(message: "Bad credentials", statusCode: 401)))
        #expect(!AppState.isRejectedSignIn(GitHubError(message: "Forbidden", statusCode: 403)))
        #expect(!AppState.isRejectedSignIn(GitHubError(message: "No status")))
    }

    @Test func wrongAccountFailuresSuggestSwitching() {
        let missing = GitFailure(command: "fetch", message: "remote: Repository not found.\nfatal: repository 'https://github.com/a/b.git/' not found", exitCode: 128)
        #expect(missing.accountHint(login: "Dhunu", owner: "Dhunu")?.contains("can't find this repository for @Dhunu") == true)
        #expect(missing.accountHint(login: "dhunu", owner: "Dhunu")?.contains("organization") == false)
        let denied = GitFailure(command: "push", message: "remote: Permission to a/b.git denied to Dhunu.\nfatal: unable to access 'https://github.com/a/b.git/': The requested URL returned error: 403", exitCode: 128)
        #expect(denied.accountHint(login: "Dhunu", owner: nil)?.contains("won't let @Dhunu") == true)
        let offline = GitFailure(command: "fetch", message: "fatal: unable to access: Could not resolve host: github.com", exitCode: 128)
        #expect(offline.accountHint(login: "Dhunu", owner: nil) == nil)
        #expect(!offline.isAccessDenied)
    }

    @Test func orgReposMentionApprovingGitOS() {
        let missing = GitFailure(command: "fetch", message: "remote: Repository not found.", exitCode: 128)
        let hint = missing.accountHint(login: "AngelSaikia", owner: "Bridgeness-Technologies")
        #expect(hint?.contains("“Bridgeness-Technologies” organization may need to approve GitOS") == true)
    }

    @Test func tokenLinkTicksTheScopesGitOSNeeds() {
        let url = GitHubDeviceFlow.classicTokenURL.absoluteString
        #expect(url.hasPrefix("https://github.com/settings/tokens/new?"))
        #expect(url.contains("scopes=repo,read:org,workflow,user:email"))
    }

    @Test func pagedListStopsAtAShortPage() async throws {
        let list = try await PagedList<Int>.load { page in
            page == 1 ? Array(repeating: 0, count: 100) : [1, 2]
        }
        #expect(list.items.count == 102)
        #expect(list.isComplete)
    }

    @Test func pagedListAdmitsWhenItHitsTheCap() async throws {
        let list = try await PagedList<Int>.load { _ in Array(repeating: 0, count: 100) }
        #expect(list.items.count == PagedList<Int>.maxItems)
        #expect(!list.isComplete)
    }

    @Test func thereAreAtLeastTenThemesWithUniqueIDs() {
        #expect(ThemePalette.all.filter(\.isCustom).count >= 10)
        #expect(Set(ThemePalette.all.map(\.id)).count == ThemePalette.all.count)
        #expect(ThemePalette.all.first == .gitOS)
    }

    @Test func unknownSavedThemeFallsBackToTheDefault() {
        #expect(ThemePalette.named("removed-theme") == .gitOS)
        #expect(ThemePalette.named("monokai").name == "Monokai")
    }

    /// WCAG contrast for large text and UI parts, against every surface text sits on.
    @Test(arguments: ThemePalette.all)
    func themeColorsAreReadable(palette: ThemePalette) {
        func luminance(_ hex: UInt32) -> Double {
            func channel(_ shift: UInt32) -> Double {
                let value = Double(hex >> shift & 0xFF) / 255
                return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
        }
        func contrast(_ a: UInt32, _ b: UInt32) -> Double {
            let (x, y) = (luminance(a), luminance(b))
            return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }
        let colors = [palette.accent, palette.head, palette.added, palette.modified,
                      palette.removed, palette.renamed, palette.conflict]
        for surface in [palette.canvas, palette.panel, palette.field] {
            for color in colors {
                #expect(contrast(color.dark, surface.dark) >= 3, "\(palette.name) dark")
                #expect(contrast(color.light, surface.light) >= 3, "\(palette.name) light")
            }
        }
    }

    @Test func savedPreferencesWithoutAThemeStillLoad() throws {
        let preferences = try JSONDecoder().decode(Preferences.self, from: Data(#"{"backgroundFetch":false}"#.utf8))
        #expect(preferences.themeID == ThemePalette.gitOS.id)
        #expect(!preferences.backgroundFetch)
    }

    @MainActor @Test func aReadyUpdateOnlyInstallsFromTheRestartButton() {
        let updater = AppUpdater(starting: false)
        var replies: [SPUUserUpdateChoice] = []
        updater.simulateReady(version: "9.9.9") { replies.append($0) }
        #expect(updater.showsPrompt)
        #expect(replies.isEmpty)

        updater.isPromptHidden = true
        #expect(!updater.showsPrompt)
        #expect(updater.isReadyToInstall)
        #expect(replies.isEmpty)

        updater.installAndRestart()
        #expect(replies == [.install])
        #expect(updater.phase == .installing)

        updater.cancelPendingInstall(timeout: 0, settle: 0)
        #expect(replies == [.install])
    }

    @MainActor @Test func quittingCancelsAReadyUpdate() {
        let updater = AppUpdater(starting: false)
        var replies: [SPUUserUpdateChoice] = []
        updater.simulateReady(version: "9.9.9") { replies.append($0) }
        updater.cancelPendingInstall(timeout: 0, settle: 0)
        #expect(replies == [.skip])
        updater.installAndRestart()
        #expect(replies == [.skip])
    }

    @MainActor @Test func quittingStillFinishesIfSparkleNeverConfirms() {
        let updater = AppUpdater(starting: false)
        updater.simulateReady(version: "9.9.9") { _ in }
        let start = Date.now
        updater.cancelPendingInstall(timeout: 0.1, settle: 0)
        #expect(Date.now.timeIntervalSince(start) < 1)
    }

    @MainActor @Test func quittingWithNoUpdateReturnsAtOnce() {
        let start = Date.now
        AppUpdater(starting: false).cancelPendingInstall()
        #expect(Date.now.timeIntervalSince(start) < 0.1)
    }

    @Test func downloadProgressStaysInRange() {
        #expect(AppUpdater.fraction(received: 1, expected: 0) == nil)
        #expect(AppUpdater.fraction(received: 50, expected: 100) == 0.5)
        #expect(AppUpdater.fraction(received: 150, expected: 100) == 1)
    }

    @Test func savedClientIDWins() {
        #expect(AppState.clientID(saved: "Ov23custom") == "Ov23custom")
    }

    @Test func repoRefWithoutIsPinnedDecodesUnpinned() throws {
        let id = UUID()
        let json = #"{"id":"\#(id.uuidString)","path":"/tmp/git-os"}"#
        let repo = try JSONDecoder().decode(RepoRef.self, from: Data(json.utf8))
        #expect(repo.id == id)
        #expect(!repo.isPinned)
    }

    @Test func sidebarGroupingDecodesWithFallback() throws {
        let decode = { (json: String) in try JSONDecoder().decode(Preferences.self, from: Data(json.utf8)) }
        #expect(try decode(#"{}"#).sidebarGrouping == .account)
        #expect(try decode(#"{"sidebarGrouping":"unknown"}"#).sidebarGrouping == .account)
        #expect(try decode(#"{"sidebarGrouping":"folder"}"#).sidebarGrouping == .folder)
        #expect(try decode(#"{"sidebarGrouping":"none"}"#).sidebarGrouping == .none)
    }

    @Test func sidebarSectionsGroupPinAndFilter() {
        let personal = Account(githubID: 1, login: "dhunu", displayName: "Dhunu", label: "Personal",
                               commitName: "Dhunu", commitEmail: "d@example.com")
        let work = Account(githubID: 2, login: "angel", displayName: "Angel", label: "Work",
                           commitName: "Angel", commitEmail: "a@example.com")
        let r1 = RepoRef(path: "/Users/test/Personal/git-os", isPinned: true)
        let r2 = RepoRef(path: "/Users/test/Personal/clearline")
        let r3 = RepoRef(path: "/Users/test/Developer/server")
        let r4 = RepoRef(path: "/Users/test/Other/misc")

        let resolver: (RepoRef) -> Account? = { repo in
            if repo.path.contains("/Personal/") { return personal }
            if repo.path.contains("/Developer/") { return work }
            return nil
        }

        // Account grouping puts pinned first, then accounts in order, then No Account.
        let byAccount = AppState.buildSidebarSections(
            repos: [r1, r2, r3, r4], accounts: [personal, work],
            grouping: .account, searchQuery: "", resolveAccount: resolver
        )
        #expect(byAccount.map(\.id) == ["pinned", "account-\(personal.id.uuidString)", "account-\(work.id.uuidString)", "account-none"])
        #expect(byAccount[0].repos == [r1])
        #expect(byAccount[1].repos == [r2])
        #expect(byAccount[2].repos == [r3])
        #expect(byAccount[3].repos == [r4])

        // Folder grouping sorts parent folders alphabetically and excludes pinned from folder groups.
        let byFolder = AppState.buildSidebarSections(
            repos: [r1, r2, r3, r4], accounts: [personal, work],
            grouping: .folder, searchQuery: "", resolveAccount: resolver
        )
        #expect(byFolder.map(\.id) == [
            "pinned",
            "folder-/Users/test/Developer",
            "folder-/Users/test/Other",
            "folder-/Users/test/Personal"
        ])
        #expect(byFolder[3].repos == [r2])

        // Search matches repo name, path, and account login/label.
        let searchByAccount = AppState.buildSidebarSections(
            repos: [r1, r2, r3, r4], accounts: [personal, work],
            grouping: .none, searchQuery: "Work", resolveAccount: resolver
        )
        #expect(searchByAccount.count == 1)
        #expect(searchByAccount[0].repos == [r3])

        let searchPinned = AppState.buildSidebarSections(
            repos: [r1, r2, r3, r4], accounts: [personal, work],
            grouping: .account, searchQuery: "git-os", resolveAccount: resolver
        )
        #expect(searchPinned.count == 1)
        #expect(searchPinned[0].id == "pinned")
    }

    @Test func customFoldersGroupAndFilterRepos() {
        let folder = RepoFolder(name: "Client Work")
        let r1 = RepoRef(path: "/Users/test/Personal/a", customFolderID: folder.id)
        let r2 = RepoRef(path: "/Users/test/Personal/b")
        let r3 = RepoRef(path: "/Users/test/Personal/c", isPinned: true, customFolderID: folder.id)

        let sections = AppState.buildSidebarSections(
            repos: [r1, r2, r3], accounts: [], customFolders: [folder],
            grouping: .none, searchQuery: "", resolveAccount: { _ in nil }
        )
        #expect(sections.map(\.id) == ["pinned", "custom-\(folder.id.uuidString)", "all"])
        #expect(sections[0].repos == [r3])
        #expect(sections[1].repos == [r1])
        #expect(sections[2].repos == [r2])

        // Empty custom folder still shows when not searching.
        let emptyFolder = RepoFolder(name: "Empty")
        let withEmpty = AppState.buildSidebarSections(
            repos: [r2], accounts: [], customFolders: [emptyFolder],
            grouping: .none, searchQuery: "", resolveAccount: { _ in nil }
        )
        #expect(withEmpty.map(\.id) == ["custom-\(emptyFolder.id.uuidString)", "all"])
    }

    @Test func sidebarStatusFilterMatchesDirtySyncAndIssues() {
        let dirty = RepoRef(path: "/tmp/dirty")
        let synced = RepoRef(path: "/tmp/synced")
        let behind = RepoRef(path: "/tmp/behind")
        let errored = RepoRef(path: "/tmp/errored")
        let missing = RepoRef(path: "/tmp/missing")

        let summaries: [RepoRef.ID: RepoSummary] = [
            dirty.id: RepoSummary(branch: "main", ahead: 0, behind: 0, changes: 3),
            synced.id: RepoSummary(branch: "main", ahead: 0, behind: 0, changes: 0),
            behind.id: RepoSummary(branch: "main", ahead: 1, behind: 2, changes: 0),
            errored.id: RepoSummary(branch: "main", fetchError: "Repository not found"),
        ]
        let repos = [dirty, synced, behind, errored, missing]
        let exists: (RepoRef) -> Bool = { $0.id != missing.id }

        let dirtySections = AppState.buildSidebarSections(
            repos: repos, accounts: [], grouping: .none, searchQuery: "",
            statusFilter: .dirty, summaries: summaries, existsOnDisk: exists, resolveAccount: { _ in nil }
        )
        #expect(dirtySections.flatMap(\.repos) == [dirty])

        let syncSections = AppState.buildSidebarSections(
            repos: repos, accounts: [], grouping: .none, searchQuery: "",
            statusFilter: .aheadBehind, summaries: summaries, existsOnDisk: exists, resolveAccount: { _ in nil }
        )
        #expect(syncSections.flatMap(\.repos) == [behind])

        let issueSections = AppState.buildSidebarSections(
            repos: repos, accounts: [], grouping: .none, searchQuery: "",
            statusFilter: .issues, summaries: summaries, existsOnDisk: exists, resolveAccount: { _ in nil }
        )
        #expect(issueSections.flatMap(\.repos) == [errored, missing])
    }

    @Test func cloneOwnerParsesHTTPSAndSSHURLs() {
        #expect(CloneSheet.githubOwner(from: "https://github.com/AV-Builds-HQ/clearline.git") == "AV-Builds-HQ")
        #expect(CloneSheet.githubOwner(from: "git@github.com:Dhunu/gitOS.git") == "Dhunu")
        #expect(CloneSheet.githubOwner(from: "https://gitlab.com/org/repo.git") == nil)
    }

    @Test func discoverRepositoriesFindsNewReposAndSkipsIgnoredFolders() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("gitos-scan-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }

        let repoA = root.appendingPathComponent("alpha")
        let repoB = root.appendingPathComponent("nested/beta")
        let existingRepo = root.appendingPathComponent("already-added")
        let ignoredRepo = root.appendingPathComponent("node_modules/ignored")

        for dir in [repoA, repoB, existingRepo, ignoredRepo] {
            try fm.createDirectory(at: dir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        }

        let found = AppState.discoverRepositories(in: root, existingPaths: [existingRepo.standardizedFileURL.path])
        #expect(found.map(\.lastPathComponent) == ["alpha", "beta"])
    }

    @Test func repoHealthInspectDetectsMergedBranches() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("gitos-health-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        try await Git.run(["init", "-b", "main"], in: dir)
        try await Git.run(["config", "user.email", "test@example.com"], in: dir)
        try await Git.run(["config", "user.name", "Test"], in: dir)
        try "hello".write(to: dir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try await Git.run(["add", "."], in: dir)
        try await Git.run(["commit", "-m", "init"], in: dir)

        // Create a merged feature branch and an unmerged one.
        try await Git.run(["checkout", "-b", "feature/merged"], in: dir)
        try await Git.run(["checkout", "main"], in: dir)
        try await Git.run(["checkout", "-b", "feature/wip"], in: dir)
        try "wip".write(to: dir.appendingPathComponent("wip.txt"), atomically: true, encoding: .utf8)
        try await Git.run(["add", "."], in: dir)
        try await Git.run(["commit", "-m", "wip"], in: dir)
        try await Git.run(["checkout", "main"], in: dir)

        let report = await RepoHealthView.inspect(RepoRef(path: dir.path))
        #expect(!report.missingOnDisk)
        #expect(report.mergedBranches == ["feature/merged"])
    }
}
