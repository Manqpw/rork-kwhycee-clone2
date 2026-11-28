import SwiftUI

/// Tiny draggable look-in at the injected feed.
///
/// Shows the feed itself — the rendered living-still frame, or the raw media
/// mirror — refreshed twice a second while media is active. The page's own
/// snapshot is only the backup for the rare case neither picture exists. All
/// three pictures are native and cannot be observed by the page, so this adds
/// no detection surface. It appears only once the site has actually asked for
/// the camera, and tapping enlarges; the parked position is remembered across
/// launches.
struct LivePeekView: View {
    @Bindable var viewModel: BrowserViewModel
    /// Hides with the pill: a focused URL bar or a request card takes the
    /// screen, and the peek never sits on top of either.
    var isHidden: Bool = false

    @State private var displayFrame: UIImage?
    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var isEnlarged = false
    @State private var dismissed = false
    /// Distance in from the trailing edge, and down from the top. Parked in
    /// points so the thumbnail stays where the user left it.
    @AppStorage("pipeline_peek_inset") private var parkedInset: Double = 14
    @AppStorage("pipeline_peek_top") private var parkedTop: Double = 150

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private var shouldShow: Bool {
        viewModel.behavior.settings.showLivePeek
            && viewModel.isMediaActive
            && viewModel.hasSource
            && viewModel.currentURL != nil
            && viewModel.hasRequestedCamera
            // Live means live: the page is pulling an injected feed right
            // now. A quiet page, a stopped stream or a feed that switched
            // cameras takes the look-in down until injection really flows.
            && viewModel.isInjectingNow
            && !dismissed
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if shouldShow, let frame = displayFrame {
                thumbnail(frame)
                    .transition(.opacity)
                    .fullScreenCover(isPresented: $isEnlarged) {
                        EnlargedLookInView(viewModel: viewModel)
                    }
            }
        }
        // Hides with the pill: never sits over a focused URL bar or a request
        // card, and tap-through stays with whatever took the screen.
        .opacity(isHidden ? 0 : 1)
        .allowsHitTesting(!isHidden)
        .animation(.easeOut(duration: 0.18), value: isHidden)
        // The look-in belongs to the live feed: refresh while it is shown and
        // the page is really there — never during a load or in the background,
        // so a half-rendered or blank frame is never captured. The feed
        // picture costs nothing; the snapshot backup runs twice a second.
        .task(id: "\(shouldShow)-\(scenePhase == .active)") {
            guard shouldShow, scenePhase == .active else { return }
            while !Task.isCancelled {
                displayFrame = viewModel.peekImage
                if displayFrame == nil, !viewModel.isLoading {
                    viewModel.capturePeekFrame()
                }
                try? await Task.sleep(for: .seconds(0.5))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: shouldShow)
        // Re-enabling the switch brings the look-in back even after a manual
        // dismissal in the same visit.
        .onChange(of: viewModel.behavior.settings.showLivePeek) { _, on in
            if on { dismissed = false }
        }
    }

    private func thumbnail(_ frame: UIImage) -> some View {
        Image(uiImage: frame)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: 72, height: 112)
            .clipShape(.rect(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.white.opacity(0.35), lineWidth: 1)
            )
            .overlay(alignment: .topLeading) {
                PipelineDot(state: viewModel.pipelineIndicator)
                    .offset(x: -4, y: -4)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                Button {
                    dismissed = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.75), .black.opacity(0.45))
                        .frame(width: 30, height: 30)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Hide look-in")
            }
            .overlay(alignment: .bottom) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.65))
                    .padding(.bottom, 5)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.45), radius: isDragging ? 16 : 8, y: isDragging ? 8 : 4)
            .scaleEffect(isDragging ? 1.04 : 1)
            .offset(x: -parkedInset + dragOffset.width, y: parkedTop + dragOffset.height)
            .gesture(dragGesture)
            .onTapGesture { isEnlarged = true }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Feed look-in")
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                isDragging = true
                dragOffset = value.translation
            }
            .onEnded { value in
                isDragging = false
                // Parked inset grows as the thumbnail moves left; the parked
                // top grows as it moves down. Both clamp on screen.
                parkedInset = (parkedInset - value.translation.width).clamped(to: 8...160)
                parkedTop = (parkedTop + value.translation.height).clamped(to: 12...520)
                dragOffset = .zero
            }
    }
}

/// Full-screen look-in. Keeps refreshing from the same feed-truth order as the
/// thumbnail, twice a second, for as long as it is open.
private struct EnlargedLookInView: View {
    @Bindable var viewModel: BrowserViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var frame: UIImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.88).ignoresSafeArea()
            VStack(spacing: 10) {
                if let frame {
                    Image(uiImage: frame)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(.rect(cornerRadius: 14))
                        .overlay(alignment: .topLeading) {
                            PipelineDot(state: viewModel.pipelineIndicator)
                                .padding(10)
                                .allowsHitTesting(false)
                        }
                } else {
                    ProgressView()
                        .frame(height: 220)
                }
                if let line = injectedFeedLine {
                    Text(line)
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.primary)
                }
                Text(viewModel.pipelineIndicator.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(fpsLine)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(fpsLineTint)
            }
            .padding(20)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 44, height: 44)
            }
            .padding(.top, 8)
            .padding(.trailing, 8)
            .accessibilityLabel("Close look-in")
        }
        .task {
            while !Task.isCancelled {
                frame = viewModel.peekImage
                if frame == nil, scenePhase == .active, !viewModel.isLoading {
                    viewModel.capturePeekFrame()
                }
                try? await Task.sleep(for: .seconds(0.5))
            }
        }
    }

    /// The camera the page is actually being sent right now, from the same
    /// feed-truth signals the look-in's own gate reads. Front↔back switches
    /// relabel the look-in the moment either signal moves.
    private var injectedFeedLine: String? {
        if let feed = viewModel.livingFeed {
            return "\(feed.facing == .back ? "Back" : "Front") · Media \(feed.slot + 1)"
        }
        if let facing = viewModel.activeStreamFacing {
            let slot = facing == .back ? viewModel.backQueueIndex : viewModel.frontQueueIndex
            return "\(facing == .back ? "Back" : "Front") · Media \(slot + 1)"
        }
        return nil
    }

    /// The proven rates: what the draw really ran, beside what the page says
    /// it is painting. “—” where a number does not exist yet.
    private var fpsLine: String {
        let draw = viewModel.drawFps > 0 ? String(format: "%.1f", viewModel.drawFps) : "—"
        let feed = viewModel.observedFeed?.frameRate
        let feedText = feed.map { String($0) } ?? "—"
        return "Draw \(draw) fps · Feed \(feedText) fps"
    }

    private var fpsLineTint: Color {
        if viewModel.drawFps == 0 { return .secondary }
        return abs(viewModel.drawFps - FaceTrackingController.drawRate) <= 2 ? .green : .orange
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
