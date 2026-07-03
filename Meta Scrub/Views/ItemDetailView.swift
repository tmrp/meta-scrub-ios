//
//  ItemDetailView.swift
//  Meta Scrub
//

import SwiftUI

struct ItemDetailView: View {
    let model: AppModel
    let itemID: UUID

    var body: some View {
        if let item = model.item(with: itemID) {
            List {
                previewSection(for: item)
                resultSection(for: item)
                metadataSections(for: item)
                fileInfoSection(for: item)
            }
            .navigationTitle(item.fileName)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("File not found", systemImage: "questionmark.folder")
        }
    }

    // MARK: - Preview

    @ViewBuilder
    private func previewSection(for item: MediaItem) -> some View {
        if let image = item.thumbnail {
            Section {
                HStack {
                    Spacer()
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 240)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    Spacer()
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        }
    }

    // MARK: - Result (after cleaning)

    @ViewBuilder
    private func resultSection(for item: MediaItem) -> some View {
        switch item.status {
        case .cleaned:
            Section("Result") {
                if let remaining = item.cleanedReport, !remaining.isEmpty {
                    Label {
                        Text("Removed \(item.removedFieldCount) fields — \(remaining.count) harmless field\(remaining.count == 1 ? "" : "s") remain")
                    } icon: {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                    }
                    ForEach(remaining.fields) { field in
                        LabeledContent(field.name, value: field.value)
                            .font(.footnote)
                    }
                } else {
                    Label {
                        Text("No metadata remains in the cleaned copy")
                    } icon: {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                    }
                }
            }
        case .failed(let message):
            Section("Result") {
                Label {
                    Text(message)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        default:
            EmptyView()
        }
    }

    // MARK: - Metadata found in the original

    @ViewBuilder
    private func metadataSections(for item: MediaItem) -> some View {
        if item.report.isEmpty {
            Section("Hidden Metadata") {
                Label {
                    Text("No metadata found — this file is already clean.")
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }
        } else {
            ForEach(item.report.categories) { category in
                Section {
                    ForEach(item.report.fields(in: category)) { field in
                        LabeledContent {
                            Text(field.value)
                                .multilineTextAlignment(.trailing)
                                .strikethrough(item.status == .cleaned)
                                .foregroundStyle(item.status == .cleaned ? .tertiary : .secondary)
                        } label: {
                            Text(field.name)
                        }
                    }
                } header: {
                    Label(category.rawValue, systemImage: category.symbol)
                        .foregroundStyle(category.tint)
                }
            }
        }
    }

    // MARK: - File info

    private func fileInfoSection(for item: MediaItem) -> some View {
        Section("File") {
            LabeledContent("Type", value: item.kind.rawValue)
            LabeledContent("Original size", value: item.fileSize.formatted(.byteCount(style: .file)))
            if let cleanedSize = item.cleanedSize {
                LabeledContent("Cleaned size", value: cleanedSize.formatted(.byteCount(style: .file)))
            }
        }
    }
}
