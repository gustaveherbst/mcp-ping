import Foundation
import Combine

public struct AlertItem: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public let agent: String
    public let task: String
    public let neededFromUser: String?
    public let informationalOnly: Bool
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        agent: String,
        task: String,
        neededFromUser: String? = nil,
        informationalOnly: Bool? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        let trimmedAgent = agent.trimmingCharacters(in: .whitespacesAndNewlines)
        self.agent = trimmedAgent.isEmpty ? "Remote Agent" : trimmedAgent

        let trimmedTask = task.trimmingCharacters(in: .whitespacesAndNewlines)
        self.task = trimmedTask.isEmpty ? "Agent Notification" : trimmedTask

        let trimmedNeeded = neededFromUser?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasAction = !(trimmedNeeded ?? "").isEmpty

        if let explicitInfo = informationalOnly {
            self.informationalOnly = explicitInfo
            self.neededFromUser = explicitInfo ? nil : (hasAction ? trimmedNeeded : "User attention requested")
        } else {
            self.informationalOnly = !hasAction
            self.neededFromUser = hasAction ? trimmedNeeded : nil
        }
        self.createdAt = createdAt
    }
}

@MainActor
public final class AlertStore: ObservableObject {
    /// Active alerts ordered newest-first.
    @Published public private(set) var alerts: [AlertItem] = []

    /// Index into `alerts` for the card currently at the top (front) of the deck.
    @Published public private(set) var currentIndex: Int = 0

    /// Monotonically increments whenever a new alert arrives.
    @Published public private(set) var arrivalRevision: Int = 0

    public var onAlertsChanged: (() -> Void)?
    public var onNewAlertArrived: ((AlertItem) -> Void)?

    public init() {}

    public var count: Int {
        alerts.count
    }

    public var hasAlerts: Bool {
        !alerts.isEmpty
    }

    public var topAlert: AlertItem? {
        guard alerts.indices.contains(currentIndex) else { return alerts.first }
        return alerts[currentIndex]
    }

    /// Returns the deck depth of `item` (`0` = front/top card, `1` = second card, etc.).
    public func deckDepth(of item: AlertItem) -> Int {
        guard !alerts.isEmpty, let idx = alerts.firstIndex(where: { $0.id == item.id }) else {
            return 0
        }
        return (idx - currentIndex + alerts.count) % alerts.count
    }

    @discardableResult
    public func enqueue(_ item: AlertItem) -> AlertItem {
        alerts.insert(item, at: 0)
        currentIndex = 0
        arrivalRevision &+= 1
        onNewAlertArrived?(item)
        onAlertsChanged?()
        return item
    }

    public func dismissTop() {
        guard !alerts.isEmpty else { return }
        let idx = alerts.indices.contains(currentIndex) ? currentIndex : 0
        alerts.remove(at: idx)
        if alerts.isEmpty {
            currentIndex = 0
        } else if currentIndex >= alerts.count {
            currentIndex = 0
        }
        onAlertsChanged?()
    }

    public func dismiss(id: UUID) {
        guard let idx = alerts.firstIndex(where: { $0.id == id }) else { return }
        alerts.remove(at: idx)
        if alerts.isEmpty {
            currentIndex = 0
        } else if idx < currentIndex {
            currentIndex = max(0, currentIndex - 1)
        } else if currentIndex >= alerts.count {
            currentIndex = 0
        }
        onAlertsChanged?()
    }

    public func nextCard() {
        guard alerts.count > 1 else { return }
        currentIndex = (currentIndex + 1) % alerts.count
    }

    public func previousCard() {
        guard alerts.count > 1 else { return }
        currentIndex = (currentIndex - 1 + alerts.count) % alerts.count
    }

    public func bringToTop(id: UUID) {
        guard let idx = alerts.firstIndex(where: { $0.id == id }) else { return }
        currentIndex = idx
    }
}
