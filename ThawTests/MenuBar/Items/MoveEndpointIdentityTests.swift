//
//  MoveEndpointIdentityTests.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import CoreGraphics
import Testing
@testable import Thaw

@Suite("Move endpoint identity")
struct MoveEndpointIdentityTests {
    private func item(
        windowID: CGWindowID,
        x: CGFloat,
        ownerPID: pid_t = 80,
        sourcePID: pid_t? = 81,
        title: String
    ) -> MenuBarItem {
        .fixture(
            tag: .appItem(bundleID: "com.example.MoveEndpoint", title: title),
            windowID: windowID,
            bounds: CGRect(x: x, y: 0, width: 24, height: 33),
            sourcePID: sourcePID,
            ownerPID: ownerPID,
            title: title
        )
    }

    @Test("A same-tag replacement is not the planned endpoint")
    func replacementWindowIsRejected() {
        let expected = item(windowID: 40, x: 100, title: "Item")
        let replacement = item(windowID: 41, x: 100, title: "Item")

        #expect(!MenuBarItemManager.moveEndpointIsCurrent(replacement, expected: expected))
    }

    @Test("A recycled window owned by another process is rejected")
    func recycledWindowIsRejected() {
        let expected = item(windowID: 40, x: 100, ownerPID: 80, title: "Item")
        let recycled = item(windowID: 40, x: 100, ownerPID: 90, title: "Item")

        #expect(!MenuBarItemManager.moveEndpointIsCurrent(recycled, expected: expected))
    }

    @Test("A resolved source must still match after the gate")
    func changedSourceIsRejected() {
        let expected = item(windowID: 40, x: 100, sourcePID: 81, title: "Item")
        let changed = item(windowID: 40, x: 100, sourcePID: 82, title: "Item")

        #expect(!MenuBarItemManager.moveEndpointIsCurrent(changed, expected: expected))
    }

    @Test("The exact resolver returns fresh endpoint geometry")
    func exactResolverReturnsFreshRecords() throws {
        let source = item(windowID: 40, x: 100, title: "Source")
        let target = item(windowID: 42, x: 300, title: "Target")
        let movedSource = item(windowID: 40, x: 180, title: "Source")
        let movedTarget = item(windowID: 42, x: 360, title: "Target")

        let endpoints = try MenuBarItemManager.currentMoveEndpoints(
            in: [movedTarget, movedSource],
            expectedSource: source,
            expectedDestination: target
        ).get()

        #expect(endpoints.source.bounds.minX == 180)
        #expect(endpoints.target.bounds.minX == 360)
    }

    @Test("A recycled source or anchor stops the transaction")
    func recycledEndpointStopsTransaction() {
        let source = item(windowID: 40, x: 100, title: "Source")
        let target = item(windowID: 42, x: 300, title: "Target")
        let recycledSource = item(windowID: 40, x: 180, ownerPID: 999, title: "Source")
        let recycledTarget = item(windowID: 42, x: 120, sourcePID: 999, title: "Target")

        #expect(MenuBarItemManager.currentMoveEndpoints(
            in: [recycledSource, target],
            expectedSource: source,
            expectedDestination: target
        ) == .failure(.recycledSource))
        #expect(MenuBarItemManager.currentMoveEndpoints(
            in: [source, recycledTarget],
            expectedSource: source,
            expectedDestination: target
        ) == .failure(.recycledDestination))
    }

    @Test("Fresh endpoints overlay an unresolved geometry snapshot")
    func freshEndpointsOverlayGeometrySnapshot() {
        let source = item(windowID: 40, x: 100, sourcePID: nil, title: "Source")
        let middle = item(windowID: 41, x: 200, sourcePID: nil, title: "Middle")
        let target = item(windowID: 42, x: 300, sourcePID: nil, title: "Target")
        let freshSource = item(windowID: 40, x: 140, sourcePID: 81, title: "Source")
        let freshTarget = item(windowID: 42, x: 340, sourcePID: 81, title: "Target")

        let merged = MenuBarItemManager.replacingMoveEndpoints(
            in: [source, middle, target],
            with: [freshSource, freshTarget]
        )

        #expect(merged.map(\.windowID) == [40, 41, 42])
        #expect(merged[0].sourcePID == 81)
        #expect(merged[0].bounds.minX == 140)
        #expect(merged[1] == middle)
        #expect(merged[2].sourcePID == 81)
        #expect(merged[2].bounds.minX == 340)
    }

    @Test("Exact endpoints produce deterministic ordinal positions")
    func exactEndpointsProduceIndices() {
        let source = item(windowID: 40, x: 100, title: "Source")
        let middle = item(windowID: 41, x: 200, title: "Middle")
        let destination = item(windowID: 42, x: 300, title: "Destination")

        #expect(
            MenuBarItemManager.moveEndpointIndices(
                in: [destination, source, middle],
                sourceWindowID: source.windowID,
                destinationWindowID: destination.windowID
            ) == .init(source: 0, destination: 2)
        )
    }

    @Test("Equal-X endpoint geometry stays unverified")
    func equalXIsAmbiguous() {
        let source = item(windowID: 40, x: 100, title: "Source")
        let destination = item(windowID: 42, x: 100, title: "Destination")

        #expect(MenuBarItemManager.moveEndpointIndices(
            in: [source, destination],
            sourceWindowID: source.windowID,
            destinationWindowID: destination.windowID
        ) == nil)
    }

    @Test("An anchor absent from the selected display cannot verify")
    func missingDisplayEndpointIsRejected() {
        let source = item(windowID: 40, x: 100, title: "Source")
        let destination = item(windowID: 42, x: 300, title: "Destination")

        #expect(MenuBarItemManager.moveEndpointIndices(
            in: [source],
            sourceWindowID: source.windowID,
            destinationWindowID: destination.windowID
        ) == nil)
    }

    @Test("An off-display Tahoe window is parked despite its onscreen bit")
    func onscreenBitDoesNotOverrideParkedGeometry() {
        let selected: CGDirectDisplayID = 1
        let displays = [
            MenuBarItemManager.MoveDisplayGeometry(
                id: selected,
                bounds: CGRect(x: 0, y: 0, width: 1728, height: 1117)
            ),
        ]
        let parked = CGRect(x: -7775, y: 0, width: 24, height: 24)

        #expect(MenuBarItemManager.moveEndpointDisposition(
            bounds: parked,
            isOnScreen: true,
            selectedDisplayID: selected,
            displays: displays,
            parkedLaneYRange: 0 ... 24,
            controlDividerX: 1400
        ) == .parked)
    }

    @Test("Parked lane geometry is not mistaken for a left display")
    func parkedLaneIsExplicit() {
        let selected: CGDirectDisplayID = 1
        let left: CGDirectDisplayID = 2
        let displays = [
            MenuBarItemManager.MoveDisplayGeometry(
                id: selected,
                bounds: CGRect(x: 0, y: 0, width: 1728, height: 1117)
            ),
            MenuBarItemManager.MoveDisplayGeometry(
                id: left,
                bounds: CGRect(x: -2560, y: 0, width: 2560, height: 1440)
            ),
        ]
        let parked = CGRect(x: -2450, y: 0, width: 24, height: 24)

        #expect(MenuBarItemManager.moveEndpointDisposition(
            bounds: parked,
            isOnScreen: false,
            selectedDisplayID: selected,
            displays: displays,
            parkedLaneYRange: 0 ... 24,
            controlDividerX: 1400
        ) == .parked)
        #expect(MenuBarItemManager.moveEndpointDisposition(
            bounds: parked,
            isOnScreen: true,
            selectedDisplayID: selected,
            displays: displays,
            parkedLaneYRange: 0 ... 24,
            controlDividerX: 1400
        ) == .otherDisplay(left))
    }

    @Test("An occluded item on the selected display's menu bar remains addressable")
    func occludedVisibleItemOnSelectedDisplayStaysAddressable() {
        let selected: CGDirectDisplayID = 1
        let displays = [
            MenuBarItemManager.MoveDisplayGeometry(
                id: selected,
                bounds: CGRect(x: 0, y: 0, width: 1512, height: 982)
            ),
        ]
        let crowdedNearNotch = CGRect(x: 868, y: 0, width: 90, height: 33)

        #expect(MenuBarItemManager.moveEndpointDisposition(
            bounds: crowdedNearNotch,
            isOnScreen: false,
            selectedDisplayID: selected,
            displays: displays,
            parkedLaneYRange: 0 ... 33,
            controlDividerX: 868
        ) == .selectedDisplay)
    }

    @Test("Off-screen windows outside the selected display's menu bar remain invalid or parked")
    func occludedItemOutsideSelectedMenuBarStaysInvalidOrParked() {
        let selected: CGDirectDisplayID = 1
        let right: CGDirectDisplayID = 2
        let displays = [
            MenuBarItemManager.MoveDisplayGeometry(
                id: selected,
                bounds: CGRect(x: 0, y: 0, width: 1512, height: 982)
            ),
            MenuBarItemManager.MoveDisplayGeometry(
                id: right,
                bounds: CGRect(x: 1512, y: 0, width: 2560, height: 1440)
            ),
        ]

        // Off-screen window on another display to the right of the selected one.
        #expect(MenuBarItemManager.moveEndpointDisposition(
            bounds: CGRect(x: 1800, y: 0, width: 40, height: 33),
            isOnScreen: false,
            selectedDisplayID: selected,
            displays: displays,
            parkedLaneYRange: 0 ... 33,
            controlDividerX: 868
        ) == .invalid)

        // Off-screen window on the selected display below the menu bar lane.
        #expect(MenuBarItemManager.moveEndpointDisposition(
            bounds: CGRect(x: 868, y: 200, width: 90, height: 33),
            isOnScreen: false,
            selectedDisplayID: selected,
            displays: displays,
            parkedLaneYRange: 0 ... 33,
            controlDividerX: 868
        ) == .invalid)

        // Degenerate empty-bounds window right of the divider on the selected display's menu bar.
        #expect(MenuBarItemManager.moveEndpointDisposition(
            bounds: CGRect(x: 900, y: 0, width: 0, height: 0),
            isOnScreen: false,
            selectedDisplayID: selected,
            displays: displays,
            parkedLaneYRange: 0 ... 33,
            controlDividerX: 868
        ) == .invalid)

        // Occluded item still left of the hidden divider stays parked.
        #expect(MenuBarItemManager.moveEndpointDisposition(
            bounds: CGRect(x: 500, y: 0, width: 40, height: 33),
            isOnScreen: false,
            selectedDisplayID: selected,
            displays: displays,
            parkedLaneYRange: 0 ... 33,
            controlDividerX: 868
        ) == .parked)
    }
}
