import SwiftUI

/// The "to [sites]" chip in a rule sentence. Looks like `OEChipMenu`'s label,
/// but opens a popover editor instead of a menu, because sites are typed, not
/// picked.
///
/// Empty reads as a faded, dashed "any site"; one site shows the host; more
/// show the first host and a "+N" pill.
struct SiteChip: View {
    @Binding var sites: [String]
    @Binding var isPresented: Bool

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = OETheme.resolve(scheme)
        let shape = RoundedRectangle(cornerRadius: OE.Radius.control, style: .continuous)

        Button {
            isPresented.toggle()
        } label: {
            HStack(spacing: 6) {
                if let first = sites.first {
                    Text(first)
                        .font(OEFont.sentenceValue)
                        .foregroundStyle(t.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 150, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                    if sites.count > 1 {
                        Text("+\(sites.count - 1)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(t.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(t.accentSoft))
                            .fixedSize()
                    }
                } else {
                    Text("any site")
                        .font(OEFont.sentence)
                        .foregroundStyle(t.textTertiary)
                        .fixedSize()
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(t.textTertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(shape.fill(sites.isEmpty ? .clear : t.surfaceControl))
            .overlay(
                shape.strokeBorder(sites.isEmpty ? t.textTertiary.opacity(0.6) : t.borderHairline,
                                   style: StrokeStyle(lineWidth: sites.isEmpty ? 0.75 : OE.hairline,
                                                      dash: sites.isEmpty ? [3, 2] : []))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            SiteListPopover(sites: $sites)
        }
        .accessibilityLabel(sites.isEmpty ? "Sites: any site" : "Sites: \(sites.joined(separator: ", "))")
    }
}

/// Edits a rule's site list: remove with ✕, add by typing and pressing
/// Return. Input is normalized (`SiteHost.normalize`), so a pasted URL is
/// stored as its bare host.
struct SiteListPopover: View {
    @Binding var sites: [String]

    @State private var draft = ""
    @State private var error: String?
    /// The field text the error was raised for, so committing a partly-bad
    /// list (which rewrites the field) doesn't immediately clear its own error.
    @State private var errorDraft: String?
    @FocusState private var fieldFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = OETheme.resolve(scheme)

        VStack(alignment: .leading, spacing: 8) {
            OEEyebrow(text: "Sites", theme: t)

            if !sites.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(sites.enumerated()), id: \.element) { index, host in
                        if index > 0 { OEHairline(theme: t) }
                        HStack(spacing: 8) {
                            Text(host)
                                .font(OEFont.code)
                                .foregroundStyle(t.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Button {
                                sites.removeAll { $0 == host }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .semibold))
                            }
                            .buttonStyle(OETextButtonStyle(color: t.textTertiary, hoverColor: t.danger))
                            .accessibilityLabel("Remove \(host)")
                        }
                        .padding(.vertical, 3)
                    }
                }
            }

            TextField("Add a site", text: $draft)
                .textFieldStyle(.plain)
                .font(OEFont.code)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .oeSurface(t.surfaceControl,
                           border: error != nil ? t.danger : (fieldFocused ? t.accentLine : t.borderHairline),
                           radius: OE.Radius.control)
                .focused($fieldFocused)
                .onSubmit { commitDraft() }
                // Escape means cancel: drop the half-typed text before the
                // popover closes, so closing doesn't add it.
                .onExitCommand {
                    draft = ""
                    dismiss()
                }
                .onChange(of: draft) { _, newValue in
                    if newValue != errorDraft { error = nil }
                }

            if let error {
                Text(error)
                    .font(OEFont.hint)
                    .foregroundStyle(t.danger)
            }

            Text("Also matches anything under each site.")
                .font(OEFont.hint)
                .foregroundStyle(t.textTertiary)
        }
        .padding(12)
        .frame(width: 280)
        .onAppear { fieldFocused = true }
        // Typing a site and clicking away reads as "add it", so keep a valid
        // draft rather than dropping it with the popover. (Escape clears the
        // draft first — see `onExitCommand`.)
        .onDisappear { if !draft.isEmpty { commitDraft(showingError: false) } }
    }

    /// Adds every site in the draft — one, or a pasted list separated by
    /// commas, semicolons or line breaks. Anything that isn't a site stays in
    /// the field with an error. Returns whether anything was added.
    @discardableResult
    private func commitDraft(showingError: Bool = true) -> Bool {
        let (hosts, rejected) = SiteHost.normalizeList(draft)
        for host in hosts where !sites.contains(host) { sites.append(host) }
        draft = rejected.joined(separator: ", ")
        if !rejected.isEmpty, showingError {
            error = "Enter a site like drive.google.com"
            errorDraft = draft
        }
        return !hosts.isEmpty
    }
}

/// Stand-in icon for "Any app" rules: a globe in an accent tile, sized to sit
/// where an app icon would.
struct OEGlobeTile: View {
    var size: CGFloat = 18

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = OETheme.resolve(scheme)
        Image(systemName: "globe")
            .font(.system(size: size * 0.6, weight: .medium))
            .foregroundStyle(t.accent)
            .frame(width: size, height: size)
            .oeSurface(t.accentSoft, border: t.accentLine, radius: size * 0.28)
            .accessibilityHidden(true)
    }
}
