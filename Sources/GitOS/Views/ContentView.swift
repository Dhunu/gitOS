import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var app
    @State private var focusMode = false
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var pendingQuickSwitcherAction: (() -> Void)?

    /// Entering focus mode also tucks the repo sidebar away; leaving brings it back.
    private var focusBinding: Binding<Bool> {
        Binding(
            get: { focusMode },
            set: { on in
                focusMode = on
                withAnimation(.snappy(duration: 0.2)) { columns = on ? .detailOnly : .all }
            }
        )
    }

    var body: some View {
        @Bindable var app = app
        @Bindable var onboarding = Onboarding.shared
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 360)
                // The flat style has no glass toolbar; View › Hide Sidebar still works.
                .toolbar(removing: Theme.isFlat ? .sidebarToggle : nil)
        } detail: {
            if let repo = app.selectedRepo {
                if repo.existsOnDisk {
                    RepoView(model: RepoModel(ref: repo, app: app))
                        .id(repo.id)
                        // macOS 26 adds the floating sidebar's width to the detail's minimum; drop it.
                        .frame(minWidth: 0, maxWidth: .infinity)
                } else {
                    MissingRepoView(repo: repo)
                        .frame(minWidth: 0, maxWidth: .infinity)
                }
            } else {
                GitOSWelcome(title: "Welcome to GitOS", message: "Add a local git repository to get started.") {
                    HStack {
                        Button("Add Local Repository…") { app.addRepositoryViaPanel() }
                        Button("Scan Folder…") { app.showingScanFolder = true }
                        Button("Clone Repository…") { app.showingClone = true }
                            .prominentButton()
                    }
                }
                .background(Theme.canvas)
            }
        }
        .modifier(FlatWindowChrome())
        .environment(\.focusMode, focusBinding)
        .focusedSceneValue(\.focusMode, focusBinding)
        .onChange(of: app.selectedRepoID) {
            if focusMode { focusBinding.wrappedValue = false }
        }
        .sheet(isPresented: $onboarding.isPresented) {
            OnboardingView { startTour in
                if startTour { Tour.shared.start(hasRepository: app.selectedRepo != nil) }
            }
                .environment(app)
                .flatPresentation()
                .interactiveDismissDisabled()
        }
        .task { onboarding.presentIfNeeded(app: app) }
        .sheet(isPresented: $app.showingClone) {
            CloneSheet()
                .flatPresentation()
        }
        .sheet(isPresented: $app.showingScanFolder) {
            ScanFolderSheet()
                .flatPresentation()
        }
        .sheet(isPresented: $app.showingRepoHealth) {
            RepoHealthView()
                .flatPresentation()
        }
        .sheet(isPresented: $app.showingQuickSwitcher, onDismiss: {
            let action = pendingQuickSwitcherAction
            pendingQuickSwitcherAction = nil
            action?()
        }) {
            QuickSwitcherView(
                onRunAction: { action in
                    pendingQuickSwitcherAction = action
                },
                onNewFolder: {
                    app.pendingCustomFolderRepoID = nil
                    app.showingNewCustomFolder = true
                },
                onToggleFocus: {
                    focusBinding.wrappedValue.toggle()
                }
            )
            .flatPresentation()
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { app.lastError != nil }, set: { if !$0 { app.lastError = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(app.lastError ?? "")
        }
    }
}

/// The flat style draws its own header in place of the glass toolbar. The toolbar itself stays,
/// empty and transparent, because hiding it also hides the window's traffic lights.
private struct FlatWindowChrome: ViewModifier {
    // Same modifiers in both styles so a style change doesn't rebuild the window (see FlatControls).
    func body(content: Content) -> some View {
        content
            .toolbar(removing: Theme.isFlat ? .title : nil)
            .toolbarBackgroundVisibility(Theme.isFlat ? .hidden : .automatic, for: .windowToolbar)
    }
}

private struct MissingRepoView: View {
    @Environment(AppState.self) private var app
    let repo: RepoRef

    var body: some View {
        GitOSWelcome(
            title: "\(repo.name) Couldn't Be Found",
            message: "The folder at \(repo.path.abbreviatingWithTildeInPath) was moved, renamed, or deleted."
        ) {
            HStack(spacing: 10) {
                Button("Locate Folder…") { app.relocateRepository(repo.id) }
                    .prominentButton()
                Button("Remove from GitOS", role: .destructive) { app.removeRepository(repo.id) }
            }
        }
        .background(Theme.canvas)
    }
}

/// A repository's icon: its website's favicon or owner's avatar when one is known,
/// otherwise its initial on a tint chosen from its name, so repos are easy to tell apart.
struct RepoTile: View {
    let name: String
    var icon: NSImage?
    var size: CGFloat = 24

    var body: some View {
        let radius = max(6, size * 0.25)
        if let icon {
            Image(nsImage: icon)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: radius))
        } else {
            let tint = Theme.lane(for: name)
            Text(name.prefix(1).uppercased())
                .font(.system(size: size * 0.5, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(Theme.isFlat ? Theme.chip : tint.opacity(0.16), in: RoundedRectangle(cornerRadius: radius))
        }
    }
}

extension String {
    var abbreviatingWithTildeInPath: String { (self as NSString).abbreviatingWithTildeInPath }
}

struct SummaryBadges: View {
    let summary: RepoSummary
    var isSelected = false

    var body: some View {
        HStack(spacing: 4) {
            if summary.behind > 0 {
                Text("↓\(summary.behind)").foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(Theme.modified))
            }
            if summary.ahead > 0 {
                Text("↑\(summary.ahead)").foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(Theme.accent))
            }
            if summary.changes > 0 {
                Circle().fill(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(Theme.head)).frame(width: 6, height: 6)
                    .help("\(summary.changes) uncommitted change\(summary.changes == 1 ? "" : "s")")
            }
            if summary.fetchError != nil {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(Theme.modified))
                    .help(summary.fetchError ?? "")
            }
        }
        .font(.caption.monospacedDigit())
    }
}

extension View {
    /// On macOS 26 the detail column runs under the floating sidebar, and an HSplitView adds that
    /// hidden strip to its panes' minimum widths, so narrower windows clip the panes. Turning the
    /// inset into plain padding keeps it out of their minimums. A no-op on 27, where the inset is 0.
    func sidebarInsetAsPadding() -> some View {
        GeometryReader { proxy in
            self
                .padding(.leading, proxy.safeAreaInsets.leading)
                .ignoresSafeArea(.container, edges: .leading)
        }
    }
}
