import SwiftUI

struct HistoryView: View {
    @Bindable var model: RepoModel
    @State private var rebaseCommits: [Commit]?
    @State private var contentWidth: CGFloat = 0
    @State private var listWidth: CGFloat = 0
    @State private var listExpanded = false
    @Environment(\.focusMode) private var focusMode

    private var selectedCommit: Commit? {
        model.commits.first { $0.id == model.selectedCommitID }
    }

    /// Focus mode hides the commit list, but only while a commit is selected.
    private var listHidden: Bool { focusMode.wrappedValue && selectedCommit != nil }

    var body: some View {
        HSplitView {
            if !listHidden {
                commitList
            }

            if !listExpanded {
                detail
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sidebarInsetAsPadding()
        .sheet(item: Binding(
            get: { rebaseCommits.map { RebaseRequest(commits: $0) } },
            set: { if $0 == nil { rebaseCommits = nil } }
        )) { request in
            InteractiveRebaseSheet(model: model, commits: request.commits)
                .flatPresentation()
        }
    }

    private var showGraph: Bool { model.app.preferences.showCommitGraph }

    private var commitList: some View {
        let commits = model.commits
        let graph = model.graph
        // Every row gets the widest row's width (measured once, not per row while scrolling), and the
        // list scrolls sideways when that's wider than the pane. Rows are built lazily as they scroll in.
        let rowWidth = max(contentWidth, listWidth) - 20
        return ScrollViewReader { proxy in
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(commits.enumerated()), id: \.element.id) { index, commit in
                        CommitRow(
                            commit: commit,
                            graph: showGraph && index < graph.count ? graph[index] : nil,
                            isSelected: model.selectedCommitID == commit.id
                        )
                        .frame(width: max(rowWidth, 0))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                model.selectedCommitID = commit.id
                            }
                        }
                        .contextMenu {
                            Button("Interactive Rebase from Here…") {
                                if Licensing.shared.require(.rebase) { startRebase(from: commit) }
                            }
                            Divider()
                            Button("Copy SHA") { copy(commit.sha) }
                            if let web = model.primaryRemote?.webURL {
                                Button("View on GitHub") {
                                    NSWorkspace.shared.open(web.appendingPathComponent("commit/\(commit.sha)"))
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            // A two-axis ScrollView otherwise opens partway down the list.
            .defaultScrollAnchor(.topLeading)
            .task(id: commits.first?.id) {
                if let first = commits.first?.id { proxy.scrollTo(first, anchor: .topLeading) }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { listWidth = $0 }
        .task(id: [AnyHashable(commits.count), commits.first?.id, showGraph]) {
            contentWidth = CommitRow.widestRow(commits, graph: showGraph ? graph : [])
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 8) {
                Toggle("All branches", isOn: $model.showAllBranches)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                Spacer()
                Text("\(model.commits.count)\(model.hasMoreHistory ? "+" : "") commits")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.05), in: Capsule())
                Button {
                    withAnimation(.snappy(duration: 0.2)) { listExpanded.toggle() }
                } label: {
                    Image(systemName: listExpanded
                          ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.borderless)
                .help(listExpanded ? "Show the commit details again" : "Expand the history to the full width")
                if model.hasMoreHistory {
                    Button("Load More") { Task { await model.loadMoreHistory() } }
                        .buttonStyle(.borderless)
                        .font(.caption.weight(.medium))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Theme.panel)
        }
        .overlay {
            if model.commits.isEmpty {
                ContentUnavailableView("No Commits Yet", systemImage: "clock")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 280, idealWidth: 360, maxWidth: listExpanded ? .infinity : 560)
    }

    @ViewBuilder
    private var detail: some View {
        if let commit = selectedCommit {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(commit.subject).font(.title3.weight(.semibold)).textSelection(.enabled)
                            Spacer()
                            FocusModeButton()
                        }
                        HStack(spacing: 12) {
                            Label("\(commit.authorName) <\(commit.authorEmail)>", systemImage: "person")
                            Label(commit.date.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                            Button(commit.shortSHA) { copy(commit.sha) }
                                .buttonStyle(.borderless)
                                .font(.callout.monospaced())
                                .help("Copy full SHA")
                        }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        HStack {
                            Text("\(model.commitDiffs.count) changed file\(model.commitDiffs.count == 1 ? "" : "s")")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if Licensing.shared.isPro {
                                ReviewButton(model: model, target: .commit(commit.sha), title: "Review Commit")
                                    .controlSize(.small)
                            } else {
                                Button { Licensing.shared.require(.ai) } label: {
                                    HStack(spacing: 4) { Label("Review Commit", systemImage: "sparkles"); ProBadge() }
                                }
                                .controlSize(.small)
                            }
                        }
                        if Licensing.shared.isPro { ReviewPanel(model: model, target: .commit(commit.sha)) }
                    }
                    .padding(14)
                    .modernCard(cornerRadius: 12)
                    .padding(.horizontal, 14)
                    .padding(.top, 12)

                    ForEach(model.commitDiffs) { diff in
                        VStack(alignment: .leading, spacing: 0) {
                            HStack {
                                Text(diff.path).font(.system(size: 13.5, weight: .semibold))
                                if let old = diff.oldPath { Text("← \(old)").foregroundStyle(.secondary) }
                                Spacer()
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Theme.panel)
                            Divider()
                            CommitFileContent(model: model, sha: commit.sha, diff: diff)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 11))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11)
                                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
                        )
                        .padding(.horizontal, 14)
                    }
                }
                .padding(.bottom, 14)
            }
            .background(Theme.canvas)
        } else {
            ContentUnavailableView("Select a Commit", systemImage: "clock.arrow.circlepath")
        }
    }

    /// Rewrites `commit` and everything after it on the current branch.
    private func startRebase(from commit: Commit) {
        // The History list may include other branches; walk first parents back from HEAD instead.
        let bySHA = Dictionary(model.commits.map { ($0.sha, $0) }, uniquingKeysWith: { a, _ in a })
        guard let head = model.status.oid, var current = bySHA[head] else { return }
        var chain: [Commit] = [current]
        while current.sha != commit.sha {
            guard let parent = current.parents.first, let next = bySHA[parent] else {
                model.errorMessage = "\(commit.shortSHA) isn't an ancestor of the current branch."
                return
            }
            current = next
            chain.append(current)
        }
        if chain.contains(where: { $0.parents.count > 1 }) {
            model.errorMessage = "Interactive rebase over merge commits isn't supported. Pick a commit after the last merge."
            return
        }
        rebaseCommits = chain.reversed()
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct CommitRow: View {
    let commit: Commit
    let graph: GraphRow?
    let isSelected: Bool
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            if let graph {
                GraphCell(row: graph, isMerge: commit.parents.count > 1)
            }
            details
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .modernCard(
                    isSelected: isSelected,
                    isHovering: isHovering,
                    cornerRadius: 10
                )
                .padding(.vertical, 2.5)
        }
        .frame(height: 54)
        .onHover { isHovering = $0 }
    }

    /// Width the widest row needs to show its graph, ref pills and whole subject (measured, not rendered).
    static func widestRow(_ commits: [Commit], graph: [GraphRow]) -> CGFloat {
        let subjectFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let pillFont = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize - 1, weight: .medium)
        func width(_ text: String, _ font: NSFont) -> CGFloat {
            ceil((text as NSString).size(withAttributes: [.font: font]).width)
        }
        var widest: CGFloat = 0
        for (index, commit) in commits.enumerated() {
            var w = width(commit.subject, subjectFont)
            for ref in commit.refs.prefix(3) {
                w += width(ref.replacingOccurrences(of: "HEAD -> ", with: ""), pillFont) + 12 + 4
            }
            if index < graph.count { w += CGFloat(max(graph[index].width, 1)) * GraphCell.laneWidth + 8 }
            widest = max(widest, w)
        }
        return widest + 20 + 20 + 8 // card padding, list padding, slack
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                ForEach(commit.refs.prefix(3), id: \.self) { ref in
                    Pill(text: ref.replacingOccurrences(of: "HEAD -> ", with: ""),
                         tint: ref.hasPrefix("tag:") ? Theme.modified : ref.hasPrefix("HEAD") ? Theme.head : Theme.accent)
                }
                Text(commit.subject).lineLimit(1)
            }
            HStack {
                Text(commit.authorName)
                Text("·")
                Text(commit.date, format: .relative(presentation: .named))
                Spacer()
                Text(commit.shortSHA).monospaced()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

/// Draws one row of the commit graph; lines reach the row edges so rows join up.
private struct GraphCell: View {
    let row: GraphRow
    let isMerge: Bool

    nonisolated static let laneWidth: CGFloat = 14
    nonisolated static let palette: [Color] = Theme.lanes

    var body: some View {
        Canvas { context, size in
            func x(_ column: Int) -> CGFloat { CGFloat(column) * Self.laneWidth + Self.laneWidth / 2 }
            func y(_ end: GraphLine.End) -> CGFloat {
                switch end {
                case .top: 0
                case .middle: size.height / 2
                case .bottom: size.height
                }
            }
            for line in row.lines {
                var path = Path()
                let start = CGPoint(x: x(line.fromColumn), y: y(line.from))
                let end = CGPoint(x: x(line.toColumn), y: y(line.to))
                path.move(to: start)
                if start.x == end.x {
                    path.addLine(to: end)
                } else {
                    let midY = (start.y + end.y) / 2
                    path.addCurve(to: end, control1: CGPoint(x: start.x, y: midY), control2: CGPoint(x: end.x, y: midY))
                }
                let colorColumn = line.from == .top ? line.fromColumn : line.toColumn
                context.stroke(path, with: .color(Self.color(colorColumn)), lineWidth: 2)
            }
            let center = CGPoint(x: x(row.column), y: size.height / 2)
            let dot = Path(ellipseIn: CGRect(x: center.x - 4.5, y: center.y - 4.5, width: 9, height: 9))
            if isMerge {
                context.fill(dot, with: .color(Theme.canvas))
                context.stroke(dot, with: .color(Self.color(row.column)), lineWidth: 2)
            } else {
                context.fill(dot, with: .color(Self.color(row.column)))
            }
        }
        .frame(width: CGFloat(max(row.width, 1)) * Self.laneWidth)
        .frame(maxHeight: .infinity)
    }

    nonisolated static func color(_ column: Int) -> Color { palette[column % palette.count] }
}

private struct RebaseRequest: Identifiable {
    let commits: [Commit]
    var id: String { commits.map(\.sha).joined() }
}

/// One file in a commit: images and videos as themselves, JSON with a formatted view, the rest as a diff.
private struct CommitFileContent: View {
    let model: RepoModel
    let sha: String
    let diff: FileDiff
    @State private var showFormatted = false

    var body: some View {
        switch PreviewKind.detect(path: diff.path) {
        case .some(let kind) where kind.prefersPreview:
            FilePreviewLoader(path: diff.path, kind: kind, id: "\(sha):\(diff.path)") {
                await model.repo.versions(commit: sha, diff: diff)
            }
        case .some(.json):
            VStack(alignment: .leading, spacing: 0) {
                DisclosureGroup("Formatted JSON", isExpanded: $showFormatted) {
                    FilePreviewLoader(path: diff.path, kind: .json, id: "\(sha):\(diff.path)") {
                        await model.repo.versions(commit: sha, diff: diff)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                DiffContentView(diff: diff)
            }
        default:
            DiffContentView(diff: diff)
        }
    }
}
