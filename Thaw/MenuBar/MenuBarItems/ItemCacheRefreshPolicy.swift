//
//  ItemCacheRefreshPolicy.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import CoreGraphics

/// Pure decisions that keep the published item cache and the window-ID change
/// detector synchronized across cache passes and saved-layout restores.
nonisolated enum ItemCacheRefreshPolicy {
    /// Reason a lightweight cache check must run a full cache pass.
    enum RefreshTrigger: Equatable {
        /// The active-space window list differs from the last published snapshot.
        case windowIDsChanged

        /// The published item cache still holds a non-control item whose window
        /// is absent from the live active-space window list.
        case staleCachedItems
    }

    /// Outcome of an automatic or manual profile-layout apply pass, used by
    /// `applySavedLayout` to report whether a follow-up cache refresh was
    /// scheduled.
    enum ProfileApplyOutcome: Equatable {
        /// The apply scheduled a deferred cache refresh that will publish the
        /// updated item cache.
        case scheduledDeferredRefresh

        /// The apply verified the bar and needed zero moves, so the caller can
        /// publish the current cache snapshot immediately.
        case completedWithoutMoves

        /// Automatic arrangement is disabled or there is no saved order to
        /// enforce.
        case skipped

        /// A runtime guard deferred the apply without moving items or
        /// scheduling a follow-up refresh.
        case deferred

        /// The task was cancelled or superseded before the apply took over the
        /// cache cycle.
        case cancelled
    }

    /// Result of `applySavedLayout`, separating whether entry guards let
    /// `applyProfileLayout` run from whether that apply scheduled a follow-up
    /// cache refresh.
    struct SavedLayoutApplyResult: Equatable {
        /// Whether `applySavedLayout` passed its entry guards and invoked
        /// `applyProfileLayout`.
        let didDispatchApply: Bool

        /// Outcome reported by the entry guard or `applyProfileLayout`.
        let outcome: ProfileApplyOutcome

        static func notDispatched(_ outcome: ProfileApplyOutcome) -> Self {
            Self(didDispatchApply: false, outcome: outcome)
        }

        static func dispatched(_ outcome: ProfileApplyOutcome) -> Self {
            Self(didDispatchApply: true, outcome: outcome)
        }
    }

    /// Follow-up action for `cacheItemsRegardless` after `applySavedLayout`
    /// returns.
    enum PostSavedLayoutApplyAction: Equatable {
        /// Stop this pass because the apply scheduled a deferred cache refresh.
        case stopForDeferredRefresh

        /// Stop this pass without publishing or committing window IDs so a
        /// later check retries.
        case abortWithoutPublish

        /// Publish the current pass into the item cache, optionally suppressing
        /// saved-order persistence when a layout restore was deferred.
        case publishCurrentPass(suppressSavedOrderPersistence: Bool)
    }

    /// Decides whether the current active-space window list requires a full
    /// cache pass.
    ///
    /// Empty live readings against a populated cache are ignored as transient
    /// Space-switch artifacts. Checking non-control window IDs in `itemCache`
    /// catches any case where the tracked window-ID snapshot moved ahead of
    /// the published item cache.
    static func refreshTrigger(
        rawWindowIDs: [CGWindowID],
        cachedCloneWindowIDs: Set<CGWindowID>,
        cachedItemWindowIDs: [CGWindowID],
        managedNonControlWindowIDs: [CGWindowID]
    ) -> (trigger: RefreshTrigger?, filteredWindowIDs: [CGWindowID]) {
        let filteredWindowIDs = cachedCloneWindowIDs.isEmpty
            ? rawWindowIDs
            : rawWindowIDs.filter { !cachedCloneWindowIDs.contains($0) }

        if filteredWindowIDs.isEmpty, !cachedItemWindowIDs.isEmpty {
            return (nil, filteredWindowIDs)
        }

        if cachedItemWindowIDs != filteredWindowIDs {
            return (.windowIDsChanged, filteredWindowIDs)
        }

        let liveWindowIDSet = Set(rawWindowIDs)
        if managedNonControlWindowIDs.contains(where: { !liveWindowIDSet.contains($0) }) {
            return (.staleCachedItems, filteredWindowIDs)
        }

        return (nil, filteredWindowIDs)
    }

    /// Decides how `cacheItemsRegardless` should proceed after
    /// `applySavedLayout` finishes.
    static func postSavedLayoutApplyAction(
        outcome: ProfileApplyOutcome,
        taskCancelled: Bool
    ) -> PostSavedLayoutApplyAction {
        switch outcome {
        case .scheduledDeferredRefresh:
            return .stopForDeferredRefresh
        case .cancelled:
            return .abortWithoutPublish
        case .deferred:
            return taskCancelled
                ? .abortWithoutPublish
                : .publishCurrentPass(suppressSavedOrderPersistence: true)
        case .skipped, .completedWithoutMoves:
            return taskCancelled
                ? .abortWithoutPublish
                : .publishCurrentPass(suppressSavedOrderPersistence: false)
        }
    }

    /// Whether an early saved-layout apply during startup settling completed a
    /// real pass and should consume the one-shot settling attempt.
    static func didSpendEarlySavedLayoutAttempt(
        outcome: ProfileApplyOutcome
    ) -> Bool {
        switch outcome {
        case .scheduledDeferredRefresh, .completedWithoutMoves:
            true
        case .skipped, .deferred, .cancelled:
            false
        }
    }

    /// Whether a failed temporary-show lookup saw that the requested item is no
    /// longer present on the live menu bar and should trigger a cache refresh.
    static func shouldRefreshCacheAfterMissingTemporaryShowTarget(
        itemTag: MenuBarItemTag,
        liveItems: [MenuBarItem]
    ) -> Bool {
        !liveItems.contains { $0.tag == itemTag }
    }
}
