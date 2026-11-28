import SwiftUI

/// The one "prepare smirk & smile" block, shared by the source deck and the
/// device-matched media sections. Both show the same readiness lines; only
/// the framing differs.
struct FacePrepCard: View {
    enum Style {
        /// A titled well with a full-width tinted button (source deck).
        case deck
        /// A bare link-style button inside a settings row (media sections).
        case inline
    }

    let prep: FacePrep
    let error: String?
    let canPrepare: Bool
    let style: Style
    let onPrepare: () -> Void

    var body: some View {
        switch style {
        case .deck:
            VStack(alignment: .leading, spacing: 8) {
                Text("Front face prep")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("Make smirk and smile clips from a front still ahead of time. Live feed only — never on back, videos or uploads.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                Button(action: onPrepare) {
                    Label("Prepare smirk & smile", systemImage: "face.smiling")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(MediaTheme.frontTint.opacity(0.16), in: .rect(cornerRadius: 8))
                        .foregroundStyle(MediaTheme.frontTint)
                }
                .buttonStyle(.plain)
                .disabled(!canPrepare)

                status(font: .caption2)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MediaTheme.well, in: .rect(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(MediaTheme.stroke, lineWidth: 1)
            )
        case .inline:
            VStack(alignment: .leading, spacing: 8) {
                Button(action: onPrepare) {
                    Label("Prepare smirk & smile from front still", systemImage: "face.smiling")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(MediaTheme.accent)
                }
                .buttonStyle(.plain)
                .disabled(!canPrepare)

                status(font: .caption)
            }
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func status(font: Font) -> some View {
        if let error {
            Text(error)
                .font(font)
                .foregroundStyle(.secondary)
        } else if prep.isReady {
            Text("Clips ready. Smirk / Smile appear on the pill during a front live feed.")
                .font(font)
                .foregroundStyle(.secondary)
        } else {
            Text("Until both clips exist, stills work exactly as they do today.")
                .font(font)
                .foregroundStyle(.secondary)
        }
    }
}
