import AppKit
import SwiftUI

/// The Settings window: identity and the master switch in a fixed header,
/// three tabs below it, and — above whichever tab is showing — at most **one**
/// setup prompt.
///
/// The previous layout could stack a header card, three setup banners, a
/// picker card and the rules card in one scrolling column. Nothing about
/// routing changed here; the same state drives a smaller surface.
struct SettingsView: View {
    @EnvironmentObject var routingEngine: RoutingEngine
    @EnvironmentObject var updater: Updater
    @ObservedObject private var route = SettingsRoute.shared

    @SceneStorage("settingsTab") private var selectedTab: SettingsTab = .rules

    @State private var browsers: [AppInfo] = []
    @State private var allApps: [AppInfo] = []
    @State private var destinations: [Destination] = []
    @State private var isHandlingLinks = false
    @State private var isSafariInstalled = SafariAccessibility.isSafariInstalled
    @State private var isSafariRunning = SafariAccessibility.isSafariRunning
    @State private var hasCachedSafariProfiles = !SafariAccessibility.cachedProfiles().isEmpty
    @State private var accessibilityTrusted = SafariAccessibility.isTrusted
    @State private var launchAtLogin = false
    /// The rule whose site popover is open, if any. Lifted here so adding a
    /// rule or picking "Any app" can open it for the user.
    @State private var editingSitesRuleID: UUID?
    /// The rule whose app picker popover is open, if any.
    @State private var editingAppRuleID: UUID?

    /// Set by `BrowserLauncher` when macOS returns `errAEEventNotPermitted`
    /// from an AppleScript event, so the prompt appears without a reopen.
    @AppStorage(BrowserLauncher.automationDeniedDefaultsKey) private var automationPermissionDenied = false
    /// Remembers dismissal of the optional Safari Accessibility setup strip.
    @AppStorage(SetupTask.accessibilityDismissedDefaultsKey) private var accessibilityPromptDismissed = false

    @Environment(\.colorScheme) private var scheme
    private var t: OETheme { OETheme.resolve(scheme) }

    private var usesSafariProfiles: Bool {
        let defaultTargetsSafariProfile =
            routingEngine.defaultBrowserBundleID == SafariAccessibility.safariBundleID
            && !(routingEngine.defaultProfileDirectoryName ?? "").isEmpty
        if defaultTargetsSafariProfile { return true }
        return routingEngine.rules.contains {
            $0.targetBrowserBundleID == SafariAccessibility.safariBundleID
                && !($0.profileDirectoryName ?? "").isEmpty
        }
    }

    private var conditions: SetupConditions {
        SetupConditions(isHandlingLinks: isHandlingLinks,
                        automationPermissionDenied: automationPermissionDenied,
                        isSafariInstalled: isSafariInstalled,
                        usesSafariProfiles: usesSafariProfiles,
                        hasCachedSafariProfiles: hasCachedSafariProfiles,
                        accessibilityTrusted: accessibilityTrusted,
                        accessibilityPromptDismissed: accessibilityPromptDismissed,
                        hasRules: !routingEngine.rules.isEmpty)
    }

    private var setupQueue: [SetupTask] { SetupTask.settingsQueue(conditions) }

    private var fallbackLabel: String {
        DestinationList.label(browserBundleID: routingEngine.defaultBrowserBundleID,
                              profileDirectoryName: routingEngine.defaultProfileDirectoryName)
    }

    var body: some View {
        ZStack {
            OEBackground(theme: t)

            VStack(spacing: 0) {
                header
                    .padding(.horizontal, OE.Pad.window)
                    .padding(.top, 18)
                    .padding(.bottom, 16)

                tabBar
                    .padding(.horizontal, OE.Pad.window)
                    .padding(.bottom, 12)

                OEHairline(theme: t)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let task = setupQueue.first {
                            setupStrip(task)
                                .id(task.id)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }

                        switch selectedTab {
                        case .general: generalTab
                        case .rules: rulesTab
                        case .about: aboutTab
                        }
                    }
                    .padding(OE.Pad.window)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: OE.Size.contentMinHeight, alignment: .top)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .tint(t.accent)
        .frame(minWidth: OE.Size.settingsMinWidth, minHeight: 500)
        .animation(OE.spring, value: setupQueue.first)
        .onAppear {
            loadData()
            consumePendingRoute()
        }
        .onChange(of: route.wantsNewRule) { _, _ in consumePendingRoute() }
        // The user leaves the app to change the default browser or grant
        // permissions, so returning to the window is exactly when every
        // condition should re-evaluate.
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in
            // Hop to the next main-actor turn before touching @State:
            // `didBecomeActive` fires during launch, which can land inside a
            // SwiftUI view update.
            Task { @MainActor in
                checkIfDefault()
                refreshSafariState()
                refreshDestinations()
                launchAtLogin = LaunchAtLogin.isEnabled
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 14) {
            OEAppIconView(size: 30, tint: t.accent)
                .oeGlow(t.accent.opacity(0.5), css: 20, scale: t.glowScale)
                .frame(width: 44, height: 44)
                .background(
                    RoundedRectangle(cornerRadius: OE.Radius.tile, style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: OE.Radius.tile, style: .continuous)
                        .strokeBorder(t.accentLine, lineWidth: OE.hairline)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text("OpenElsewhere")
                    .font(OEFont.appName)
                    .foregroundStyle(t.textPrimary)
                Text("Send links from any app to the right browser")
                    .font(OEFont.appSubtitle)
                    .foregroundStyle(t.textSecondary)
            }

            Spacer(minLength: 12)

            Toggle(isOn: $routingEngine.isEnabled) {
                Text(routingEngine.isEnabled ? "Routing" : "Paused")
                    .font(OEFont.switchLabel)
                    .tracking(OEFont.labelTracking(10))
                    .textCase(.uppercase)
                    .foregroundStyle(routingEngine.isEnabled ? t.accent : t.textTertiary)
            }
            .toggleStyle(OESwitchStyle())
            .accessibilityLabel("Route links through OpenElsewhere")
        }
    }

    // MARK: - Tab bar

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(SettingsTab.allCases) { tab in
                let active = tab == selectedTab
                Button {
                    selectedTab = tab
                } label: {
                    Text(tab.title)
                        .font(OEFont.tab)
                        .tracking(OEFont.labelTracking(11))
                        .textCase(.uppercase)
                        .foregroundStyle(active ? t.textPrimary : t.textTertiary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: OE.Radius.chip, style: .continuous)
                                .fill(active ? t.surfaceCardRaised : .clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? [.isSelected] : [])
            }
            Spacer()
        }
    }

    // MARK: - Setup strip

    /// Exactly one prompt, highest priority first. The hint under the CTA
    /// tells the user how much is left so a queue of three does not feel
    /// endless when only one is visible.
    private func setupStrip(_ task: SetupTask) -> some View {
        SetupStripView(
            task: task,
            usesSafariProfiles: usesSafariProfiles,
            remainingCount: max(setupQueue.count - 1, 0),
            onResolve: { resolve(task) },
            onDismiss: {
                withAnimation(OE.spring) {
                    accessibilityPromptDismissed = true
                }
            }
        )
    }

    private func resolve(_ task: SetupTask) {
        switch task {
        case .defaultBrowser: setAsDefaultBrowser()
        case .automation:
            // Clearing the flag lets the strip advance now; the next blocked
            // AppleScript event sets it again if permission is still missing.
            automationPermissionDenied = false
            SystemSettings.openAutomation()
        case .accessibility:
            SystemSettings.openAccessibility()
        case .firstRule:
            selectedTab = .rules
            withAnimation(OE.spring) { addEmptyRule() }
        }
    }

    // MARK: - General tab

    private var defaultDestinationWarning: String? {
        destinationIssue(browserBundleID: routingEngine.defaultBrowserBundleID,
                         profileDirectoryName: routingEngine.defaultProfileDirectoryName)?.warningMessage
    }

    private var generalTab: some View {
        let defaultWarning = defaultDestinationWarning

        return VStack(alignment: .leading, spacing: 10) {
            OEEyebrow(text: "Fallback", theme: t)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    rowText("Default browser",
                            "Used when no rule matches.")
                    Spacer(minLength: 8)
                    destinationMenu(
                        browserBundleID: routingEngine.defaultBrowserBundleID,
                        profileDirectoryName: routingEngine.defaultProfileDirectoryName
                    ) { destination in
                        routingEngine.defaultBrowserBundleID = destination.browserBundleID
                        routingEngine.defaultProfileDirectoryName = destination.profileDirectoryName
                    }
                }

                if let defaultWarning {
                    Text(defaultWarning)
                        .font(OEFont.hint)
                        .foregroundStyle(t.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, OE.Pad.rowX)
            .padding(.vertical, OE.Pad.rowY)
            .oeSurface(defaultWarning == nil ? t.surfaceInset : t.warnSoft,
                       border: defaultWarning == nil ? t.borderInset : t.warnLine,
                       radius: OE.Radius.row)

            HStack(spacing: 12) {
                rowText("Launch at login", "Keep routing after a restart.")
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(
                    get: { launchAtLogin },
                    set: { launchAtLogin = LaunchAtLogin.set($0) }
                ))
                .toggleStyle(OESwitchStyle(glows: false, labelGap: 0))
                .labelsHidden()
                .accessibilityLabel("Launch at login")
            }
            .oeInsetRow(t)
        }
    }

    // MARK: - Rules tab

    private var rulesTab: some View {
        VStack(alignment: .leading, spacing: OE.Pad.ruleRowGap) {
            HStack(spacing: 12) {
                OEEyebrow(text: "Routing rules", theme: t)
                Spacer()
                Button("+ Add rule") {
                    withAnimation(OE.spring) { addEmptyRule() }
                }
                .buttonStyle(OESoftButtonStyle())
            }

            if routingEngine.showsUnreadableSiteRulesNotice {
                unreadableSiteRulesNotice
            }

            if let defaultWarning = defaultDestinationWarning {
                invalidDefaultBrowserNotice(defaultWarning)
            }

            if routingEngine.rules.isEmpty {
                emptyState
            } else {
                // Rules stay in the order they were made — re-sorting by
                // precedence would make a row jump away mid-edit — so the
                // order they are checked in is stated instead.
                Text("Checked most specific first: app + site, then site, then app.")
                    .font(OEFont.rowSubtitle)
                    .foregroundStyle(t.textTertiary)
                    .padding(.bottom, 4)

                ForEach($routingEngine.rules) { $rule in
                    ruleRow($rule)
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.95).combined(with: .opacity),
                            removal: .scale(scale: 0.9).combined(with: .opacity)
                        ))
                }
            }
        }
    }

    /// A rule reads as a sentence — "Links from [app] to [sites] open in
    /// [destination]" — where either the app or the sites may be left open
    /// ("Any app", "any site"). The destination menu folds browser and
    /// profile into one choice.
    private func ruleRow(_ rule: Binding<RoutingRule>) -> some View {
        let current = rule.wrappedValue
        let warning = ruleWarning(current)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                // The sentence wraps as whole clauses — "open in [destination]"
                // drops to a second line when it doesn't fit — instead of
                // squeezing its words into vertical stacks at narrow widths.
                OEFlowLayout(spacing: OE.Pad.ruleClauseGap, lineSpacing: 8) {
                    HStack(spacing: OE.Pad.ruleClauseGap) {
                        ruleIcon(current)
                        sentenceText("Links from")
                        appPicker(rule)
                    }
                    HStack(spacing: OE.Pad.ruleClauseGap) {
                        sentenceText("to")
                        // Keyed by id, not position: the popover can commit a typed
                        // site as it closes, possibly after this rule was deleted.
                        SiteChip(sites: Binding(
                                    get: { routingEngine.rules.siteHosts(ofRule: current.id) },
                                    set: { routingEngine.rules.setSiteHosts($0, ofRule: current.id) }
                                 ),
                                 isPresented: Binding(
                                    get: { editingSitesRuleID == current.id },
                                    // Only close if this row still owns the popover: a
                                    // late close from the previous row mustn't
                                    // cancel the one that just opened.
                                    set: { isOpen in
                                        if isOpen {
                                            editingSitesRuleID = current.id
                                        } else if editingSitesRuleID == current.id {
                                            editingSitesRuleID = nil
                                        }
                                    }
                                 ))
                    }
                    HStack(spacing: OE.Pad.ruleClauseGap) {
                        sentenceText("open in")
                        destinationMenu(browserBundleID: current.targetBrowserBundleID,
                                        profileDirectoryName: current.profileDirectoryName) { destination in
                            rule.wrappedValue.targetBrowserBundleID = destination.browserBundleID
                            rule.wrappedValue.profileDirectoryName = destination.profileDirectoryName
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    withAnimation(OE.springTight) {
                        routingEngine.removeRule(id: current.id)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .regular))
                        .frame(width: 24, height: OE.Size.chipHeight)
                }
                .buttonStyle(OETextButtonStyle(color: t.textTertiary,
                                               hoverColor: t.danger,
                                               horizontalPadding: 0,
                                               verticalPadding: 0))
                .accessibilityLabel("Delete rule")
            }

            if let warning {
                Text(warning)
                    .font(OEFont.hint)
                    .foregroundStyle(t.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, OE.Pad.ruleRowX)
        .padding(.vertical, OE.Pad.ruleRowY)
        .oeSurface(warning == nil ? t.surfaceInset : t.warnSoft,
                   border: warning == nil ? t.borderInset : t.warnLine,
                   radius: OE.Radius.row)
    }

    private func sentenceText(_ text: String) -> some View {
        Text(text)
            .font(OEFont.sentence)
            .foregroundStyle(t.textSecondary)
            .fixedSize()
    }

    private func appPicker(_ rule: Binding<RoutingRule>) -> some View {
        let current = rule.wrappedValue
        let title = current.sourceAppBundleID.map(appDisplayName(for:)) ?? "Any app"
        return AppChip(
            title: title,
            selectedBundleID: current.sourceAppBundleID,
            apps: allApps,
            takenBundleIDs: takenAppBundleIDs(for: current),
            isPresented: Binding(
                get: { editingAppRuleID == current.id },
                set: { isOpen in
                    if isOpen {
                        editingAppRuleID = current.id
                    } else if editingAppRuleID == current.id {
                        editingAppRuleID = nil
                    }
                }
            ),
            onSelectAnyApp: {
                if let index = routingEngine.rules.firstIndex(where: { $0.id == current.id }) {
                    routingEngine.rules[index].sourceAppBundleID = nil
                    if routingEngine.rules[index].siteHosts.isEmpty {
                        openSites(for: current.id)
                    }
                }
            },
            onSelectApp: { bundleID in
                if let index = routingEngine.rules.firstIndex(where: { $0.id == current.id }) {
                    routingEngine.rules[index].sourceAppBundleID = bundleID
                }
            },
            onChooseOtherApp: {
                AppChip.chooseAppBundle { chosen in
                    if !allApps.contains(where: { $0.bundleID == chosen.bundleID }) {
                        allApps.append(chosen)
                        allApps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                    }
                    if let index = routingEngine.rules.firstIndex(where: { $0.id == current.id }) {
                        routingEngine.rules[index].sourceAppBundleID = chosen.bundleID
                    }
                }
            }
        )
    }

    private func appDisplayName(for bundleID: String) -> String {
        allApps.first(where: { $0.bundleID == bundleID })?.name
            ?? DestinationList.appName(for: bundleID)
    }

    @ViewBuilder
    private func ruleIcon(_ rule: RoutingRule) -> some View {
        if let bundleID = rule.sourceAppBundleID {
            if let icon = DestinationList.appIcon(for: bundleID)
                ?? allApps.first(where: { $0.bundleID == bundleID })?.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: OE.Size.ruleIcon, height: OE.Size.ruleIcon)
                    .clipShape(RoundedRectangle(cornerRadius: OE.Radius.ruleIcon, style: .continuous))
            }
        } else {
            OEGlobeTile(size: OE.Size.ruleIcon)
        }
    }

    /// Why a rule can't fire or will fall back: it has neither an app nor a
    /// site, its target browser/profile failed validation, or an earlier
    /// app-only rule for the same app already covers it.
    private func ruleWarning(_ rule: RoutingRule) -> String? {
        if rule.isInert {
            return "Pick an app or add a site — until then this rule does nothing."
        }
        if let issue = destinationIssue(browserBundleID: rule.targetBrowserBundleID,
                                        profileDirectoryName: rule.profileDirectoryName) {
            return issue.warningMessage
        }
        if RuleResolver.isShadowed(rule, in: routingEngine.rules) {
            let appName = appDisplayName(for: rule.sourceAppBundleID ?? "")
            return "Another rule for \(appName) already covers this — this one never fires."
        }
        return nil
    }

    private func destinationIssue(browserBundleID: String,
                                  profileDirectoryName: String?) -> RoutingValidation.DestinationIssue? {
        let family: RoutingValidation.ProfileFamily
        switch BrowserCapabilities.forBundleID(browserBundleID).family {
        case .chromium: family = .chromium
        case .firefox: family = .firefox
        case .safari: family = .safari
        case .unknown: family = .unknown
        }

        let knownProfiles: Set<String>? = destinations.isEmpty
            ? nil
            : Set(destinations
                .filter { $0.browserBundleID == browserBundleID }
                .compactMap(\.profileDirectoryName))

        return RoutingValidation.validateDestination(
            browserBundleID: browserBundleID,
            profileDirectoryName: profileDirectoryName,
            profileFamily: family,
            firefoxSupportDirectory: ProfileDiscovery.firefoxSupportDirectory,
            isTargetBrowserValid: RoutingValidation.isValidTargetBrowser(bundleID: browserBundleID),
            knownProfileDirectories: knownProfiles
        )
    }

    /// Shown on the Rules tab when the fallback default browser in General
    /// failed validation, so the warning is visible regardless of which tab
    /// Settings opens on.
    private func invalidDefaultBrowserNotice(_ warning: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(t.warn)
            Text("Default browser: \(warning)")
                .font(OEFont.rowSubtitle)
                .foregroundStyle(t.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Fix in General") {
                selectedTab = .general
            }
            .buttonStyle(OETextButtonStyle(color: t.warn))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .oeSurface(t.warnSoft, border: t.warnLine, radius: OE.Radius.row)
    }

    /// Bundle IDs of apps that already have another app-only rule. A second
    /// app-only rule for the same app would never fire, so those rows are
    /// shown disabled; app + site rules are free to share an app.
    private func takenAppBundleIDs(for rule: RoutingRule) -> Set<String> {
        guard rule.siteHosts.isEmpty else { return [] }
        return Set(
            routingEngine.rules
                .filter { $0.id != rule.id && $0.isAppOnly }
                .compactMap(\.sourceAppBundleID)
        )
    }

    /// Opens a rule's site popover on the next run-loop turn: straight after a
    /// menu closes or a row is inserted, the anchor isn't ready to present yet.
    private func openSites(for id: UUID) {
        DispatchQueue.main.async { editingSitesRuleID = id }
    }

    /// Shown once saved site rules couldn't be read and only app rules were
    /// recovered, so they don't just vanish without a word.
    private var unreadableSiteRulesNotice: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(t.warn)
            Text("Your site rules couldn't be read, so only app rules were loaded. Add the site rules again — the unreadable copy was kept as a backup.")
                .font(OEFont.rowSubtitle)
                .foregroundStyle(t.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Dismiss") {
                withAnimation(OE.springTight) { routingEngine.dismissUnreadableSiteRulesNotice() }
            }
            .buttonStyle(OETextButtonStyle(color: t.warn))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .oeSurface(t.warnSoft, border: t.warnLine, radius: OE.Radius.row)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            OEAppIconView(size: 40, tint: t.accent)
                .opacity(0.5)
                .oeGlow(t.accent.opacity(0.35), css: 24, scale: t.glowScale)

            Text("No rules yet")
                .font(OEFont.bannerTitle)
                .foregroundStyle(t.textPrimary)

            // Naming the current fallback beats stating the abstraction: the
            // user can see where links go today, so the offer is concrete.
            Text("Every link goes to \(fallbackLabel). Add a rule to send links from one app, or to one site, somewhere else.")
                .font(OEFont.rowSubtitle)
                .foregroundStyle(t.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 280)

            Button("Add your first rule") {
                withAnimation(OE.spring) { addEmptyRule() }
            }
            .buttonStyle(OESoftButtonStyle(glows: true, horizontalPadding: 14, verticalPadding: 8))
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 38)
        .padding(.horizontal, 24)
        .background(
            RoundedRectangle(cornerRadius: OE.Radius.row, style: .continuous)
                .fill(t.surfaceInset)
        )
        .overlay(
            RoundedRectangle(cornerRadius: OE.Radius.row, style: .continuous)
                .strokeBorder(t.borderHairline,
                              style: StrokeStyle(lineWidth: OE.hairline, dash: [4, 3]))
        )
    }

    // MARK: - About tab

    private var aboutTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppLinks.versionString)
                        .font(OEFont.rowTitle)
                        .foregroundStyle(t.textPrimary)
                    Link("Release notes", destination: AppLinks.releaseNotes)
                        .font(OEFont.link)
                        .foregroundStyle(t.accent)
                }
                Spacer(minLength: 8)
                Button("Check for Updates…") {
                    updater.checkForUpdates()
                }
                .buttonStyle(OESoftButtonStyle())
                .disabled(!updater.canCheckForUpdates)
            }
            .oeInsetRow(t)

            OEEyebrow(text: "Updates", theme: t)
                .padding(.top, 4)

            HStack(spacing: 12) {
                rowText("Automatically check for updates",
                        "Contacts GitHub once a day. No personal data is sent.")
                Spacer(minLength: 8)
                Toggle("", isOn: $updater.automaticallyChecksForUpdates)
                    .toggleStyle(OESwitchStyle(glows: false, labelGap: 0))
                    .labelsHidden()
                    .accessibilityLabel("Automatically check for updates")
            }
            .oeInsetRow(t)

            HStack(spacing: 12) {
                rowText("Automatically download and install",
                        "Downloads updates in the background and installs them on quit.")
                Spacer(minLength: 8)
                Toggle("", isOn: $updater.automaticallyDownloadsUpdates)
                    .toggleStyle(OESwitchStyle(glows: false, labelGap: 0))
                    .labelsHidden()
                    .disabled(!updater.allowsAutomaticUpdates)
                    .accessibilityLabel("Automatically download and install")
            }
            .oeInsetRow(t)
            .opacity(updater.allowsAutomaticUpdates ? 1 : 0.5)

            supportRow

            HStack(spacing: 18) {
                Link("Privacy", destination: AppLinks.privacy)
                Link("Source on GitHub", destination: AppLinks.repository)
                Link("Support", destination: AppLinks.support)
            }
            .font(OEFont.link)
            .foregroundStyle(t.accent)
            .padding(.horizontal, OE.Pad.rowX)
            .padding(.top, 2)
        }
    }

    private var supportRow: some View {
        HStack(spacing: 12) {
            rowText("Buy me a coffee", "One-off, no unlocks. Thank you either way.")
            Spacer(minLength: 8)
            Link(destination: AppLinks.buyMeACoffee) {
                HStack(spacing: 6) {
                    Image(systemName: "cup.and.saucer.fill")
                    Text("Buy Me a Coffee")
                }
                .font(OEFont.button)
                .foregroundStyle(t.textPrimary)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .oeSurface(t.sponsorSoft, border: t.sponsorLine, radius: 9)
            }
            .buttonStyle(.plain)
        }
        .oeInsetRow(t)
    }

    // MARK: - Shared pieces

    private func rowText(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(OEFont.rowTitle)
                .foregroundStyle(t.textPrimary)
            Text(subtitle)
                .font(OEFont.rowSubtitle)
                .foregroundStyle(t.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func destinationMenu(browserBundleID: String,
                                 profileDirectoryName: String?,
                                 onSelect: @escaping (Destination) -> Void) -> some View {
        let current = DestinationList.match(destinations,
                                            browserBundleID: browserBundleID,
                                            profileDirectoryName: profileDirectoryName)
        return OEChipMenu(title: current?.label
                          ?? DestinationList.label(browserBundleID: browserBundleID,
                                                   profileDirectoryName: profileDirectoryName),
                          icon: current?.icon ?? DestinationList.appIcon(for: browserBundleID)) {
            ForEach(destinations) { destination in
                Button {
                    onSelect(destination)
                } label: {
                    OEMenuRowLabel(name: destination.label,
                                   icon: destination.profileDirectoryName == nil ? destination.icon : nil)
                }

                if destination.browserBundleID == SafariAccessibility.safariBundleID,
                   destination.profileDirectoryName == nil,
                   !hasCachedSafariProfiles {
                    if !accessibilityTrusted {
                        Button {
                            SystemSettings.openAccessibility()
                        } label: {
                            Label("Safari profiles: allow Accessibility", systemImage: "accessibility")
                        }
                    } else if !isSafariRunning {
                        Button("Open Safari once to load its profiles") {}
                            .disabled(true)
                    }
                }
            }
        }
    }

    // MARK: - Data

    private func loadData() {
        browsers = BrowserDiscovery.shared.installedBrowsers()
        allApps = BrowserDiscovery.shared.installedApps()
        refreshSafariState()
        refreshDestinations()
        checkIfDefault()
        launchAtLogin = LaunchAtLogin.isEnabled
    }

    private func refreshSafariState() {
        isSafariInstalled = SafariAccessibility.isSafariInstalled
        isSafariRunning = SafariAccessibility.isSafariRunning
        accessibilityTrusted = SafariAccessibility.isTrusted
    }

    private func refreshDestinations() {
        if browsers.isEmpty {
            browsers = BrowserDiscovery.shared.installedBrowsers()
        }
        destinations = DestinationList.build(browsers: browsers) {
            ProfileDiscovery.profiles(forBrowser: $0)
        }
        hasCachedSafariProfiles = !SafariAccessibility.cachedProfiles().isEmpty
    }

    private func consumePendingRoute() {
        if let tab = route.requestedTab {
            selectedTab = tab
            route.requestedTab = nil
        }
        if route.wantsNewRule {
            route.wantsNewRule = false
            if allApps.isEmpty { loadData() }
            withAnimation(OE.spring) { addEmptyRule() }
        }
    }

    private func checkIfDefault() {
        isHandlingLinks = DefaultBrowser.isHandlingLinks
    }

    private func setAsDefaultBrowser() {
        DefaultBrowser.claim { checkIfDefault() }
    }

    /// Adds a rule for the next app that has no app-only rule yet. When every
    /// app has one, adds an "Any app" rule and opens its site editor instead —
    /// never replacing or deleting an existing rule.
    private func addEmptyRule() {
        let defaultIsValid = RoutingValidation.isValidTargetBrowser(bundleID: routingEngine.defaultBrowserBundleID)
        let targetBrowser = defaultIsValid ? routingEngine.defaultBrowserBundleID : RoutingValidation.fallbackBrowserBundleID
        let targetProfile = defaultIsValid ? routingEngine.defaultProfileDirectoryName : nil

        let covered = Set(routingEngine.rules.filter(\.isAppOnly).compactMap(\.sourceAppBundleID))
        if let app = allApps.first(where: { !covered.contains($0.bundleID) }) {
            routingEngine.addRule(sourceAppBundleID: app.bundleID,
                                  targetBrowserBundleID: targetBrowser,
                                  profileDirectoryName: targetProfile)
        } else {
            let id = routingEngine.addRule(sourceAppBundleID: nil,
                                           targetBrowserBundleID: targetBrowser,
                                           profileDirectoryName: targetProfile)
            openSites(for: id)
        }
    }
}

/// One-time setup prompt shown at the top of Settings.
///
/// Lays out icon, copy, and action buttons on a single row when the text column
/// has at least `minTextWidth` points of breathing room; otherwise stacks the
/// buttons neatly underneath so neither the prose nor the `Dismiss` button is
/// ever squeezed into a narrow vertical column.
struct SetupStripView: View {
    let task: SetupTask
    let usesSafariProfiles: Bool
    let remainingCount: Int
    var onResolve: () -> Void
    var onDismiss: () -> Void

    @Environment(\.colorScheme) private var scheme
    private var t: OETheme { OETheme.resolve(scheme) }

    /// Minimum width kept for the title/body column before the actions wrap
    /// below the text. Keeps 2-line copy readable at all Settings widths.
    private static let minTextWidth: CGFloat = 210

    private var tone: OETone { task.tone(usesSafariProfiles: usesSafariProfiles) }
    private var isDismissible: Bool { task == .accessibility && !usesSafariProfiles }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            horizontalLayout
            stackedLayout
        }
        .padding(.horizontal, OE.Pad.banner)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .oeSurface(tone.tint(t), border: tone.line(t), radius: OE.Radius.banner)
    }

    private var horizontalLayout: some View {
        HStack(spacing: 14) {
            iconView

            textColumn
                .frame(minWidth: Self.minTextWidth,
                       idealWidth: Self.minTextWidth,
                       maxWidth: .infinity,
                       alignment: .leading)
                .layoutPriority(1)

            VStack(alignment: .trailing, spacing: 5) {
                actionButtons
                hintText
            }
            .fixedSize()
        }
    }

    private var stackedLayout: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                iconView
                textColumn
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 8) {
                hintText
                Spacer(minLength: 8)
                actionButtons
            }
        }
    }

    private var iconView: some View {
        Image(systemName: task.symbol)
            .font(.system(size: 15))
            .foregroundStyle(tone.solid(t))
            .frame(width: 32, height: 32)
            .oeSurface(tone.tint(t), border: tone.line(t), radius: OE.Radius.chip)
    }

    private var textColumn: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(task.stripTitle(usesSafariProfiles: usesSafariProfiles))
                .font(OEFont.bannerTitle)
                .foregroundStyle(t.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(task.stripBody(usesSafariProfiles: usesSafariProfiles))
                .font(OEFont.bannerBody)
                .foregroundStyle(t.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 6) {
            if isDismissible {
                Button("Dismiss", action: onDismiss)
                    .buttonStyle(OETextButtonStyle())
                    .fixedSize()
            }

            Button(task.stripCTA, action: onResolve)
                .buttonStyle(OEFilledButtonStyle(tone: tone))
                .fixedSize()
        }
    }

    private var hintText: some View {
        Text(remainingCount > 0
             ? "\(remainingCount) more after this"
             : (isDismissible ? "Optional" : "Last step"))
            .font(OEFont.hint)
            .foregroundStyle(t.textTertiary)
            .fixedSize()
    }
}
