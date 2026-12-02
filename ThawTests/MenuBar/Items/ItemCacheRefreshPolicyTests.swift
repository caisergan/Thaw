//
//  ItemCacheRefreshPolicyTests.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import CoreGraphics
import Foundation
import Testing
@testable import Thaw

/// Pure refresh-trigger and saved-layout handoff rules that keep `itemCache`
/// from retaining menu bar items whose apps have already quit.
@Suite("Item cache refresh policy")
struct ItemCacheRefreshPolicyTests {
    private func makeItem(
        namespace: MenuBarItemTag.Namespace = .string("com.whattheport.app"),
        title: String = "Item-0",
        windowID: CGWindowID,
        sourcePID: pid_t = 682
    ) -> MenuBarItem {
        MenuBarItem(
            tag: MenuBarItemTag(
                namespace: namespace,
                title: title,
                windowID: windowID
            ),
            windowID: windowID,
            ownerPID: 603,
            sourcePID: sourcePID,
            bounds: CGRect(x: -4100, y: 0, width: 34, height: 33),
            title: title,
            isOnScreen: false
        )
    }

    @Suite("Refresh trigger")
    struct RefreshTriggerTests {
        @Test("Matching live windows and cached items require no recache")
        func steadyStateNeedsNoRefresh() {
            let result = ItemCacheRefreshPolicy.refreshTrigger(
                rawWindowIDs: [10, 20, 30],
                cachedCloneWindowIDs: [],
                cachedItemWindowIDs: [10, 20, 30],
                managedNonControlWindowIDs: [10, 20, 30]
            )

            #expect(result.trigger == nil)
            #expect(result.filteredWindowIDs == [10, 20, 30])
        }

        @Test("A vanished window triggers a window-ID-change recache")
        func vanishedWindowTriggersWindowIDsChanged() {
            let result = ItemCacheRefreshPolicy.refreshTrigger(
                rawWindowIDs: [10, 20],
                cachedCloneWindowIDs: [],
                cachedItemWindowIDs: [10, 20, 43],
                managedNonControlWindowIDs: [10, 20, 43]
            )

            #expect(result.trigger == .windowIDsChanged)
            #expect(result.filteredWindowIDs == [10, 20])
        }

        @Test("A stale managed item still triggers recache when cachedItemWindowIDs already dropped it")
        func staleManagedItemTriggersSelfHealingRecache() {
            let result = ItemCacheRefreshPolicy.refreshTrigger(
                rawWindowIDs: [10, 20],
                cachedCloneWindowIDs: [],
                cachedItemWindowIDs: [10, 20],
                managedNonControlWindowIDs: [10, 20, 43]
            )

            #expect(result.trigger == .staleCachedItems)
            #expect(result.filteredWindowIDs == [10, 20])
        }

        @Test("An empty live reading against a populated cache is ignored as a Space switch")
        func emptyReadingDuringSpaceSwitchIsIgnored() {
            let result = ItemCacheRefreshPolicy.refreshTrigger(
                rawWindowIDs: [],
                cachedCloneWindowIDs: [],
                cachedItemWindowIDs: [10, 20],
                managedNonControlWindowIDs: [10, 20]
            )

            #expect(result.trigger == nil)
            #expect(result.filteredWindowIDs.isEmpty)
        }

        @Test("Known clone windows are filtered out without triggering a recache")
        func knownCloneWindowsAreFilteredOut() {
            let result = ItemCacheRefreshPolicy.refreshTrigger(
                rawWindowIDs: [10, 20, 999],
                cachedCloneWindowIDs: [999],
                cachedItemWindowIDs: [10, 20],
                managedNonControlWindowIDs: [10, 20]
            )

            #expect(result.trigger == nil)
            #expect(result.filteredWindowIDs == [10, 20])
        }

        @Test("A live reading containing only known clones against a populated cache is ignored")
        func cloneOnlyReadingDuringSpaceSwitchIsIgnored() {
            let result = ItemCacheRefreshPolicy.refreshTrigger(
                rawWindowIDs: [999],
                cachedCloneWindowIDs: [999],
                cachedItemWindowIDs: [10, 20],
                managedNonControlWindowIDs: [10, 20]
            )

            #expect(result.trigger == nil)
            #expect(result.filteredWindowIDs.isEmpty)
        }

        @Test("A cold empty cache triggers a recache when live windows exist")
        func coldEmptyCacheTriggersWindowIDsChanged() {
            let result = ItemCacheRefreshPolicy.refreshTrigger(
                rawWindowIDs: [10, 20],
                cachedCloneWindowIDs: [],
                cachedItemWindowIDs: [],
                managedNonControlWindowIDs: []
            )

            #expect(result.trigger == .windowIDsChanged)
            #expect(result.filteredWindowIDs == [10, 20])
        }
    }

    @Suite("Post saved-layout apply action")
    struct PostSavedLayoutApplyActionTests {
        @Test("A scheduled deferred refresh stops the outer pass even when cancelled")
        func scheduledDeferredRefreshStopsOuterPass() {
            #expect(
                ItemCacheRefreshPolicy.postSavedLayoutApplyAction(
                    outcome: .scheduledDeferredRefresh,
                    taskCancelled: false
                ) == .stopForDeferredRefresh
            )
            #expect(
                ItemCacheRefreshPolicy.postSavedLayoutApplyAction(
                    outcome: .scheduledDeferredRefresh,
                    taskCancelled: true
                ) == .stopForDeferredRefresh
            )
        }

        @Test("A zero-move saved-layout apply publishes the current pass immediately")
        func completedWithoutMovesPublishesImmediately() {
            #expect(
                ItemCacheRefreshPolicy.postSavedLayoutApplyAction(
                    outcome: .completedWithoutMoves,
                    taskCancelled: false
                ) == .publishCurrentPass(suppressSavedOrderPersistence: false)
            )
        }

        @Test("A skipped saved-layout apply publishes normally")
        func skippedApplyPublishesNormally() {
            #expect(
                ItemCacheRefreshPolicy.postSavedLayoutApplyAction(
                    outcome: .skipped,
                    taskCancelled: false
                ) == .publishCurrentPass(suppressSavedOrderPersistence: false)
            )
        }

        @Test("A deferred saved-layout apply publishes itemCache while suppressing saved-order writes")
        func deferredApplyPublishesWithoutOverwritingSavedOrder() {
            #expect(
                ItemCacheRefreshPolicy.postSavedLayoutApplyAction(
                    outcome: .deferred,
                    taskCancelled: false
                ) == .publishCurrentPass(suppressSavedOrderPersistence: true)
            )
        }

        @Test("A cancelled apply or cancelled task aborts without publishing or committing window IDs")
        func cancelledPassAbortsWithoutPublish() {
            #expect(
                ItemCacheRefreshPolicy.postSavedLayoutApplyAction(
                    outcome: .cancelled,
                    taskCancelled: false
                ) == .abortWithoutPublish
            )
            #expect(
                ItemCacheRefreshPolicy.postSavedLayoutApplyAction(
                    outcome: .deferred,
                    taskCancelled: true
                ) == .abortWithoutPublish
            )
            #expect(
                ItemCacheRefreshPolicy.postSavedLayoutApplyAction(
                    outcome: .skipped,
                    taskCancelled: true
                ) == .abortWithoutPublish
            )
            #expect(
                ItemCacheRefreshPolicy.postSavedLayoutApplyAction(
                    outcome: .completedWithoutMoves,
                    taskCancelled: true
                ) == .abortWithoutPublish
            )
        }
    }

    @Suite("Early settling attempt tracking")
    struct EarlySettlingAttemptTests {
        @Test("Only a real apply dispatch consumes the settling attempt")
        func realDispatchesConsumeAttempt() {
            #expect(ItemCacheRefreshPolicy.didSpendEarlySavedLayoutAttempt(outcome: .scheduledDeferredRefresh))
            #expect(ItemCacheRefreshPolicy.didSpendEarlySavedLayoutAttempt(outcome: .completedWithoutMoves))
        }

        @Test("Skipped, deferred, and cancelled outcomes keep the settling attempt available")
        func nonDispatchesPreserveAttempt() {
            #expect(!ItemCacheRefreshPolicy.didSpendEarlySavedLayoutAttempt(outcome: .skipped))
            #expect(!ItemCacheRefreshPolicy.didSpendEarlySavedLayoutAttempt(outcome: .deferred))
            #expect(!ItemCacheRefreshPolicy.didSpendEarlySavedLayoutAttempt(outcome: .cancelled))
        }
    }

    @Test("Missing temporary-show target requests a cache refresh when absent from live items")
    func missingTemporaryShowTargetRequestsRefreshWhenAbsent() {
        let quitItem = makeItem(windowID: 43)
        let survivingItem = makeItem(
            namespace: .string("com.example.Other"),
            title: "Item-0",
            windowID: 76,
            sourcePID: 700
        )

        #expect(
            ItemCacheRefreshPolicy.shouldRefreshCacheAfterMissingTemporaryShowTarget(
                itemTag: quitItem.tag,
                liveItems: [survivingItem]
            )
        )
        #expect(
            !ItemCacheRefreshPolicy.shouldRefreshCacheAfterMissingTemporaryShowTarget(
                itemTag: quitItem.tag,
                liveItems: [survivingItem, quitItem]
            )
        )
    }

    @Test("Saved-layout apply result factories preserve dispatch state and outcome")
    func savedLayoutApplyResultFactories() {
        let skipped = ItemCacheRefreshPolicy.SavedLayoutApplyResult.notDispatched(.skipped)
        let dispatched = ItemCacheRefreshPolicy.SavedLayoutApplyResult.dispatched(.completedWithoutMoves)

        #expect(!skipped.didDispatchApply)
        #expect(skipped.outcome == .skipped)
        #expect(dispatched.didDispatchApply)
        #expect(dispatched.outcome == .completedWithoutMoves)
    }

    @MainActor
    @Test("uncheckedCacheItems returns true when publishing a removed item and false when superseded")
    func uncheckedCacheItemsReportsPublishResult() async {
        let manager = MenuBarItemManager()
        let controlItems = MenuBarItemManager.ControlItemPair.fixture(
            hiddenAt: CGRect(x: -3977, y: 0, width: 5016, height: 33),
            alwaysHiddenAt: nil
        )
        let surviving = makeItem(
            namespace: .string("com.example.Other"),
            title: "Item-0",
            windowID: 76,
            sourcePID: 700
        )
        let departed = makeItem(windowID: 43)

        let seeded = await manager.uncheckedCacheItems(
            items: [surviving, departed],
            controlItems: controlItems,
            displayID: 1,
            suppressAutomaticMoves: true,
            suppressSavedOrderPersistence: true,
            forcePersistSavedOrder: false,
            snapshotIsCurrent: { true }
        )
        #expect(seeded)
        #expect(manager.itemCache.managedItems(for: .hidden).map(\.windowID) == [76, 43])

        let superseded = await manager.uncheckedCacheItems(
            items: [surviving],
            controlItems: controlItems,
            displayID: 1,
            suppressAutomaticMoves: true,
            suppressSavedOrderPersistence: true,
            forcePersistSavedOrder: false,
            snapshotIsCurrent: { false }
        )
        #expect(!superseded)
        #expect(manager.itemCache.managedItems(for: .hidden).map(\.windowID) == [76, 43])

        let pruned = await manager.uncheckedCacheItems(
            items: [surviving],
            controlItems: controlItems,
            displayID: 1,
            suppressAutomaticMoves: true,
            suppressSavedOrderPersistence: true,
            forcePersistSavedOrder: false,
            snapshotIsCurrent: { true }
        )
        #expect(pruned)
        #expect(manager.itemCache.managedItems(for: .hidden).map(\.windowID) == [76])
    }
}
