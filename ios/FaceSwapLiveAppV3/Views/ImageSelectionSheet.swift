import SwiftUI
import PhotosUI

struct ImageSelectionSheet: View {
    let onImageSelected: (UIImage) -> Void
    @State private var pickerItem: PhotosPickerItem?
    @State private var loadFailed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                Text("Choose an Image")
                    .font(.title2.bold())
                    .padding(.top, 4)

                PhotosPicker(selection: $pickerItem, matching: .images) {
                    OptionCard(
                        icon: "photo.on.rectangle.angled",
                        title: "Choose a photo",
                        subtitle: "Pick a clear, front-facing face from Photos",
                        colors: [Color(red: 0.2, green: 0.5, blue: 1.0), Color(red: 0.3, green: 0.8, blue: 0.9)]
                    )
                }
                .padding(.horizontal)
                .accessibilityLabel("Choose a photo from Photos")

                if loadFailed {
                    Label("That photo could not be loaded. Try another one.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("Tips")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)

                    VStack(alignment: .leading, spacing: 8) {
                        TipRow(icon: "face.smiling", text: "Use a clear, front-facing photo")
                        TipRow(icon: "sun.max", text: "Good lighting gives better results")
                        TipRow(icon: "person.crop.rectangle", text: "One face per photo works best")
                    }
                    .padding(.horizontal)
                }

                Spacer()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .onChange(of: pickerItem) { _, item in
            loadImage(from: item)
        }
    }

    private func loadImage(from item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                loadFailed = false
                onImageSelected(image)
            } else {
                loadFailed = true
            }
        }
    }
}

private struct OptionCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let colors: [Color]

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 34))
                .foregroundStyle(.white)

            VStack(spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .background(
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .clipShape(.rect(cornerRadius: 16))
    }
}

private struct TipRow: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}
