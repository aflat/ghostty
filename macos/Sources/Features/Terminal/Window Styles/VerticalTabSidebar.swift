import SwiftUI
import Cocoa

/// A vertical tab sidebar that displays tabs in a vertical list.
/// This provides an alternative to the native horizontal tab bar.
struct VerticalTabSidebar: View {
    /// Whether tab color-coding is enabled (read from config by the parent view)
    var tabColorEnabled: Bool

    /// Border color for the selected tab row.
    var selectedBorderColor: Color

    /// Whether to outline tab rows whose window is ringing the bell (e.g. an
    /// AI coding agent waiting for input).
    var bellOutlineEnabled: Bool = true

    /// Whether tab rows show their keyboard shortcut, such as ⌘1.
    var shortcutLabelEnabled: Bool = true

    /// Whether tab rows with a title the user set show a pencil icon.
    var customTitleIndicatorEnabled: Bool = true

    /// Outline color for tab rows that are ringing the bell.
    var bellOutlineColor: Color = .orange

    /// Outline width for tab rows that are ringing the bell.
    var bellOutlineWidth: CGFloat = 2

    /// The window controller that manages the tabs
    weak var windowController: BaseTerminalController?

    /// Whether the sidebar is on the right side (affects resize handle position)
    var isRightSide: Bool = false

    /// The tab data model that tracks all tabs
    @ObservedObject private var tabModel: TabModel

    /// For the rename dialog
    @State private var isShowingRenameDialog: Bool = false
    @State private var renameText: String = ""
    @State private var windowToRename: NSWindow? = nil

    /// Sidebar width - persisted in UserDefaults
    @AppStorage("verticalTabSidebarWidth") private var sidebarWidth: Double = 200

    /// Whether we're currently resizing
    @State private var isResizing: Bool = false

    /// The tab currently being dragged within the sidebar.
    @State private var draggedWindow: NSWindow? = nil

    /// Minimum and maximum width constraints
    private let minWidth: CGFloat = 120
    private let maxWidth: CGFloat = 400

    /// How far each level of nested tabs is indented.
    private static let nestedTabIndent: CGFloat = 8

    /// Vertical gap between tab rows.
    private static let tabRowSpacing: CGFloat = 2

    /// Width of the line drawn beside a nested tab.
    private static let nestedTabLineWidth: CGFloat = 3

    init(
        tabColorEnabled: Bool,
        selectedBorderColor: Color,
        bellOutlineEnabled: Bool = true,
        bellOutlineColor: Color = .orange,
        bellOutlineWidth: CGFloat = 2,
        shortcutLabelEnabled: Bool = true,
        customTitleIndicatorEnabled: Bool = true,
        windowController: BaseTerminalController?,
        isRightSide: Bool = false
    ) {
        self.tabColorEnabled = tabColorEnabled
        self.selectedBorderColor = selectedBorderColor
        self.bellOutlineEnabled = bellOutlineEnabled
        self.bellOutlineColor = bellOutlineColor
        self.bellOutlineWidth = bellOutlineWidth
        self.shortcutLabelEnabled = shortcutLabelEnabled
        self.customTitleIndicatorEnabled = customTitleIndicatorEnabled
        self.windowController = windowController
        self.isRightSide = isRightSide
        self._tabModel = ObservedObject(
            wrappedValue: (windowController as? TerminalController)?.verticalTabModel ?? TabModel()
        )
    }

    var body: some View {
        HStack(spacing: 0) {
            // Resize handle on the left if sidebar is on the right
            if isRightSide {
                resizeHandle
            }

            // Main sidebar content
            VStack(spacing: 0) {
                // Tab list
                ScrollView {
                    VStack(spacing: Self.tabRowSpacing) {
                        ForEach(tabModel.tabs) { tab in
                            TabRow(
                                title: tab.title,
                                isSelected: tab.isSelected,
                                keyEquivalent: shortcutLabelEnabled && tab.index < 9 ? "\(tab.index + 1)" : nil,
                                hasCustomTitle: tab.hasCustomTitle,
                                showCustomTitleIndicator: customTitleIndicatorEnabled,
                                color: tabColorEnabled ? tab.color : nil,
                                selectedBorderColor: selectedBorderColor,
                                hasBell: bellOutlineEnabled && tab.hasBell,
                                activity: tab.activity,
                                bellOutlineColor: bellOutlineColor,
                                bellOutlineWidth: bellOutlineWidth,
                                hasNestedTabs: tab.hasNestedTabs,
                                isCollapsed: tab.isCollapsed,
                                onToggleCollapsed: {
                                    toggleCollapsed(tab.window)
                                },
                                onNewNestedTab: {
                                    createNestedTab(under: tab.window)
                                },
                                onSelect: {
                                    selectTab(tab.window)
                                },
                                onClose: {
                                    closeTab(tab.window)
                                },
                                onRename: {
                                    windowToRename = tab.window
                                    renameText = tab.titleOverride ?? tab.title
                                    isShowingRenameDialog = true
                                },
                                onClearCustomTitle: {
                                    (tab.window.windowController as? BaseTerminalController)?
                                        .titleOverride = nil
                                    refreshTabs()
                                }
                            )
                            // Nested tabs are indented one step per level,
                            // with a colored line in the gutter for each
                            // level, in the color of the tab that level is
                            // nested under. The lines reach into the gap
                            // between rows so that they join up along the
                            // whole nested group.
                            .padding(.leading, CGFloat(tab.depth) * Self.nestedTabIndent)
                            .overlay(alignment: .leading) {
                                ForEach(Array(tab.nestedLineColors.enumerated()), id: \.offset) { level, color in
                                    Rectangle()
                                        .fill(tabColorEnabled ? color : Color.accentColor)
                                        .frame(width: Self.nestedTabLineWidth)
                                        .padding(.vertical, -Self.tabRowSpacing / 2)
                                        .padding(
                                            .leading,
                                            CGFloat(level + 1) * Self.nestedTabIndent - Self.nestedTabLineWidth)
                                        .accessibilityHidden(true)
                                }
                            }
                            .onDrag {
                                draggedWindow = tab.window
                                return NSItemProvider(object: String(describing: tab.id) as NSString)
                            }
                            .onDrop(
                                of: [.text],
                                delegate: TabReorderDropDelegate(
                                    target: tab,
                                    draggedWindow: $draggedWindow,
                                    reorder: reorderTab
                                )
                            )
                        }
                    }
                    .padding(.vertical, 4)
                }

                Divider()

                // Footer with new tab button
                HStack(spacing: 8) {
                    Button(action: createNewTab) {
                        Image(systemName: "plus")
                            .font(.system(size: 14))
                    }
                    .buttonStyle(.plain)
                    .help("New Tab")

                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .frame(width: sidebarWidth)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))

            // Resize handle on the right if sidebar is on the left
            if !isRightSide {
                resizeHandle
            }
        }
        .onAppear {
            refreshTabs()
        }
        .onReceive(NotificationCenter.default.publisher(for: .ghosttyVerticalTabsDidChange)) { notification in
            guard shouldRefresh(for: notification) else { return }
            refreshTabs()
        }
        .onReceive(NotificationCenter.default.publisher(for: .terminalWindowBellDidChangeNotification)) { _ in
            refreshTabs()
        }
        .onReceive(NotificationCenter.default.publisher(for: .terminalWindowActivityDidChangeNotification)) { _ in
            refreshTabs()
        }
        .sheet(isPresented: $isShowingRenameDialog) {
            RenameTabSheet(
                title: $renameText,
                isPresented: $isShowingRenameDialog,
                onSave: {
                    if let window = windowToRename {
                        (window.windowController as? BaseTerminalController)?
                            .titleOverride = renameText.isEmpty ? nil : renameText
                        refreshTabs()
                    }
                }
            )
        }
    }

    /// The resize handle view
    private var resizeHandle: some View {
        ZStack {
            // Subtle border line
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(width: 1)
                .frame(maxHeight: .infinity)

            // Wider invisible hit area for dragging
            Rectangle()
                .fill(isResizing ? Color.accentColor.opacity(0.3) : Color.clear)
                .frame(width: 6)
        }
        .frame(width: 6)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    isResizing = true
                    let delta = isRightSide ? -value.translation.width : value.translation.width
                    let newWidth = sidebarWidth + delta
                    sidebarWidth = min(maxWidth, max(minWidth, newWidth))
                }
                .onEnded { _ in
                    isResizing = false
                }
        )
    }

    // MARK: - Rename Sheet

    struct RenameTabSheet: View {
        @Binding var title: String
        @Binding var isPresented: Bool
        let onSave: () -> Void

        var body: some View {
            VStack(spacing: 16) {
                Text("Rename Tab")
                    .font(.headline)

                TextField("Tab title", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 250)
                    .onSubmit {
                        save()
                    }

                Text("Leave empty to use automatic title")
                    .font(.caption)
                    .foregroundColor(.secondary)

                HStack(spacing: 12) {
                    Button("Cancel") {
                        isPresented = false
                    }
                    .keyboardShortcut(.escape)

                    Button("Save", action: save)
                        .keyboardShortcut(.return)
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
            .frame(minWidth: 300)
        }

        private func save() {
            onSave()
            isPresented = false
        }
    }

    // MARK: - Tab Data Model

    /// Generate a tab color for the nth tab using golden-ratio hue spacing.
    /// Saturation and brightness also rotate so adjacent tabs don't feel like
    /// the same color treatment with a different hue.
    private static func tabColor(at index: Int) -> Color {
        let goldenRatioConjugate = 0.618033988749895
        let hue = (Double(index) * goldenRatioConjugate).truncatingRemainder(dividingBy: 1.0)
        let saturations = [1.0, 0.92, 0.78, 0.96, 0.84, 0.70]
        let brightnesses = [0.54, 0.70, 0.46, 0.62, 0.78, 0.50]
        let saturation = saturations[index % saturations.count]
        let brightness = brightnesses[(index / saturations.count + index) % brightnesses.count]
        return Color(hue: hue, saturation: saturation, brightness: brightness)
    }

    /// Represents a single tab's data
    struct TabData: Identifiable {
        let id: ObjectIdentifier
        let window: NSWindow
        let titleOverride: String?
        let title: String
        let index: Int
        let isSelected: Bool
        let color: Color
        let colorIndex: Int
        let customTabColor: TerminalTabColor
        let hasCustomTitle: Bool
        let hasBell: Bool
        let activity: TerminalActivity

        /// How many tabs this tab is nested under. Zero for a top-level tab.
        let depth: Int
        /// Whether any tabs are nested under this tab.
        let hasNestedTabs: Bool
        /// Whether the tabs nested under this tab are hidden.
        let isCollapsed: Bool
        /// Colors of the lines drawn beside this tab when it is nested, one
        /// for each level from the outermost in. Each is the color of the
        /// tab that level is nested under.
        let nestedLineColors: [Color]

        init(
            window: NSWindow,
            controller: BaseTerminalController?,
            index: Int,
            isSelected: Bool,
            resolvedTitle: String,
            colorIndex: Int,
            depth: Int = 0,
            hasNestedTabs: Bool = false,
            isCollapsed: Bool = false,
            nestedLineColors: [Color] = []
        ) {
            self.window = window
            self.titleOverride = controller?.titleOverride
            self.index = index
            self.isSelected = isSelected
            self.colorIndex = colorIndex
            self.customTabColor = (window as? TerminalWindow)?.tabColor ?? .none
            if let displayColor = customTabColor.displayColor {
                self.color = Color(nsColor: displayColor)
            } else {
                self.color = VerticalTabSidebar.tabColor(at: colorIndex)
            }
            self.id = ObjectIdentifier(window)
            self.hasCustomTitle = self.titleOverride != nil
            self.title = self.titleOverride ?? resolvedTitle
            self.hasBell = controller?.bell ?? false
            self.activity = controller?.activity ?? .idle
            self.depth = depth
            self.hasNestedTabs = hasNestedTabs
            self.isCollapsed = isCollapsed
            self.nestedLineColors = nestedLineColors
        }
    }

    /// Observable model that holds the tab list and shared sidebar state.
    class TabModel: ObservableObject {
        @Published var tabs: [TabData] = []
        /// Persistent generated color index assigned to each window for the session.
        var tabColorIndexes: [ObjectIdentifier: Int] = [:]
        /// Index for the next generated tab color.
        var nextColorIndex: Int = 0

        var knownWindowCount: Int {
            max(tabs.count, tabColorIndexes.count)
        }

        func mergeState(from other: TabModel) {
            var usedIndexes = Set(tabColorIndexes.values)
            var nextIndex = max(
                nextColorIndex,
                other.nextColorIndex,
                (usedIndexes.max() ?? -1) + 1)

            for (id, index) in other.tabColorIndexes where tabColorIndexes[id] == nil {
                if !usedIndexes.contains(index) {
                    tabColorIndexes[id] = index
                    usedIndexes.insert(index)
                    nextIndex = max(nextIndex, index + 1)
                    continue
                }

                while usedIndexes.contains(nextIndex) {
                    nextIndex += 1
                }

                tabColorIndexes[id] = nextIndex
                usedIndexes.insert(nextIndex)
                nextIndex += 1
            }

            nextColorIndex = nextIndex
        }

        func colorIndex(for window: NSWindow) -> Int {
            let id = ObjectIdentifier(window)
            if let index = tabColorIndexes[id] {
                return index
            }

            let index = nextColorIndex
            tabColorIndexes[id] = index
            nextColorIndex += 1
            return index
        }
    }

    /// Get the title for a window
    private func resolveTitle(for window: NSWindow, controller: BaseTerminalController?) -> String {
        return controller?.titleOverride ?? window.title
    }

    private func shouldRefresh(for notification: Notification) -> Bool {
        guard let window = windowController?.window else { return true }
        guard let changedWindow = notification.object as? NSWindow else { return true }

        if changedWindow == window {
            return true
        }

        if let tabGroup = window.tabGroup {
            return tabGroup.windows.contains(changedWindow)
        }

        return false
    }

    // MARK: - Tab Row

    private struct TabReorderDropDelegate: DropDelegate {
        let target: TabData
        @Binding var draggedWindow: NSWindow?
        let reorder: (NSWindow, NSWindow) -> Void

        func validateDrop(info: DropInfo) -> Bool {
            draggedWindow != nil && info.hasItemsConforming(to: [.text])
        }

        func dropEntered(info: DropInfo) {
            guard let sourceWindow = draggedWindow else { return }
            guard sourceWindow !== target.window else { return }

            reorder(sourceWindow, target.window)
        }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            DropProposal(operation: .move)
        }

        func performDrop(info: DropInfo) -> Bool {
            draggedWindow = nil
            return true
        }
    }

    /// The status of a tab's programs, drawn as a white glyph on a solid
    /// colored disc so it reads against any tab color.
    struct ActivityIcon: View {
        let activity: TerminalActivity

        private var symbol: String {
            switch activity {
            case .idle: "circle"
            case .working: "arrow.triangle.2.circlepath.circle.fill"
            case .blocked: "hand.raised.circle.fill"
            case .done: "checkmark.circle.fill"
            case .error: "exclamationmark.circle.fill"
            }
        }

        private var tint: Color {
            switch activity {
            case .idle: .secondary
            case .working: Color(red: 0.0, green: 0.48, blue: 1.0)
            case .blocked: Color(red: 0.90, green: 0.38, blue: 0.0)
            case .done: Color(red: 0.10, green: 0.60, blue: 0.25)
            case .error: Color(red: 0.85, green: 0.10, blue: 0.15)
            }
        }

        private var label: String {
            switch activity {
            case .idle: ""
            case .working: "Working"
            case .blocked: "Waiting for you"
            case .done: "Finished"
            case .error: "Reported an error"
            }
        }

        private var glyph: some View {
            Image(systemName: symbol)
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, tint)
                .font(.system(size: 15, weight: .semibold))
        }

        var body: some View {
            Group {
                // Only the working glyph turns. It is a separate view so its
                // repeating animation ends with it, instead of carrying over
                // to the glyph that replaces it.
                if activity == .working {
                    Spinning { glyph }
                } else {
                    glyph
                }
            }
            .frame(width: 18, height: 18)
            .help(label)
            .accessibilityLabel(label)
        }

        /// Rotates its content for as long as it is on screen.
        private struct Spinning<Content: View>: View {
            @ViewBuilder let content: () -> Content

            @State private var isSpinning = false

            var body: some View {
                content()
                    .rotationEffect(.degrees(isSpinning ? 360 : 0))
                    .animation(
                        .linear(duration: 1.4).repeatForever(autoreverses: false),
                        value: isSpinning
                    )
                    .onAppear { isSpinning = true }
            }
        }
    }

    struct TabRow: View {
        let title: String
        let isSelected: Bool
        let keyEquivalent: String?
        let hasCustomTitle: Bool
        var showCustomTitleIndicator: Bool = true
        let color: Color?
        let selectedBorderColor: Color
        let hasBell: Bool
        var activity: TerminalActivity = .idle
        let bellOutlineColor: Color
        let bellOutlineWidth: CGFloat
        var hasNestedTabs: Bool = false
        var isCollapsed: Bool = false
        var onToggleCollapsed: () -> Void = {}
        var onNewNestedTab: () -> Void = {}
        let onSelect: () -> Void
        let onClose: () -> Void
        let onRename: () -> Void
        let onClearCustomTitle: () -> Void

        @State private var isHovering: Bool = false
        @State private var isHoveringClose: Bool = false

        private var backgroundFill: Color {
            if let c = color {
                return c.opacity(isSelected ? 0.55 : isHovering ? 0.40 : 0.28)
            }
            if isSelected { return Color.accentColor.opacity(0.2) }
            if isHovering { return Color.primary.opacity(0.05) }
            return Color.clear
        }

        private var borderColor: Color {
            guard isSelected else { return Color.clear }
            return selectedBorderColor
        }

        var body: some View {
            HStack(spacing: 6) {
                // Twisty that shows or hides the tabs nested under this one.
                if hasNestedTabs {
                    Button(action: onToggleCollapsed) {
                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.secondary)
                            .frame(width: 12)
                            .frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(isCollapsed ? "Show Nested Tabs" : "Hide Nested Tabs")
                    .accessibilityLabel(isCollapsed ? "Show Nested Tabs" : "Hide Nested Tabs")
                }

                // Activity reported by the tab's programs, such as a working
                // agent. It leads the row so it stays put when the close
                // button appears on hover.
                if activity != .idle {
                    ActivityIcon(activity: activity)
                }

                // Key equivalent badge
                if let keyEquiv = keyEquivalent {
                    Text("⌘\(keyEquiv)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(width: 28)
                }

                // Custom title indicator
                if hasCustomTitle && showCustomTitleIndicator {
                    Image(systemName: "pencil.circle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.accentColor.opacity(0.7))
                }

                // Tab title
                Text(title.isEmpty ? "Ghostty" : title)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundColor(isSelected ? .primary : .secondary)

                Spacer()

                // Close button (shown on hover)
                if isHovering {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.secondary)
                            .frame(width: 20)
                            .frame(maxHeight: .infinity)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(Color.primary.opacity(isHoveringClose ? 0.15 : 0))
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Close Tab")
                    .onHover { hovering in
                        isHoveringClose = hovering
                    }
                }
            }
            .frame(minHeight: 24)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(backgroundFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(borderColor, lineWidth: isSelected ? 2.5 : 0)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(hasBell ? bellOutlineColor : Color.clear, lineWidth: bellOutlineWidth)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                onSelect()
            }
            .simultaneousGesture(
                TapGesture(count: 2)
                    .onEnded {
                        onRename()
                    }
            )
            .onHover { hovering in
                isHovering = hovering
            }
            .contextMenu {
                Button("Rename Tab...") {
                    onRename()
                }
                if hasCustomTitle {
                    Button("Clear Custom Title") {
                        onClearCustomTitle()
                    }
                }
                Divider()
                Button("New Nested Tab") {
                    onNewNestedTab()
                }
                if hasNestedTabs {
                    Button(isCollapsed ? "Show Nested Tabs" : "Hide Nested Tabs") {
                        onToggleCollapsed()
                    }
                }
                Divider()
                Button("Close Tab") {
                    onClose()
                }
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Actions

    private func refreshTabs() {
        syncTabModel()

        guard let window = windowController?.window else {
            return
        }
        guard window.isVisible || window.tabGroup != nil else {
            return
        }

        // Get all tabbed windows and the selected one
        let windows: [NSWindow]
        let selectedWindow: NSWindow?

        if let tabGroup = window.tabGroup {
            windows = tabGroup.windows
            selectedWindow = tabGroup.selectedWindow
        } else {
            windows = [window]
            selectedWindow = window
        }

        // If the window list shrank but the "missing" windows are still alive, we're
        // in a transitional state. Skip this tick; the next refresh will have the full list.
        if !tabModel.tabs.isEmpty && windows.count < tabModel.tabs.count {
            let current = Set(windows)
            let hasLivingMissingWindow = tabModel.tabs.contains { tab in
                !current.contains(tab.window) && tab.window.isVisible
            }
            if hasLivingMissingWindow { return }
        }

        // The selected tab is always shown, so expand whatever it is nested
        // under. Tab navigation keybinds can select a tab that was hidden.
        if let selectedWindow {
            var ancestor = TerminalController.nestedTabParent(of: selectedWindow)
            var remaining = windows.count
            while let window = ancestor, remaining > 0 {
                (window.windowController as? TerminalController)?.nestedTabsCollapsed = false
                ancestor = TerminalController.nestedTabParent(of: window)
                remaining -= 1
            }
        }

        // Assign generated colors in tab order before building the rows, so
        // a nested tab can look up the color of the tab it is nested under.
        for win in windows {
            _ = tabModel.colorIndex(for: win)
        }

        // Build the tab data with current titles. Rows are listed with each
        // tab followed by the tabs nested under it, skipping the ones hidden
        // inside a collapsed tab.
        var newTabs: [TabData] = []
        var dataByWindow: [ObjectIdentifier: TabData] = [:]
        let parents = Set(windows.compactMap {
            TerminalController.nestedTabParent(of: $0).map(ObjectIdentifier.init)
        })
        for win in TerminalController.nestedTabOrder(of: windows) {
            let parent = TerminalController.nestedTabParent(of: win)
            let parentData = parent.flatMap { dataByWindow[ObjectIdentifier($0)] }

            // A nested tab whose parent has no row is hidden: the parent is
            // collapsed, or is itself hidden.
            if parent != nil, parentData == nil || parentData?.isCollapsed == true {
                continue
            }

            let controller = win.windowController as? BaseTerminalController
            let data = TabData(
                window: win,
                controller: controller,
                index: windows.firstIndex(of: win) ?? 0,
                isSelected: win == selectedWindow,
                resolvedTitle: resolveTitle(for: win, controller: controller),
                colorIndex: tabModel.colorIndex(for: win),
                depth: parentData.map { $0.depth + 1 } ?? 0,
                hasNestedTabs: parents.contains(ObjectIdentifier(win)),
                isCollapsed: (controller as? TerminalController)?.nestedTabsCollapsed ?? false,
                nestedLineColors: parentData.map { $0.nestedLineColors + [$0.color] } ?? []
            )
            dataByWindow[data.id] = data
            newTabs.append(data)
        }

        let changed = newTabs.count != tabModel.tabs.count ||
            zip(newTabs, tabModel.tabs).contains { new, old in
                new.id != old.id ||
                new.index != old.index ||
                new.depth != old.depth ||
                new.hasNestedTabs != old.hasNestedTabs ||
                new.isCollapsed != old.isCollapsed ||
                new.nestedLineColors != old.nestedLineColors ||
                new.isSelected != old.isSelected ||
                new.title != old.title ||
                new.hasCustomTitle != old.hasCustomTitle ||
                new.customTabColor != old.customTabColor ||
                new.colorIndex != old.colorIndex ||
                new.hasBell != old.hasBell ||
                new.activity != old.activity
            }

        if changed {
            tabModel.tabs = newTabs
        }
    }

    private func syncTabModel() {
        guard let sharedModel = (windowController as? TerminalController)?
                .syncVerticalTabModelWithTabGroup(),
              sharedModel !== tabModel
        else { return }

        sharedModel.mergeState(from: tabModel)
        tabModel.mergeState(from: sharedModel)
    }

    private func selectTab(_ window: NSWindow) {
        window.makeKeyAndOrderFront(nil)
        refreshTabs()
    }

    private func reorderTab(_ sourceWindow: NSWindow, around targetWindow: NSWindow) {
        guard sourceWindow !== targetWindow else { return }
        guard let tabGroup = sourceWindow.tabGroup ?? targetWindow.tabGroup else { return }

        // A tab can't be moved in among the tabs nested under itself.
        guard !TerminalController.isNestedTab(targetWindow, under: sourceWindow) else { return }

        let windows = tabGroup.windows
        guard let sourceIndex = windows.firstIndex(of: sourceWindow),
              let targetIndex = windows.firstIndex(of: targetWindow),
              sourceIndex != targetIndex else { return }

        let selectedWindow = tabGroup.selectedWindow
        let ordering: NSWindow.OrderingMode = targetIndex < sourceIndex ? .below : .above

        // The dragged tab joins the level of the tab it is dropped on, which
        // is how a tab is moved into or out of a nested group.
        let newParent = TerminalController.nestedTabParent(of: targetWindow)

        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0

        tabGroup.removeWindow(sourceWindow)
        targetWindow.addTabbedWindowSafely(sourceWindow, ordered: ordering)
        (sourceWindow.windowController as? TerminalController)?.nestedTabParentWindow = newParent
        restoreNestedTabOrder(in: tabGroup)
        (selectedWindow ?? sourceWindow).makeKey()

        NSAnimationContext.endGrouping()

        refreshTabs()
        windowController?.postVerticalTabsDidChange()
    }

    /// Reorder the native tabs so each tab is followed by the tabs nested
    /// under it. The sidebar always lists tabs that way, and keeping the
    /// native order the same keeps tab navigation and the `⌘1`-style
    /// shortcuts in step with what the sidebar shows.
    private func restoreNestedTabOrder(in tabGroup: NSWindowTabGroup) {
        let desired = TerminalController.nestedTabOrder(of: tabGroup.windows)
        guard desired.count > 1 else { return }

        for (previous, window) in zip(desired, desired.dropFirst()) {
            let windows = tabGroup.windows
            guard let previousIndex = windows.firstIndex(of: previous),
                  let index = windows.firstIndex(of: window),
                  index != previousIndex + 1 else { continue }

            tabGroup.removeWindow(window)
            previous.addTabbedWindowSafely(window, ordered: .above)
        }
    }

    private func toggleCollapsed(_ window: NSWindow) {
        guard let controller = window.windowController as? TerminalController else { return }
        controller.nestedTabsCollapsed.toggle()

        // The selected tab is always shown, so when it is about to be hidden
        // the selection moves to the tab being collapsed.
        if controller.nestedTabsCollapsed,
           let selected = window.tabGroup?.selectedWindow,
           TerminalController.isNestedTab(selected, under: window) {
            window.makeKeyAndOrderFront(nil)
        }

        refreshTabs()
        windowController?.postVerticalTabsDidChange()
    }

    private func createNestedTab(under window: NSWindow) {
        guard let controller = window.windowController as? BaseTerminalController,
              let surface = controller.focusedSurface?.surface else { return }
        controller.ghostty.newNestedTab(surface: surface)

        // Refresh after a short delay
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            refreshTabs()
        }
    }

    private func closeTab(_ window: NSWindow) {
        // If this is the only tab, close the window
        if tabModel.tabs.count <= 1 {
            window.close()
            return
        }

        // Otherwise just close this tab
        window.close()

        // Refresh after a short delay
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            refreshTabs()
        }
    }

    private func createNewTab() {
        guard let surface = windowController?.focusedSurface?.surface else { return }
        windowController?.ghostty.newTab(surface: surface)

        // Refresh after a short delay
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            refreshTabs()
        }
    }

}

// MARK: - Preview

#if DEBUG
struct VerticalTabSidebar_Previews: PreviewProvider {
    static var previews: some View {
        VerticalTabSidebar(
            tabColorEnabled: true,
            selectedBorderColor: Color(red: Double(0x39) / 255, green: 1, blue: Double(0x14) / 255),
            windowController: nil
        )
            .frame(height: 400)
    }
}
#endif
