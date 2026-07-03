//
//  AppModel.swift
//  Meta Scrub
//

import Foundation
import SwiftUI
import PhotosUI
import Photos

@Observable
@MainActor
final class AppModel {

    enum SaveState: Equatable {
        case idle
        case saving
        case saved(Int)
        case failed(String)
    }

    var items: [MediaItem] = []
    var selection: [PhotosPickerItem] = []
    var isImporting = false
    var isScrubbing = false
    var saveState: SaveState = .idle
    var importFailureCount = 0
    /// Bumped when a scrub run finishes, to drive success haptics.
    var completionPulse = 0

    // MARK: - Derived state

    var pendingCount: Int {
        items.count { $0.status == .pending || $0.status.isFailed }
    }

    var cleanedItems: [MediaItem] {
        items.filter { $0.status == .cleaned }
    }

    var allDone: Bool {
        !items.isEmpty && pendingCount == 0 && !isScrubbing && !cleanedItems.isEmpty
    }

    var totalFieldsFound: Int {
        items.reduce(0) { $0 + $1.report.count }
    }

    var totalFieldsRemoved: Int {
        items.reduce(0) { $0 + $1.removedFieldCount }
    }

    var cleanedURLs: [URL] {
        cleanedItems.compactMap(\.cleanedURL)
    }

    func item(with id: UUID) -> MediaItem? {
        items.first { $0.id == id }
    }

    // MARK: - Import

    func importSelection() async {
        let picks = selection
        selection = []
        guard !picks.isEmpty else { return }

        isImporting = true
        defer { isImporting = false }
        saveState = .idle

        for pick in picks {
            do {
                let isVideo = pick.supportedContentTypes.contains { $0.conforms(to: .movie) }
                if isVideo {
                    try await importVideo(from: pick)
                } else {
                    try await importPhoto(from: pick)
                }
            } catch {
                importFailureCount += 1
            }
        }
    }

    private func importPhoto(from pick: PhotosPickerItem) async throws {
        guard let file = try await pick.loadTransferable(type: PickedImageFile.self) else {
            throw MediaScrubber.ScrubError.unreadable
        }
        let url = file.url
        let (report, thumbnail, size) = await Task.detached(priority: .userInitiated) {
            (MetadataReader.report(forImageAt: url),
             MediaLoader.imageThumbnail(at: url),
             MediaLoader.fileSize(at: url))
        }.value
        items.append(MediaItem(id: UUID(),
                               kind: .photo,
                               originalURL: url,
                               fileName: url.lastPathComponent,
                               fileSize: size,
                               thumbnail: thumbnail,
                               report: report))
    }

    private func importVideo(from pick: PhotosPickerItem) async throws {
        guard let file = try await pick.loadTransferable(type: PickedMovieFile.self) else {
            throw MediaScrubber.ScrubError.unreadable
        }
        let url = file.url
        async let report = MetadataReader.report(forVideoAt: url)
        async let thumbnail = MediaLoader.videoThumbnail(at: url)
        items.append(MediaItem(id: UUID(),
                               kind: .video,
                               originalURL: url,
                               fileName: url.lastPathComponent,
                               fileSize: MediaLoader.fileSize(at: url),
                               thumbnail: await thumbnail,
                               report: await report))
    }

    // MARK: - Scrub

    func scrubAll() async {
        guard !isScrubbing else { return }
        isScrubbing = true
        defer { isScrubbing = false }

        for index in items.indices where items[index].status != .cleaned {
            items[index].status = .cleaning
            let item = items[index]
            do {
                let cleanedURL: URL
                let cleanedReport: MetadataReport
                switch item.kind {
                case .photo:
                    let url = item.originalURL
                    (cleanedURL, cleanedReport) = try await Task.detached(priority: .userInitiated) {
                        let cleaned = try MediaScrubber.scrubImage(at: url)
                        return (cleaned, MetadataReader.report(forImageAt: cleaned))
                    }.value
                case .video:
                    cleanedURL = try await MediaScrubber.scrubVideo(at: item.originalURL)
                    cleanedReport = await MetadataReader.report(forVideoAt: cleanedURL)
                }
                items[index].cleanedURL = cleanedURL
                items[index].cleanedReport = cleanedReport
                items[index].cleanedSize = MediaLoader.fileSize(at: cleanedURL)
                items[index].status = .cleaned
            } catch {
                items[index].status = .failed(error.localizedDescription)
            }
        }
        completionPulse += 1
    }

    // MARK: - Save & reset

    func saveCleanedToPhotos() async {
        guard saveState != .saving else { return }
        saveState = .saving

        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            saveState = .failed("Allow photo access in Settings to save cleaned copies.")
            return
        }

        let assets = cleanedItems.compactMap { item -> (PHAssetResourceType, URL)? in
            guard let url = item.cleanedURL else { return nil }
            return (item.kind == .video ? .video : .photo, url)
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for (type, url) in assets {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: type, fileURL: url, options: nil)
                }
            }
            saveState = .saved(assets.count)
        } catch {
            saveState = .failed(error.localizedDescription)
        }
    }

    func reset() {
        items = []
        selection = []
        saveState = .idle
        importFailureCount = 0
        TempStore.clear()
    }
}
