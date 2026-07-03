//
//  ItemListView.swift
//  Meta Scrub
//

import SwiftUI
import PhotosUI

struct ItemListView: View {
    @Bindable var model: AppModel

    var body: some View {
        List {
            if model.importFailureCount > 0 {
                Section {
                    Label("\(model.importFailureCount) file(s) couldn't be added.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            Section {
                ForEach(model.items) { item in
                    NavigationLink(value: item.id) {
                        ItemRow(item: item)
                    }
                }
            } footer: {
                if !model.allDone {
                    Text("Tap a file to see exactly what's hidden inside it.")
                }
            }
        }
        .navigationTitle(model.items.count == 1 ? "1 file" : "\(model.items.count) files")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: UUID.self) { id in
            ItemDetailView(model: model, itemID: id)
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Start Over", role: .destructive) {
                    model.reset()
                }
                .disabled(model.isScrubbing || model.isImporting)
            }
            ToolbarItem(placement: .topBarTrailing) {
                PhotosPicker(selection: $model.selection,
                             matching: .any(of: [.images, .videos]),
                             photoLibrary: .shared()) {
                    Image(systemName: "plus")
                }
                .disabled(model.isScrubbing || model.isImporting)
            }
        }
        .safeAreaInset(edge: .bottom) {
            actionBar
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity)
                .background(.bar)
        }
    }

    // MARK: - Bottom action area

    @ViewBuilder
    private var actionBar: some View {
        if model.allDone {
            successCard
        } else {
            VStack(spacing: 10) {
                Button {
                    Task { await model.scrubAll() }
                } label: {
                    HStack {
                        if model.isScrubbing {
                            ProgressView()
                                .tint(.white)
                            Text("Cleaning…")
                                .fontWeight(.semibold)
                        } else {
                            Image(systemName: "bubbles.and.sparkles.fill")
                            Text("Remove Metadata")
                                .fontWeight(.semibold)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .disabled(model.isScrubbing || model.isImporting || model.pendingCount == 0)

                Text(summaryLine)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var summaryLine: String {
        let fields = model.totalFieldsFound
        if fields == 0 {
            return "No hidden metadata detected — cleaning is still safe to run."
        }
        return "\(fields) hidden field\(fields == 1 ? "" : "s") found across your files."
    }

    private var successCard: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 1) {
                    Text("All clean!")
                        .font(.headline)
                    Text(resultLine)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack(spacing: 12) {
                Button {
                    Task { await model.saveCleanedToPhotos() }
                } label: {
                    switch model.saveState {
                    case .saving:
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    case .saved:
                        Label("Saved", systemImage: "checkmark")
                            .frame(maxWidth: .infinity)
                    default:
                        Label("Save to Photos", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.saveState == .saving || isSaved)

                ShareLink(items: model.cleanedURLs) {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
            .buttonBorderShape(.capsule)

            if case .failed(let message) = model.saveState {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var isSaved: Bool {
        if case .saved = model.saveState { return true }
        return false
    }

    private var resultLine: String {
        let removed = model.totalFieldsRemoved
        let files = model.cleanedItems.count
        let failed = model.items.count { $0.status.isFailed }
        var line = "Removed \(removed) field\(removed == 1 ? "" : "s") from \(files) file\(files == 1 ? "" : "s")."
        if failed > 0 {
            line += " \(failed) failed."
        }
        return line
    }
}

// MARK: - Row

private struct ItemRow: View {
    let item: MediaItem

    var body: some View {
        HStack(spacing: 12) {
            thumbnail

            VStack(alignment: .leading, spacing: 4) {
                Text(item.fileName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)

                Text("\(item.kind.rawValue) · \(item.fileSize.formatted(.byteCount(style: .file)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                badges
            }

            Spacer(minLength: 4)

            statusIndicator
        }
        .padding(.vertical, 2)
    }

    private var thumbnail: some View {
        ZStack {
            if let image = item.thumbnail {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(.quaternary)
                Image(systemName: item.kind.symbol)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .bottomLeading) {
            if item.kind == .video {
                Image(systemName: "play.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.white)
                    .padding(4)
                    .background(.black.opacity(0.55), in: Circle())
                    .padding(3)
            }
        }
    }

    @ViewBuilder
    private var badges: some View {
        if item.status == .cleaned {
            MetaChip(symbol: "checkmark.seal.fill", text: "Clean", tint: .green)
        } else if item.report.isEmpty {
            MetaChip(symbol: "checkmark", text: "No metadata", tint: .green)
        } else {
            HStack(spacing: 5) {
                ForEach(item.report.categories) { category in
                    MetaChip(symbol: category.symbol,
                             text: "\(item.report.fields(in: category).count)",
                             tint: category.tint)
                }
            }
        }
    }

    @ViewBuilder
    private var statusIndicator: some View {
        switch item.status {
        case .pending:
            EmptyView()
        case .cleaning:
            ProgressView()
        case .cleaned:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }
}

// MARK: - Chip

struct MetaChip: View {
    let symbol: String
    let text: String
    let tint: Color

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .semibold))
            Text(text)
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tint.opacity(0.13), in: Capsule())
    }
}
