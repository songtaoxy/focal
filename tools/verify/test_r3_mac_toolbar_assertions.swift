import Foundation

private func expectTB(_ condition: @autoclosure () throws -> Bool, _ message: String) rethrows {
    if !(try condition()) {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@MainActor
func runToolbarConfigurationAssertions() {
    // 1. Five strong-typed categories cover all 24 deduplicated toolbar tools.
    expectTB(FocalToolbarCategory.allCases.count == 5, "toolbar must define exactly 5 categories")
    expectTB(FocalToolbarItemID.allCases.count == 24, "toolbar must define all 24 deduplicated tools")
    for category in FocalToolbarCategory.allCases {
        let inCat = FocalToolbarItemID.allCases.filter { $0.category == category }
        expectTB(!inCat.isEmpty, "category \(category.rawValue) must contain at least one tool")
        expectTB(!category.title.isEmpty && !category.iconName.isEmpty && !category.searchKeywords.isEmpty, "category \(category.rawValue) must provide metadata")
    }
    let groupedTotal = FocalToolbarCategory.allCases.reduce(0) { acc, category in
        acc + FocalToolbarItemID.allCases.filter { $0.category == category }.count
    }
    expectTB(groupedTotal == FocalToolbarItemID.allCases.count, "every toolbar item must belong to exactly one category")

    // Verify key tool category assignments.
    expectTB(FocalToolbarItemID.modeSwitcher.category == .viewLayout, "modeSwitcher must be in viewLayout")
    expectTB(FocalToolbarItemID.viewSwitcher.category == .viewLayout, "viewSwitcher must be in viewLayout")
    expectTB(FocalToolbarItemID.fields.category == .viewLayout, "fields must be in viewLayout")
    expectTB(FocalToolbarItemID.groupBy.category == .viewLayout, "groupBy must be in viewLayout")
    expectTB(FocalToolbarItemID.tableStyle.category == .viewLayout, "tableStyle must be in viewLayout")
    expectTB(FocalToolbarItemID.columnWidth.category == .viewLayout, "columnWidth must be in viewLayout")
    expectTB(FocalToolbarItemID.focusMode.category == .viewLayout, "focusMode must be in viewLayout")
    expectTB(FocalToolbarItemID.search.category == .searchAnalytics, "search must be in searchAnalytics")
    expectTB(FocalToolbarItemID.filter.category == .searchAnalytics, "filter must be in searchAnalytics")
    expectTB(FocalToolbarItemID.stats.category == .searchAnalytics, "stats must be in searchAnalytics")
    expectTB(FocalToolbarItemID.fxSummary.category == .searchAnalytics, "fxSummary must be in searchAnalytics")
    expectTB(FocalToolbarItemID.newTask.category == .recordEditing, "newTask must be in recordEditing")
    expectTB(FocalToolbarItemID.quickTodo.category == .recordEditing, "quickTodo must be in recordEditing")
    expectTB(FocalToolbarItemID.undo.category == .recordEditing, "undo must be in recordEditing")
    expectTB(FocalToolbarItemID.redo.category == .recordEditing, "redo must be in recordEditing")
    expectTB(FocalToolbarItemID.syncMarkdown.category == .syncVersion, "syncMarkdown must be in syncVersion")
    expectTB(FocalToolbarItemID.reindex.category == .syncVersion, "reindex must be in syncVersion")
    expectTB(FocalToolbarItemID.baseline.category == .syncVersion, "baseline must be in syncVersion")
    expectTB(FocalToolbarItemID.export.category == .syncVersion, "export must be in syncVersion")
    expectTB(FocalToolbarItemID.workspaceStatus.category == .systemAI, "workspaceStatus must be in systemAI")
    expectTB(FocalToolbarItemID.donutAssistant.category == .systemAI, "donutAssistant must be in systemAI")
    expectTB(FocalToolbarItemID.settings.category == .systemAI, "settings must be in systemAI")
    expectTB(FocalToolbarItemID.more.category == .systemAI, "more must be in systemAI")
    expectTB(FocalToolbarItemID.inspector.category == .systemAI, "inspector must be in systemAI")

    // 2. 2A default preset & anchor invariants.
    let defaultCfg = FocalToolbarConfiguration.defaultConfiguration
    expectTB(defaultCfg.orderedItemIDs.count == FocalToolbarItemID.allCases.count, "default toolbar must include all items")
    expectTB(FocalToolbarItemID.settings.isLockedVisible && FocalToolbarItemID.more.isLockedVisible, "settings and more must be locked visible")
    expectTB(!FocalToolbarItemID.inspector.isLockedVisible, "inspector must remain toggleable")
    expectTB(FocalToolbarItemID.more.isPinnedSecondToLast && !FocalToolbarItemID.more.isReorderable, "more must be fixed second-to-last")
    expectTB(FocalToolbarItemID.inspector.isDefaultRightmost && !FocalToolbarItemID.inspector.isReorderable, "inspector must default rightmost")

    let count = defaultCfg.orderedItemIDs.count
    expectTB(defaultCfg.orderedItemIDs[count - 2] == .more, "more must sit at second-to-last position by default")
    expectTB(defaultCfg.orderedItemIDs[count - 1] == .inspector, "inspector must sit at last position by default")

    let expectedDefaultVisible: Set<FocalToolbarItemID> = [
        .search, .filter, .viewSwitcher, .newTask, .settings, .more, .inspector
    ]
    expectTB(Set(defaultCfg.visibleOrderedItems) == expectedDefaultVisible, "2A default visible set mismatch: \(defaultCfg.visibleOrderedItems)")
    expectTB(defaultCfg.overflowCount == FocalToolbarItemID.allCases.count - expectedDefaultVisible.count, "overflow count must reflect non-default tools")
    expectTB(defaultCfg.overflowItems.contains(.modeSwitcher) && defaultCfg.overflowItems.contains(.donutAssistant), "secondary tools must default into more menu")

    // 3. Cross-version self-healing migration: drops unknown IDs, deduplicates, backfills missing items,
    //    keeps `more` second-to-last and `inspector` last, and forces locked items visible.
    let healed = FocalToolbarConfiguration.normalizeItems(
        ["deprecated_legacy_btn", "undo", "undo", "inspector", "more", "settings", "unknown_v99"],
        hiddenRaw: ["settings", "more", "redo", "deprecated_legacy_btn"]
    )
    expectTB(healed.orderedItemIDs.first == .undo, "normalizeItems must preserve first occurrence of existing customizable order")
    expectTB(healed.orderedItemIDs[1] == .settings, "normalizeItems must preserve relative order of existing customizable items")
    expectTB(healed.orderedItemIDs.count == FocalToolbarItemID.allCases.count, "normalizeItems must deduplicate and backfill all missing items")
    expectTB(healed.orderedItemIDs[healed.orderedItemIDs.count - 2] == .more, "normalizeItems must pin more second-to-last")
    expectTB(healed.orderedItemIDs.last == .inspector, "normalizeItems must pin inspector rightmost")
    expectTB(healed.isVisible(.settings) && healed.isVisible(.more), "normalizeItems must force locked settings and more visible")
    expectTB(!healed.isVisible(.redo), "normalizeItems must keep valid hidden items hidden")
    expectTB(healed.orderedItemIDs.contains(.donutAssistant) && healed.orderedItemIDs.contains(.fxSummary), "normalizeItems must backfill newly added v2 tools")

    // 4. Store persistence, anchor-safe reordering, category batch toggle, and 3 presets.
    let tbSuiteName = "com.focal.app.r3test.toolbar.\(UUID().uuidString)"
    let tbDefaults = UserDefaults(suiteName: tbSuiteName)!
    defer { tbDefaults.removePersistentDomain(forName: tbSuiteName) }

    let tbStore = FocalToolbarStore(defaults: tbDefaults, storageKey: "toolbar.test")
    tbStore.setVisible(false, for: .settings)
    tbStore.setVisible(false, for: .more)
    expectTB(tbStore.isVisible(.settings) && tbStore.isVisible(.more), "store must refuse hiding locked settings or more")

    tbStore.setCategoryVisible(true, for: .syncVersion)
    expectTB(tbStore.hiddenItems(in: .syncVersion).isEmpty && !tbStore.canShowAll(in: .syncVersion), "category show-all must reveal all items in syncVersion")
    tbStore.setCategoryVisible(false, for: .syncVersion)
    expectTB(tbStore.visibleItems(in: .syncVersion).isEmpty && !tbStore.canHideAll(in: .syncVersion), "category hide-all must move all items in syncVersion into more")
    tbStore.setCategoryVisible(false, for: .systemAI)
    expectTB(tbStore.isVisible(.settings) && tbStore.isVisible(.more) && !tbStore.isVisible(.donutAssistant), "category hide-all in systemAI must keep locked settings and more visible")

    tbStore.setVisible(false, for: .undo)
    tbStore.moveToFront(.syncMarkdown)
    expectTB(tbStore.orderedItems.first == .syncMarkdown, "moveToFront must move syncMarkdown to index 0")
    tbStore.moveDown(.syncMarkdown)
    expectTB(tbStore.orderedItems[1] == .syncMarkdown, "moveDown must move syncMarkdown to index 1")
    tbStore.moveUp(.syncMarkdown)
    expectTB(tbStore.orderedItems[0] == .syncMarkdown, "moveUp must move syncMarkdown back to index 0")
    tbStore.moveToBack(.reindex)
    expectTB(tbStore.orderedItems[tbStore.orderedItems.count - 3] == .reindex, "moveToBack must place customizable item right before fixed more")
    expectTB(tbStore.orderedItems[tbStore.orderedItems.count - 2] == .more && tbStore.orderedItems.last == .inspector, "moveToBack must not displace trailing anchors")
    tbStore.moveItem(.newTask, to: .syncMarkdown, insertAfter: true)
    expectTB(tbStore.orderedItems[1] == .newTask, "moveItem insertAfter must place newTask right after syncMarkdown")
    expectTB(!tbStore.canMoveUp(.more) && !tbStore.canMoveDown(.more), "more must report non-movable")
    expectTB(!tbStore.canMoveUp(.inspector) && !tbStore.canMoveDown(.inspector), "inspector must report non-movable")

    let reloadedStore = FocalToolbarStore(defaults: tbDefaults, storageKey: "toolbar.test")
    expectTB(!reloadedStore.isVisible(.undo), "hidden state must persist across store reload")
    expectTB(reloadedStore.orderedItems[0] == .syncMarkdown && reloadedStore.orderedItems[1] == .newTask, "custom order must persist across store reload")
    expectTB(reloadedStore.orderedItems[reloadedStore.orderedItems.count - 2] == .more && reloadedStore.orderedItems.last == .inspector, "trailing anchors must persist after reload")

    reloadedStore.applyCompactPreset()
    let expectedCompactVisible: Set<FocalToolbarItemID> = [.search, .newTask, .settings, .more, .inspector]
    expectTB(Set(reloadedStore.visibleOrderedItems) == expectedCompactVisible, "compact preset must keep only core and required anchors")
    reloadedStore.applyAllVisible()
    expectTB(reloadedStore.visibleCount == FocalToolbarItemID.allCases.count && reloadedStore.overflowCount == 0, "all visible preset must reveal every item")
    reloadedStore.resetToDefault()
    expectTB(reloadedStore.configuration == .defaultConfiguration, "resetToDefault must restore 2A default order and visibility")

    // 5. Toolbar-hosted batch action capsule visibility & compact geometry contract.
    expectTB(FocalMacBatchActionBarLayout.toolbarHeight == 28, "toolbar batch bar height must stay compact at 28pt")
    expectTB(FocalMacBatchActionBarLayout.horizontalPadding == 8 && FocalMacBatchActionBarLayout.verticalPadding == 2, "toolbar batch bar padding must stay compact")
    expectTB(FocalMacBatchActionBarLayout.shouldDisplay(isShowingMTable: true, sheetKind: .tasks, selectedCount: 1), "batch bar must display for selected tasks rows")
    expectTB(!FocalMacBatchActionBarLayout.shouldDisplay(isShowingMTable: true, sheetKind: .tasks, selectedCount: 0), "batch bar must hide when selection is empty")
    expectTB(!FocalMacBatchActionBarLayout.shouldDisplay(isShowingMTable: true, sheetKind: .contacts, selectedCount: 2), "batch bar must hide on contacts sheet")
    expectTB(!FocalMacBatchActionBarLayout.shouldDisplay(isShowingMTable: true, sheetKind: .generic, selectedCount: 2), "batch bar must hide on generic sheet")
    expectTB(!FocalMacBatchActionBarLayout.shouldDisplay(isShowingMTable: false, sheetKind: .tasks, selectedCount: 3), "batch bar must hide when MTable is not shown")
}
