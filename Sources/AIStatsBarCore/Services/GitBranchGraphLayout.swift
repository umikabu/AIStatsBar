import Foundation

/// A single directed connection drawn from the current commit row toward the next row (or converging into the current node).
public struct GitGraphEdge: Equatable, Sendable {
    public let fromLane: Int
    public let toLane: Int
    public let colorIndex: Int
    public let isMerge: Bool

    public init(fromLane: Int, toLane: Int, colorIndex: Int, isMerge: Bool) {
        self.fromLane = fromLane
        self.toLane = toLane
        self.colorIndex = colorIndex
        self.isMerge = isMerge
    }
}

/// Per-commit swimlane geometry computed from topological commit ordering.
public struct GitGraphRowLayout: Identifiable, Equatable, Sendable {
    public let commitID: String
    public let nodeLane: Int
    public let nodeColorIndex: Int
    public let incomingLanes: [Int: Int]
    public let convergingIncomingLanes: [Int: Int]
    public let outgoingLanes: [Int: Int]
    public let connectionsToNextRow: [GitGraphEdge]
    public let maxLaneCount: Int

    public var id: String { commitID }

    public init(
        commitID: String,
        nodeLane: Int,
        nodeColorIndex: Int,
        incomingLanes: [Int: Int],
        convergingIncomingLanes: [Int: Int] = [:],
        outgoingLanes: [Int: Int],
        connectionsToNextRow: [GitGraphEdge],
        maxLaneCount: Int
    ) {
        self.commitID = commitID
        self.nodeLane = nodeLane
        self.nodeColorIndex = nodeColorIndex
        self.incomingLanes = incomingLanes
        self.convergingIncomingLanes = convergingIncomingLanes
        self.outgoingLanes = outgoingLanes
        self.connectionsToNextRow = connectionsToNextRow
        self.maxLaneCount = maxLaneCount
    }
}

/// Pure swimlane DAG layout engine computing lane assignments and Bezier edge routing for git commit lists.
public enum GitBranchGraphLayout {
    private struct ActiveLaneSlot {
        let expectedHash: String
        let colorIndex: Int
    }

    private struct IntermediateRow {
        let commitID: String
        let nodeLane: Int
        let nodeColorIndex: Int
        let incomingLanes: [Int: Int]
        let convergingIncomingLanes: [Int: Int]
        let outgoingLanes: [Int: Int]
        let connectionsToNextRow: [GitGraphEdge]
        let rowPeakLaneCount: Int
    }

    public static func compute(
        commits: [GitCommitNode],
        maxLanes: Int = 6
    ) -> [GitGraphRowLayout] {
        guard !commits.isEmpty else { return [] }
        let laneCap = max(1, maxLanes)

        var activeLanes: [ActiveLaneSlot?] = []
        var nextColorIndex = 0
        var intermediateRows: [IntermediateRow] = []
        intermediateRows.reserveCapacity(commits.count)

        func allocateLane(for expectedHash: String, preferredColor: Int? = nil) -> (lane: Int, colorIndex: Int)? {
            let color = preferredColor ?? {
                let assigned = nextColorIndex
                nextColorIndex += 1
                return assigned
            }()
            if let freeIndex = activeLanes.firstIndex(where: { $0 == nil }) {
                activeLanes[freeIndex] = ActiveLaneSlot(expectedHash: expectedHash, colorIndex: color)
                return (freeIndex, color)
            }
            if activeLanes.count < laneCap {
                let newIndex = activeLanes.count
                activeLanes.append(ActiveLaneSlot(expectedHash: expectedHash, colorIndex: color))
                return (newIndex, color)
            }
            return nil
        }

        func trimTrailingNilLanes() {
            while activeLanes.last == nil && !activeLanes.isEmpty {
                activeLanes.removeLast()
            }
        }

        for commit in commits {
            var matchingIndices: [Int] = []
            for (idx, slot) in activeLanes.enumerated() {
                if let slot, slot.expectedHash == commit.hash {
                    matchingIndices.append(idx)
                }
            }

            let nodeLane: Int
            let nodeColorIndex: Int
            var incomingLanes: [Int: Int] = [:]
            var convergingIncomingLanes: [Int: Int] = [:]

            for (idx, slot) in activeLanes.enumerated() {
                if let slot {
                    incomingLanes[idx] = slot.colorIndex
                }
            }

            if let primaryMatch = matchingIndices.first, let primarySlot = activeLanes[primaryMatch] {
                nodeLane = primaryMatch
                nodeColorIndex = primarySlot.colorIndex
                for duplicateLane in matchingIndices.dropFirst() {
                    if let dupSlot = activeLanes[duplicateLane] {
                        convergingIncomingLanes[duplicateLane] = dupSlot.colorIndex
                    }
                    activeLanes[duplicateLane] = nil
                }
            } else if let allocated = allocateLane(for: commit.hash) {
                nodeLane = allocated.lane
                nodeColorIndex = allocated.colorIndex
            } else {
                nodeLane = laneCap - 1
                nodeColorIndex = activeLanes[nodeLane]?.colorIndex ?? {
                    let assigned = nextColorIndex
                    nextColorIndex += 1
                    return assigned
                }()
            }

            // Snapshot pass-through lanes before modifying activeLanes for this commit's parents.
            var passThroughLanes: [Int: Int] = [:]
            for (idx, slot) in activeLanes.enumerated() where idx != nodeLane {
                if let slot {
                    passThroughLanes[idx] = slot.colorIndex
                }
            }

            var connections: [GitGraphEdge] = []
            let parents = commit.parentHashes

            if parents.isEmpty {
                if nodeLane < activeLanes.count {
                    activeLanes[nodeLane] = nil
                }
            } else {
                let firstParent = parents[0]
                if let existingFirstParentLane = activeLanes.enumerated().first(where: { idx, slot in
                    idx != nodeLane && slot?.expectedHash == firstParent
                })?.offset {
                    connections.append(
                        GitGraphEdge(
                            fromLane: nodeLane,
                            toLane: existingFirstParentLane,
                            colorIndex: nodeColorIndex,
                            isMerge: false
                        )
                    )
                    if nodeLane < activeLanes.count {
                        activeLanes[nodeLane] = nil
                    }
                } else {
                    if nodeLane < activeLanes.count {
                        activeLanes[nodeLane] = ActiveLaneSlot(expectedHash: firstParent, colorIndex: nodeColorIndex)
                    }
                    connections.append(
                        GitGraphEdge(
                            fromLane: nodeLane,
                            toLane: nodeLane,
                            colorIndex: nodeColorIndex,
                            isMerge: false
                        )
                    )
                }

                for additionalParent in parents.dropFirst() {
                    if let existingParentLane = activeLanes.enumerated().first(where: { _, slot in
                        slot?.expectedHash == additionalParent
                    })?.offset, let existingSlot = activeLanes[existingParentLane] {
                        connections.append(
                            GitGraphEdge(
                                fromLane: nodeLane,
                                toLane: existingParentLane,
                                colorIndex: existingSlot.colorIndex,
                                isMerge: true
                            )
                        )
                    } else if let allocated = allocateLane(for: additionalParent) {
                        connections.append(
                            GitGraphEdge(
                                fromLane: nodeLane,
                                toLane: allocated.lane,
                                colorIndex: allocated.colorIndex,
                                isMerge: true
                            )
                        )
                    }
                }
            }

            for (lane, colorIndex) in passThroughLanes.sorted(by: { $0.key < $1.key }) {
                connections.append(
                    GitGraphEdge(
                        fromLane: lane,
                        toLane: lane,
                        colorIndex: colorIndex,
                        isMerge: false
                    )
                )
            }

            var outgoingLanes: [Int: Int] = [:]
            for (idx, slot) in activeLanes.enumerated() {
                if let slot {
                    outgoingLanes[idx] = slot.colorIndex
                }
            }

            let highestLaneIndex = max(
                nodeLane,
                incomingLanes.keys.max() ?? 0,
                outgoingLanes.keys.max() ?? 0
            )

            trimTrailingNilLanes()

            intermediateRows.append(
                IntermediateRow(
                    commitID: commit.id,
                    nodeLane: nodeLane,
                    nodeColorIndex: nodeColorIndex,
                    incomingLanes: incomingLanes,
                    convergingIncomingLanes: convergingIncomingLanes,
                    outgoingLanes: outgoingLanes,
                    connectionsToNextRow: connections,
                    rowPeakLaneCount: highestLaneIndex + 1
                )
            )
        }

        let globalMaxLanes = max(1, intermediateRows.map(\.rowPeakLaneCount).max() ?? 1)

        return intermediateRows.map { row in
            GitGraphRowLayout(
                commitID: row.commitID,
                nodeLane: row.nodeLane,
                nodeColorIndex: row.nodeColorIndex,
                incomingLanes: row.incomingLanes,
                convergingIncomingLanes: row.convergingIncomingLanes,
                outgoingLanes: row.outgoingLanes,
                connectionsToNextRow: row.connectionsToNextRow,
                maxLaneCount: globalMaxLanes
            )
        }
    }
}
