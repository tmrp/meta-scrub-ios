//
//  MediaLoader.swift
//  Meta Scrub
//
//  Copies picked photo-library items into the app's temporary workspace and
//  generates thumbnails. Files never leave the device.
//

import Foundation
import SwiftUI
import UIKit
import CoreTransferable
import ImageIO
import AVFoundation

// MARK: - Temporary workspace

nonisolated enum TempStore {
    static var root: URL {
        FileManager.default.temporaryDirectory.appending(path: "MetaScrub", directoryHint: .isDirectory)
    }

    /// A fresh directory for one imported item; the original keeps its file
    /// name so cleaned copies and shares look natural.
    static func newItemDirectory() throws -> URL {
        let directory = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func clear() {
        try? FileManager.default.removeItem(at: root)
    }
}

// MARK: - Transferable wrappers for PhotosPicker

nonisolated struct PickedImageFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            PickedImageFile(url: try TempStore.adopt(received.file))
        }
    }
}

nonisolated struct PickedMovieFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            PickedMovieFile(url: try TempStore.adopt(received.file))
        }
    }
}

extension TempStore {
    /// The receiving closure's file is deleted when it returns, so copy it
    /// into our own workspace immediately.
    static func adopt(_ file: URL) throws -> URL {
        let destination = try newItemDirectory().appending(path: file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: destination)
        return destination
    }
}

// MARK: - Thumbnails & file info

nonisolated enum MediaLoader {

    static func imageThumbnail(at url: URL, maxPixelSize: Int = 700) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    static func videoThumbnail(at url: URL) async -> UIImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 700, height: 700)
        guard let result = try? await generator.image(at: .zero) else { return nil }
        return UIImage(cgImage: result.image)
    }

    static func fileSize(at url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? Int64) ?? 0
    }
}
