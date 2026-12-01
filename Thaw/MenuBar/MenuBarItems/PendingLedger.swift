//
//  PendingLedger.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import CoreGraphics
import Foundation

// MARK: - PendingLedger

/// Planner for temporarilyShow rehides whose app quit before the rehide
/// fired: pending relocations, stored neighbor anchors, and the
/// waitForRelaunch sentinel.
///
/// LayoutSolver decides over the current snapshot; this decides over the
/// per-entry retry state.
nonisolated enum PendingLedger {
    // MARK: - Result types

    /// A pending-relocation entry parsed from its raw string format.
    struct PendingEntry: Equatable {
        let tagIdentifier: String
        let kind: Kind

        enum Kind: Equatable {
            /// A normal pending relocation targeting a specific section.
            case section(MenuBarSection.Name)
            /// The rehide hit its retry cap; suppress moves until the windowID
            /// changes. `setAt` lets an app that never relaunches age out; nil
            /// is the old untimestamped format, treated as stale.
            case waitForRelaunch(windowID: CGWindowID, section: MenuBarSection.Name, setAt: Date?)
        }
    }

    /// A decision emitted by the pending-relocation planner.
    enum PendingMove: Equatable {
        /// The orchestrator clears the pending entry on success.
        case move(item: MenuBarItem, destination: MenuBarItemManager.MoveDestination)
        /// Clear without moving, e.g. the item is already in its target
        /// section, or the target was `.visible`.
        case clearEntry
        /// The sentinel's windowID changed (app relaunched); promote it to a
        /// regular section entry.
        case promoteWaitForRelaunch(section: MenuBarSection.Name)
        case skip(reason: SkipReason)

        enum SkipReason: Equatable {
            /// Currently temporarily-shown; the rehide flow owns this item.
            case activelyShown
            /// The app hasn't relaunched yet.
            case itemNotPresent
            /// Skipped to avoid re-saturating the event semaphore.
            case waitForRelaunchActive
        }
    }

    /// `destinations` is what temporarilyShow persisted at move time (a
    /// neighbor and which side of it). `fallbackNeighbors` is rebuilt each
    /// cycle and used when the stored neighbor is gone.
    struct PendingReturnInfo: Equatable {
        let destinations: [String: [String: String]]
        let fallbackNeighbors: [String: MenuBarItemTag]
    }

    /// The bar as observed this cycle, read once and shared by every entry.
    struct BarState {
        let items: [MenuBarItem]
        let controlItems: MenuBarItemManager.ControlItemPair
        let hiddenBounds: CGRect
        /// Live bounds, which win over an item's cached bounds.
        let boundsForWindowID: [CGWindowID: CGRect]
        /// Tags the rehide flow currently owns.
        let activelyShownTags: Set<String>
    }

    // MARK: - Planner

    /// Resolves the section a temporary show must return the item to.
    ///
    /// A repeat show of an already-displaced item can read `.visible` from a
    /// newer cache pass while the item still carries a pending relocation back
    /// to a hidden section. The existing non-visible pending section wins.
    static nonisolated func effectiveShowSection(
        cachedSection: MenuBarSection.Name?,
        existingPendingSection: MenuBarSection.Name?
    ) -> MenuBarSection.Name {
        if let existingPendingSection, existingPendingSection != .visible {
            return existingPendingSection
        }
        return cachedSection ?? .hidden
    }

    /// Chooses the return-destination anchor to persist for a temporary show.
    ///
    /// When the item already had a pending relocation from an earlier displaced
    /// show, keep its original hidden-section neighbor instead of replacing it
    /// with one computed from the item's displaced position.
    static nonisolated func resolvedReturnDestinationRecord(
        hadPendingRelocation: Bool,
        existing: [String: String]?,
        fresh: [String: String]
    ) -> [String: String] {
        if hadPendingRelocation, let existing {
            return existing
        }
        return fresh
    }

    /// Whether a temporary show whose move threw keeps the item's rehide records.
    ///
    /// A reverted drop can still land after the verdict, so its reading of the
    /// origin proves nothing. A repeat show of an item that already had a
    /// pending relocation or already sits right of the hidden divider must also
    /// keep its records, because a failure in place leaves the origins equal
    /// while the item remains visible. Keeping the records costs little, because
    /// the planner clears them for an item that stayed hidden. Dropping them
    /// strands the item in the visible section, and the next save makes that
    /// slot permanent.
    ///
    /// Any nil origin counts as moved, the safe side. The explicit nil checks matter
    /// because `nil != nil` is false.
    static nonisolated func keepsRehideRecordsAfterFailedShow(
        moveMayStillLand: Bool,
        preMoveOrigin: CGPoint?,
        currentOrigin: CGPoint?,
        hadPendingRelocation: Bool = false,
        hiddenDividerMaxX: CGFloat? = nil
    ) -> Bool {
        if hadPendingRelocation || moveMayStillLand {
            return true
        }
        guard let preMoveOrigin, let currentOrigin else {
            return true
        }
        if currentOrigin != preMoveOrigin {
            return true
        }
        if let hiddenDividerMaxX, currentOrigin.x >= hiddenDividerMaxX {
            return true
        }
        return false
    }

    /// Computes the next pending-relocation decision for a single entry.
    /// Pure; state changes and moves stay with the orchestrator.
    static nonisolated func planPendingMove(
        entry: PendingEntry,
        bar: BarState,
        returnInfo: PendingReturnInfo,
        now: Date = Date(),
        sentinelAgeCap: Duration? = nil
    ) -> PendingMove {
        let items = bar.items
        let controlItems = bar.controlItems
        let hiddenBounds = bar.hiddenBounds
        let boundsForWindowID = bar.boundsForWindowID
        let activelyShownTags = bar.activelyShownTags
        if activelyShownTags.contains(entry.tagIdentifier) {
            return .skip(reason: .activelyShown)
        }

        let item = items.first { entry.tagIdentifier == $0.tag.tagIdentifier }

        // Promote on a new windowID. Otherwise skip, unless the sentinel is
        // older than the age cap (or untimestamped): that app won't relaunch,
        // and the item would stay out of the saved order forever. A nil cap
        // disables aging.
        if case let .waitForRelaunch(sentinelWindowID, sentinelSection, setAt) = entry.kind {
            guard let item else {
                return .skip(reason: .itemNotPresent)
            }
            if item.windowID == sentinelWindowID {
                let isStale: Bool = {
                    guard let sentinelAgeCap else { return false }
                    guard let setAt else { return true }
                    let ageSeconds = Int64(now.timeIntervalSince(setAt).rounded())
                    return ageSeconds >= sentinelAgeCap.components.seconds
                }()
                if isStale {
                    return .promoteWaitForRelaunch(section: sentinelSection)
                }
                return .skip(reason: .waitForRelaunchActive)
            }
            return .promoteWaitForRelaunch(section: sentinelSection)
        }

        guard case let .section(targetSection) = entry.kind else {
            return .skip(reason: .itemNotPresent)
        }

        guard targetSection != .visible else {
            return .clearEntry
        }

        guard let item else {
            return .skip(reason: .itemNotPresent)
        }

        // Already hidden: clear the entry.
        let itemBounds = boundsForWindowID[item.windowID] ?? item.bounds
        guard itemBounds.minX >= hiddenBounds.maxX else {
            return .clearEntry
        }

        // Stored neighbor, then fallback neighbor, then section boundary.
        if let destInfo = returnInfo.destinations[entry.tagIdentifier],
           let neighborTagString = destInfo["neighbor"],
           let neighborItem = items.first(where: { neighborTagString == $0.tag.tagIdentifier })
        {
            let destination: MenuBarItemManager.MoveDestination = destInfo["position"] == "left"
                ? .leftOfItem(neighborItem)
                : .rightOfItem(neighborItem)
            return .move(item: item, destination: destination)
        }

        if let fallbackTag = returnInfo.fallbackNeighbors[entry.tagIdentifier],
           let fallbackItem = items.first(where: { $0.tag.tagIdentifier == fallbackTag.tagIdentifier })
        {
            return .move(item: item, destination: .rightOfItem(fallbackItem))
        }

        switch targetSection {
        case .hidden:
            return .move(item: item, destination: .leftOfItem(controlItems.hidden))
        case .alwaysHidden:
            if let alwaysHidden = controlItems.alwaysHidden {
                return .move(item: item, destination: .leftOfItem(alwaysHidden))
            } else {
                return .move(item: item, destination: .leftOfItem(controlItems.hidden))
            }
        case .visible:
            return .clearEntry
        }
    }
}
