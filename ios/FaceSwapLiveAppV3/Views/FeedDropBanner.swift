import SwiftUI

/// The words the pipeline dot cannot say.
///
/// When a page's feed stops (source dropped, hooks lost, link gone quiet) the
/// dot turns red — but nothing told the user what happened or that one tap
/// fixes it. This banner does both: a human sentence for what stopped, and a
/// Reconnect button that re-sends the feed without touching the page. It
/// disappears the moment the health answer reports frames flowing again, so
/// it can never claim a live feed is broken or a dead one is fine.
struct FeedDropBanner: View {
    @Bindable var viewModel: BrowserViewModel

    /// True only while media should be flowing but the page reports it is not.
    private var isDropVisible: Bool {
        viewModel.isMediaActive
            && viewModel.hasSource
            && viewModel.currentURL != nil
            && viewModel.pipelineIndicator == .lost
    }

    /// The handoff wait: the page has the camera but no frames are flowing
    /// yet. A real phone shows a beat of black here too — this names it,
    /// so the wait never reads as a silent failure.
    private var isConnectingVisible: Bool {
        viewModel.isMediaActive
            && viewModel.hasSource
            && viewModel.currentURL != nil
            && viewModel.pipelineIndicator == .silent
    }

    /// One human sentence for the two ways the watchdog sees a drop.
    private var diagnosis: (title: String, detail: String) {
        let health = viewModel.lastHealth
        if let health, !health.liveFeed, health.getUserMediaHooked {
            return ("The feed went quiet",
                    "The page still has the camera, but frames stopped arriving — usually the source dropped or the phone locked. Reconnect sends them again.")
        }
        return ("The feed to this page stopped",
                "The page lost its camera connection. Reconnect re-sends the feed without reloading the page.")
    }

    var body: some View {
        VStack(spacing: 0) {
            if isDropVisible {
                HStack(spacing: 10) {
                    Image(systemName: "antenna.radiowaves.left.and.right.slash")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.red)
                        .frame(width: 30, height: 30)
                        .background(.red.opacity(0.14), in: .circle)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(diagnosis.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(diagnosis.detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    Button {
                        Haptics.tick()
                        viewModel.pipelineLog.addRepair(
                            site: viewModel.currentURL?.host() ?? "",
                            "Reconnected by hand from the banner."
                        )
                        viewModel.forceReinject()
                    } label: {
                        Label("Reconnect", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .background(.red, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Reconnect the camera feed to this page")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemGroupedBackground))
                .overlay(alignment: .bottom) {
                    Divider()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityElement(children: .contain)
            } else if isConnectingVisible {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 30, height: 30)
                        .background(.orange.opacity(0.14), in: .circle)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Connecting the feed…")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("The page has the camera; the first frames are on their way.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemGroupedBackground))
                .overlay(alignment: .bottom) {
                    Divider()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityElement(children: .contain)
            }
        }
        .animation(.spring(duration: 0.3), value: viewModel.pipelineIndicator)
        .zIndex(10)
    }
}
