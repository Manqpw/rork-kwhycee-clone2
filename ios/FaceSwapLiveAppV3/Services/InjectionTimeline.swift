import Foundation

/// One step of an injection session, recorded the moment it happens: the
/// permission answer, the camera the page settled on, the first status with
/// frames flowing, a media swap. The timeline exists so a failed session can
/// be read back step by step — including the step that never arrived.
nonisolated struct InjectionStageEvent: Identifiable, Sendable, Equatable, Codable {
    nonisolated enum Stage: String, Sendable, Codable, CaseIterable {
        case permission
        case cameraSelected
        case framesFlowing
        case mediaSwapped

        nonisolated var label: String {
            switch self {
            case .permission: "Permission answered"
            case .cameraSelected: "Camera selected"
            case .framesFlowing: "Frames flowing"
            case .mediaSwapped: "Media swapped"
            }
        }

        nonisolated var icon: String {
            switch self {
            case .permission: "hand.raised.fill"
            case .cameraSelected: "camera.fill"
            case .framesFlowing: "play.rectangle.on.rectangle.fill"
            case .mediaSwapped: "arrow.2.squarepath"
            }
        }
    }

    let id: UUID
    let date: Date
    let stage: Stage
    /// Short, honest detail — the side, the media number, granted or denied.
    /// Anything unmeasured is simply left out, never guessed.
    let detail: String

    init(stage: Stage, detail: String = "") {
        id = UUID()
        date = Date()
        self.stage = stage
        self.detail = detail
    }
}

/// Compact injection timeline, shown at the top of the Pipeline section in
/// Diagnostics.
///
/// Oldest first, so a session reads as a story instead of a tail. In memory
/// only, capped, and wiped with the rest of the diagnostics — nothing about a
/// session survives a relaunch.
@Observable
@MainActor
final class InjectionTimelineStore {
    /// Chronological. Oldest first.
    private(set) var events: [InjectionStageEvent] = []

    private let cap = 60

    func record(_ stage: InjectionStageEvent.Stage, _ detail: String = "") {
        events.append(InjectionStageEvent(stage: stage, detail: detail))
        if events.count > cap {
            events.removeFirst(events.count - cap)
        }
    }

    func clear() {
        events.removeAll()
    }
}
