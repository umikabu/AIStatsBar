import Foundation

/// Normalized context-window and compaction progress snapshot read from a local coding session transcript.
public struct SessionContextSnapshot: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let providerID: ProviderID
    public let sessionID: String
    public let title: String
    public let modelName: String?
    public let usedTokens: Int
    public let contextWindowTokens: Int
    public let compactThresholdTokens: Int
    public let isWindowEstimated: Bool
    public let isCompactCalibrated: Bool
    public let updatedAt: Date
    public let isLive: Bool
    public let parentSessionID: String?
    public let agentRole: String?
    public let agentDescription: String?
    public let isRunning: Bool
    public let hasContextMetrics: Bool
    public let subagents: [SessionContextSnapshot]

    public init(
        providerID: ProviderID,
        sessionID: String,
        title: String,
        modelName: String? = nil,
        usedTokens: Int,
        contextWindowTokens: Int,
        compactThresholdTokens: Int,
        isWindowEstimated: Bool,
        isCompactCalibrated: Bool,
        updatedAt: Date,
        isLive: Bool = false,
        parentSessionID: String? = nil,
        agentRole: String? = nil,
        agentDescription: String? = nil,
        isRunning: Bool = false,
        hasContextMetrics: Bool = true,
        subagents: [SessionContextSnapshot] = []
    ) {
        self.id = "\(providerID.rawValue):\(sessionID)"
        self.providerID = providerID
        self.sessionID = sessionID
        self.title = title
        self.modelName = modelName
        self.usedTokens = max(0, usedTokens)
        self.contextWindowTokens = max(1, contextWindowTokens)
        self.compactThresholdTokens = max(1, compactThresholdTokens)
        self.isWindowEstimated = isWindowEstimated
        self.isCompactCalibrated = isCompactCalibrated
        self.updatedAt = updatedAt
        self.isLive = isLive
        self.parentSessionID = parentSessionID
        self.agentRole = agentRole
        self.agentDescription = agentDescription
        self.isRunning = isRunning
        self.hasContextMetrics = hasContextMetrics
        self.subagents = subagents
    }

    public var isSubagent: Bool {
        parentSessionID != nil
    }

    public var runningSubagentCount: Int {
        subagents.count
    }

    public var totalRunningSubagentCount: Int {
        subagents.reduce(0) { $0 + 1 + $1.totalRunningSubagentCount }
    }

    public var hasRunningSubagents: Bool {
        !subagents.isEmpty
    }

    public func updating(
        title: String? = nil,
        isLive: Bool? = nil,
        isRunning: Bool? = nil,
        subagents: [SessionContextSnapshot]? = nil
    ) -> SessionContextSnapshot {
        SessionContextSnapshot(
            providerID: providerID,
            sessionID: sessionID,
            title: title ?? self.title,
            modelName: modelName,
            usedTokens: usedTokens,
            contextWindowTokens: contextWindowTokens,
            compactThresholdTokens: compactThresholdTokens,
            isWindowEstimated: isWindowEstimated,
            isCompactCalibrated: isCompactCalibrated,
            updatedAt: updatedAt,
            isLive: isLive ?? self.isLive,
            parentSessionID: parentSessionID,
            agentRole: agentRole,
            agentDescription: agentDescription,
            isRunning: isRunning ?? self.isRunning,
            hasContextMetrics: hasContextMetrics,
            subagents: subagents ?? self.subagents
        )
    }

    public var usedPercent: Double {
        min(100, max(0, (Double(usedTokens) / Double(contextWindowTokens)) * 100.0))
    }

    public var compactProgressPercent: Double {
        min(100, max(0, (Double(usedTokens) / Double(compactThresholdTokens)) * 100.0))
    }

    public var compactThresholdFractionOfWindow: Double {
        min(1, max(0, Double(compactThresholdTokens) / Double(contextWindowTokens)))
    }

    public var tokensUntilCompact: Int {
        max(0, compactThresholdTokens - usedTokens)
    }

    public var compactRemainingPercent: Double {
        max(0, 100.0 - compactProgressPercent)
    }
}

/// Controls where active local session context rows appear when the "All" filter is active.
public enum AllTabContextPlacement: String, CaseIterable, Codable, Sendable, Identifiable {
    case topSummary = "topSummary"
    case bottomSummary = "bottomSummary"
    case insideProviderCards = "insideProviderCards"
    case hidden = "hidden"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .topSummary:
            return "Top summary card"
        case .bottomSummary:
            return "Bottom summary card"
        case .insideProviderCards:
            return "Inside each provider card"
        case .hidden:
            return "Hidden on All tab"
        }
    }
}
