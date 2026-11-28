import SwiftUI

/// Floating quick-access layer over the browser.
///
/// A shortcut only — the bottom camera button and the full settings sheet are
/// untouched and remain the place for detailed setup.
/// Press feedback for the pill's round controls (shared with the pill's
/// sub-views in `PillLiveZoom` and `PillCameraModule`).
struct PillPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct MediaControlPill: View {
    @Bindable var viewModel: BrowserViewModel
    var isHidden: Bool
    /// Front/Back thumbnails jump here now that sources live in My Media.
    var onOpenSources: (() -> Void)? = nil
    var onOpenControls: (BrowserViewModel.CameraFacing) -> Void
    /// Long-press on the face button opens the Face Tracking sheet.
    var onOpenFaceTracking: (() -> Void)? = nil

    @Environment(FaceTrackingController.self) private var tracking

    @State private var drag: CGSize = .zero
    @State private var isDragging: Bool = false
    @State private var measuredWidth: CGFloat = 218
    /// The searching pulse on the face button.
    @State private var faceBreathing = false
    /// The face button's press feedback, driven by its own gesture.
    @State private var facePressed = false
    /// Whether the long-press 2D expression joystick pad is open.
    @State private var isJoystickOpen = false
    /// Normalized (-1…1, -1…1) thumb position on the 2D expression pad.
    @State private var joystickThumb: CGPoint = .zero

    private var store: MediaBehaviorStore { viewModel.behavior }
    private var placement: PillPlacement { store.pillPlacement }

    /// The pill's geometry, shared with anything that positions itself
    /// relative to it (the one-time tip under it, for example).
    enum Layout {
        /// Capsule height.
        static let height: CGFloat = 58
        /// Gap kept above and below the pill's travel range.
        static let verticalInset: CGFloat = 12
        /// How far below the pill's centre the discovery tip sits.
        static let tipOffset: CGFloat = 44

        /// Where the pill's centre rests for a placement inside this height.
        static func restingY(in height: CGFloat, fraction: CGFloat) -> CGFloat {
            verticalInset + usableHeight(in: height) * fraction + Layout.height / 2
        }

        /// The vertical span the pill can travel in.
        static func usableHeight(in height: CGFloat) -> CGFloat {
            max(height - Layout.height - verticalInset * 2, 1)
        }
    }

    private let edgeInset: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            let restingY = Layout.restingY(in: geo.size.height, fraction: placement.verticalFraction)

            Group {
                if placement.isTucked {
                    tuckedTab
                        .position(
                            x: placement.isLeftEdge ? 26 : geo.size.width - 26,
                            y: restingY
                        )
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                } else {
                    pillBody
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.size.width
                        } action: { width in
                            if width > 0 { measuredWidth = width }
                        }
                        // Sits under the tools without changing their size, so
                        // saying what a press did can never move the buttons.
                        .overlay(alignment: placement.isLeftEdge ? .bottomLeading : .bottomTrailing) {
                            if let notice = viewModel.reinjectNotice {
                                reinjectNoticeLabel(notice)
                                    .fixedSize()
                                    .offset(y: 25)
                                    // Says what happened and nothing more: a tap
                                    // meant for the tools must never land on it.
                                    .allowsHitTesting(false)
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }
                        .overlay(alignment: placement.verticalFraction > 0.35 ? .top : .bottom) {
                            if isJoystickOpen && showFaceButtons {
                                expressionJoystickOverlay
                                    .offset(y: placement.verticalFraction > 0.35 ? -136 : 136)
                                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                            }
                        }
                        .animation(.spring(response: 0.32, dampingFraction: 0.78), value: isJoystickOpen)
                        .animation(.easeOut(duration: 0.2), value: viewModel.reinjectNotice)
                        .offset(drag)
                        .position(
                            x: pillCenterX(in: geo.size.width),
                            y: restingY
                        )
                        .gesture(dragGesture(in: geo.size))
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.42, dampingFraction: 0.78), value: placement)
        }
        .allowsHitTesting(!isHidden)
        .opacity(isHidden ? 0 : 1)
        .animation(.easeOut(duration: 0.18), value: isHidden)
        .task { Haptics.prepare() }
    }

    private func pillCenterX(in width: CGFloat) -> CGFloat {
        let halfWidth = measuredWidth / 2
        return placement.isLeftEdge
            ? edgeInset + halfWidth
            : width - edgeInset - halfWidth
    }

    // MARK: - Pill

    /// The row tightens while the zoom cluster is on screen, so every control
    /// still fits across a phone rather than running off the far edge.
    private var controlSpacing: CGFloat {
        viewModel.canZoomLiveFeed ? 6 : 10
    }

    private var pillBody: some View {
        HStack(spacing: controlSpacing) {
            powerButton
            if showsFaceTracking {
                faceTrackingButton
            }
            nextButton
            reinjectButton
            if viewModel.behavior.settings.liveMotion {
                freezeButton
            }
            if viewModel.canZoomLiveFeed {
                PillLiveZoom(viewModel: viewModel)
            }
            if showFaceButtons {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(FacePumpKind.allCases) { kind in
                            faceButton(
                                title: kind.title,
                                systemImage: kind.systemImage,
                                kind: kind
                            )
                        }
                    }
                }
                .frame(maxWidth: 148)
            }

            Rectangle()
                .fill(.white.opacity(0.12))
                .frame(width: 1, height: 30)

            PillCameraModule(viewModel: viewModel, facing: .front, onOpenSources: onOpenSources, onOpenControls: onOpenControls)
            PillCameraModule(viewModel: viewModel, facing: .back, onOpenSources: onOpenSources, onOpenControls: onOpenControls)
        }
        .padding(.horizontal, 12)
        .frame(height: Layout.height)
        .background(pillBackground)
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.22), .white.opacity(0.04)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.8
                )
        )
        .clipShape(.capsule)
        // The pipeline dot sits just outside the capsule's top edge — beside
        // the pill, not inside it, and never under a press.
        .overlay(alignment: .top) {
            PipelineDot(state: viewModel.pipelineIndicator)
                .offset(y: -11)
                .allowsHitTesting(false)
        }
        .animation(.easeOut(duration: 0.25), value: viewModel.pipelineIndicator)
        .shadow(color: .black.opacity(0.42), radius: isDragging ? 22 : 14, y: isDragging ? 12 : 7)
        .scaleEffect(isDragging ? 1.05 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isDragging)
    }

    private var pillBackground: some View {
        ZStack {
            Capsule().fill(.ultraThinMaterial)
            Capsule().fill(Color.black.opacity(0.34))
            if viewModel.isMediaActive {
                Capsule()
                    .fill(
                        RadialGradient(
                            colors: [Color.green.opacity(0.18), .clear],
                            center: .leading,
                            startRadius: 2,
                            endRadius: 130
                        )
                    )
            }
        }
    }

    private var tuckedTab: some View {
        Button {
            Haptics.tick()
            store.pillPlacement.isTucked = false
        } label: {
            ZStack {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(Color.black.opacity(0.36)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.8))

                Image(systemName: placement.isLeftEdge ? "chevron.right" : "chevron.left")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(viewModel.isMediaActive ? Color.green : .white.opacity(0.75))

                // The face button's state survives the tuck as a dot.
                if showsFaceTracking {
                    Circle()
                        .fill(tracking.mood.tint)
                        .frame(width: 7, height: 7)
                        .offset(x: placement.isLeftEdge ? 11 : -11, y: -16)
                }
            }
            // Minimum touch size, even though the visible capsule is slimmer.
            .frame(width: 44, height: 56)
            .contentShape(Capsule())
            .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Controls

    private var powerButton: some View {
        Button {
            Haptics.firm()
            viewModel.setMediaActive(!viewModel.isMediaActive)
        } label: {
            ZStack {
                Circle()
                    .fill(viewModel.isMediaActive
                          ? Color.green.opacity(0.22)
                          : Color.white.opacity(0.08))
                    .frame(width: 34, height: 34)

                Circle()
                    .strokeBorder(
                        viewModel.isMediaActive ? Color.green.opacity(0.65) : Color.white.opacity(0.18),
                        lineWidth: 1.2
                    )
                    .frame(width: 34, height: 34)

                Image(systemName: "power")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(viewModel.isMediaActive ? Color.green : .white.opacity(0.55))
            }
        }
        .buttonStyle(PillPress())
        .disabled(!viewModel.hasSource)
        .opacity(viewModel.hasSource ? 1 : 0.4)
        .accessibilityLabel(viewModel.isMediaActive ? "Disable media" : "Enable media")
    }

    // MARK: - Face tracking

    /// Only when a still could actually be animated: a debug build with a
    /// still on an active feed. Normal browsing never changes.
    private var showsFaceTracking: Bool {
        LivingStills.isAvailable && viewModel.stillOnActiveFeed
    }

    /// A tap toggles tracking; a long press opens the sheet. The two are one
    /// exclusive pair: a completed long press swallows the tap, and a tap is
    /// recognised only when the hold ends early.
    private var faceTrackingButton: some View {
        let mood = tracking.mood
        return Group {
            ZStack {
                Circle()
                    .fill(mood.fill)
                    .frame(width: 34, height: 34)

                Circle()
                    .strokeBorder(
                        mood.tint.opacity(mood == .off || mood == .waiting ? 0.18 : 0.65),
                        lineWidth: 1.2
                    )
                    .frame(width: 34, height: 34)

                Image(systemName: "faceid")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(mood.tint)
                    .scaleEffect(faceBreathing ? 1.12 : 1)
            }
            .contentShape(.circle)
            .scaleEffect(facePressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: facePressed)
        }
        .onTapGesture {
            Haptics.firm()
            tracking.isEnabled.toggle()
        }
        .onLongPressGesture(minimumDuration: 0.45) {
            Haptics.tick()
            onOpenFaceTracking?()
        } onPressingChanged: { pressing in
            facePressed = pressing
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Face tracking, \(mood.spoken)")
        .accessibilityHint("Tap to turn tracking on or off")
        .accessibilityAction {
            tracking.isEnabled.toggle()
        }
        .accessibilityAction(named: "Face Tracking options") {
            onOpenFaceTracking?()
        }
        .onAppear { setFaceBreathing(mood == .searching) }
        .onChange(of: mood) { _, new in setFaceBreathing(new == .searching) }
    }

    /// Starts and stops the searching pulse. Stopping snaps without the
    /// repeat-forever animation, which would otherwise keep swinging.
    private func setFaceBreathing(_ on: Bool) {
        if on {
            withAnimation(.easeInOut(duration: 1.25).repeatForever(autoreverses: true)) {
                faceBreathing = true
            }
        } else {
            var stop = Transaction()
            stop.disablesAnimations = true
            withTransaction(stop) { faceBreathing = false }
        }
    }

    private var nextButton: some View {
        let fading = viewModel.isFadingMedia

        return Button {
            Haptics.tick()
            viewModel.nextMedia()
        } label: {
            ZStack {
                Circle()
                    .fill(fading ? Color.cyan.opacity(0.18) : Color.white.opacity(0.08))
                    .frame(width: 34, height: 34)

                if fading {
                    Circle()
                        .strokeBorder(Color.cyan.opacity(0.55), lineWidth: 1.2)
                        .frame(width: 34, height: 34)
                }

                Image(systemName: "forward.end.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(fading
                                     ? Color.cyan.opacity(0.95)
                                     : Color.white.opacity(canAdvance ? 0.85 : 0.3))
                    .scaleEffect(fading ? 0.86 : 1)
            }
            .animation(.spring(response: 0.34, dampingFraction: 0.7), value: fading)
        }
        .buttonStyle(PillPress())
        .disabled(!canAdvance)
        .accessibilityLabel("Next media")
        .accessibilityHint(fading ? "Fading the live feed to the next item" : "")
    }

    /// Clears what the page is holding and sends the current media in again.
    ///
    /// The one button for a feed stuck on the previous item, a picture that has
    /// frozen, and media loaded while nothing was live. It repeats the item that
    /// should be showing rather than skipping ahead, so it is safe to press.
    private var reinjectButton: some View {
        let busy = viewModel.isReinjecting

        return Button {
            Haptics.firm()
            viewModel.forceReinject()
        } label: {
            ZStack {
                Circle()
                    .fill(busy ? Color.orange.opacity(0.20) : Color.white.opacity(0.08))
                    .frame(width: 34, height: 34)

                if busy {
                    Circle()
                        .strokeBorder(Color.orange.opacity(0.6), lineWidth: 1.2)
                        .frame(width: 34, height: 34)
                }

                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(busy ? Color.orange : .white.opacity(viewModel.hasSource ? 0.85 : 0.3))
                    .rotationEffect(.degrees(busy ? 180 : 0))
            }
            .animation(.spring(response: 0.42, dampingFraction: 0.72), value: busy)
        }
        .buttonStyle(PillPress())
        .disabled(!viewModel.hasSource)
        .accessibilityLabel("Send the media again")
        .accessibilityHint("Clears what the page is holding and re-sends the current item")
    }

    private func reinjectNoticeLabel(_ notice: String) -> some View {
        Text(notice)
            .font(.system(size: 9, weight: .semibold, design: .rounded))
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.black.opacity(0.62)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.6))
            .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
            .accessibilityLabel(notice)
    }

    private var showFaceButtons: Bool {
        viewModel.behavior.settings.frontFaceButtons
            && viewModel.facePrep.isReady
            && viewModel.activeStreamFacing == .front
            && viewModel.isLiveStreamActive
    }

    /// Presses the prepared expression into the living still for its
    /// envelope's life — ease in, hold, ease out. Long-pressing any expression
    /// button opens the round 2D thumb pad (left/right = head turn, up/down =
    /// nod, distance from centre = strength).
    private func faceButton(title: String, systemImage: String, kind: FacePumpKind) -> some View {
        let isActive: Bool = {
            guard let pump = viewModel.facePump else { return false }
            if case .preset = pump.mode { return pump.kind == kind }
            return false
        }()
        return VStack(spacing: 1) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .bold))
            Text(title)
                .font(.system(size: 7, weight: .heavy, design: .rounded))
                .lineLimit(1)
        }
        .foregroundStyle(isActive ? Color.cyan : .white.opacity(0.85))
        .frame(width: 34, height: 34)
        .background(
            isActive ? Color.cyan.opacity(0.22) : Color.white.opacity(0.08),
            in: .circle
        )
        .overlay(
            Circle()
                .strokeBorder(isActive ? Color.cyan.opacity(0.65) : .clear, lineWidth: 1)
        )
        .contentShape(.circle)
        .onTapGesture {
            Haptics.tick()
            viewModel.pumpFaceExpression(kind)
        }
        .onLongPressGesture(minimumDuration: 0.38) {
            Haptics.firm()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                isJoystickOpen.toggle()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(title)
        .accessibilityHint("Tap for \(title) preset, or long-press for the 2D expression thumb pad")
        .accessibilityAction {
            viewModel.pumpFaceExpression(kind)
        }
        .accessibilityAction(named: "Toggle expression joystick") {
            isJoystickOpen.toggle()
        }
    }

    private var expressionJoystickOverlay: some View {
        let padRadius: CGFloat = 46
        let knobRadius: CGFloat = 15
        return VStack(spacing: 4) {
            HStack(spacing: 6) {
                Text("TURN · NOD")
                    .font(.system(size: 8, weight: .heavy, design: .rounded))
                    .tracking(0.6)
                    .foregroundStyle(.white.opacity(0.8))
                Button {
                    Haptics.tick()
                    viewModel.releaseExpressionJoystick()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                        joystickThumb = .zero
                        isJoystickOpen = false
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close expression thumb pad")
            }

            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .overlay(Circle().fill(Color.black.opacity(0.45)))
                    .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 1))
                    .frame(width: padRadius * 2, height: padRadius * 2)

                // Crosshairs for yaw (left/right) and pitch (up/down).
                Path { path in
                    path.move(to: CGPoint(x: padRadius, y: 8))
                    path.addLine(to: CGPoint(x: padRadius, y: padRadius * 2 - 8))
                    path.move(to: CGPoint(x: 8, y: padRadius))
                    path.addLine(to: CGPoint(x: padRadius * 2 - 8, y: padRadius))
                }
                .stroke(.white.opacity(0.14), lineWidth: 0.8)
                .frame(width: padRadius * 2, height: padRadius * 2)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [.cyan, .cyan.opacity(0.6)],
                            center: .center,
                            startRadius: 1,
                            endRadius: knobRadius
                        )
                    )
                    .overlay(Circle().strokeBorder(.white.opacity(0.55), lineWidth: 1))
                    .frame(width: knobRadius * 2, height: knobRadius * 2)
                    .offset(
                        x: joystickThumb.x * (padRadius - knobRadius),
                        y: joystickThumb.y * (padRadius - knobRadius)
                    )
                    .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
            }
            .frame(width: padRadius * 2, height: padRadius * 2)
            .contentShape(.circle)
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let travel = max(1, padRadius - knobRadius)
                        let dx = (value.location.x - padRadius) / travel
                        let dy = (value.location.y - padRadius) / travel
                        let dist = hypot(dx, dy)
                        let scale = dist > 1 ? 1 / dist : 1
                        let clamped = CGPoint(x: dx * scale, y: dy * scale)
                        joystickThumb = clamped
                        viewModel.updateExpressionJoystick(
                            x: Double(clamped.x),
                            y: Double(clamped.y)
                        )
                    }
                    .onEnded { _ in
                        Haptics.snap()
                        viewModel.releaseExpressionJoystick()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                            joystickThumb = .zero
                        }
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Expression thumb joystick")
            .accessibilityHint("Drag left or right for head turn, up or down for nod, release to spring back")
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(0.35)))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.18), lineWidth: 0.8))
        )
        .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
    }

    private var canAdvance: Bool {
        viewModel.slotCount(facing: .front) > 1 || viewModel.slotCount(facing: .back) > 1
    }

    /// Holds the live picture perfectly still for this site. Live feed only — it
    /// never touches files, the photo chooser or the native camera.
    private var freezeButton: some View {
        let frozen = viewModel.isMotionFrozen
        let eased = viewModel.motionEasedLevel > 0
        let tint: Color = frozen ? .cyan : (eased ? .orange : .white)

        return Button {
            Haptics.firm()
            viewModel.toggleMotionFreeze()
        } label: {
            ZStack {
                Circle()
                    .fill(frozen ? Color.cyan.opacity(0.20) : Color.white.opacity(0.08))
                    .frame(width: 34, height: 34)

                if frozen || eased {
                    Circle()
                        .strokeBorder(tint.opacity(0.6), lineWidth: 1.2)
                        .frame(width: 34, height: 34)
                }

                Image(systemName: frozen ? "snowflake" : "waveform.path")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(tint.opacity(frozen || eased ? 0.95 : 0.6))
            }
        }
        .buttonStyle(PillPress())
        .disabled(viewModel.currentURL == nil)
        .opacity(viewModel.currentURL == nil ? 0.4 : 1)
        .accessibilityLabel(frozen ? "Let the picture move again" : "Hold the picture still")
        .accessibilityHint(eased ? "Movement eased off automatically to keep the feed smooth" : "")
    }

    // MARK: - Dragging

    private func dragGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                if !isDragging {
                    isDragging = true
                    Haptics.tick()
                }
                drag = value.translation
            }
            .onEnded { value in
                isDragging = false

                let usableHeight = Layout.usableHeight(in: size.height)
                let currentY = Layout.verticalInset + usableHeight * placement.verticalFraction + value.translation.height
                let fraction = min(max((currentY - Layout.verticalInset) / usableHeight, 0), 1)

                let currentCenterX = pillCenterX(in: size.width) + value.translation.width
                let goesLeft = currentCenterX < size.width / 2

                // Only a flick that carries on OUT of the edge it is settling
                // against tucks the pill. Crossing to the other side just moves it.
                let overshoot = goesLeft
                    ? -(currentCenterX - measuredWidth / 2)
                    : (currentCenterX + measuredWidth / 2) - size.width
                let flick = value.predictedEndTranslation.width
                let flicksOutward = goesLeft ? flick < -320 : flick > 320
                let shouldTuck = overshoot > 44 || flicksOutward

                withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                    drag = .zero
                    store.pillPlacement.verticalFraction = fraction
                    store.pillPlacement.isLeftEdge = goesLeft
                    store.pillPlacement.isTucked = shouldTuck
                }
                Haptics.snap()
            }
    }
}
