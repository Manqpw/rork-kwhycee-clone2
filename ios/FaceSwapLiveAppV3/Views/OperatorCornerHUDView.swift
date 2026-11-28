import SwiftUI

/// The four screen corners where the operator overlay can park.
nonisolated enum OperatorHUDCorner: String, CaseIterable, Codable, Sendable {
    case topLeading
    case topTrailing
    case bottomLeading
    case bottomTrailing

    /// Snaps a release point inside `containerSize` to the nearest corner.
    static func nearestCorner(for point: CGPoint, in containerSize: CGSize) -> OperatorHUDCorner {
        let isTrailing = point.x >= containerSize.width * 0.5
        let isBottom = point.y >= containerSize.height * 0.5
        switch (isBottom, isTrailing) {
        case (false, false): return .topLeading
        case (false, true): return .topTrailing
        case (true, false): return .bottomLeading
        case (true, true): return .bottomTrailing
        }
    }

    /// Anchor point in `containerSize` for computing drag end coordinates.
    func anchorPoint(in containerSize: CGSize, inset: CGFloat = 48) -> CGPoint {
        let w = max(inset * 2, containerSize.width)
        let h = max(inset * 2, containerSize.height)
        switch self {
        case .topLeading:
            return CGPoint(x: inset, y: inset)
        case .topTrailing:
            return CGPoint(x: w - inset, y: inset)
        case .bottomLeading:
            return CGPoint(x: inset, y: h - inset)
        case .bottomTrailing:
            return CGPoint(x: w - inset, y: h - inset)
        }
    }
}

/// Pure value snapshot of the operator corner overlay.
///
/// Follows the honesty rule: every metric that is not currently measured or active
/// reports `"not timed"` rather than guessing or showing a stale figure.
nonisolated struct OperatorCornerHUDState: Equatable, Sendable {
    static let notTimed = "not timed"

    let slotLabel: String
    let drawFpsLabel: String
    let liveLinkLabel: String
    let liveLinkStatusLevel: LiveLinkStatusLevel
    let expressionLabel: String
    let expressionProgress: Double?

    static func make(
        activeFacing: BrowserViewModel.CameraFacing?,
        frontQueueIndex: Int,
        backQueueIndex: Int,
        hasFrontSource: Bool,
        hasBackSource: Bool,
        drawFps: Double,
        liveLinkEnabled: Bool,
        liveLinkPort: UInt16,
        hasRecentPacket: Bool,
        packetRateHz: Double,
        liveLinkStatusLevel: LiveLinkStatusLevel,
        facePump: FacePumpState?,
        now: TimeInterval = FaceClock.now()
    ) -> OperatorCornerHUDState {
        let slotLabel: String
        if let activeFacing {
            let slotNumber = (activeFacing == .back ? backQueueIndex : frontQueueIndex) + 1
            let cameraName = activeFacing == .back ? "Back" : "Front"
            slotLabel = "\(cameraName) · Slot \(slotNumber)"
        } else if hasFrontSource {
            slotLabel = "Front · Slot \(frontQueueIndex + 1)"
        } else if hasBackSource {
            slotLabel = "Back · Slot \(backQueueIndex + 1)"
        } else {
            slotLabel = notTimed
        }

        let drawFpsLabel: String
        if drawFps > 0 {
            drawFpsLabel = String(format: "%.1f fps", drawFps)
        } else {
            drawFpsLabel = notTimed
        }

        let liveLinkLabel: String
        if liveLinkEnabled, liveLinkPort > 0, hasRecentPacket, packetRateHz > 0 {
            liveLinkLabel = String(format: "Locked · %.0f Hz", packetRateHz)
        } else {
            liveLinkLabel = notTimed
        }

        let expressionProgress = facePump?.progress(at: now)
        let expressionLabel: String
        if let pump = facePump, let progress = expressionProgress {
            let pct = Int((progress * 100).rounded())
            if case .joystick = pump.mode {
                expressionLabel = "Joystick · \(pct)%"
            } else {
                expressionLabel = "\(pump.kind.title) · \(pct)%"
            }
        } else {
            expressionLabel = notTimed
        }

        return OperatorCornerHUDState(
            slotLabel: slotLabel,
            drawFpsLabel: drawFpsLabel,
            liveLinkLabel: liveLinkLabel,
            liveLinkStatusLevel: liveLinkStatusLevel,
            expressionLabel: expressionLabel,
            expressionProgress: expressionProgress
        )
    }

    @MainActor
    static func from(
        viewModel: BrowserViewModel,
        tracking: FaceTrackingController,
        now: TimeInterval = FaceClock.now()
    ) -> OperatorCornerHUDState {
        let hasFront = viewModel.frontImage != nil || viewModel.frontVideoURL != nil
            || viewModel.frontImage2 != nil || viewModel.frontVideoURL2 != nil
        let hasBack = viewModel.backImage != nil || viewModel.backVideoURL != nil
            || viewModel.backImage2 != nil || viewModel.backVideoURL2 != nil
        let hasRecent = tracking.senderName != nil
            && tracking.packetHealth.secondsSinceLastPacket <= LiveLinkStatusLevel.criticalAgeSeconds
        return make(
            activeFacing: viewModel.activeStreamFacing,
            frontQueueIndex: viewModel.frontQueueIndex,
            backQueueIndex: viewModel.backQueueIndex,
            hasFrontSource: hasFront,
            hasBackSource: hasBack,
            drawFps: viewModel.drawFps,
            liveLinkEnabled: tracking.isEnabled,
            liveLinkPort: tracking.port,
            hasRecentPacket: hasRecent,
            packetRateHz: tracking.packetHealth.ratePerSecond,
            liveLinkStatusLevel: tracking.liveLinkStatusLevel,
            facePump: viewModel.facePump,
            now: now
        )
    }
}

/// Draggable, collapsible corner operator overlay showing active slot, real draw FPS,
/// Live Link lock, and an expression progress ring.
///
/// Rendered natively above the web view so it never appears in what the page sees.
struct OperatorCornerHUDView: View {
    @Bindable var viewModel: BrowserViewModel
    var isHidden: Bool = false

    @Environment(FaceTrackingController.self) private var tracking
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage("operator_hud_corner") private var parkedCornerRaw: String = OperatorHUDCorner.topLeading.rawValue
    @AppStorage("operator_hud_collapsed") private var isCollapsed: Bool = false

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging: Bool = false
    @State private var nowTick: TimeInterval = FaceClock.now()

    private var parkedCorner: OperatorHUDCorner {
        OperatorHUDCorner(rawValue: parkedCornerRaw) ?? .topLeading
    }

    private var cornerAlignment: Alignment {
        switch parkedCorner {
        case .topLeading: return .topLeading
        case .topTrailing: return .topTrailing
        case .bottomLeading: return .bottomLeading
        case .bottomTrailing: return .bottomTrailing
        }
    }

    private var state: OperatorCornerHUDState {
        OperatorCornerHUDState.from(viewModel: viewModel, tracking: tracking, now: nowTick)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: cornerAlignment) {
                Color.clear
                    .allowsHitTesting(false)

                Group {
                    if isCollapsed {
                        collapsedDot
                    } else {
                        expandedCard
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, parkedCorner == .topLeading || parkedCorner == .topTrailing ? 12 : 0)
                .padding(.bottom, parkedCorner == .bottomLeading || parkedCorner == .bottomTrailing ? 66 : 0)
                .offset(dragOffset)
                .scaleEffect(isDragging ? 1.04 : 1.0)
                .gesture(dragGesture(in: geo.size))
                .onTapGesture {
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                        isCollapsed.toggle()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .opacity(isHidden ? 0 : 1)
        .allowsHitTesting(!isHidden)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isHidden)
        .task(id: viewModel.facePump != nil || tracking.isEnabled) {
            while !Task.isCancelled {
                nowTick = FaceClock.now()
                let sleepMs = viewModel.facePump != nil ? 50 : 250
                try? await Task.sleep(for: .milliseconds(sleepMs))
            }
        }
    }

    private var collapsedDot: some View {
        let current = state
        return ZStack {
            Circle()
                .fill(.ultraThinMaterial)
                .overlay(Circle().fill(Color.black.opacity(0.42)))
                .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.8))
                .frame(width: 28, height: 28)

            if let progress = current.expressionProgress {
                Circle()
                    .trim(from: 0, to: CGFloat(progress))
                    .stroke(Color.cyan, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 23, height: 23)
            }

            Circle()
                .fill(statusDotColor(for: current))
                .frame(width: 8, height: 8)
        }
        .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Operator overlay collapsed")
        .accessibilityHint("Tap to expand or drag to any corner")
    }

    private var expandedCard: some View {
        let current = state
        return HStack(spacing: 8) {
            expressionProgressRing(progress: current.expressionProgress, statusColor: statusDotColor(for: current))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(current.slotLabel)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.95))

                    Text("·")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.4))

                    Text(current.drawFpsLabel)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(current.drawFpsLabel == OperatorCornerHUDState.notTimed ? .white.opacity(0.55) : .green)
                }

                HStack(spacing: 6) {
                    Text("Link: \(current.liveLinkLabel)")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(liveLinkTint(for: current))

                    if current.expressionProgress != nil {
                        Text("·")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.4))
                        Text(current.expressionLabel)
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.cyan)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.black.opacity(0.44))
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.7)
            }
        }
        .shadow(color: .black.opacity(0.38), radius: isDragging ? 12 : 7, y: isDragging ? 6 : 3)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Operator corner overlay")
    }

    private func expressionProgressRing(progress: Double?, statusColor: Color) -> some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.14), lineWidth: 2.2)
                .frame(width: 18, height: 18)

            if let progress {
                Circle()
                    .trim(from: 0, to: CGFloat(progress))
                    .stroke(Color.cyan, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 18, height: 18)
            }

            Circle()
                .fill(statusColor)
                .frame(width: 6.5, height: 6.5)
        }
    }

    private func statusDotColor(for current: OperatorCornerHUDState) -> Color {
        if current.liveLinkLabel != OperatorCornerHUDState.notTimed {
            switch current.liveLinkStatusLevel {
            case .healthy: return .green
            case .warning: return .orange
            case .critical: return .red
            }
        }
        if current.drawFpsLabel != OperatorCornerHUDState.notTimed {
            return .green
        }
        return .secondary
    }

    private func liveLinkTint(for current: OperatorCornerHUDState) -> Color {
        guard current.liveLinkLabel != OperatorCornerHUDState.notTimed else {
            return .white.opacity(0.55)
        }
        switch current.liveLinkStatusLevel {
        case .healthy: return .green
        case .warning: return .orange
        case .critical: return .red
        }
    }

    private func dragGesture(in containerSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                isDragging = true
                dragOffset = value.translation
            }
            .onEnded { value in
                isDragging = false
                let start = parkedCorner.anchorPoint(in: containerSize)
                let endPoint = CGPoint(
                    x: start.x + value.translation.width,
                    y: start.y + value.translation.height
                )
                let targetCorner = OperatorHUDCorner.nearestCorner(for: endPoint, in: containerSize)
                withAnimation(reduceMotion ? nil : .spring(duration: 0.28)) {
                    parkedCornerRaw = targetCorner.rawValue
                    dragOffset = .zero
                }
            }
    }
}
