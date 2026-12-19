import SwiftUI

struct RepoHealthReport: Identifiable, Sendable {
    let id: RepoRef.ID
    let repo: RepoRef
    let missingOnDisk: Bool
    let mergedBranches: [String]
    let goneBranches: [String]
    let untrackedCount: Int

    var issueCount: Int {
        (missingOnDisk ? 1 : 0) + mergedBranches.count + goneBranches.count
    }

    var isHealthy: Bool { issueCount == 0 && untrackedCount == 0 }
}

/// Scans repositories for merged/stale branches, missing folders, and lets the user clean them up safely.
struct RepoHealthView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var reports: [RepoHealthReport] = []
    @State private var scanning = false
    @State private var cleaningRepoIDs: Set<RepoRef.ID> = []
    @State private var statusMessage: String?
    @State private var pendingCleanReport: RepoHealthReport?
    @State private var confirmingCleanAll = false
    @State private var scanTask: Task<Void, Never>?

    private var totalCleanableBranches: Int {
        reports.reduce(0) { $0 + $1.mergedBranches.count + $1.goneBranches.count }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "stethoscope")
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Repository Health & Cleanup").font(.headline)
                    Text("Find merged branches, stale upstream branches, and missing folders.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Rescan", systemImage: "arrow.clockwise") { scan() }
                    .disabled(scanning || !cleaningRepoIDs.isEmpty)
            }
            .padding(14)

            Divider()

            List {
                ForEach(reports) { report in
                    healthRow(for: report)
                }
            }
            .overlay {
                if scanning && reports.isEmpty {
                    ProgressView("Scanning repositories…")
                } else if !scanning && reports.isEmpty {
                    ContentUnavailableView("No Repositories", systemImage: "tray",
                                           description: Text("Add repositories to check their health."))
                }
            }

            if let statusMessage {
                Divider()
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.added)
                    Text(statusMessage).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
            }

            Divider()

            HStack {
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if totalCleanableBranches > 0 {
                    Button("Clean All Stale Branches (\(totalCleanableBranches))") {
                        confirmingCleanAll = true
                    }
                    .prominentButton()
                    .disabled(!cleaningRepoIDs.isEmpty)
                }
            }
            .padding(12)
        }
        .frame(minWidth: 560, idealWidth: 640, minHeight: 420, idealHeight: 500)
        .onAppear { scan() }
        .confirmationDialog(
            "Clean stale branches in \(pendingCleanReport?.repo.name ?? "repository")?",
            isPresented: Binding(
                get: { pendingCleanReport != nil },
                set: { if !$0 { pendingCleanReport = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let report = pendingCleanReport {
                let count = report.mergedBranches.count + report.goneBranches.count
                Button("Delete \(count) Branch\(count == 1 ? "" : "es")", role: .destructive) {
                    clean(report)
                    pendingCleanReport = nil
                }
            }
            Button("Cancel", role: .cancel) { pendingCleanReport = nil }
        } message: {
            if let report = pendingCleanReport {
                Text("Merged branches are deleted safely (-d). Branches whose upstream is gone (\(report.goneBranches.count)) will be force-deleted (-D).")
            }
        }
        .confirmationDialog(
            "Clean \(totalCleanableBranches) stale branch\(totalCleanableBranches == 1 ? "" : "es") across all repositories?",
            isPresented: $confirmingCleanAll,
            titleVisibility: .visible
        ) {
            Button("Delete \(totalCleanableBranches) Branch\(totalCleanableBranches == 1 ? "" : "es")", role: .destructive) {
                cleanAll()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Merged branches are deleted safely (-d). Branches whose upstream is gone will be force-deleted (-D), and remotes will be pruned.")
        }
    }

    @ViewBuilder
    private func healthRow(for report: RepoHealthReport) -> some View {
        let resolved = app.resolveAccount(for: report.repo)
        let isCleaning = cleaningRepoIDs.contains(report.id)

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                RepoTile(name: report.repo.name,
                         icon: RepoIconStore.shared.icon(for: report.repo, account: resolved.account))
                VStack(alignment: .leading, spacing: 1) {
                    Text(report.repo.name).fontWeight(.medium)
                    Text(report.repo.path.abbreviatingWithTildeInPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer()
                if report.missingOnDisk {
                    Button("Locate…") {
                        app.relocateRepository(report.id) { scan() }
                    }
                    .controlSize(.small)
                    Button("Remove", role: .destructive) {
                        app.removeRepository(report.id)
                        reports.removeAll { $0.id == report.id }
                    }
                    .controlSize(.small)
                } else if report.isHealthy {
                    Label("Healthy", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.added)
                } else if report.mergedBranches.isEmpty && report.goneBranches.isEmpty {
                    Label("Clean branches", systemImage: "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if isCleaning {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Clean Branches") { pendingCleanReport = report }
                        .controlSize(.small)
                }
            }

            if !report.mergedBranches.isEmpty || !report.goneBranches.isEmpty || report.untrackedCount > 0 {
                HStack(spacing: 8) {
                    if !report.mergedBranches.isEmpty {
                        healthPill("\(report.mergedBranches.count) merged", color: Theme.accent,
                                   help: report.mergedBranches.joined(separator: ", "))
                    }
                    if !report.goneBranches.isEmpty {
                        healthPill("\(report.goneBranches.count) gone upstream", color: Theme.modified,
                                   help: report.goneBranches.joined(separator: ", "))
                    }
                    if report.untrackedCount > 0 {
                        healthPill("\(report.untrackedCount) untracked", color: .secondary,
                                   help: "Untracked files in working tree")
                    }
                }
                .padding(.leading, 34)
            }
        }
        .padding(.vertical, 4)
    }

    private func healthPill(_ text: String, color: Color, help: String) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
            .help(help)
    }

    private func scan() {
        scanTask?.cancel()
        scanning = true
        statusMessage = nil
        let repos = app.repos
        scanTask = Task {
            let results = await withTaskGroup(of: RepoHealthReport.self) { group in
                for repo in repos {
                    group.addTask { await Self.inspect(repo) }
                }
                var collected: [RepoHealthReport] = []
                for await report in group {
                    collected.append(report)
                }
                return collected.sorted { lhs, rhs in
                    if lhs.issueCount != rhs.issueCount { return lhs.issueCount > rhs.issueCount }
                    return lhs.repo.name.localizedCaseInsensitiveCompare(rhs.repo.name) == .orderedAscending
                }
            }
            guard !Task.isCancelled else { return }
            reports = results
            scanning = false
        }
    }

    private func clean(_ report: RepoHealthReport) {
        cleaningRepoIDs.insert(report.id)
        Task {
            let deleted = await Self.deleteStaleBranches(in: report)
            let updated = await Self.inspect(report.repo)
            cleaningRepoIDs.remove(report.id)
            if let idx = reports.firstIndex(where: { $0.id == report.id }) {
                reports[idx] = updated
            }
            statusMessage = "Cleaned \(deleted) branch\(deleted == 1 ? "" : "es") in \(report.repo.name)."
            await app.sync.fetchAll()
        }
    }

    private func cleanAll() {
        let targets = reports.filter { !$0.mergedBranches.isEmpty || !$0.goneBranches.isEmpty }
        for r in targets { cleaningRepoIDs.insert(r.id) }
        Task {
            var total = 0
            for report in targets {
                total += await Self.deleteStaleBranches(in: report)
                cleaningRepoIDs.remove(report.id)
            }
            statusMessage = "Cleaned \(total) stale branch\(total == 1 ? "" : "es") across \(targets.count) repositories."
            scan()
            await app.sync.fetchAll()
        }
    }

    nonisolated static func inspect(_ repo: RepoRef) async -> RepoHealthReport {
        guard repo.existsOnDisk else {
            return RepoHealthReport(id: repo.id, repo: repo, missingOnDisk: true,
                                    mergedBranches: [], goneBranches: [], untrackedCount: 0)
        }
        let protected: Set<String> = ["main", "master", "develop", "dev"]
        let currentBranch = (try? await Git.run(["rev-parse", "--abbrev-ref", "HEAD"], in: repo.url))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let mergedOutput = (try? await Git.run(["branch", "--format=%(refname:short)", "--merged", "HEAD"], in: repo.url)) ?? ""
        let merged = mergedOutput
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != currentBranch && !protected.contains($0.lowercased()) }

        let goneOutput = (try? await Git.run(["for-each-ref", "--format=%(refname:short) %(upstream:track)", "refs/heads"], in: repo.url)) ?? ""
        let gone = goneOutput
            .split(separator: "\n")
            .compactMap { line -> String? in
                let s = String(line)
                guard s.hasSuffix("[gone]") else { return nil }
                let name = s.replacingOccurrences(of: " [gone]", with: "").trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty, name != currentBranch, !protected.contains(name.lowercased()) else { return nil }
                return name
            }

        let untrackedOutput = (try? await Git.run(["ls-files", "--others", "--exclude-standard"], in: repo.url)) ?? ""
        let untrackedCount = untrackedOutput.split(separator: "\n").count

        return RepoHealthReport(
            id: repo.id,
            repo: repo,
            missingOnDisk: false,
            mergedBranches: merged,
            goneBranches: Array(Set(gone).subtracting(merged)).sorted(),
            untrackedCount: untrackedCount
        )
    }

    nonisolated static func deleteStaleBranches(in report: RepoHealthReport) async -> Int {
        var deleted = 0
        for branch in report.mergedBranches {
            if (try? await Git.run(["branch", "-d", branch], in: report.repo.url)) != nil {
                deleted += 1
            }
        }
        for branch in report.goneBranches {
            if (try? await Git.run(["branch", "-D", branch], in: report.repo.url)) != nil {
                deleted += 1
            }
        }
        _ = try? await Git.run(["remote", "prune", "origin"], in: report.repo.url)
        return deleted
    }
}
