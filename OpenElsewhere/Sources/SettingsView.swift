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

    @SceneStorage("settingsTab") private var selectedTab: SettingsTab = .general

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
    /// site rule or picking "Any app" can open it for the user.
    @State private var editingSitesRuleID: UUID?
    /// Newly added site rules whose initial site popover is still open. They
    /// stay in `siteRules` before the first site is entered and are removed if
    /// the popover closes empty.
    @State private var draftSiteRuleIDs: Set<UUID> = []
    /// Whether the top-right `+ Add app` picker popover is open.
    @State private var showingAppPicker = false
    /// Running regular apps captured when the `+ Add app` picker opens.
    @State private var runningBundleIDs: Set<String> = []
    /// Group card briefly highlighted with an accent border when re-picked.
    @State private var highlightedGroupID: String?
    @State private var highlightTask: Task<Void, Never>?
    /// One-shot scroll target for `ScrollViewReader` when picking an existing app.
    @State private var scrollToGroupID: String?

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

                ScrollViewReader { scrollProxy in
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
                    .onChange(of: scrollToGroupID) { _, groupID in
                        guard let groupID else { return }
                        withAnimation(OE.spring) {
                            scrollProxy.scrollTo(groupID, anchor: .center)
                        }
                        scrollToGroupID = nil
                    }
                }
            }
        }
        .tint(t.accent)
        .frame(minWidth: OE.Size.settingsMinWidth, minHeight: 500)
        .animation(OE.spring, value: setupQueue.first)
        .onAppear {
            loadData()
            consumePendingRoute()
        }
        .onChange(of: route.requestedTab) { _, _ in consumePendingRoute() }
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
            openAppPicker()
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

    /// Rules kept in `siteRules` even while their site list is empty: newly
    /// created drafts (before the popover opens) and whichever site rule
    /// currently has its site popover open.
    private var pinnedSiteRuleIDs: Set<UUID> {
        var ids = draftSiteRuleIDs
        if let editingSitesRuleID {
            ids.insert(editingSitesRuleID)
        }
        return ids
    }

    private var ruleGroups: [RuleGroup] {
        RuleGroups.build(routingEngine.rules, draftSiteRuleIDs: pinnedSiteRuleIDs)
    }

    private var existingAppGroupBundleIDs: Set<String> {
        Set(routingEngine.rules.compactMap(\.sourceAppBundleID))
    }

    private var defaultTargetDestination: (browserBundleID: String, profileDirectoryName: String?) {
        let defaultIsValid = RoutingValidation.isValidTargetBrowser(bundleID: routingEngine.defaultBrowserBundleID)
        let targetBrowser = defaultIsValid ? routingEngine.defaultBrowserBundleID : RoutingValidation.fallbackBrowserBundleID
        let targetProfile = defaultIsValid ? routingEngine.defaultProfileDirectoryName : nil
        return (targetBrowser, targetProfile)
    }

    private var rulesTab: some View {
        let groups = ruleGroups

        return VStack(alignment: .leading, spacing: OE.Pad.ruleRowGap) {
            HStack(spacing: 12) {
                OEEyebrow(text: "Routing rules", theme: t)
                Spacer()
                Button("+ Add app") {
                    if !showingAppPicker {
                        runningBundleIDs = AppPickerPopover.currentRunningBundleIDs()
                    }
                    showingAppPicker.toggle()
                }
                .buttonStyle(OESoftButtonStyle())
                .popover(isPresented: $showingAppPicker, arrowEdge: .bottom) {
                    AppPickerPopover(
                        apps: allApps,
                        runningBundleIDs: runningBundleIDs,
                        hasRuleBundleIDs: existingAppGroupBundleIDs,
                        onSelectAnyApp: { handlePickedAnyApp() },
                        onSelectApp: { bundleID in handlePickedApp(bundleID: bundleID) },
                        onChooseOtherApp: {
                            AppPickerPopover.chooseAppBundle { chosen in
                                if !allApps.contains(where: { $0.bundleID == chosen.bundleID }) {
                                    allApps.append(chosen)
                                    allApps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                                }
                                handlePickedApp(bundleID: chosen.bundleID)
                            }
                        }
                    )
                }
            }

            if routingEngine.showsUnreadableSiteRulesNotice {
                unreadableSiteRulesNotice
            }

            if let defaultWarning = defaultDestinationWarning {
                invalidDefaultBrowserNotice(defaultWarning)
            }

            if groups.isEmpty {
                emptyState
            } else {
                Text("Site rules win over an app's other links. Any-app site rules apply when the app has none for that site.")
                    .font(OEFont.rowSubtitle)
                    .foregroundStyle(t.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)

                ForEach(groups) { group in
                    ruleGroupCard(group)
                        .id(group.id)
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.95).combined(with: .opacity),
                            removal: .scale(scale: 0.9).combined(with: .opacity)
                        ))
                }
            }
        }
    }

    private func ruleGroupCard(_ group: RuleGroup) -> some View {
        let title = group.sourceAppBundleID.map(appDisplayName(for:)) ?? "Any app"
        let hasDefaultRow = group.sourceAppBundleID != nil

        return RuleGroupCardShell(
            title: title,
            isHighlighted: highlightedGroupID == group.id,
            icon: { groupIcon(for: group.sourceAppBundleID) },
            onDeleteGroup: { deleteGroup(group) }
        ) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(group.siteRules.enumerated()), id: \.element.id) { index, rule in
                    let isLastBranch = !hasDefaultRow
                        && group.duplicateDefaults.isEmpty
                        && index == group.siteRules.count - 1
                    branchRow(isLast: isLastBranch) {
                        siteRuleRow(rule)
                    }
                }

                if hasDefaultRow {
                    branchRow(isLast: group.duplicateDefaults.isEmpty) {
                        defaultRuleRow(for: group)
                    }

                    ForEach(Array(group.duplicateDefaults.enumerated()), id: \.element.id) { index, dup in
                        let isLastBranch = index == group.duplicateDefaults.count - 1
                        branchRow(isLast: isLastBranch) {
                            duplicateDefaultRow(dup)
                        }
                    }
                }
            }

            Button("+ Add sites") {
                addSiteRule(for: group)
            }
            .buttonStyle(OETextButtonStyle(font: OEFont.link,
                                           color: t.textSecondary,
                                           hoverColor: t.accent,
                                           horizontalPadding: 0,
                                           verticalPadding: 2))
            .padding(.leading, OEBranchShape.gutterWidth)
            .padding(.top, 8)
        }
    }

    private func branchRow<Content: View>(isLast: Bool, @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(.leading, OEBranchShape.gutterWidth)
            .padding(.bottom, isLast ? 0 : 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .leading) {
                OEBranchShape(isLast: isLast)
                    .stroke(t.borderHairline, lineWidth: 1)
                    .frame(width: OEBranchShape.gutterWidth)
                    .accessibilityHidden(true)
            }
    }

    private func siteRuleRow(_ rule: RoutingRule) -> some View {
        let warning = (draftSiteRuleIDs.contains(rule.id)
                       || (editingSitesRuleID == rule.id && rule.siteHosts.isEmpty))
            ? nil
            : ruleWarning(rule)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                OEFlowLayout(spacing: OE.Pad.ruleClauseGap, lineSpacing: 8) {
                    HStack(spacing: OE.Pad.ruleClauseGap) {
                        sentenceText("to")
                        // Keyed by id, not position: the popover can commit a typed
                        // site as it closes, possibly after this rule was deleted.
                        SiteChip(
                            sites: Binding(
                                get: { routingEngine.rules.siteHosts(ofRule: rule.id) },
                                set: { routingEngine.rules.setSiteHosts($0, ofRule: rule.id) }
                            ),
                            isPresented: Binding(
                                get: { editingSitesRuleID == rule.id },
                                // Only close if this row still owns the popover: a
                                // late close from the previous row mustn't
                                // cancel the one that just opened.
                                set: { isOpen in
                                    if isOpen {
                                        editingSitesRuleID = rule.id
                                    } else if editingSitesRuleID == rule.id {
                                        editingSitesRuleID = nil
                                    }
                                }
                            ),
                            onClose: { finishSiteEditing(ruleID: rule.id) }
                        )
                    }
                    HStack(spacing: OE.Pad.ruleClauseGap) {
                        sentenceText("open in")
                        destinationMenu(browserBundleID: rule.targetBrowserBundleID,
                                        profileDirectoryName: rule.profileDirectoryName) { destination in
                            updateRuleDestination(id: rule.id, destination: destination)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                rowDeleteButton(ruleID: rule.id)
            }

            if let warning {
                Text(warning)
                    .font(OEFont.hint)
                    .foregroundStyle(t.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func defaultRuleRow(for group: RuleGroup) -> some View {
        let warning = group.defaultRule.flatMap(ruleWarning)

        return VStack(alignment: .leading, spacing: 4) {
            OEFlowLayout(spacing: OE.Pad.ruleClauseGap, lineSpacing: 8) {
                sentenceText("all other links")
                    .frame(minHeight: OE.Size.chipHeight)
                HStack(spacing: OE.Pad.ruleClauseGap) {
                    sentenceText("open in")
                    defaultDestinationMenu(for: group)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let warning {
                Text(warning)
                    .font(OEFont.hint)
                    .foregroundStyle(t.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func duplicateDefaultRow(_ rule: RoutingRule) -> some View {
        let warning = ruleWarning(rule)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                OEFlowLayout(spacing: OE.Pad.ruleClauseGap, lineSpacing: 8) {
                    sentenceText("all other links")
                        .frame(minHeight: OE.Size.chipHeight)
                    HStack(spacing: OE.Pad.ruleClauseGap) {
                        sentenceText("open in")
                        destinationMenu(browserBundleID: rule.targetBrowserBundleID,
                                        profileDirectoryName: rule.profileDirectoryName) { destination in
                            updateRuleDestination(id: rule.id, destination: destination)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                rowDeleteButton(ruleID: rule.id)
            }

            if let warning {
                Text(warning)
                    .font(OEFont.hint)
                    .foregroundStyle(t.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func rowDeleteButton(ruleID: UUID) -> some View {
        Button {
            withAnimation(OE.springTight) {
                draftSiteRuleIDs.remove(ruleID)
                routingEngine.removeRule(id: ruleID)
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

    private func sentenceText(_ text: String) -> some View {
        Text(text)
            .font(OEFont.sentence)
            .foregroundStyle(t.textSecondary)
            .fixedSize()
    }

    private func appDisplayName(for bundleID: String) -> String {
        allApps.first(where: { $0.bundleID == bundleID })?.name
            ?? DestinationList.appName(for: bundleID)
    }

    @ViewBuilder
    private func groupIcon(for bundleID: String?) -> some View {
        if let bundleID {
            if let icon = DestinationList.appIcon(for: bundleID)
                ?? allApps.first(where: { $0.bundleID == bundleID })?.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: OE.Size.ruleIcon, height: OE.Size.ruleIcon)
                    .clipShape(RoundedRectangle(cornerRadius: OE.Radius.ruleIcon, style: .continuous))
            } else {
                Image(systemName: "app")
                    .font(.system(size: 13))
                    .foregroundStyle(t.textTertiary)
                    .frame(width: OE.Size.ruleIcon, height: OE.Size.ruleIcon)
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

    /// Opens a rule's site popover on the next run-loop turn: straight after a
    /// menu closes or a row is inserted, the anchor isn't ready to present yet.
    private func openSites(for id: UUID) {
        DispatchQueue.main.async { editingSitesRuleID = id }
    }

    /// Opens the top-right `+ Add app` picker on the next run-loop turn so its
    /// anchor is mounted after switching tabs or opening Settings.
    private func openAppPicker() {
        runningBundleIDs = AppPickerPopover.currentRunningBundleIDs()
        DispatchQueue.main.async { showingAppPicker = true }
    }

    private func handlePickedApp(bundleID: String) {
        if existingAppGroupBundleIDs.contains(bundleID) {
            scrollToGroupID = bundleID
            highlightGroup(bundleID)
            return
        }
        let target = defaultTargetDestination
        withAnimation(OE.spring) {
            _ = routingEngine.addRule(sourceAppBundleID: bundleID,
                                      targetBrowserBundleID: target.browserBundleID,
                                      profileDirectoryName: target.profileDirectoryName)
        }
    }

    private func handlePickedAnyApp() {
        let target = defaultTargetDestination
        let id = withAnimation(OE.spring) {
            routingEngine.addRule(sourceAppBundleID: nil,
                                  targetBrowserBundleID: target.browserBundleID,
                                  profileDirectoryName: target.profileDirectoryName)
        }
        draftSiteRuleIDs.insert(id)
        openSites(for: id)
    }

    private func addSiteRule(for group: RuleGroup) {
        let targetBrowser: String
        let targetProfile: String?
        if let defaultRule = group.defaultRule {
            targetBrowser = defaultRule.targetBrowserBundleID
            targetProfile = defaultRule.profileDirectoryName
        } else {
            let fallback = defaultTargetDestination
            targetBrowser = fallback.browserBundleID
            targetProfile = fallback.profileDirectoryName
        }

        let id = withAnimation(OE.springTight) {
            routingEngine.addRule(sourceAppBundleID: group.sourceAppBundleID,
                                  siteHosts: [],
                                  targetBrowserBundleID: targetBrowser,
                                  profileDirectoryName: targetProfile)
        }
        draftSiteRuleIDs.insert(id)
        openSites(for: id)
    }

    /// Cleans up after any site rule's popover closes: drops its draft marker
    /// (if any) and deletes the rule if no sites remain, so clearing all sites
    /// from an existing exception removes it instead of turning it into an
    /// app-only or inert rule.
    private func finishSiteEditing(ruleID: UUID) {
        draftSiteRuleIDs.remove(ruleID)
        if let rule = routingEngine.rules.first(where: { $0.id == ruleID }),
           rule.siteHosts.isEmpty {
            withAnimation(OE.springTight) {
                routingEngine.removeRule(id: ruleID)
            }
        }
    }

    private func updateRuleDestination(id: UUID, destination: Destination) {
        guard let index = routingEngine.rules.firstIndex(where: { $0.id == id }) else { return }
        routingEngine.rules[index].targetBrowserBundleID = destination.browserBundleID
        routingEngine.rules[index].profileDirectoryName = destination.profileDirectoryName
    }

    private func deleteGroup(_ group: RuleGroup) {
        withAnimation(OE.springTight) {
            let removedIDs = Set(
                routingEngine.rules
                    .filter { $0.sourceAppBundleID == group.sourceAppBundleID }
                    .map(\.id)
            )
            draftSiteRuleIDs.subtract(removedIDs)
            routingEngine.rules.removeAll { $0.sourceAppBundleID == group.sourceAppBundleID }
        }
    }

    private func highlightGroup(_ id: String) {
        highlightTask?.cancel()
        withAnimation(OE.easeFast) {
            highlightedGroupID = id
        }
        highlightTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            withAnimation(OE.easeBase) {
                if highlightedGroupID == id {
                    highlightedGroupID = nil
                }
            }
        }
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
                openAppPicker()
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
            destinationMenuItems(onSelect: onSelect)
        }
    }

    private func defaultDestinationMenu(for group: RuleGroup) -> some View {
        let defaultRule = group.defaultRule
        let current = defaultRule.flatMap {
            DestinationList.match(destinations,
                                  browserBundleID: $0.targetBrowserBundleID,
                                  profileDirectoryName: $0.profileDirectoryName)
        }
        let title: String = if let defaultRule {
            current?.label ?? DestinationList.label(browserBundleID: defaultRule.targetBrowserBundleID,
                                                    profileDirectoryName: defaultRule.profileDirectoryName)
        } else {
            "Default browser"
        }
        let icon: NSImage? = defaultRule.flatMap {
            current?.icon ?? DestinationList.appIcon(for: $0.targetBrowserBundleID)
        }

        return OEChipMenu(title: title, icon: icon, isMuted: defaultRule == nil) {
            Button("Default browser") {
                if let existing = group.defaultRule {
                    withAnimation(OE.springTight) {
                        routingEngine.removeRule(id: existing.id)
                    }
                }
            }
            Divider()
            destinationMenuItems { destination in
                if let existing = group.defaultRule {
                    updateRuleDestination(id: existing.id, destination: destination)
                } else if let bundleID = group.sourceAppBundleID {
                    withAnimation(OE.springTight) {
                        _ = routingEngine.addRule(sourceAppBundleID: bundleID,
                                                  siteHosts: [],
                                                  targetBrowserBundleID: destination.browserBundleID,
                                                  profileDirectoryName: destination.profileDirectoryName)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func destinationMenuItems(onSelect: @escaping (Destination) -> Void) -> some View {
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
            selectedTab = .rules
            if allApps.isEmpty { loadData() }
            openAppPicker()
        }
    }

    private func checkIfDefault() {
        isHandlingLinks = DefaultBrowser.isHandlingLinks
    }

    private func setAsDefaultBrowser() {
        DefaultBrowser.claim { checkIfDefault() }
    }
}

// MARK: - Grouped rule card chrome

/// Card shell for one app (or "Any app") group, isolating header hover state
/// so hovering one card doesn't re-render the rest of the list.
private struct RuleGroupCardShell<Icon: View, Body: View>: View {
    let title: String
    let isHighlighted: Bool
    @ViewBuilder var icon: () -> Icon
    var onDeleteGroup: () -> Void
    @ViewBuilder var content: () -> Body

    @State private var hoveredHeader = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = OETheme.resolve(scheme)

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                icon()
                Text(title)
                    .font(OEFont.sentence.weight(.semibold))
                    .foregroundStyle(t.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                Button(action: onDeleteGroup) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .regular))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(OETextButtonStyle(color: t.textTertiary,
                                               hoverColor: t.danger,
                                               horizontalPadding: 0,
                                               verticalPadding: 0))
                .opacity(hoveredHeader ? 1 : 0)
                .allowsHitTesting(hoveredHeader)
                .animation(OE.easeFast, value: hoveredHeader)
                .accessibilityLabel("Delete all rules for \(title)")
            }
            .frame(minHeight: 24)
            .contentShape(Rectangle())
            .onHover { hoveredHeader = $0 }
            .padding(.bottom, 6)

            content()
        }
        .padding(.horizontal, OE.Pad.ruleRowX)
        .padding(.vertical, 12)
        .oeSurface(t.surfaceInset,
                   border: isHighlighted ? t.accent : t.borderInset,
                   radius: OE.Radius.row,
                   borderWidth: isHighlighted ? 1.5 : OE.hairline)
        .animation(OE.easeBase, value: isHighlighted)
    }
}

/// Decorative trunk-and-elbow connector on the left side of a rule card's
/// branch rows. Non-last rows extend the vertical trunk to the bottom edge so
/// consecutive rows join seamlessly; the last row terminates in a curved elbow.
private struct OEBranchShape: Shape {
    let isLast: Bool

    static let trunkX: CGFloat = OE.Size.ruleIcon / 2
    static let elbowRadius: CGFloat = 8
    static let elbowEndX: CGFloat = 22
    static let gutterWidth: CGFloat = 28
    static let anchorY: CGFloat = OE.Size.chipHeight / 2

    func path(in rect: CGRect) -> Path {
        let x = Self.trunkX
        let y = Self.anchorY
        let r = Self.elbowRadius
        let endX = Self.elbowEndX

        var path = Path()
        if isLast {
            path.move(to: CGPoint(x: x, y: 0))
            path.addArc(
                tangent1End: CGPoint(x: x, y: y),
                tangent2End: CGPoint(x: endX, y: y),
                radius: r
            )
            path.addLine(to: CGPoint(x: endX, y: y))
        } else {
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: rect.height))
            path.move(to: CGPoint(x: x, y: y - r))
            path.addArc(
                tangent1End: CGPoint(x: x, y: y),
                tangent2End: CGPoint(x: endX, y: y),
                radius: r
            )
            path.addLine(to: CGPoint(x: endX, y: y))
        }
        return path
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
