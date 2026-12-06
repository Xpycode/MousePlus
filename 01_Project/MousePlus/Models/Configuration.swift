import Foundation

/// Full configuration for the ring menu.
struct Configuration: Codable {
    /// Inner band — symbol-only quick actions (no labels rendered).
    var inner: [RingMenuItem] {
        didSet {
            if missingGlobalBands.contains(.inner), inner != oldValue { missingGlobalBands.remove(.inner) }
        }
    }
    /// Middle band — labeled items; each direct or expandable.
    /// Inner and middle are INDEPENDENT action sets that share only spoke geometry
    /// (not parent/child). See IMPLEMENTATION_PLAN §2.3.
    var middle: [RingMenuItem] {
        didSet {
            if missingGlobalBands.contains(.middle), middle != oldValue { missingGlobalBands.remove(.middle) }
        }
    }
    /// Fallback items can be displayed while a hand-edited file lacks a ring.
    /// Only editing that band or explicitly replacing Global supplies its contents.
    private var missingGlobalBands: Set<Band> = []
    var triggers: TriggersConfig
    var appearance: AppearanceConfig
    var behavior: BehaviorConfig
    var hudCustomization: HUDCustomization
    private var storedAppHUDProfiles: [String: StoredAppHUDProfile]
    private var unavailableAppHUDProfilesCollection: JSONValue?
    private var unknownFields: [String: JSONValue]
    private var preservedGlobalInnerJSON: [JSONValue]
    private var preservedGlobalMiddleJSON: [JSONValue]
    /// True when decoding converted at least one copied (version 1) App HUD into
    /// inheritance metadata. Never encoded; `ConfigurationService` uses it to
    /// write the one-time pre-migration backup before the first save.
    private(set) var migratedAppHUDProfilesOnLoad = false

    var globalHUDActionLayout: HUDActionLayout {
        get {
            HUDActionLayout(
                inner: inner,
                middle: middle,
                preservingInner: preservedGlobalInnerJSON,
                preservingMiddle: preservedGlobalMiddleJSON,
                missingGlobalBands: missingGlobalBands
            )
        }
        set {
            inner = newValue.inner
            middle = newValue.middle
            preservedGlobalInnerJSON = newValue.preservedInnerItemsJSON
            preservedGlobalMiddleJSON = newValue.preservedMiddleItemsJSON
            missingGlobalBands = newValue.missingGlobalBands
        }
    }

    /// Only profiles this version can decode are exposed to runtime and editors.
    /// Opaque entries remain in `storedAppHUDProfiles` for lossless persistence.
    /// These are the stored profiles (inheritance metadata after load), so a
    /// Global-only edit leaves them equal. Use `resolvedAppLayout` for display.
    var validAppHUDProfiles: [String: AppHUDProfile] {
        storedAppHUDProfiles.reduce(into: [:]) { result, entry in
            guard Self.isValidBundleIdentifier(entry.key),
                  case .available(let profile) = entry.value else { return }
            result[entry.key] = profile
        }
    }

    /// Temporary source-compat bridge (T3): pre-split code still reads `config.items`.
    /// Maps to `middle`, the band that absorbs old flat `items` on migration.
    /// Remove once RingViewModel is rewritten in T4 to consume `inner`/`middle` directly.
    var items: [RingMenuItem] {
        get { middle }
        set { middle = newValue }
    }

    init(
        inner: [RingMenuItem] = RingMenuItem.sampleInnerItems,
        middle: [RingMenuItem] = RingMenuItem.sampleItems,
        triggers: TriggersConfig = .default,
        appearance: AppearanceConfig = .default,
        behavior: BehaviorConfig = .default,
        hudCustomization: HUDCustomization = .default,
        appHUDProfiles: [String: AppHUDProfile] = [:]
    ) {
        self.inner = inner
        self.middle = middle
        self.triggers = triggers
        self.appearance = appearance
        self.behavior = behavior
        self.hudCustomization = hudCustomization
        storedAppHUDProfiles = appHUDProfiles.reduce(into: [:]) { result, entry in
            guard Self.isValidBundleIdentifier(entry.key) else { return }
            result[entry.key] = .available(entry.value)
        }
        unavailableAppHUDProfilesCollection = nil
        unknownFields = [:]
        preservedGlobalInnerJSON = []
        preservedGlobalMiddleJSON = []
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case inner, middle, triggers, appearance, behavior, hudCustomization, appHUDProfiles
        case schemaVersion
        case items    // legacy, pre-split; flat array migrated into `middle`
        case hotkey   // legacy, pre-2026-04-29; migrated into `triggers.keyboard`
    }

    /// Version 1 upgrades the original fixed sample Apps group to the live
    /// running-app source. The version is encoded even though it need not live
    /// in the in-memory model: it prevents a deliberately-created static Apps
    /// group in a current configuration from being migrated later.
    private static let currentSchemaVersion = 1

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 0

        // Item-set migration:
        //   New format → `inner` + `middle` keys read directly.
        //   Old format → only a flat `items` array; it lands in `middle`, `inner` defaults.
        if c.contains(.middle) || c.contains(.inner) {
            if !c.contains(.inner) { missingGlobalBands.insert(.inner) }
            if !c.contains(.middle) { missingGlobalBands.insert(.middle) }
            if let rawMiddle = try c.decodeIfPresent([JSONValue].self, forKey: .middle) {
                preservedGlobalMiddleJSON = rawMiddle
                middle = try rawMiddle.map { try $0.decode(RingMenuItem.self) }
            } else {
                // Preserve the pre-sidecar compatibility behavior for both a
                // missing key and an explicit `null` value.
                preservedGlobalMiddleJSON = []
                middle = RingMenuItem.sampleItems
            }
            if let rawInner = try c.decodeIfPresent([JSONValue].self, forKey: .inner) {
                preservedGlobalInnerJSON = rawInner
                inner = try rawInner.map { try $0.decode(RingMenuItem.self) }
            } else {
                preservedGlobalInnerJSON = []
                inner = []
            }
        } else if let legacyItems = try c.decodeIfPresent([JSONValue].self, forKey: .items) {
            preservedGlobalMiddleJSON = legacyItems
            preservedGlobalInnerJSON = []
            middle = try legacyItems.map { try $0.decode(RingMenuItem.self) }
            inner = []
        } else {
            inner = RingMenuItem.sampleInnerItems
            middle = RingMenuItem.sampleItems
            preservedGlobalInnerJSON = []
            preservedGlobalMiddleJSON = []
            if schemaVersion >= 1 || c.contains(.appHUDProfiles) {
                missingGlobalBands = [.inner, .middle]
            }
        }

        appearance = try c.decodeIfPresent(AppearanceConfig.self, forKey: .appearance) ?? .default
        behavior = try c.decodeIfPresent(BehaviorConfig.self, forKey: .behavior) ?? .default
        hudCustomization = (try? c.decode(HUDCustomization.self, forKey: .hudCustomization)) ?? .default
        if !c.contains(.appHUDProfiles) {
            storedAppHUDProfiles = [:]
            unavailableAppHUDProfilesCollection = nil
        } else if let profiles = try? c.decode(
            [String: StoredAppHUDProfile].self,
            forKey: .appHUDProfiles
        ) {
            storedAppHUDProfiles = profiles
            unavailableAppHUDProfilesCollection = nil
        } else {
            storedAppHUDProfiles = [:]
            unavailableAppHUDProfilesCollection = try c.decode(
                JSONValue.self,
                forKey: .appHUDProfiles
            )
        }

        let allFields = try decoder.container(keyedBy: DynamicCodingKey.self)
        unknownFields = try allFields.unknownJSONValues(
            excluding: Set(CodingKeys.allCases.map(\.stringValue))
        )

        if let t = try c.decodeIfPresent(TriggersConfig.self, forKey: .triggers) {
            triggers = t
        } else if let legacy = try c.decodeIfPresent(LegacyHotkeyConfig.self, forKey: .hotkey) {
            triggers = TriggersConfig(
                keyboard: .keyboard(keyCode: legacy.keyCode, modifiers: legacy.modifiers, mode: .holdRelease)
            )
        } else {
            triggers = .default
        }

        if schemaVersion < 1 {
            migrateLegacySampleAppSwitcher()
        }

        // Runs once Global and every profile are decoded, so each copied
        // profile is compared with the final in-memory Global.
        migrateAppHUDProfilesAfterDecode()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        // Canonical new keys.
        try c.encode(Self.currentSchemaVersion, forKey: .schemaVersion)
        if !missingGlobalBands.contains(.inner) {
            try c.encode(HUDActionLayout.mergedItems(inner, preserving: preservedGlobalInnerJSON), forKey: .inner)
        }
        if !missingGlobalBands.contains(.middle) {
            try c.encode(HUDActionLayout.mergedItems(middle, preserving: preservedGlobalMiddleJSON), forKey: .middle)
        }
        try c.encode(triggers, forKey: .triggers)
        try c.encode(appearance, forKey: .appearance)
        try c.encode(behavior, forKey: .behavior)
        try c.encode(hudCustomization, forKey: .hudCustomization)
        if let unavailableAppHUDProfilesCollection {
            try c.encode(unavailableAppHUDProfilesCollection, forKey: .appHUDProfiles)
        } else {
            try c.encode(storedAppHUDProfiles, forKey: .appHUDProfiles)
        }

        var allFields = encoder.container(keyedBy: DynamicCodingKey.self)
        try allFields.encode(
            unknownFields,
            excluding: Set(CodingKeys.allCases.map(\.stringValue))
        )
    }

    /// The stored profile: inheritance metadata once loaded (a profile set in
    /// memory as a version 1 copy stays one until it is saved and reloaded).
    /// Resolve with `resolvedAppLayout(forBundleIdentifier:)` for anything shown.
    func appHUDProfile(forBundleIdentifier bundleIdentifier: String) -> AppHUDProfile? {
        guard Self.isValidBundleIdentifier(bundleIdentifier),
              case .available(let profile) = storedAppHUDProfiles[bundleIdentifier] else { return nil }
        return profile
    }

    func hasUnavailableAppHUDProfile(forBundleIdentifier bundleIdentifier: String) -> Bool {
        guard case .unavailable = storedAppHUDProfiles[bundleIdentifier] else { return false }
        return true
    }

    func unavailableAppHUDProfile(forBundleIdentifier bundleIdentifier: String) -> JSONValue? {
        guard case .unavailable(let raw) = storedAppHUDProfiles[bundleIdentifier] else { return nil }
        return raw
    }

    var hasUnavailableAppHUDProfilesCollection: Bool {
        unavailableAppHUDProfilesCollection != nil
    }

    /// Recovery-only replacement of the complete profile storage boundary,
    /// including opaque entries or a future whole-collection representation.
    /// Ordinary editor saves must continue to use the typed three-way merge.
    mutating func replaceAppHUDProfileStorage(with source: Configuration) {
        storedAppHUDProfiles = source.storedAppHUDProfiles
        unavailableAppHUDProfilesCollection = source.unavailableAppHUDProfilesCollection
    }

    /// A new App HUD inherits every Global item in Global's order.
    func makeAppHUDProfileFromGlobal() -> AppHUDProfile {
        AppHUDProfile()
    }

    /// The App HUD resolved against the current Global: what the HUD shows, each
    /// item's origin and the items that do not fit. `nil` when there is no
    /// readable profile for the bundle identifier.
    func resolvedAppLayout(forBundleIdentifier bundleIdentifier: String) -> ResolvedAppLayout? {
        guard let profile = appHUDProfile(forBundleIdentifier: bundleIdentifier) else { return nil }
        return AppHUDResolver.resolve(global: globalHUDActionLayout, profile: profile)
    }

    /// Replaces the inheritance metadata of an existing readable App HUD while
    /// keeping its profile-level unknown fields. Returns `false` (and changes
    /// nothing) when the profile is missing or quarantined, or when the whole
    /// profile collection is unreadable. Create profiles with `setAppHUDProfile`.
    @discardableResult
    mutating func setAppHUDInheritance(
        _ rings: AppHUDRings,
        forBundleIdentifier bundleIdentifier: String
    ) -> Bool {
        guard unavailableAppHUDProfilesCollection == nil,
              var profile = appHUDProfile(forBundleIdentifier: bundleIdentifier) else { return false }
        profile.setRings(rings)
        storedAppHUDProfiles[bundleIdentifier] = .available(profile)
        return true
    }

    /// Repairs every readable inheriting App HUD after Global changed from
    /// `oldGlobal` to the current Global: overrides of deleted Global items
    /// become app-only and references to newly deleted IDs are removed from
    /// hidden items and custom orders. Quarantined entries and
    /// version 1 copies are left unchanged.
    mutating func repairAppHUDProfiles(afterGlobalChangeFrom oldGlobal: HUDActionLayout) {
        let newGlobal = globalHUDActionLayout
        for (bundleIdentifier, stored) in storedAppHUDProfiles {
            guard Self.isValidBundleIdentifier(bundleIdentifier),
                  case .available(let profile) = stored,
                  profile.isInheriting else { continue }
            let repaired = AppHUDResolver.repairAfterGlobalChange(
                profile: profile,
                oldGlobal: oldGlobal,
                newGlobal: newGlobal
            )
            if repaired != profile {
                storedAppHUDProfiles[bundleIdentifier] = .available(repaired)
            }
        }
    }

    /// Converts copied (version 1) profiles to inheritance metadata without
    /// changing what they show, then runs the load-time fallback repair.
    /// Idempotent: inheriting profiles are only repaired.
    private mutating func migrateAppHUDProfilesAfterDecode() {
        guard unavailableAppHUDProfilesCollection == nil else { return }
        let global = globalHUDActionLayout
        for (bundleIdentifier, stored) in storedAppHUDProfiles {
            guard Self.isValidBundleIdentifier(bundleIdentifier),
                  case .available(let profile) = stored,
                  !profile.isInheriting else { continue }
            storedAppHUDProfiles[bundleIdentifier] = .available(profile.migrated(global: global))
            migratedAppHUDProfilesOnLoad = true
        }
        repairAppHUDProfiles(afterGlobalChangeFrom: global)
    }

    @discardableResult
    mutating func setAppHUDProfile(
        _ profile: AppHUDProfile,
        forBundleIdentifier bundleIdentifier: String
    ) -> Bool {
        guard unavailableAppHUDProfilesCollection == nil,
              Self.isValidBundleIdentifier(bundleIdentifier) else { return false }
        storedAppHUDProfiles[bundleIdentifier] = .available(profile)
        return true
    }

    @discardableResult
    mutating func removeAppHUDProfile(forBundleIdentifier bundleIdentifier: String) -> Bool {
        guard unavailableAppHUDProfilesCollection == nil,
              Self.isValidBundleIdentifier(bundleIdentifier) else { return false }
        return storedAppHUDProfiles.removeValue(forKey: bundleIdentifier) != nil
    }

    func resolveHUD(
        route: HUDInvocationRoute,
        frontmostApp: FrontmostAppSnapshot,
        mousePlusBundleIdentifier: String
    ) -> ResolvedHUDProfile {
        guard route == .contextual else {
            return resolvedGlobal(
                route: route,
                targetApplication: frontmostApp,
                resolution: .globalRoute
            )
        }
        guard let bundleIdentifier = frontmostApp.bundleIdentifier,
              Self.isValidBundleIdentifier(bundleIdentifier) else {
            return resolvedGlobal(
                route: route,
                targetApplication: frontmostApp,
                resolution: .missingBundleIdentifier
            )
        }
        if bundleIdentifier == mousePlusBundleIdentifier {
            return resolvedGlobal(
                route: route,
                targetApplication: frontmostApp,
                resolution: .mousePlusFrontmost
            )
        }
        switch storedAppHUDProfiles[bundleIdentifier] {
        case .available(let profile):
            // Resolved once per invocation; the result is frozen in the
            // returned value, so a later Global save cannot change an open HUD.
            let resolved = AppHUDResolver.resolve(global: globalHUDActionLayout, profile: profile)
            return ResolvedHUDProfile(
                route: route,
                profileReference: .app(bundleIdentifier: bundleIdentifier),
                actionLayout: resolved.layout,
                targetApplication: frontmostApp,
                resolution: .exactAppMatch
            )
        case .unavailable:
            return resolvedGlobal(
                route: route,
                targetApplication: frontmostApp,
                resolution: .unavailableProfile
            )
        case nil:
            return resolvedGlobal(
                route: route,
                targetApplication: frontmostApp,
                resolution: .noMatchingProfile
            )
        }
    }

    private func resolvedGlobal(
        route: HUDInvocationRoute,
        targetApplication: FrontmostAppSnapshot,
        resolution: HUDProfileResolution
    ) -> ResolvedHUDProfile {
        ResolvedHUDProfile(
            route: route,
            profileReference: .global,
            actionLayout: globalHUDActionLayout,
            targetApplication: targetApplication,
            resolution: resolution
        )
    }

    private static func isValidBundleIdentifier(_ value: String) -> Bool {
        !value.isEmpty && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The app switcher originally shipped as a recognizable sample parent with
    /// fixed app children. Upgrade only that sample-shaped parent. Keep its old
    /// children encoded but inactive so migration never destroys a user's
    /// customized pinned-app payload.
    private mutating func migrateLegacySampleAppSwitcher() {
        guard let index = middle.firstIndex(where: { item in
            item.dynamicSource == .none
                && item.actionType == .appSwitch
                && item.actionData.isEmpty
                && item.label == "Apps"
                && item.icon == "square.grid.2x2"
                && item.subItems?.isEmpty == false
        }) else { return }
        middle[index].dynamicSource = .runningApps
    }
}

/// How a trigger binding interprets press/release events.
enum TriggerMode: String, Codable, Sendable {
    case holdRelease   // press → show ring; release → select hovered slice
    case tapToggle     // tap → show ring; ring stays open until user clicks a slice or taps trigger again
}

/// One trigger source binding — keyboard, mouse button, or unset.
enum TriggerBinding: Codable, Equatable, Sendable {
    case none
    case keyboard(keyCode: UInt16, modifiers: UInt, mode: TriggerMode)
    case mouseButton(buttonNumber: Int, mode: TriggerMode)

    var isActive: Bool {
        if case .none = self { return false }
        return true
    }
}

/// Trigger slots — contextual keyboard/mouse routes, a Global HUD keyboard
/// route, and the global "open Settings" hotkey — each independently configurable.
struct TriggersConfig: Codable, Sendable, Equatable {
    var keyboard: TriggerBinding
    var mouseButton: TriggerBinding
    var globalHUDShortcut: TriggerBinding

    /// Global shortcut that opens Settings/Preferences from anywhere. Unlike the ring
    /// triggers (which ship **unbound** and are set via onboarding / the Triggers tab),
    /// this ships **bound** to ⌥⌘, so a menu-bar-only app is always reachable even when
    /// the status-item icon fails to render (the M1 Max mystery) — it's the fallback
    /// way into Settings once the "Identify Input" auto-open was removed.
    var openSettings: TriggerBinding

    /// Opt-in three-finger trackpad tap that opens the ring in tap-toggle style. Off by
    /// default. A plain flag rather than a `TriggerBinding` case so older builds, which
    /// decode only the four binding keys, ignore it.
    var trackpadThreeFingerTap: Bool

    init(
        keyboard: TriggerBinding = .none,
        mouseButton: TriggerBinding = .none,
        globalHUDShortcut: TriggerBinding = .none,
        openSettings: TriggerBinding = TriggersConfig.defaultOpenSettings,
        trackpadThreeFingerTap: Bool = false
    ) {
        self.keyboard = keyboard
        self.mouseButton = mouseButton
        self.globalHUDShortcut = globalHUDShortcut
        self.openSettings = openSettings
        self.trackpadThreeFingerTap = trackpadThreeFingerTap
    }

    /// Decode-tolerant. `TriggersConfig` previously relied on synthesized `Codable`,
    /// which would throw `keyNotFound` on the new `openSettings` key — making every
    /// existing `config.json` (no such key) fail to decode and take the whole
    /// configuration down with it. Each field is `decodeIfPresent`-ed with a default
    /// instead, so old configs still load AND existing users inherit the ⌥⌘, hotkey.
    private enum CodingKeys: String, CodingKey {
        case keyboard, mouseButton, globalHUDShortcut, openSettings, trackpadThreeFingerTap
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        keyboard = try c.decodeIfPresent(TriggerBinding.self, forKey: .keyboard) ?? .none
        mouseButton = try c.decodeIfPresent(TriggerBinding.self, forKey: .mouseButton) ?? .none
        globalHUDShortcut = (try? c.decode(TriggerBinding.self, forKey: .globalHUDShortcut)) ?? .none
        openSettings = try c.decodeIfPresent(TriggerBinding.self, forKey: .openSettings) ?? TriggersConfig.defaultOpenSettings
        trackpadThreeFingerTap = try c.decodeIfPresent(Bool.self, forKey: .trackpadThreeFingerTap) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(keyboard, forKey: .keyboard)
        try c.encode(mouseButton, forKey: .mouseButton)
        try c.encode(globalHUDShortcut, forKey: .globalHUDShortcut)
        try c.encode(openSettings, forKey: .openSettings)
        try c.encode(trackpadThreeFingerTap, forKey: .trackpadThreeFingerTap)
    }

    /// Out-of-the-box global Settings hotkey: ⌥⌘, (comma = keyCode 43). Mode is
    /// irrelevant — the monitor reacts only to key-down.
    static let defaultOpenSettings: TriggerBinding = .keyboard(
        keyCode: 43,                       // comma
        modifiers: (1 << 19) | (1 << 20),  // ⌥ option (1<<19) | ⌘ command (1<<20)
        mode: .holdRelease
    )

    /// Ring triggers ship **unbound** (set via onboarding / the Triggers tab); the
    /// Settings hotkey ships bound. A saved `config.json` always overrides all of this
    /// at load, so this governs only a fresh install / a config missing these keys.
    ///
    /// (The ring triggers previously hard-coded an F5 + middle-click test pair; removed
    /// 2026-05-31 once the Triggers tab + onboarding became the intended binding path.)
    static let `default` = TriggersConfig()
}

/// Decode-only helper for pre-2026-04-29 config JSON (`hotkey: { keyCode, modifiers }`).
private struct LegacyHotkeyConfig: Codable {
    let keyCode: UInt16
    let modifiers: UInt
}

/// Visual appearance settings.
///
/// Band-edge radii (`deadZone`/`innerEdge`/`middleEdge`/`outerEdge` = r0…r3) drive
/// the concentric ring geometry (see `IMPLEMENTATION_PLAN.md` §2.1). Defaults match
/// the plan: r0=24, r1=78, r2=150, r3=224. Expose them to `RadialGeometry` via the
/// `bandRadii` bridge.
///
/// `init(from:)` is custom and `decodeIfPresent`s every field with its default, so
/// older config JSON (which lacks the new keys, or even all of them) decodes without
/// throwing. `ringRadius`/`itemSize` are legacy/no-longer-referenced fields retained
/// in the canonical encoding; they have no effect on the ring.
struct AppearanceConfig: Codable, Equatable {
    // Legacy fields (unused by the concentric ring; retained for decode round-trip).
    var ringRadius: Double
    var itemSize: Double

    // Band-edge radii (r0…r3). See §2.1.
    var deadZone: Double      // r0
    var innerEdge: Double     // r1
    var middleEdge: Double    // r2
    var outerEdge: Double     // r3

    /// Opacity applied to wedges off the live branch when something is expanded (§2.3).
    var dimOpacity: Double
    /// Also keep the inner wedge aligned with the expanded middle wedge lit (§2.3).
    var keepSpokeLit: Bool

    /// Canonical role-based motion preferences. The computed legacy properties
    /// below keep existing runtime and Settings call sites source-compatible while
    /// later waves migrate them to semantic roles.
    var motion: HUDMotionConfiguration

    var animationEnabled: Bool {
        get { motion.isEnabled }
        set { motion.isEnabled = newValue }
    }

    var animationDuration: Double {
        get { motion.baseDuration }
        set { motion.baseDuration = newValue }
    }

    init(
        ringRadius: Double = 120,
        itemSize: Double = 60,
        deadZone: Double = 24,
        innerEdge: Double = 78,
        middleEdge: Double = 150,
        outerEdge: Double = 224,
        dimOpacity: Double = 0.30,
        keepSpokeLit: Bool = false,
        animationEnabled: Bool = true,
        animationDuration: Double = 0.15,
        motion: HUDMotionConfiguration? = nil
    ) {
        self.ringRadius = ringRadius
        self.itemSize = itemSize
        self.deadZone = deadZone
        self.innerEdge = innerEdge
        self.middleEdge = middleEdge
        self.outerEdge = outerEdge
        self.dimOpacity = dimOpacity
        self.keepSpokeLit = keepSpokeLit
        self.motion = motion ?? HUDMotionConfiguration(
            isEnabled: animationEnabled,
            baseDuration: animationDuration
        )
    }

    private enum CodingKeys: String, CodingKey {
        case ringRadius, itemSize
        case deadZone, innerEdge, middleEdge, outerEdge
        case dimOpacity, keepSpokeLit
        case animationEnabled, animationDuration
        case motion
    }

    /// Tolerant decode: every field falls back to its default if absent, so old
    /// (and partial) appearance dicts decode without throwing.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppearanceConfig.default
        ringRadius        = try c.decodeIfPresent(Double.self, forKey: .ringRadius) ?? d.ringRadius
        itemSize          = try c.decodeIfPresent(Double.self, forKey: .itemSize) ?? d.itemSize
        deadZone          = try c.decodeIfPresent(Double.self, forKey: .deadZone) ?? d.deadZone
        innerEdge         = try c.decodeIfPresent(Double.self, forKey: .innerEdge) ?? d.innerEdge
        middleEdge        = try c.decodeIfPresent(Double.self, forKey: .middleEdge) ?? d.middleEdge
        outerEdge         = try c.decodeIfPresent(Double.self, forKey: .outerEdge) ?? d.outerEdge
        dimOpacity        = try c.decodeIfPresent(Double.self, forKey: .dimOpacity) ?? d.dimOpacity
        keepSpokeLit      = try c.decodeIfPresent(Bool.self, forKey: .keepSpokeLit) ?? d.keepSpokeLit
        if let decodedMotion = try? c.decode(HUDMotionConfiguration.self, forKey: .motion) {
            motion = decodedMotion
        } else {
            // Legacy configuration: preserve the user's master switch and response
            // value while adopting the v1 defaults for each newly introduced role.
            motion = HUDMotionConfiguration(
                isEnabled: (try? c.decode(Bool.self, forKey: .animationEnabled))
                    ?? d.motion.isEnabled,
                baseDuration: (try? c.decode(Double.self, forKey: .animationDuration))
                    ?? d.motion.baseDuration
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ringRadius, forKey: .ringRadius)
        try container.encode(itemSize, forKey: .itemSize)
        try container.encode(deadZone, forKey: .deadZone)
        try container.encode(innerEdge, forKey: .innerEdge)
        try container.encode(middleEdge, forKey: .middleEdge)
        try container.encode(outerEdge, forKey: .outerEdge)
        try container.encode(dimOpacity, forKey: .dimOpacity)
        try container.encode(keepSpokeLit, forKey: .keepSpokeLit)
        try container.encode(motion, forKey: .motion)
    }

    /// Bridge the four band-edge fields into `RadialGeometry`'s `BandRadii`
    /// (Double → CGFloat). Invariant expected by the geometry: r0 < r1 < r2 < r3.
    var bandRadii: BandRadii {
        BandRadii(
            r0: CGFloat(deadZone),
            r1: CGFloat(innerEdge),
            r2: CGFloat(middleEdge),
            r3: CGFloat(outerEdge)
        )
    }

    static let `default` = AppearanceConfig()
}

/// Interaction behavior settings.
/// `holdToActivate` / `tapToActivate` are legacy app-wide toggles; W4 obsoletes them
/// in favor of the per-binding `TriggerMode` carried inside each `TriggerBinding`.
struct BehaviorConfig: Codable, Equatable {
    var holdToActivate: Bool
    var tapToActivate: Bool
    var dismissOnClickOutside: Bool
    var dismissOnEscape: Bool

    static let `default` = BehaviorConfig(
        holdToActivate: true,
        tapToActivate: true,
        dismissOnClickOutside: true,
        dismissOnEscape: true
    )
}
