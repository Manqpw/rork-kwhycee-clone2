import SwiftUI

/// The six prepared frames of one slot as a row of small pills: a filled pill
/// is a copy that is ready, a ringed one is being made, a hollow one is still
/// to come. Landscape frames sit on the left, upright ones on the right, so
/// the row reads as two families at a glance.
struct PreparedFramesStrip: View {
    let variants: SlotVariants
    var tint: Color = MediaTheme.accent

    private static let pillHeight: CGFloat = 20

    private var landscape: [FrameVariant] { FrameVariant.all.filter { !$0.isPortrait } }
    private var portrait: [FrameVariant] { FrameVariant.all.filter { $0.isPortrait } }

    var body: some View {
        // One row when there is room (Media Controls); otherwise a landscape
        // row and an upright row, so every pill keeps a fixed height and a
        // readable label instead of being crushed into a tall sliver.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                ForEach(FrameVariant.all) { variant in
                    pill(variant, showsIcon: true)
                }
            }

            VStack(spacing: 4) {
                familyRow(landscape, icon: "iphone.landscape")
                familyRow(portrait, icon: "iphone")
            }
        }
        .animation(.easeOut(duration: 0.25), value: variants.readyCount)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(variants.readyCount) of \(variants.total) frames ready")
    }

    private func familyRow(_ family: [FrameVariant], icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 14, height: Self.pillHeight)
            ForEach(family) { variant in
                pill(variant, showsIcon: false)
            }
        }
    }

    private func pill(_ variant: FrameVariant, showsIcon: Bool) -> some View {
        let ready = variants.ready[variant.key] != nil
        let failed = variants.failed.contains(variant.key)
        let progress = variants.progress[variant.key]
        return HStack(spacing: 3) {
            if showsIcon {
                Image(systemName: variant.isPortrait ? "iphone" : "iphone.landscape")
                    .font(.system(size: 8, weight: .bold))
            }
            Text(shortLabel(variant))
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(ready ? Color.black.opacity(0.85) : (failed ? Color.orange : Color.secondary))
        .padding(.horizontal, 6)
        .frame(height: Self.pillHeight)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                Capsule().fill(ready ? tint : Color.white.opacity(0.05))
                if let progress, !ready {
                    Capsule()
                        .fill(tint.opacity(0.35))
                        .mask(alignment: .leading) {
                            GeometryReader { geo in
                                Rectangle().frame(width: geo.size.width * progress)
                            }
                        }
                }
            }
        }
        .overlay(
            Capsule().strokeBorder(
                ready ? Color.clear : (failed ? Color.orange.opacity(0.6) : Color.white.opacity(0.14)),
                lineWidth: 0.8
            )
        )
    }

    /// `1080p`, `720p`, `480p` — the figure a frame is known by.
    private func shortLabel(_ variant: FrameVariant) -> String {
        "\(min(variant.width, variant.height))p"
    }
}

/// `4/6` on a slot card: how many of the six prepared frames are ready.
///
/// Filled in the slot's tint once all six are in, outlined while they are
/// still being made, and amber when a build stopped with copies missing.
struct PreparedCountBadge: View {
    let variants: SlotVariants
    var tint: Color = MediaTheme.accent

    private var tone: Color {
        if variants.isComplete { return tint }
        if variants.hasFailures { return .orange }
        return tint
    }

    var body: some View {
        HStack(spacing: 3) {
            if variants.isBuilding {
                PreparingRing(progress: variants.overallProgress)
                    .frame(width: 10, height: 10)
            } else if variants.hasFailures {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 7, weight: .bold))
            } else if variants.isComplete {
                Image(systemName: "checkmark")
                    .font(.system(size: 7, weight: .black))
            }
            Text(variants.countLabel)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .foregroundStyle(variants.isComplete ? Color.black.opacity(0.85) : tone)
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background {
            Capsule().fill(variants.isComplete ? tint : tone.opacity(0.12))
        }
        .overlay(
            Capsule().strokeBorder(variants.isComplete ? Color.clear : tone.opacity(0.5), lineWidth: 0.8)
        )
        .animation(.easeOut(duration: 0.25), value: variants.readyCount)
        .animation(.easeOut(duration: 0.25), value: variants.isBuilding)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(variants.readyCount) of \(variants.total) frames ready")
    }
}

/// A tiny ring on a pill thumbnail while a slot's frames are being made.
struct PreparingRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.black.opacity(0.6))
            Circle()
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1.5)
            Circle()
                .trim(from: 0, to: max(0.04, min(1, progress)))
                .stroke(MediaTheme.accent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(0.75)
        }
        .frame(width: 13, height: 13)
        .animation(.easeOut(duration: 0.3), value: progress)
        .accessibilityLabel("Preparing frames")
    }
}

/// One titled line in Media Controls: the slot's name, its strip and a word
/// on where the build has got to.
struct PreparedFramesRow: View {
    let title: String
    let variants: SlotVariants
    let summary: String
    /// Re-runs only the frames that failed; shown once a build has stopped
    /// with copies missing.
    var onRetry: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(summary)
                    .font(.caption2)
                    .foregroundStyle(summaryTone)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if variants.hasFailures, let onRetry {
                    Button(action: onRetry) {
                        Label("Retry", systemImage: "arrow.clockwise")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.orange.opacity(0.16), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Retry \(variants.failedCount) failed frames for \(title)")
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
            PreparedFramesStrip(variants: variants)
        }
        .animation(.easeOut(duration: 0.2), value: variants.hasFailures)
    }

    private var summaryTone: Color {
        if variants.isComplete { return MediaTheme.accent }
        if variants.hasFailures { return .orange }
        return .secondary
    }
}
