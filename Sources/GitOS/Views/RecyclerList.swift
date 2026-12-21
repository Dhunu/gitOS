import AppKit
import SwiftUI

/// A fixed-height list backed by NSTableView, which reuses row views (like Android's RecyclerView)
/// and scrolls sideways when `contentWidth` is wider than the view.
/// SwiftUI's lazy stacks keep every row built so far, which lags in long histories.
struct RecyclerList<Row: View>: NSViewRepresentable {
    let count: Int
    let rowHeight: CGFloat
    let contentWidth: CGFloat
    /// Scrolls back to the top-left corner when this changes (for example the newest commit).
    let topID: AnyHashable?
    /// Anything else that should redraw the visible rows (selection, theme).
    let redrawKey: AnyHashable
    @ViewBuilder let row: (Int) -> Row

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.intercellSpacing = .zero
        table.usesAutomaticRowHeights = false
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.addTableColumn(NSTableColumn(identifier: .init("row")))
        table.dataSource = context.coordinator
        table.delegate = context.coordinator

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        scroll.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.frameChanged(_:)),
                                               name: NSView.frameDidChangeNotification, object: scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        guard let table = scroll.documentView as? NSTableView,
              table.tableColumns.first != nil else { return }
        coordinator.parent = self
        table.rowHeight = rowHeight
        coordinator.fitWidth(scroll)
        if coordinator.count != count || coordinator.redrawKey != redrawKey {
            coordinator.count = count
            coordinator.redrawKey = redrawKey
            table.reloadData() // Only rebuilds the visible rows.
        }
        if coordinator.topID != topID {
            coordinator.topID = topID
            scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var parent: RecyclerList?
        var count = 0
        var redrawKey: AnyHashable = 0
        var topID: AnyHashable?

        func numberOfRows(in tableView: NSTableView) -> Int { count }

        /// The column fills the view and never shrinks below the widest row, so wider rows scroll sideways.
        func fitWidth(_ scroll: NSScrollView) {
            guard let parent, let table = scroll.documentView as? NSTableView,
                  let column = table.tableColumns.first else { return }
            let width = max(parent.contentWidth, scroll.contentSize.width)
            guard column.width != width else { return }
            column.width = width
            table.setFrameSize(NSSize(width: width, height: table.frame.height))
        }

        @objc func frameChanged(_ note: Notification) {
            if let scroll = note.object as? NSScrollView { fitWidth(scroll) }
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let parent else { return nil }
            let id = NSUserInterfaceItemIdentifier("RecyclerCell")
            if let cell = tableView.makeView(withIdentifier: id, owner: nil) as? RecyclerCell<Row> {
                cell.rootView = parent.row(row)
                return cell
            }
            let cell = RecyclerCell(rootView: parent.row(row))
            cell.identifier = id
            cell.sizingOptions = []
            return cell
        }
    }
}

/// SwiftUI's hosting view swallows scroll-wheel events, so hand them to the table's scroll view.
private final class RecyclerCell<Content: View>: NSHostingView<Content> {
    override func scrollWheel(with event: NSEvent) {
        if let scroll = enclosingScrollView { scroll.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }
}
