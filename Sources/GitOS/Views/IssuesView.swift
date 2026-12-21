import SwiftUI

struct IssuesView: View {
    @Bindable var model: RepoModel
    /// Called after an issue reference is added to the commit message, so the caller can show the commit box.
    let onReference: () -> Void
    @State private var selection: Int?
    @State private var search = ""
    @State private var showingNew = false
    @State private var scope = ItemScope.open
    @State private var hoveredIssue: Int?
    @Namespace private var issueSelectionPill
    @Environment(\.focusMode) private var focusMode

    private var shown: [GitHubRepoAPI.Issue] { scope == .open ? model.issues : model.closedIssues }

    private var filtered: [GitHubRepoAPI.Issue] {
        guard !search.isEmpty else { return shown }
        return shown.filter { $0.title.localizedCaseInsensitiveContains(search) || "#\($0.number)".hasPrefix(search) }
    }

    private var selectedIssue: GitHubRepoAPI.Issue? {
        shown.first { $0.number == selection }
    }

    /// Focus mode hides the issue list, but only while an issue is selected.
    private var listHidden: Bool { focusMode.wrappedValue && selectedIssue != nil }

    var body: some View {
        if let reason = model.githubUnavailableReason {
            GitHubUnavailableView(title: "Issues Unavailable", systemImage: "smallcircle.filled.circle", reason: reason, model: model)
        } else {
            HSplitView {
                if !listHidden {
                    list
                }

                detail.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            }
            .sidebarInsetAsPadding()
            .task { await model.loadGitHub() }
            .task(id: scope) { if scope == .closed { await model.loadClosedIssues() } }
            .sheet(isPresented: $showingNew) {
                NewIssueSheet(model: model) { selection = $0.number }
                    .flatPresentation()
            }
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 5) {
                ForEach(filtered) { issue in
                    let isSelected = selection == issue.number
                    let isHovering = hoveredIssue == issue.number
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: IssueState(issue).systemImage).foregroundStyle(IssueState(issue).color)
                                .padding(.top, 2)
                            Text(issue.title)
                                .font(.system(size: 13.5, weight: .medium))
                                .lineLimit(2)
                        }
                        HStack(spacing: 4) {
                            Text("#\(issue.number)")
                            Text("·")
                            Text(issue.user.login)
                            if let closed = issue.closedAt {
                                Text("·")
                                Text("closed \(closed.formatted(.relative(presentation: .named)))")
                            }
                            if issue.comments > 0 {
                                Label("\(issue.comments)", systemImage: "bubble.left")
                            }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        if !issue.labels.isEmpty {
                            HStack(spacing: 3) { ForEach(issue.labels.prefix(4), id: \.name) { LabelChip(label: $0) } }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .modernCard(
                        isSelected: isSelected,
                        isHovering: isHovering,
                        cornerRadius: 11,
                        pillID: "issuePill",
                        namespace: issueSelectionPill
                    )
                    .onTapGesture {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            selection = issue.number
                        }
                    }
                    .onHover { hoveredIssue = $0 ? issue.number : (hoveredIssue == issue.number ? nil : hoveredIssue) }
                    .contextMenu {
                        Button("Reference in Commit Message") { reference(issue, closes: false) }
                        if issue.isOpen {
                            Button("Close with Next Commit") { reference(issue, closes: true) }
                        }
                        Button("Open on GitHub") { NSWorkspace.shared.open(issue.htmlURL) }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 8) {
                SegmentedControl(title: "Show", selection: $scope,
                                 options: [(.open, "Open"), (.closed, "Closed")])
                .labelsHidden()
                .onChange(of: scope) { selection = nil }
                HStack(spacing: 6) {
                    ModernSearchBar(prompt: "Filter issues", text: $search)
                    Button("New Issue…", systemImage: "plus") { showingNew = true }
                    Button("Reload", systemImage: "arrow.clockwise") {
                        Task {
                            if scope == .closed { await model.loadClosedIssues(force: true) } else { await model.loadGitHub(force: true) }
                            if let selection { await model.loadComments(for: selection, force: true) }
                        }
                    }
                    .labelStyle(.iconOnly)
                }
            }
            .padding(8)
            .background(Theme.panel)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if scope == .open && !model.allIssuesLoaded {
                ListLimitNotice(url: model.gitHubPage("issues"))
            } else if scope == .closed && !model.allClosedIssuesLoaded {
                ListLimitNotice(url: model.gitHubPage("issues?q=is%3Aissue+is%3Aclosed"))
            }
        }
        .overlay {
            if shown.isEmpty {
                let errorText = (model.githubError?.lowercased() == "cancelled") ? "" : (model.githubError ?? "")
                ContentUnavailableView(scope == .open ? "No Open Issues" : "No Closed Issues", systemImage: "checkmark.circle",
                                       description: Text(errorText))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 300, idealWidth: 380, maxWidth: 560)
    }

    @ViewBuilder
    private var detail: some View {
        if let issue = selectedIssue {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(issue.title).font(.title2.weight(.semibold)).textSelection(.enabled)
                            Text("#\(issue.number)").font(.title2).foregroundStyle(.secondary)
                            Spacer()
                            FocusModeButton()
                        }
                        IssueFacts(issue: issue)
                        HStack {
                            if issue.isOpen {
                                Button("Close with Next Commit", systemImage: "checkmark.circle") { reference(issue, closes: true) }
                                    .prominentButton()
                                    .help("Adds “Fixes #\(issue.number)” to the commit message")
                            }
                            Button("Reference", systemImage: "number") { reference(issue, closes: false) }
                            Button("Open on GitHub", systemImage: "safari") { NSWorkspace.shared.open(issue.htmlURL) }
                        }
                    }
                    .padding(14)
                    .modernCard(cornerRadius: 12)

                    VStack(alignment: .leading, spacing: 8) {
                        if let body = issue.body, !body.isEmpty {
                            Text(markdown(body)).textSelection(.enabled)
                        } else {
                            Text("No description provided.").foregroundStyle(.secondary).italic()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .modernCard(cornerRadius: 12)

                    CommentsSection(model: model, number: issue.number)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.canvas)
            .task(id: issue.number) { await model.loadComments(for: issue.number) }
        } else {
            ContentUnavailableView("Select an Issue", systemImage: "smallcircle.filled.circle")
        }
    }

    private func reference(_ issue: GitHubRepoAPI.Issue, closes: Bool) {
        let line = closes ? "Fixes #\(issue.number)" : "Refs #\(issue.number)"
        guard !model.details.contains(line) else { onReference(); return }
        model.details = model.details.isEmpty ? line : model.details + "\n\n" + line
        if model.summary.isEmpty && closes { model.summary = issue.title }
        onReference()
    }
}

private struct NewIssueSheet: View {
    let model: RepoModel
    let onCreated: (GitHubRepoAPI.Issue) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var bodyText = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Form {
            TextField("Title", text: $title)
            Section("Description (Markdown)") {
                TextEditor(text: $bodyText).font(.body.monospaced()).frame(minHeight: 160)
            }
            if let error { Text(error).foregroundStyle(Theme.removed) }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 400)
        .navigationTitle("New Issue")
        .sheetActions(cancel: { dismiss() }) {
            Button(Account.titled("Create Issue", as: model.resolved.account?.login)) {
                working = true
                Task {
                    do {
                        let issue = try await model.createIssue(title: title, body: bodyText)
                        onCreated(issue)
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                    working = false
                }
            }
            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || working)
            .prominentButton()
        }
    }
}

/// Says a GitHub list was cut off, rather than letting it look complete.
struct ListLimitNotice: View {
    let url: URL?

    var body: some View {
        HStack(spacing: 6) {
            Text("Showing the \(PagedList<Int>.maxItems) most recently updated.")
            if let url { Link("See all on GitHub", destination: url) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Theme.panel)
    }
}

/// An issue's state, as GitHub shows it.
enum IssueState: Equatable {
    case open, completed, notPlanned

    init(_ issue: GitHubRepoAPI.Issue) {
        self = issue.isOpen ? .open : issue.stateReason == "not_planned" ? .notPlanned : .completed
    }

    var title: String {
        switch self {
        case .open: "Open"
        case .completed: "Closed as completed"
        case .notPlanned: "Closed as not planned"
        }
    }

    var systemImage: String {
        switch self {
        case .open: "smallcircle.filled.circle"
        case .completed: "checkmark.circle"
        case .notPlanned: "slash.circle"
        }
    }

    var color: Color {
        switch self {
        case .open: Theme.added
        case .completed: .purple
        case .notPlanned: .secondary
        }
    }
}

/// State, dates, assignees, milestone and labels under an issue's title.
private struct IssueFacts: View {
    let issue: GitHubRepoAPI.Issue

    var body: some View {
        let state = IssueState(issue)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(state.title, systemImage: state.systemImage)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(state.color.opacity(0.18), in: Capsule())
                    .foregroundStyle(state.color)
                Text("Opened by \(issue.user.login) \(issue.createdAt.formatted(.relative(presentation: .named)))")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let closed = issue.closedAt {
                Text("Closed \(closed.formatted(date: .abbreviated, time: .shortened))")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let assignees = issue.assignees, !assignees.isEmpty {
                Label("Assigned to \(assignees.map(\.login).formatted(.list(type: .and)))", systemImage: "person")
                    .font(.callout)
            }
            if let milestone = issue.milestone {
                Label("Milestone: \(milestone.title)", systemImage: "flag").font(.callout)
            }
            if !issue.labels.isEmpty {
                HStack(spacing: 3) { ForEach(issue.labels, id: \.name) { LabelChip(label: $0) } }
            }
        }
    }
}
