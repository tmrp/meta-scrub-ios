//
//  WelcomeView.swift
//  Meta Scrub
//

import SwiftUI
import PhotosUI

struct WelcomeView: View {
    @Bindable var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                heroIcon
                    .padding(.top, 48)

                Text("Meta Scrub")
                    .font(.largeTitle.bold())
                    .padding(.top, 28)

                Text("Remove hidden metadata from photos and videos before you share them.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                    .padding(.top, 8)

                VStack(alignment: .leading, spacing: 22) {
                    FeatureRow(symbol: "location.slash.fill",
                               tint: .red,
                               title: "Strips GPS location",
                               detail: "The exact places you've been stay private.")
                    FeatureRow(symbol: "camera.fill",
                               tint: .orange,
                               title: "Removes device details",
                               detail: "Camera model, serial numbers, software and settings.")
                    FeatureRow(symbol: "hand.raised.fill",
                               tint: .accentColor,
                               title: "100% on device",
                               detail: "Your files never leave your iPhone.")
                    FeatureRow(symbol: "sparkles",
                               tint: .purple,
                               title: "Original quality",
                               detail: "Pixels are untouched — only metadata is removed.")
                }
                .padding(.horizontal, 36)
                .padding(.top, 40)
            }
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                PhotosPicker(selection: $model.selection,
                             matching: .any(of: [.images, .videos]),
                             photoLibrary: .shared()) {
                    HStack {
                        if model.isImporting {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "photo.on.rectangle.angled")
                        }
                        Text(model.isImporting ? "Adding…" : "Choose Photos & Videos")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .disabled(model.isImporting)

                Text("Cleaned copies are created — your originals are never changed.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .background(.bar)
        }
    }

    private var heroIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(
                    LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.55)],
                                   startPoint: .topLeading,
                                   endPoint: .bottomTrailing)
                )
                .frame(width: 128, height: 128)
                .shadow(color: Color.accentColor.opacity(0.35), radius: 18, y: 10)

            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 62, weight: .medium))
                .foregroundStyle(.white)
        }
    }
}

private struct FeatureRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

#Preview {
    NavigationStack {
        WelcomeView(model: AppModel())
    }
}
