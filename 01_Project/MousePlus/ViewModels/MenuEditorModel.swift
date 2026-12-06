//
//  MenuEditorModel.swift
//  MousePlus
//
//  The Menu Items editor's working-state model.
//
//  Holds editable working copies of the two rings (inner + middle) that the
//  dedicated editor window mutates. Persistence and live-apply are wired up by
//  other tasks — this type performs pure model logic only (no ConfigurationService,
//  no AppDelegate, no views, no timers).
//

import AppKit
import SwiftUI
import Observation

// MARK: - Supporting Types

/// Which ring band a slot lives in.
enum EditorBand: Hashable {
    case inner
    case middle
}

/// Identifies the currently selected slot in the editor.
///
/// - `subItemID == nil` → a top-level slot in `band`.
/// - `subItemID != nil` → a sub-item (outer arc) of the middle item `itemID`.
struct SlotSelection: Hashable {
    /// The band the (top-level) slot lives in. Sub-items always belong to `.middle`.
    var band: EditorBand

    /// The top-level item. For sub-item editing this is the parent middle item.
    var itemID: UUID?

    /// The sub-item being edited, if any.
    var subItemID: UUID?
}

extension EditorBand {
    /// The resolver's band for this editor band.
    var ringBand: Band {
        switch self {
        case .inner: .inner
        case .middle: .middle
        }
    }
}

/// An App HUD's edits in the shape `AppHUDResolver.diff` consumes.
struct AppHUDEditState: Equatable {
    /// The complete edited rings, not-shown items included. Pass as `edited:`.
    var edited: HUDActionLayout
    /// The editor's origin per item. Pass as `origins:`.
    var origins: [UUID: ItemOrigin]
    var originsByBand: [Band: [UUID: ItemOrigin]]
    /// The Global layout the editor was loaded against.
    var global: HUDActionLayout
    var lockedBands: Set<Band>
    var customOrderBands: Set<Band>
}

/// The editor's App HUD inheritance state (private to `MenuEditorModel`).
private struct InheritanceState {
    var global: HUDActionLayout
    var originsByBand: [Band: [UUID: ItemOrigin]]
    var notShown: [EditorBand: [RingMenuItem]]
    var lockedBands: Set<Band>
    var storedOrderBands: Set<Band>

    func globalItems(_ band: EditorBand) -> [RingMenuItem] {
        band == .inner ? global.inner : global.middle
    }
}

// MARK: - MenuEditorModel

/// Editor working-state for the Menu Items editor window.
///
/// The UI mutates this model freely; a later task merges the edited rings back
/// into the persisted `Configuration` via ``merged(into:)``.
///
/// ### Invariants enforced here
/// 1. **Inner ring is symbol-only + direct-only** — inner items never carry
///    `subItems` (always `nil`). Enforced by ``enforceInnerInvariants()`` after
///    every mutation to `inner`.
/// 2. **Depth cap 3 / sub-items only on middle** — only middle items may carry
///    sub-items, and sub-items never nest further. Guaranteed by simply not
///    exposing any API to add sub-items to inner items or to nest deeper.
/// 3. **8-spoke cap (per band)** — ``addItem(to:)`` is a no-op once its band has
///    8 items (``atCap(for:)``). The cap is per-band because the shared spoke
///    count is `min(8, max(inner, middle))` — the shorter band growing never
///    pushes N past 8, so it must not be blocked by the longer band being full.
/// 4. **Type-consistent payload** — `actionData`'s meaning is defined by
///    `actionType` (bundle id / `SnapZone` raw value / shell command). When a
///    binding write changes the type but carries the old payload along unchanged,
///    the setters reset `actionData` to the new type's default so the runtime
///    never silently no-ops on a payload minted for a different type.
///
/// All lookups are by `id` (never by cached index) so the editor cannot trap on
/// an index-out-of-range when items are added/removed concurrently with binding writes.
@MainActor
@Observable
final class MenuEditorModel {

    // MARK: State

    /// Working copy of the inner ring (symbol-only quick actions).
    var inner: [RingMenuItem] {
        get { workingInner }
        set { if !followsGlobal(.inner) { workingInner = newValue } }
    }
    private var workingInner: [RingMenuItem] {
        didSet { if workingInner != oldValue { ringContentDidChange() } }
    }

    /// Working copy of the middle ring (primary actions, may drill into sub-items).
    var middle: [RingMenuItem] {
        get { workingMiddle }
        set { if !followsGlobal(.middle) { workingMiddle = newValue } }
    }
    private var workingMiddle: [RingMenuItem] {
        didSet { if workingMiddle != oldValue { ringContentDidChange() } }
    }

    /// Working copy of menu/ring HUD layout and appearance customization.
    var hudCustomization: HUDCustomization {
        didSet { if hudCustomization != oldValue { contentDidChange() } }
    }

    /// The owner receives completed property writes synchronously, independent
    /// of whether a SwiftUI pane is mounted or has rendered the new value.
    /// The callback must read content only; it must not mutate this model.
    @ObservationIgnored var onContentChange: (() -> Void)?
    @ObservationIgnored private var isLoadingContent = false

    private func contentDidChange() {
        guard !isLoadingContent else { return }
        onContentChange?()
    }

    /// Ring writes notify synchronously only while editing Global. In an App HUD
    /// a ring write and its origin bookkeeping land in separate steps, so the
    /// owner merges after both, via the pane's `inheritanceEditState` observation.
    private func ringContentDidChange() {
        guard inheritance == nil else { return }
        contentDidChange()
    }

    /// The currently selected editor slot, if any.
    var selection: SlotSelection?

    /// Which band the editor UI is currently focused on.
    var activeBand: EditorBand = .middle

    /// App HUD inheritance state; `nil` while editing Global (AC13).
    private var inheritance: InheritanceState?

    // MARK: Init

    /// Create the model from working copies of the two rings.
    ///
    /// `RingMenuItem` is a value-type struct, so assigning the arrays already
    /// makes independent copies — edits here never touch the caller's arrays.
    init(
        inner: [RingMenuItem],
        middle: [RingMenuItem],
        hudCustomization: HUDCustomization = .default
    ) {
        workingInner = inner
        workingMiddle = middle
        self.hudCustomization = hudCustomization
        enforceInnerInvariants()
        normalizeSnapPayloads()
    }

    /// Replace the working rings from a full configuration.
    ///
    /// Save reconciliation preserves the selected UUID when it still exists so
    /// an autosave cannot tear down the active editor form (and its keyboard
    /// focus). Initial/recovery loads keep the default clearing behavior.
    func load(from config: Configuration, preservingSelection: Bool = false) {
        load(
            actionLayout: config.globalHUDActionLayout,
            hudCustomization: config.hudCustomization,
            preservingSelection: preservingSelection
        )
    }

    /// Replace the working action layout while continuing to edit the one
    /// global HUD-customization value shared by every profile.
    func load(
        actionLayout: HUDActionLayout,
        hudCustomization: HUDCustomization,
        preservingSelection: Bool = false,
        normalizeStoredValues: Bool = true
    ) {
        // A profile load replaces all three values as one owner-driven update;
        // none of its intermediate states represents a user edit.
        isLoadingContent = true
        defer { isLoadingContent = false }
        let previousSelection = preservingSelection ? selection : nil
        inheritance = nil
        inner = actionLayout.inner
        middle = actionLayout.middle
        self.hudCustomization = hudCustomization
        if normalizeStoredValues {
            enforceInnerInvariants()
            normalizeSnapPayloads()
        }
        selection = previousSelection.flatMap(validSelection)
    }

    /// Load either Global or one App HUD resolved against Global.
    ///
    /// - `resolved == nil` edits Global: exactly
    ///   ``load(actionLayout:hudCustomization:preservingSelection:normalizeStoredValues:)``
    ///   with `global` (AC13).
    /// - Otherwise the editor shows `resolved.layout`, keeps `resolved.notShown`
    ///   aside and tracks each item's origin. `global` is the layout `resolved`
    ///   was resolved against; Revert to Global, Show and Revert Order use it.
    func load(
        resolved: ResolvedAppLayout?,
        global: HUDActionLayout,
        hudCustomization: HUDCustomization,
        preservingSelection: Bool = false,
        normalizeStoredValues: Bool = true
    ) {
        guard let resolved else {
            load(
                actionLayout: global,
                hudCustomization: hudCustomization,
                preservingSelection: preservingSelection,
                normalizeStoredValues: normalizeStoredValues
            )
            return
        }
        load(
            actionLayout: resolved.layout,
            hudCustomization: hudCustomization,
            preservingSelection: preservingSelection,
            normalizeStoredValues: false
        )
        func loadedOrigins(_ band: Band, shown: [RingMenuItem]) -> [UUID: ItemOrigin] {
            if let origins = resolved.originsByBand[band] { return origins }
            let ids = Set((shown + (resolved.notShown[band] ?? [])).map(\.id))
            return resolved.origins.filter { ids.contains($0.key) }
        }
        inheritance = InheritanceState(
            global: global,
            originsByBand: [
                .inner: loadedOrigins(.inner, shown: inner),
                .middle: loadedOrigins(.middle, shown: middle),
            ],
            notShown: [
                .inner: resolved.notShown[.inner] ?? [],
                .middle: resolved.notShown[.middle] ?? [],
            ],
            lockedBands: resolved.lockedBands,
            storedOrderBands: resolved.customOrderBands
        )
        if normalizeStoredValues {
            enforceInnerInvariants()
            normalizeSnapPayloads()
            selection = selection.flatMap(validSelection)
        }
    }

    var actionLayout: HUDActionLayout {
        HUDActionLayout(inner: inner, middle: middle)
    }

    private func validSelection(_ selection: SlotSelection) -> SlotSelection? {
        let items = selection.band == .inner ? inner : middle
        guard let itemID = selection.itemID,
              let parent = items.first(where: { $0.id == itemID }) else { return nil }
        guard let subItemID = selection.subItemID else { return selection }
        guard selection.band == .middle,
              parent.subItems?.contains(where: { $0.id == subItemID }) == true else { return nil }
        return selection
    }

    // MARK: Computed

    /// Number of spokes (pie slices) the menu will render, clamped 1...8.
    var spokeCount: Int {
        RadialGeometry.spokeCount(innerCount: inner.count, middleCount: middle.count)
    }

    /// Spokes currently consumed by the larger of the two rings (for "N of 8 used").
    var spokesUsed: Int {
        max(inner.count, middle.count)
    }

    /// Whether the 8-spoke cap has been reached by the LARGER band (drives the
    /// "N of 8" readout). Not an add-gate: use ``atCap(for:)`` for that — the
    /// shorter band may legally grow until it reaches 8 itself, since
    /// `N = min(8, max(inner, middle))` doesn't change when the non-max band adds.
    var atSpokeCap: Bool {
        spokesUsed >= 8
    }

    /// Whether `band` itself is full (8 items) and may not receive another item.
    func atCap(for band: EditorBand) -> Bool {
        self[keyPath: arrayKeyPath(for: band)].count >= 8
    }

    /// Generous cap on sub-items (outer arc) per middle item. High enough to hold
    /// the 10-zone Snap default with headroom, but bounded so the outer arc — which
    /// saturates the full circle near 3·N wedges — can't be packed into unhittable
    /// slivers. Gates ``addSubItem(toMiddle:)`` (the UI also disables the button).
    static let maxSubItems = 12

    /// Whether the middle item `parentID` has reached ``maxSubItems`` sub-items.
    func subItemsAtCap(for parentID: UUID) -> Bool {
        guard let parent = middle.first(where: { $0.id == parentID }) else { return false }
        return (parent.subItems?.count ?? 0) >= Self.maxSubItems
    }

    // MARK: - Identity-keyed safe bindings
    //
    // The UI must NEVER index these arrays by position. These id-keyed bindings
    // look items up by `id` on both read and write; if the item has been removed,
    // the getter returns a harmless placeholder and the setter is a no-op — so a
    // stale binding can never trap.

    /// A harmless placeholder returned when an item lookup fails, so getters never trap.
    private static let placeholder = RingMenuItem(label: "", icon: "", actionType: .custom)

    /// Binding to a TOP-LEVEL item (inner or middle) identified by `id`.
    ///
    /// Returns `nil` if the item is no longer present. The returned binding's own
    /// closures remain crash-safe even if the item disappears after creation.
    func binding(forItem id: UUID, band: EditorBand) -> Binding<RingMenuItem>? {
        let keyPath = arrayKeyPath(for: band)
        guard self[keyPath: keyPath].contains(where: { $0.id == id }) else { return nil }

        return Binding(
            get: { [weak self] in
                guard let self else { return Self.placeholder }
                return self[keyPath: keyPath].first(where: { $0.id == id }) ?? Self.placeholder
            },
            set: { [weak self] newValue in
                guard let self, !self.followsGlobal(band) else { return }
                guard let index = self[keyPath: keyPath].firstIndex(where: { $0.id == id }) else { return }
                let old = self[keyPath: keyPath][index]
                self[keyPath: keyPath][index] = Self.normalizingTypeSwitch(old: old, new: newValue)
                // Re-assert inner invariants if we just wrote to the inner ring.
                if band == .inner { self.enforceInnerInvariants() }
                // A write that changes nothing (a SwiftUI echo) must not customize.
                if self[keyPath: keyPath][index] != old { self.markEdited(id, band: band) }
            }
        )
    }

    /// Binding to a SUB-ITEM (outer arc) of the middle item `parentID`, identified by `id`.
    ///
    /// Returns `nil` if the parent or sub-item is gone. The binding's closures are
    /// crash-safe — a missing parent/sub-item makes the setter a no-op.
    func binding(forSubItem id: UUID, ofMiddle parentID: UUID) -> Binding<RingMenuItem>? {
        guard let parent = middle.first(where: { $0.id == parentID }),
              parent.subItems?.contains(where: { $0.id == id }) == true else {
            return nil
        }

        return Binding(
            get: { [weak self] in
                guard let self,
                      let parent = self.middle.first(where: { $0.id == parentID }),
                      let sub = parent.subItems?.first(where: { $0.id == id }) else {
                    return Self.placeholder
                }
                return sub
            },
            set: { [weak self] newValue in
                guard let self, !self.followsGlobal(.middle),
                      let parentIndex = self.middle.firstIndex(where: { $0.id == parentID }),
                      let subIndex = self.middle[parentIndex].subItems?.firstIndex(where: { $0.id == id }),
                      let old = self.middle[parentIndex].subItems?[subIndex] else {
                    return
                }
                let normalized = Self.normalizingTypeSwitch(old: old, new: newValue)
                self.middle[parentIndex].subItems?[subIndex] = normalized
                if normalized != old { self.markEdited(parentID, band: .middle) }
            }
        )
    }

    /// AppKit color-well binding tied to one stable item identity. A stale control
    /// can therefore never write into whichever item is selected afterward.
    func colorBinding(
        forItem id: UUID,
        band: EditorBand,
        role: RingMenuItem.ColorRole
    ) -> Binding<NSColor?>? {
        guard let item = binding(forItem: id, band: band) else { return nil }
        return appKitColorBinding(item: item, role: role)
    }

    /// Identity-safe color binding for an outer/sub-item.
    func colorBinding(
        forSubItem id: UUID,
        ofMiddle parentID: UUID,
        role: RingMenuItem.ColorRole
    ) -> Binding<NSColor?>? {
        guard let item = binding(forSubItem: id, ofMiddle: parentID) else { return nil }
        return appKitColorBinding(item: item, role: role)
    }

    /// Resolves the same item -> ring -> menu -> application chain used by the HUD.
    /// Requested and rendered values remain separate so the editor can explain a
    /// contrast substitution without overwriting the configured color.
    func colorResolution(
        for item: RingMenuItem,
        selection: SlotSelection,
        application: HUDColorResolver.Overrides? = nil,
        backdrop: HUDColor? = nil
    ) -> HUDColorResolver.Resolution {
        let appearance: HUDRingAppearance
        if selection.subItemID != nil {
            appearance = hudCustomization.outerAppearance
        } else {
            appearance = selection.band == .inner
                ? hudCustomization.inner.appearance
                : hudCustomization.middle.appearance
        }
        return HUDColorResolver.resolve(
            application: application ?? Self.editorApplicationColors,
            menu: .init(wedge: hudCustomization.wedgeColor, icon: hudCustomization.iconColor),
            ring: .init(wedge: appearance.wedgeColor, icon: appearance.iconColor),
            item: .init(wedge: item.wedgeColor, icon: item.iconColor),
            backdrop: backdrop ?? Self.editorBackdropColor
        )
    }

    private func appKitColorBinding(
        item: Binding<RingMenuItem>,
        role: RingMenuItem.ColorRole
    ) -> Binding<NSColor?> {
        Binding(
            get: { item.wrappedValue.color(for: role)?.nsColor },
            set: { newColor in
                var value = item.wrappedValue
                if let newColor {
                    // A failed sRGB conversion rejects the edit and preserves the
                    // previous requested value, per the persistence contract.
                    guard let converted = HUDColor(nsColor: newColor) else { return }
                    value.setColor(converted, for: role)
                } else {
                    value.setColor(nil, for: role)
                }
                item.wrappedValue = value
            }
        )
    }

    private static var editorApplicationColors: HUDColorResolver.Overrides {
        let secondary = HUDColor(nsColor: .secondaryLabelColor)
            ?? HUDColor(red: 0.5, green: 0.5, blue: 0.5)
        return .init(
            wedge: HUDColor(red: secondary.red, green: secondary.green, blue: secondary.blue, alpha: 0.2),
            icon: HUDColor(nsColor: .labelColor) ?? .white
        )
    }

    private static var editorBackdropColor: HUDColor {
        HUDColor(nsColor: .windowBackgroundColor) ?? .black
    }

    // MARK: - Mutation API

    /// Append a new blank top-level item to `band` and select it.
    ///
    /// No-op when ``atCap(for:)`` says that band is full (the UI also disables
    /// the button — invariant 3). The cap is per-band: middle at 8 must not
    /// block inner from growing toward 8.
    func addItem(to band: EditorBand) {
        guard !followsGlobal(band), !atCap(for: band) else { return }

        // Inner items are symbol-only and never carry sub-items (invariant 1).
        let newItem = RingMenuItem(
            label: band == .inner ? "" : "New",
            icon: "questionmark",
            actionType: .custom
        )

        switch band {
        case .inner:
            inner.append(newItem)
            enforceInnerInvariants()
        case .middle:
            middle.append(newItem)
        }
        inheritance?.originsByBand[band.ringBand, default: [:]][newItem.id] = .appOnly

        selection = SlotSelection(band: band, itemID: newItem.id, subItemID: nil)
    }

    /// Remove the currently selected item (top-level or sub-item) by id and
    /// repoint the selection sensibly.
    ///
    /// In an App HUD, a top-level item with a Global ID (inherited or
    /// customized) is hidden: it leaves the ring and appears in
    /// ``hiddenItems``, and Global is untouched. A customized item's app copy is
    /// dropped, so Show brings back the Global item. An app-only item is
    /// deleted. In Global every removal deletes.
    func removeSelectedItem() {
        guard let selection, !followsGlobal(selection.band) else { return }

        // Sub-item removal.
        if let subItemID = selection.subItemID, let parentID = selection.itemID {
            removeSubItem(subItemID, fromMiddle: parentID)
            return
        }

        // Top-level removal.
        guard let itemID = selection.itemID else { return }
        let band = selection.band
        let keyPath = arrayKeyPath(for: band)

        guard let index = self[keyPath: keyPath].firstIndex(where: { $0.id == itemID }) else {
            self.selection = nil
            return
        }

        self[keyPath: keyPath].remove(at: index)
        if band == .inner { enforceInnerInvariants() }
        if inheritance != nil {
            inheritance?.originsByBand[band.ringBand]?[itemID] = nil
            // A Global ID now missing from the ring resolves as hidden; a
            // not-shown item moves up into the freed slot.
            reresolve(band) { _ in }
        }

        // Repoint: prefer the item that shifted into this slot, else the previous,
        // else clear selection if the band is now empty.
        let array = self[keyPath: keyPath]
        if array.isEmpty {
            self.selection = nil
        } else {
            let newIndex = min(index, array.count - 1)
            self.selection = SlotSelection(band: band, itemID: array[newIndex].id, subItemID: nil)
        }
    }

    /// Move a top-level item circularly within its band (offset `-1` / `+1`).
    ///
    /// Offsets are reduced before index arithmetic so even extreme values cannot
    /// overflow. Missing identities and empty bands remain safe no-ops.
    ///
    /// In an App HUD, a move that changes the relative order of Global-linked
    /// items gives the band its own order (``hasCustomOrder(band:)``); moving
    /// only an app-only item just changes the item it follows.
    func moveItem(id: UUID, in band: EditorBand, by offset: Int) {
        guard !followsGlobal(band) else { return }
        let keyPath = arrayKeyPath(for: band)
        let count = self[keyPath: keyPath].count
        guard count > 0,
              let index = self[keyPath: keyPath].firstIndex(where: { $0.id == id }) else { return }

        let normalizedOffset = offset % count
        let target: Int
        if normalizedOffset >= 0 {
            let distanceToEnd = count - index
            target = normalizedOffset >= distanceToEnd
                ? normalizedOffset - distanceToEnd
                : index + normalizedOffset
        } else {
            let magnitude = -normalizedOffset
            target = magnitude > index
                ? count - (magnitude - index)
                : index - magnitude
        }
        guard target != index else { return }

        let item = self[keyPath: keyPath].remove(at: index)
        self[keyPath: keyPath].insert(item, at: target)
    }

    /// Append a blank sub-item to the middle item `parentID` and select it.
    ///
    /// Creates the `subItems` array if it was `nil`. Only middle items may carry
    /// sub-items (invariant 2); there is deliberately no inner equivalent.
    func addSubItem(toMiddle parentID: UUID) {
        guard !followsGlobal(.middle),
              let parentIndex = middle.firstIndex(where: { $0.id == parentID }) else { return }
        guard !subItemsAtCap(for: parentID) else { return }   // invariant 3, outer band

        let newSub = RingMenuItem(label: "New", icon: "questionmark", actionType: .custom)
        if middle[parentIndex].subItems == nil {
            middle[parentIndex].subItems = [newSub]
        } else {
            middle[parentIndex].subItems?.append(newSub)
        }
        markEdited(parentID, band: .middle)

        selection = SlotSelection(band: .middle, itemID: parentID, subItemID: newSub.id)
    }

    /// Remove a sub-item from the middle item `parentID`, repointing selection.
    func removeSubItem(_ id: UUID, fromMiddle parentID: UUID) {
        guard !followsGlobal(.middle),
              let parentIndex = middle.firstIndex(where: { $0.id == parentID }),
              let subIndex = middle[parentIndex].subItems?.firstIndex(where: { $0.id == id }) else {
            return
        }

        middle[parentIndex].subItems?.remove(at: subIndex)

        // If the array is now empty, normalize it back to nil so `hasSubItems` is false.
        if middle[parentIndex].subItems?.isEmpty == true {
            middle[parentIndex].subItems = nil
        }

        // A `.windowSnap` parent that just lost its last sub-item is now a DIRECT
        // snap item with no zone — give it a real one so it doesn't silently no-op
        // while the detail form claims "Left" (invariant 4).
        normalizeSnapPayloads()
        markEdited(parentID, band: .middle)

        // Repoint selection to the parent middle item.
        selection = SlotSelection(band: .middle, itemID: parentID, subItemID: nil)
    }

    /// Reset both rings to the built-in defaults and clear selection.
    func resetToDefaults() {
        inner = RingMenuItem.sampleInnerItems
        middle = RingMenuItem.sampleItems
        selection = nil
        enforceInnerInvariants()
        normalizeSnapPayloads()
    }

    // MARK: - App HUD inheritance
    //
    // Everything here is inert while editing Global (`inheritance == nil`):
    // queries return empty values and actions are no-ops (AC13). Hidden items
    // and custom order are derived from the edited ring exactly the way
    // `AppHUDResolver.diff` derives them, so what the editor shows is what a
    // save stores.

    /// Whether an App HUD (rather than Global) is loaded.
    var isEditingAppHUD: Bool { inheritance != nil }

    func followsGlobal(_ band: EditorBand) -> Bool {
        inheritance?.lockedBands.contains(band.ringBand) == true
    }

    /// Locking replaces this ring's complete working copy, including overflow.
    /// Unlocking keeps that exact copy as ordinary inherited items.
    func setFollowsGlobal(_ value: Bool, for band: EditorBand) {
        guard inheritance != nil, value != followsGlobal(band) else { return }
        if value {
            reresolve(band) { $0 = RingInheritance(followsGlobal: true) }
        } else {
            inheritance?.lockedBands.remove(band.ringBand)
        }
    }

    /// Describe the unsaved and saved choices that turning on this switch would discard.
    func globalRingConfirmation(for band: EditorBand) -> String? {
        guard let state = inheritance, !followsGlobal(band) else { return nil }
        let ring = workingInheritance(for: band, state: state)
        let counts = [
            (ring.overrides.count, "customized item"),
            (ring.hidden.count, "hidden item"),
            (ring.appOnly.count, "app-only item"),
            (ring.customOrder == nil ? 0 : 1, "custom order"),
        ]
        let changes = counts.compactMap { count, name in
            count > 0 ? "\(count) \(name)\(count == 1 ? "" : "s")" : nil
        }
        guard !changes.isEmpty else { return nil }
        let ringName = band == .inner ? "inner" : "middle"
        return "This will remove \(changes.formatted(.list(type: .and))) from this app’s \(ringName) ring."
    }

    /// ID-only projection for existing clients. Per-band editors use `origin(of:band:)`
    /// because an imported Global layout can use the same UUID in both rings.
    var origins: [UUID: ItemOrigin] {
        guard let byBand = inheritance?.originsByBand else { return [:] }
        return (byBand[.inner] ?? [:]).merging(byBand[.middle] ?? [:]) { inner, _ in inner }
    }

    /// Where a top-level item comes from; `nil` in Global or for an unknown ID.
    func origin(of id: UUID, band: EditorBand? = nil) -> ItemOrigin? {
        guard let band = band ?? editorBand(for: id) else { return nil }
        return inheritance?.originsByBand[band.ringBand]?[id]
    }

    private func editorBand(for id: UUID) -> EditorBand? {
        guard let inheritance else { return nil }
        if let selection, selection.itemID == id { return selection.band }
        return [EditorBand.inner, .middle].first { inheritance.originsByBand[$0.ringBand]?[id] != nil }
    }

    /// IDs of customized items, for the ring preview's dot.
    var customizedItemIDs: Set<UUID> {
        customizedItemIDs(band: .inner).union(customizedItemIDs(band: .middle))
    }

    func customizedItemIDs(band: EditorBand) -> Set<UUID> {
        guard let origins = inheritance?.originsByBand[band.ringBand] else { return [] }
        return Set(origins.compactMap { $0.value == .customized ? $0.key : nil })
    }

    /// Global items hidden in this App HUD (inner first, then middle, each in
    /// Global order). Empty in Global.
    var hiddenItems: [RingMenuItem] {
        hiddenItems(band: .inner) + hiddenItems(band: .middle)
    }

    /// Global items of `band` that are hidden in this App HUD.
    func hiddenItems(band: EditorBand) -> [RingMenuItem] {
        guard let inheritance else { return [] }
        let present = Set(fullRing(band: band).map(\.id))
        var seen = Set<UUID>()
        return inheritance.globalItems(band).filter {
            !present.contains($0.id) && seen.insert($0.id).inserted
        }
    }

    /// An explicit saved order stays custom even if Global later matches it.
    /// An unsaved move is custom when the Global-linked items change order.
    func hasCustomOrder(band: EditorBand) -> Bool {
        guard let inheritance, !followsGlobal(band) else { return false }
        if inheritance.storedOrderBands.contains(band.ringBand) { return true }
        let global = inheritance.globalItems(band)
        let globalIDs = Set(global.map(\.id))
        var linkedOrder: [UUID] = []
        var linked = Set<UUID>()
        for item in fullRing(band: band) where globalIDs.contains(item.id) && linked.insert(item.id).inserted {
            linkedOrder.append(item.id)
        }
        var globalOrder: [UUID] = []
        var seen = Set<UUID>()
        for item in global where linked.contains(item.id) && seen.insert(item.id).inserted {
            globalOrder.append(item.id)
        }
        return linkedOrder != globalOrder
    }

    /// Items of `band` beyond the ring capacity, in resolved order. They are
    /// not editable here but stay part of the ring. Empty in Global.
    func notShown(band: EditorBand) -> [RingMenuItem] {
        inheritance?.notShown[band] ?? []
    }

    /// The complete edited ring: the shown items followed by the not-shown ones.
    /// In Global this is just the band's items.
    func fullRing(band: EditorBand) -> [RingMenuItem] {
        self[keyPath: arrayKeyPath(for: band)] + notShown(band: band)
    }

    /// What `AppHUDResolver.diff(edited:previous:global:origins:)` needs to turn
    /// this App HUD's edits back into storage; `nil` in Global.
    var inheritanceEditState: AppHUDEditState? {
        guard let inheritance else { return nil }
        let customOrders = [EditorBand.inner, .middle].filter { hasCustomOrder(band: $0) }
        return AppHUDEditState(
            edited: HUDActionLayout(inner: fullRing(band: .inner), middle: fullRing(band: .middle)),
            origins: origins,
            originsByBand: inheritance.originsByBand,
            global: inheritance.global,
            lockedBands: inheritance.lockedBands,
            customOrderBands: Set(customOrders.map(\.ringBand))
        )
    }

    /// Detach an inherited item as an app copy, even with identical content
    /// (AC12a). No-op for customized or app-only items and in Global.
    func customize(id: UUID, band: EditorBand? = nil) {
        guard let band = band ?? editorBand(for: id), !followsGlobal(band) else { return }
        markEdited(id, band: band)
    }

    /// Replace a customized item with the current Global item and follow Global
    /// again (AC3). No-op for an item without a Global ID and in Global.
    func revertToGlobal(id: UUID, band: EditorBand? = nil) {
        guard let inheritance, let band = band ?? editorBand(for: id), !followsGlobal(band),
              let globalItem = inheritance.globalItems(band).first(where: { $0.id == id }) else { return }
        let keyPath = arrayKeyPath(for: band)
        if let index = self[keyPath: keyPath].firstIndex(where: { $0.id == id }) {
            self[keyPath: keyPath][index] = globalItem
            if band == .inner { enforceInnerInvariants() }
        } else if let index = inheritance.notShown[band]?.firstIndex(where: { $0.id == id }) {
            self.inheritance?.notShown[band]?[index] = globalItem
        } else {
            return
        }
        self.inheritance?.originsByBand[band.ringBand, default: [:]][id] = .inherited
        selection = selection.flatMap(validSelection)
    }

    /// Make `band` follow Global's order again (AC12). App-only items stay next
    /// to the item they currently follow, per the resolver's anchor rule.
    func revertOrder(band: EditorBand) {
        guard !followsGlobal(band) else { return }
        reresolve(band) { $0.customOrder = nil }
    }

    /// Bring back a hidden Global item as inherited, at its Global position, or
    /// at the end of the ring when the ring has its own order (AC11).
    func show(hidden item: RingMenuItem, band: EditorBand? = nil) {
        let destination = band ?? [EditorBand.inner, .middle].first { band in
            hiddenItems(band: band).contains { $0.id == item.id }
        }
        guard let destination, !followsGlobal(destination),
              hiddenItems(band: destination).contains(where: { $0.id == item.id }) else { return }
        reresolve(destination) { $0.hidden.remove(item.id) }
    }

    /// Any edit to an inherited item (fields or sub-items) customizes it (AC9).
    private func markEdited(_ id: UUID, band: EditorBand) {
        guard origin(of: id, band: band) == .inherited else { return }
        inheritance?.originsByBand[band.ringBand, default: [:]][id] = .customized
    }

    /// Turn `band` into inheritance metadata, apply `transform`, and resolve it
    /// again against Global. With an identity transform the shown order is
    /// unchanged; only the shown / not-shown split is recomputed.
    private func reresolve(_ band: EditorBand, _ transform: (inout RingInheritance) -> Void) {
        guard var state = inheritance else { return }
        var ring = workingInheritance(for: band, state: state)
        transform(&ring)
        let rings = band == .inner ? AppHUDRings(inner: ring) : AppHUDRings(middle: ring)
        let resolved = AppHUDResolver.resolve(global: state.global, rings: rings)
        let shown = band == .inner ? resolved.layout.inner : resolved.layout.middle
        let more = resolved.notShown[band.ringBand] ?? []

        state.originsByBand[band.ringBand] = resolved.originsByBand[band.ringBand]
        state.notShown[band] = more
        if ring.followsGlobal { state.lockedBands.insert(band.ringBand) }
        if ring.customOrder == nil { state.storedOrderBands.remove(band.ringBand) }
        self[keyPath: arrayKeyPath(for: band)] = shown
        inheritance = state
        if band == .inner { enforceInnerInvariants() }
        selection = selection.flatMap(validSelection)
    }

    private func workingInheritance(for band: EditorBand, state: InheritanceState) -> RingInheritance {
        let items = fullRing(band: band)
        var ring = AppHUDResolver.diff(
            edited: items,
            previous: RingInheritance(),
            global: state.globalItems(band),
            origins: state.originsByBand[band.ringBand]
        )
        // A saved order can still be intentional when Global currently has the same order.
        if ring.customOrder == nil, state.storedOrderBands.contains(band.ringBand) {
            ring.customOrder = items.map(\.id)
        }
        return ring
    }

    // MARK: - Merge

    /// Build a full `Configuration` to persist.
    ///
    /// Starts from `base` (the current on-disk config) so `triggers`, `appearance`
    /// and `behavior` are preserved, and swaps in the edited rings.
    func merged(into base: Configuration) -> Configuration {
        var config = base
        config.inner = inner
        config.middle = middle
        config.hudCustomization = hudCustomization
        return config
    }

    // MARK: - Invariants

    /// Reset a carried-over payload when a binding write switches `actionType`
    /// (invariant 4: type-consistent payload).
    ///
    /// Fires only when the type changed AND the payload came through unchanged —
    /// i.e. the write left the *old type's* payload behind (an action-type picker
    /// change). A caller that deliberately sets type + payload together is untouched.
    private static func normalizingTypeSwitch(old: RingMenuItem, new: RingMenuItem) -> RingMenuItem {
        guard old.actionType != new.actionType else { return new }
        var item = new
        // A picker changes only the type, so any payload owned by the previous
        // type must not follow it. Keep an explicitly supplied replacement,
        // which lets import/migration code set type and payload atomically.
        if old.actionData == new.actionData {
            item.actionData = defaultActionData(for: new.actionType)
        }
        if old.keystrokePayload == new.keystrokePayload {
            item.keystrokePayload = nil
        }
        return item
    }

    /// The payload a freshly (re)typed item starts with. `.windowSnap` defaults to
    /// a real zone (matching `ActionDataEditor`'s display fallback) so what the
    /// picker shows is what the runtime does; everything else starts empty.
    private static func defaultActionData(for type: ActionType) -> String {
        type == .windowSnap ? SnapZone.left.rawValue : ""
    }

    /// Strip `subItems` from every inner item (invariant 1: inner is direct-only).
    ///
    /// Called after any mutation to `inner` so the inner ring can never accumulate
    /// nested sub-items, even via an arbitrary binding write.
    private func enforceInnerInvariants() {
        guard !followsGlobal(.inner) else { return }
        for index in inner.indices where inner[index].subItems != nil {
            inner[index].subItems = nil
        }
    }

    /// Give a DIRECT `.windowSnap` item a real zone when its payload is missing or
    /// invalid (invariant 4). A wedge whose sub-items were all deleted — or a
    /// hand-edited config — otherwise ends up a `.windowSnap` with an empty
    /// `actionData` that `ActionService` silently no-ops on, while the detail form
    /// misleadingly shows "Left". Setting a real zone makes the runtime match the
    /// UI. Parent markers (items that STILL carry sub-items) are skipped: their
    /// `actionData` is never executed, and rewriting it would needlessly churn the
    /// on-disk sample config (whose Snap parent legitimately has an empty payload).
    private func normalizeSnapPayloads() {
        func fix(_ item: inout RingMenuItem) {
            guard item.actionType == .windowSnap,
                  !item.hasSubItems,
                  SnapZone(rawValue: item.actionData) == nil else { return }
            item.actionData = SnapZone.left.rawValue
        }
        if !followsGlobal(.inner) {
            for i in inner.indices { fix(&inner[i]) }
        }
        guard !followsGlobal(.middle) else { return }
        for i in middle.indices {
            fix(&middle[i])
            if var subs = middle[i].subItems {
                for j in subs.indices { fix(&subs[j]) }
                middle[i].subItems = subs
            }
        }
    }

    // MARK: - Helpers

    /// Writable key path to the array backing a band — keeps mutation code DRY
    /// while still routing every access through `id`-keyed lookups.
    private func arrayKeyPath(for band: EditorBand) -> ReferenceWritableKeyPath<MenuEditorModel, [RingMenuItem]> {
        switch band {
        case .inner: return \.inner
        case .middle: return \.middle
        }
    }
}
