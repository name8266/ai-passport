import ActivityKit
import Foundation
import UIKit

/// The route model owns the trip. This coordinator only mirrors fresh, privacy-safe guidance.
@MainActor
final class NavigationActivityCoordinator {
    private typealias Live = Activity<NavigationActivityAttributes>
    private typealias State = NavigationActivityAttributes.ContentState

    private var activity: Live?
    private var task: Task<Void, Never>?
    private var pendingUpdate: UUID?
    private var lastState: State?
    private var lastSentAt = -Double.infinity

    init() {
        // A cold app launch has no restored active route. Never revive an old arrow.
        let orphaned = Live.activities
        if !orphaned.isEmpty {
            enqueue {
                for activity in orphaned {
                    await activity.end(Self.content(.waiting), dismissalPolicy: .immediate)
                }
            }
        }
    }

    func start(simulated: Bool) {
        finish()
        guard UIApplication.shared.applicationState == .active,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = State.waiting
        activity = try? Live.request(
            attributes: .init(simulated: simulated),
            content: Self.content(state),
            pushType: nil
        )
        if activity != nil {
            lastState = state
            lastSentAt = ProcessInfo.processInfo.systemUptime
        }
    }

    func update(snapshot: Snapshot) {
        guard let activity, !isOver(activity) else { return }
        // No coordinate, street, destination, or trip-history data is sent to ActivityKit.
        guard snapshot.next.isFinite, (0...10_000_000).contains(snapshot.next) else {
            suspend()
            return
        }
        let maneuver: NavigationActivityAttributes.Maneuver
        switch snapshot.turn {
        case .straight: maneuver = .straight
        case .left: maneuver = .left
        case .right: maneuver = .right
        case .arrive: maneuver = .arrive
        case .mapOnly: maneuver = .complex
        }
        let raw = Int(snapshot.next.rounded())
        let meters = raw >= 1_000 ? Int((Double(raw) / 100).rounded()) * 100 :
            raw >= 100 ? Int((Double(raw) / 10).rounded()) * 10 : raw
        publish(.init(mode: .guiding, maneuver: maneuver, meters: meters))
    }

    func suspend() {
        guard let activity, !isOver(activity) else { return }
        publish(activity.attributes.simulated ? .paused : .waiting)
    }

    func finish() {
        pendingUpdate = nil
        lastState = nil
        lastSentAt = -Double.infinity
        guard let activity else { return }
        self.activity = nil
        enqueue {
            await activity.end(Self.content(.waiting), dismissalPolicy: .immediate)
        }
    }

    private func isOver(_ activity: Live) -> Bool {
        switch activity.activityState {
        case .dismissed, .ended:
            // Respect dismissal. Never restart during the same trip.
            self.activity = nil
            pendingUpdate = nil
            return true
        default:
            return false
        }
    }

    private func publish(_ state: State) {
        guard let activity else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if state.mode == .guiding {
            // Refresh the stale deadline even while stopped at a signal.
            if state == lastState, now - lastSentAt < 2.5 { return }
            if lastState?.mode == .guiding, lastState?.maneuver == state.maneuver,
               now - lastSentAt < 1.0 { return }
        } else if state == lastState {
            return
        }
        lastState = state
        lastSentAt = now
        let token = UUID()
        pendingUpdate = token
        let content = Self.content(state)
        enqueue { [weak self] in
            guard self?.activity?.id == activity.id, self?.pendingUpdate == token else { return }
            // Do not briefly show a cue that expired while the application was suspended.
            if let staleDate = content.staleDate, staleDate <= Date() {
                await activity.update(Self.content(.waiting))
            } else {
                await activity.update(content)
            }
        }
    }

    private static func content(_ state: State) -> ActivityContent<State> {
        .init(
            state: state,
            staleDate: state.mode == .guiding ? Date().addingTimeInterval(4.5) : nil,
            relevanceScore: state.mode == .guiding ? 70 : 35
        )
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = task
        task = Task {
            await previous?.value
            await operation()
        }
    }
}
