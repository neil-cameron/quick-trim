//
//  HelpCenter.swift
//  QuickTrim
//
//  QuickTrim's help: a window of topics, and the Help menu's search field.
//
//  Built into the app rather than as an Apple help book, because recent
//  macOS versions show help books in the Tips app instead of a native help
//  window. The pages are drawn natively (SwiftUI) from HelpContent.swift,
//  in light and dark.
//

import AppKit
import SwiftUI

@MainActor
enum HelpCenter {

    // MARK: Showing

    private static var controller: HelpWindowController?

    /// Opens a topic, scrolled to the heading with `anchor` if given.
    static func show(_ topicID: String = HelpContent.welcome.id, anchor: String? = nil) {
        if controller == nil { controller = HelpWindowController() }
        controller?.showWindow(nil)
        controller?.window?.makeKeyAndOrderFront(nil)
        controller?.open(HelpContent.topic(topicID) ?? HelpContent.welcome, anchor: anchor)
        NSApp.activate()
    }

    static func showSearch(_ query: String) {
        controller?.showResults(for: query)
    }
}

/// The Help window: topics on the left, the page on the right, search in the toolbar.
@MainActor
final class HelpWindowController: NSWindowController, NSToolbarDelegate, NSSearchFieldDelegate {

    private let split = NSSplitViewController()
    private let sidebar = HelpSidebar()
    private let page = HelpPage()
    private static let searchItem = NSToolbarItem.Identifier("HelpSearch")

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = "QuickTrim Help"
        window.minSize = NSSize(width: 640, height: 420)
        window.toolbarStyle = .unified
        window.setFrameAutosaveName("QuickTrimHelp")
        window.isReleasedWhenClosed = false
        super.init(window: window)

        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 210
        sidebarItem.maximumThickness = 300
        split.addSplitViewItem(sidebarItem)
        split.addSplitViewItem(NSSplitViewItem(viewController: page))
        window.contentViewController = split
        if window.frame.width < 700 {
            window.setContentSize(NSSize(width: 900, height: 660))
            window.center()
        }

        let toolbar = NSToolbar(identifier: "QuickTrimHelpToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar

        sidebar.onSelect = { [weak self] topic in self?.page.load(topic) }
        page.onOpenTopic = { [weak self] topic, anchor in
            self?.sidebar.highlight(topic.id)
            self?.page.load(topic, anchor: anchor)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func open(_ topic: HelpTopic, anchor: String? = nil) {
        sidebar.highlight(topic.id)
        page.load(topic, anchor: anchor)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, Self.searchItem]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard identifier == Self.searchItem else { return nil }
        let item = NSSearchToolbarItem(itemIdentifier: identifier)
        item.searchField.placeholderString = "Search Help"
        item.searchField.delegate = self
        item.searchField.sendsSearchStringImmediately = true
        item.searchField.target = self
        item.searchField.action = #selector(search(_:))
        return item
    }

    @objc private func search(_ sender: NSSearchField) {
        let results = HelpContent.search(sender.stringValue)
        sidebar.show(results)
        if sender.stringValue.isEmpty {
            page.setHighlight(nil)
        } else if let first = results.first {
            sidebar.highlight(first.id)
            page.load(first, highlighting: sender.stringValue)
        }
    }

    /// Show the help with these topics listed, as the Help menu's "Show All Help Topics" asks.
    func showResults(for query: String) {
        let item = window?.toolbar?.items.first { $0.itemIdentifier == Self.searchItem }
        if let field = (item as? NSSearchToolbarItem)?.searchField {
            field.stringValue = query
            search(field)
        }
    }
}

@MainActor
private final class HelpSidebar: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private var shown = HelpContent.topics
    var onSelect: ((HelpTopic) -> Void)?
    private var isHighlighting = false

    override func loadView() {
        table.addTableColumn(NSTableColumn(identifier: .init("topic")))
        table.headerView = nil
        table.style = .sourceList
        table.rowHeight = 28
        table.dataSource = self
        table.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        view = scroll
    }

    func show(_ topics: [HelpTopic]) {
        shown = topics
        table.reloadData()
    }

    func highlight(_ id: String) {
        if !shown.contains(where: { $0.id == id }) { show(HelpContent.topics) }
        guard let row = shown.firstIndex(where: { $0.id == id }) else { return }
        isHighlighting = true
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        isHighlighting = false
    }

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let topic = shown[row]
        let cell = NSTableCellView()
        let image = NSImageView(image: NSImage(systemSymbolName: topic.symbol, accessibilityDescription: nil) ?? NSImage())
        let label = NSTextField(labelWithString: topic.title)
        label.lineBreakMode = .byTruncatingTail
        let stack = NSStackView(views: [image, label])
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 18),
        ])
        cell.textField = label
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isHighlighting, table.selectedRow >= 0 else { return }
        onSelect?(shown[table.selectedRow])
    }
}

/// The page area: a SwiftUI page in the right-hand pane.
@MainActor
private final class HelpPage: NSViewController {
    private let model = HelpPageModel()
    var onOpenTopic: ((HelpTopic, String?) -> Void)? {
        get { model.onOpenTopic }
        set { model.onOpenTopic = newValue }
    }

    override func loadView() {
        view = NSHostingView(rootView: HelpPageView(model: model))
    }

    func load(_ topic: HelpTopic, anchor: String? = nil, highlighting query: String? = nil) {
        model.topic = topic
        model.highlight = query.map(HelpContent.searchStems) ?? []
        model.anchor = anchor
        model.scrollRequest += 1
    }

    func setHighlight(_ query: String?) {
        model.highlight = query.map(HelpContent.searchStems) ?? []
    }
}

@MainActor
final class HelpPageModel: ObservableObject {
    @Published var topic: HelpTopic = HelpContent.welcome
    /// Search-word stems to highlight on the page.
    @Published var highlight: [String] = []
    /// Heading to scroll to, or nil for the top.
    @Published var anchor: String?
    /// Bumped on every load, so loading the same page again still scrolls.
    @Published var scrollRequest = 0
    var onOpenTopic: ((HelpTopic, String?) -> Void)?
}

/// One help page, drawn natively. Layout follows FollowUp's help.
struct HelpPageView: View {
    @ObservedObject var model: HelpPageModel

    private static let top = "top"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                        .id(Self.top)
                    ForEach(Array(model.topic.blocks.enumerated()), id: \.offset) { _, block in
                        HelpBlockView(block: block, highlight: model.highlight, onOpenTopic: open)
                    }
                }
                .frame(maxWidth: 600, alignment: .leading)
                .padding(.horizontal, 36)
                .padding(.vertical, 30)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .environment(\.openURL, OpenURLAction { url in
                guard url.scheme == "help" else { return .systemAction }
                let id = url.host ?? url.path
                if let topic = HelpContent.topic(id) { open(topic, anchor: url.fragment) }
                return .handled
            })
            .onChange(of: model.scrollRequest) { _, _ in
                // After the new page has laid out
                DispatchQueue.main.async {
                    proxy.scrollTo(model.anchor ?? Self.top, anchor: .top)
                }
            }
        }
    }

    private func open(_ topic: HelpTopic, anchor: String? = nil) {
        model.onOpenTopic?(topic, anchor)
    }

    @ViewBuilder
    private var header: some View {
        if model.topic.id == HelpContent.welcome.id {
            HStack(alignment: .center, spacing: 18) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 92, height: 92)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.topic.heading)
                        .font(.system(size: 26, weight: .semibold))
                    Text(model.topic.summary)
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, 6)
        } else {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: model.topic.symbol)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(RoundedRectangle(cornerRadius: 11).fill(Color.accentColor.gradient))
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.topic.heading)
                        .font(.system(size: 22, weight: .semibold))
                    Text(model.topic.summary)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.bottom, 4)
        }
    }
}

private struct HelpBlockView: View {
    let block: HelpBlock
    let highlight: [String]
    let onOpenTopic: (HelpTopic, String?) -> Void

    private static let bodySize: CGFloat = 13.5

    var body: some View {
        switch block {
        case .heading(let text, let anchor):
            Text(styled(text))
                .font(.system(size: 15, weight: .semibold))
                .padding(.top, 10)
                .id(anchor ?? text)

        case .question(let text):
            Text(styled(text))
                .font(.system(size: 14, weight: .semibold))
                .padding(.top, 8)

        case .paragraph(let text):
            bodyText(text)

        case .steps(let items):
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(index + 1)")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.accentColor))
                            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                        bodyText(item)
                    }
                }
            }

        case .bullets(let items):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text("\u{2022}")
                            .foregroundStyle(.secondary)
                        bodyText(item)
                    }
                }
            }

        case .table(let rows, let header):
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 9) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    let isHeader = header && index == 0
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(styled(cell))
                                .font(.system(size: isHeader ? 12 : Self.bodySize, weight: isHeader ? .semibold : .regular))
                                .foregroundStyle(isHeader ? .secondary : .primary)
                                .lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                                .gridColumnAlignment(.leading)
                        }
                    }
                    if isHeader || index < rows.count - 1 {
                        Divider().gridCellUnsizedAxes(.horizontal)
                    }
                }
            }
            .padding(.vertical, 2)

        case .note(let text):
            callout(text, symbol: "lightbulb.fill", tint: .yellow)

        case .warning(let text):
            callout(text, symbol: "exclamationmark.triangle.fill", tint: .orange)

        case .topicList:
            VStack(spacing: 8) {
                ForEach(HelpContent.topics.filter { $0.id != HelpContent.welcome.id }) { topic in
                    TopicCard(topic: topic) { onOpenTopic(topic, nil) }
                }
            }
            .padding(.top, 4)
        }
    }

    private func bodyText(_ markdown: String) -> some View {
        Text(styled(markdown))
            .font(.system(size: Self.bodySize))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func callout(_ text: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .padding(.top, 1)
            Text(styled(text))
                .font(.system(size: 13))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(tint.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(tint.opacity(0.28)))
        .padding(.top, 6)
    }

    private func styled(_ markdown: String) -> AttributedString {
        HelpText.styled(markdown, highlight: highlight)
    }
}

/// A Welcome-page link to a topic.
private struct TopicCard: View {
    let topic: HelpTopic
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: topic.symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(topic.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(topic.summary)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 9)
                    .fill(Color.primary.opacity(isHovering ? 0.07 : 0.035))
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(topic.title)
        .accessibilityHint(topic.summary)
    }
}

/// Markdown for help pages: keys in `backticks` become keycaps, and search
/// words are highlighted.
enum HelpText {
    static func styled(_ markdown: String, highlight: [String]) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var text = (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)

        // Keycaps: `⌘O` → medium weight on a faint tint, padded with thin
        // spaces (Text can't round a background). Replaced back to front so
        // earlier ranges stay valid.
        let keyRanges = text.runs
            .filter { $0.inlinePresentationIntent?.contains(.code) == true }
            .map(\.range)
        for range in keyRanges.reversed() {
            var key = AttributedString("\u{2009}" + String(text[range].characters) + "\u{2009}")
            key.font = .system(size: 12, weight: .medium, design: .rounded)
            key.backgroundColor = Color.primary.opacity(0.08)
            text.replaceSubrange(range, with: key)
        }

        for word in highlight where !word.isEmpty {
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let found = text[searchStart...].range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
                text[found].backgroundColor = Color.yellow.opacity(0.45)
                searchStart = found.upperBound
            }
        }
        return text
    }
}

/// Lets the Help menu's search field find QuickTrim's help topics, listed
/// beneath the menu commands macOS finds itself, as in every Mac app.
///
/// AppKit may ask from a background thread, so searching touches nothing but
/// the topics' text (read once); only showing a topic goes to the main thread.
final class HelpMenuSearch: NSObject, NSUserInterfaceItemSearching, @unchecked Sendable {
    static let shared = HelpMenuSearch()

    func searchForItems(withSearch searchString: String, resultLimit: Int,
                        matchedItemHandler handleMatchedItems: @escaping ([Any]) -> Void) {
        handleMatchedItems(Array(HelpContent.search(searchString).prefix(resultLimit)).map(\.id))
    }

    func localizedTitles(forItem item: Any) -> [String] {
        guard let file = item as? String,
              let topic = HelpContent.topic(file) else { return [] }
        return [topic.title]
    }

    func performAction(forItem item: Any) {
        guard let file = item as? String else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { HelpCenter.show(file) } }
    }

    func showAllHelpTopics(forSearch searchString: String) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                HelpCenter.show()
                // A moment for the window's toolbar to exist.
                DispatchQueue.main.async { MainActor.assumeIsolated { HelpCenter.showSearch(searchString) } }
            }
        }
    }
}
