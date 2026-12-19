import SwiftUI

struct StashesView: View {
    @Bindable var model: RepoModel
    @State private var showingStashPrompt = false
    @State private var stashMessage = ""
    @State private var pendingDrop: Stash?
    @State private var hoveredStashID: Stash.ID?
    @Namespace private var stashSelectionPill
    @Environment(\.focusMode) private var focusMode

    private var selectedStash: Stash? {
        model.stashes.first { $0.id == model.selectedStashID }
    }

    /// Focus mode hides the stash list, but only while a stash is selected.
    private var listHidden: Bool { focusMode.wrappedValue && selectedStash != nil }

    var body: some View {
        HSplitView {
            if !listHidden {
                list
            }

            detail
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .sidebarInsetAsPadding()
        .alert("Stash Changes", isPresented: $showingStashPrompt) {
            TextField("Message (optional)", text: $stashMessage)
            Button("Stash") {
                let message = stashMessage
                stashMessage = ""
                Task { await model.stash(message: message) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Staged, unstaged and untracked changes are saved and the working tree is cleaned.")
        }
        .confirmationDialog("Drop \(pendingDrop?.ref ?? "")?",
                            isPresented: Binding(get: { pendingDrop != nil }, set: { if !$0 { pendingDrop = nil } }),
                            presenting: pendingDrop) { stash in
            Button("Drop Stash", role: .destructive) { Task { await model.dropStash(stash) } }
        } message: { _ in
            Text("The stashed changes are deleted.")
        }
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 5) {
                ForEach(model.stashes) { stash in
                    let isSelected = model.selectedStashID == stash.id
                    let isHovering = hoveredStashID == stash.id
                    VStack(alignment: .leading, spacing: 3) {
                        Text(stash.message)
                            .font(.system(size: 13.5, weight: .medium))
                            .lineLimit(2)
                        HStack {
                            Text(stash.ref).monospaced()
                            Text("·")
                            Text(stash.date, format: .relative(presentation: .named))
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .modernCard(
                        isSelected: isSelected,
                        isHovering: isHovering,
                        cornerRadius: 11,
                        pillID: "stashPill",
                        namespace: stashSelectionPill
                    )
                    .onTapGesture {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            model.selectedStashID = stash.id
                        }
                    }
                    .onHover { hoveredStashID = $0 ? stash.id : (hoveredStashID == stash.id ? nil : hoveredStashID) }
                    .contextMenu {
                        Button("Apply") { Task { await model.applyStash(stash, pop: false) } }
                        Button("Pop") { Task { await model.applyStash(stash, pop: true) } }
                        Divider()
                        Button("Drop…", role: .destructive) { pendingDrop = stash }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Button("Stash Changes…", systemImage: "tray.and.arrow.down") { showingStashPrompt = true }
                    .disabled(!model.status.hasChanges || model.isBusy)
                Spacer()
            }
            .padding(10)
            .background(Theme.panel)
        }
        .overlay {
            if model.stashes.isEmpty {
                ContentUnavailableView("No Stashes", systemImage: "tray",
                                       description: Text("Stash uncommitted work to set it aside."))
            }
        }
        .frame(minWidth: 260, idealWidth: 320, maxWidth: 480)
    }

    @ViewBuilder
    private var detail: some View {
        if let stash = selectedStash {
            VStack(spacing: 0) {
                HStack {
                    Text(stash.message).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Group {
                        Button("Apply") { Task { await model.applyStash(stash, pop: false) } }
                        Button("Pop") { Task { await model.applyStash(stash, pop: true) } }
                            .prominentButton()
                    }
                    .disabled(model.isBusy)
                    FocusModeButton()
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(model.stashDiffs) { diff in
                            VStack(alignment: .leading, spacing: 0) {
                                Text(diff.path).font(.system(size: 13.5, weight: .semibold))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(Theme.panel)
                                Divider()
                                DiffContentView(diff: diff)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 11))
                            .overlay(
                                RoundedRectangle(cornerRadius: 11)
                                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
                            )
                        }
                    }
                    .padding(14)
                }
                .background(Theme.canvas)
            }
        } else {
            ContentUnavailableView("Select a Stash", systemImage: "tray.full")
        }
    }
}
