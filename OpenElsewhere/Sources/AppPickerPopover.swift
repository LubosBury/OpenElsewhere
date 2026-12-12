import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The "from [app]" chip in a rule sentence. Looks identical to `OEChipMenu`,
/// but opens a searchable popover instead of a long native `Menu`.
struct AppChip: View {
    let title: String
    let selectedBundleID: String?
    let apps: [AppInfo]
    let takenBundleIDs: Set<String>
    @Binding var isPresented: Bool
    var onSelectAnyApp: () -> Void
    var onSelectApp: (String) -> Void
    var onChooseOtherApp: () -> Void

    @State private var runningBundleIDs: Set<String> = []
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = OETheme.resolve(scheme)

        let isAnyApp = selectedBundleID == nil

        Button {
            if !isPresented {
                runningBundleIDs = AppPickerPopover.currentRunningBundleIDs()
            }
            isPresented.toggle()
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(isAnyApp ? OEFont.sentence : OEFont.sentenceValue)
                    .foregroundStyle(isAnyApp ? t.textSecondary : t.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 130, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
                OEChipChevron(color: t.textTertiary)
            }
            .padding(.leading, OE.Pad.chipLeading)
            .padding(.trailing, OE.Pad.chipTrailing)
            .padding(.vertical, OE.Pad.chipY)
            .frame(minHeight: OE.Size.chipHeight)
            .oeSurface(t.surfaceControl, border: t.borderHairline, radius: OE.Radius.control)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            AppPickerPopover(
                apps: apps,
                runningBundleIDs: runningBundleIDs,
                hasRuleBundleIDs: takenBundleIDs,
                selectedBundleID: selectedBundleID,
                showsSelectionCheckmark: true,
                onSelectAnyApp: onSelectAnyApp,
                onSelectApp: onSelectApp,
                onChooseOtherApp: onChooseOtherApp
            )
        }
        .accessibilityLabel("Source app: \(title)")
    }

    @MainActor
    static func chooseAppBundle(completion: @escaping (AppInfo) -> Void) {
        AppPickerPopover.chooseAppBundle(completion: completion)
    }
}

/// Searchable popover for picking a rule's source app.
///
/// Layout from top to bottom:
/// 1. Search field (focused on open; typing always goes here).
/// 2. Scrollable list: "Any app", then Running / All apps sections while
///    browsing, or a single flat ranked list while searching.
/// 3. Pinned "Choose another app…" footer row.
///
/// Keyboard: ↑/↓ move the highlight across every row, Return confirms the
/// highlighted row, and Esc closes the popover.
struct AppPickerPopover: View {
    let apps: [AppInfo]
    let runningBundleIDs: Set<String>
    let hasRuleBundleIDs: Set<String>
    let selectedBundleID: String?
    let showsSelectionCheckmark: Bool
    var onSelectAnyApp: () -> Void
    var onSelectApp: (String) -> Void
    var onChooseOtherApp: () -> Void

    @State private var query: String
    @State private var highlighted: AppPickerEntry?
    @State private var searchFocused = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    init(
        apps: [AppInfo],
        runningBundleIDs: Set<String>,
        hasRuleBundleIDs: Set<String>,
        selectedBundleID: String? = nil,
        showsSelectionCheckmark: Bool = false,
        initialQuery: String = "",
        onSelectAnyApp: @escaping () -> Void,
        onSelectApp: @escaping (String) -> Void,
        onChooseOtherApp: @escaping () -> Void
    ) {
        self.apps = apps
        self.runningBundleIDs = runningBundleIDs
        self.hasRuleBundleIDs = hasRuleBundleIDs
        self.selectedBundleID = selectedBundleID
        self.showsSelectionCheckmark = showsSelectionCheckmark
        self.onSelectAnyApp = onSelectAnyApp
        self.onSelectApp = onSelectApp
        self.onChooseOtherApp = onChooseOtherApp

        let initialRows = AppPickerModel.rows(
            apps: apps,
            running: runningBundleIDs,
            query: initialQuery,
            hasRule: hasRuleBundleIDs
        )
        let searching = !initialQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        _query = State(initialValue: initialQuery)
        _highlighted = State(initialValue: AppPickerModel.initialHighlight(
            rows: initialRows,
            isSearching: searching,
            selectedBundleID: selectedBundleID
        ))
    }

    private var t: OETheme { OETheme.resolve(scheme) }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool { !trimmedQuery.isEmpty }

    private var rows: [AppPickerRow] {
        AppPickerModel.rows(
            apps: apps,
            running: runningBundleIDs,
            query: query,
            hasRule: hasRuleBundleIDs
        )
    }

    private var runningRows: [AppPickerRow] {
        rows.filter { $0.section == .running }
    }

    private var allRows: [AppPickerRow] {
        rows.filter { $0.section == .all }
    }

    private var navigableEntries: [AppPickerEntry] {
        AppPickerModel.navigableEntries(rows: rows, isSearching: isSearching)
    }

    var body: some View {
        VStack(spacing: 0) {
            searchHeader
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 8)

            OEHairline(theme: t)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if isSearching {
                            if rows.isEmpty {
                                emptySearchState
                            } else {
                                ForEach(rows) { row in
                                    appRowView(row)
                                        .id(AppPickerEntry.app(row.app.bundleID))
                                }
                            }
                        } else {
                            anyAppRow
                                .id(AppPickerEntry.anyApp)

                            if !runningRows.isEmpty {
                                sectionHeader("Running")
                                ForEach(runningRows) { row in
                                    appRowView(row)
                                        .id(AppPickerEntry.app(row.app.bundleID))
                                }
                            }

                            if !allRows.isEmpty {
                                sectionHeader("All apps")
                                ForEach(allRows) { row in
                                    appRowView(row)
                                        .id(AppPickerEntry.app(row.app.bundleID))
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
                .onChange(of: highlighted) { _, newTarget in
                    guard let newTarget, newTarget != .chooseOther else { return }
                    proxy.scrollTo(newTarget)
                }
            }

            OEHairline(theme: t)

            chooseOtherRow
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
        }
        .frame(width: 300, height: 380)
        .onChange(of: query) { _, _ in
            highlighted = AppPickerModel.initialHighlight(
                rows: rows,
                isSearching: isSearching,
                selectedBundleID: selectedBundleID
            )
        }
        .onKeyPress(.upArrow) {
            moveHighlight(step: -1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            moveHighlight(step: 1)
            return .handled
        }
        .onKeyPress(.return) {
            confirmHighlighted()
            return .handled
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
    }

    // MARK: - Search header

    private var searchHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(t.textTertiary)
                .accessibilityHidden(true)

            AppPickerSearchField(
                text: $query,
                placeholder: "Search apps",
                textColor: NSColor(t.textPrimary),
                placeholderColor: NSColor(t.textTertiary),
                onFocusChange: { searchFocused = $0 },
                onMoveUp: { moveHighlight(step: -1) },
                onMoveDown: { moveHighlight(step: 1) },
                onSubmit: { confirmHighlighted() },
                onCancel: { dismiss() }
            )
            .frame(height: 18)

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(t.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .oeSurface(t.surfaceControl,
                   border: searchFocused ? t.accentLine : t.borderHairline,
                   radius: OE.Radius.control)
    }

    // MARK: - List rows

    private func sectionHeader(_ title: String) -> some View {
        OEEyebrow(text: title, theme: t)
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 3)
    }

    private var anyAppRow: some View {
        let isHighlighted = highlighted == .anyApp
        let isSelected = showsSelectionCheckmark && selectedBundleID == nil
        return Button {
            select(.anyApp)
        } label: {
            HStack(spacing: 9) {
                OEGlobeTile(size: 18)
                Text("Any app")
                    .font(OEFont.menuRow)
                    .foregroundStyle(t.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(t.accent)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(rowBackground(isHighlighted: isHighlighted))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { highlighted = .anyApp }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Any app")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }

    private func appRowView(_ row: AppPickerRow) -> some View {
        let entry = AppPickerEntry.app(row.app.bundleID)
        let isHighlighted = highlighted == entry
        let isSelected = showsSelectionCheckmark && selectedBundleID == row.app.bundleID

        return Button {
            select(entry)
        } label: {
            HStack(spacing: 9) {
                appIconView(row.app.icon)

                Text(row.app.name)
                    .font(OEFont.menuRow)
                    .foregroundStyle(t.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                if row.hasRule {
                    Text("has rules")
                        .font(OEFont.hint)
                        .foregroundStyle(t.textTertiary)
                        .fixedSize()
                } else if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(t.accent)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(rowBackground(isHighlighted: isHighlighted))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { highlighted = entry }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.hasRule ? "\(row.app.name), has rules" : row.app.name)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }

    @ViewBuilder
    private func appIconView(_ icon: NSImage?) -> some View {
        if let icon {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "app")
                .font(.system(size: 14))
                .foregroundStyle(t.textTertiary)
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)
        }
    }

    private var emptySearchState: some View {
        VStack(spacing: 6) {
            Text("No apps match ‘\(trimmedQuery)’")
                .font(OEFont.rowSubtitle)
                .foregroundStyle(t.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, 16)
    }

    private var chooseOtherRow: some View {
        let isHighlighted = highlighted == .chooseOther
        return Button {
            select(.chooseOther)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "folder")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(t.textSecondary)
                    .frame(width: 18, height: 18)
                Text("Choose another app…")
                    .font(OEFont.menuRow)
                    .foregroundStyle(t.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 6)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(rowBackground(isHighlighted: isHighlighted))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { highlighted = .chooseOther }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Choose another app")
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private func rowBackground(isHighlighted: Bool) -> some View {
        if isHighlighted {
            RoundedRectangle(cornerRadius: OE.Radius.menuRow, style: .continuous)
                .fill(t.accentSoft)
        } else {
            Color.clear
        }
    }

    // MARK: - Actions & keyboard

    private func moveHighlight(step: Int) {
        highlighted = AppPickerModel.movedHighlight(
            from: highlighted,
            step: step,
            in: navigableEntries
        )
    }

    private func confirmHighlighted() {
        guard let target = highlighted else { return }
        select(target)
    }

    private func select(_ entry: AppPickerEntry) {
        dismiss()
        switch entry {
        case .anyApp:
            onSelectAnyApp()
        case .app(let bundleID):
            onSelectApp(bundleID)
        case .chooseOther:
            // Wait one run-loop turn so the popover finishes closing before
            // the Open Panel sheet attaches to the Settings window.
            DispatchQueue.main.async {
                onChooseOtherApp()
            }
        }
    }

    static func currentRunningBundleIDs() -> Set<String> {
        Set(
            NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular }
                .compactMap(\.bundleIdentifier)
        )
    }

    /// Presents an `NSOpenPanel` limited to `.app` bundles starting in
    /// `/Applications`, returning the chosen app's info when it carries a valid
    /// bundle identifier.
    @MainActor
    static func chooseAppBundle(completion: @escaping (AppInfo) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "Choose an application"
        panel.prompt = "Choose"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false

        let handleResponse: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK,
                  let url = panel.url,
                  let bundle = Bundle(url: url),
                  let bundleID = bundle.bundleIdentifier
            else { return }

            let info = AppInfo(
                bundleID: bundleID,
                name: AppInfo.displayName(at: url),
                icon: NSWorkspace.shared.icon(forFile: url.path)
            )
            completion(info)
        }

        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: handleResponse)
        } else {
            panel.begin(completionHandler: handleResponse)
        }
    }
}

// MARK: - AppKit search field

/// Borderless `NSTextField` tailored for `AppPickerPopover`: claims keyboard
/// focus as soon as the popover mounts, forwards ↑/↓/Return/Esc without letting
/// the field editor jump the text caret, and keeps typing routed to search.
private struct AppPickerSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let textColor: NSColor
    let placeholderColor: NSColor
    var onFocusChange: (Bool) -> Void
    var onMoveUp: () -> Void
    var onMoveDown: () -> Void
    var onSubmit: () -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> AutoFocusTextField {
        let field = AutoFocusTextField()
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 12.5)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.lineBreakMode = .byTruncatingTail
        field.setAccessibilityLabel(placeholder)
        field.stringValue = text
        applyStyling(to: field)
        return field
    }

    func updateNSView(_ nsView: AutoFocusTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        applyStyling(to: nsView)
    }

    private func applyStyling(to field: NSTextField) {
        field.textColor = textColor
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: placeholderColor,
                .font: NSFont.systemFont(ofSize: 12.5)
            ]
        )
    }

    final class AutoFocusTextField: NSTextField {
        private var didRequestInitialFocus = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard !didRequestInitialFocus, window != nil else { return }
            didRequestInitialFocus = true
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AppPickerSearchField

        init(parent: AppPickerSearchField) {
            self.parent = parent
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            parent.onFocusChange(true)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            parent.onFocusChange(false)
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)):
                parent.onMoveUp()
                return true
            case #selector(NSResponder.moveDown(_:)):
                parent.onMoveDown()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
                return true
            default:
                return false
            }
        }
    }
}
