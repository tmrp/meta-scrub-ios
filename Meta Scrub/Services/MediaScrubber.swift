//
//  MediaScrubber.swift
//  Meta Scrub
//
//  Produces metadata-free copies of photos and videos.
//
//  Photos are rewritten with CGImageDestinationAddImageFromSource, which
//  passes the compressed pixel data through untouched while every metadata
//  dictionary (EXIF, GPS, TIFF, IPTC, maker notes, XMP) is removed via
//  kCFNull overrides. Only the orientation tag is re-applied so the image
//  still displays the right way up. (CGImageDestinationCopyImageSource looks
//  like the obvious API here, but it silently ignores the removal options
//  for HEIC and PNG — verified empirically.)
//
//  Videos are re-containerised sample-by-sample with AVAssetReader and
//  AVAssetWriter using passthrough (no transcoding) and an empty metadata
//  list. AVAssetExportSession is not used because it ignores an empty
//  metadata array and its forSharing() filter keeps make/model/date atoms —
//  also verified empirically. Timed metadata and timecode tracks are dropped.
//

import Foundation
import ImageIO
import AVFoundation
import UniformTypeIdentifiers

nonisolated enum MediaScrubber {

    enum ScrubError: LocalizedError {
        case unreadable
        case writeFailed
        case exportUnavailable

        var errorDescription: String? {
            switch self {
            case .unreadable: "The file could not be read."
            case .writeFailed: "A clean copy could not be written."
            case .exportUnavailable: "This video format can't be processed."
            }
        }
    }

    // MARK: - Photos

    /// Writes a metadata-free copy of the image next to the original and
    /// returns its URL.
    static func scrubImage(at url: URL) throws -> URL {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source) else {
            throw ScrubError.unreadable
        }

        let outputURL = try cleanedDestination(for: url)
        let frameCount = CGImageSourceGetCount(source)

        guard let destination = CGImageDestinationCreateWithURL(outputURL as CFURL, type, frameCount, nil) else {
            // Format isn't writable (e.g. some RAW types) — re-encode as JPEG.
            return try reencode(source: source, to: outputURL)
        }

        // Keep file-level animation properties (GIF loop count) — they carry
        // no personal data but losing them breaks animated files.
        if let fileProperties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any],
           let gif = fileProperties[kCGImagePropertyGIFDictionary] {
            CGImageDestinationSetProperties(destination,
                                            [kCGImagePropertyGIFDictionary: gif] as CFDictionary)
        }

        let null: CFNull = kCFNull
        var options: [CFString: Any] = [
            kCGImagePropertyExifDictionary: null,
            kCGImagePropertyGPSDictionary: null,
            kCGImagePropertyTIFFDictionary: null,
            kCGImagePropertyIPTCDictionary: null,
            kCGImagePropertyExifAuxDictionary: null,
            kCGImagePropertyMakerAppleDictionary: null,
            kCGImageProperty8BIMDictionary: null,
            kCGImagePropertyDNGDictionary: null,
            kCGImagePropertyCIFFDictionary: null,
        ]
        // Frame delays for animated PNGs live in the PNG dictionary, so only
        // null it for still images (where it can carry dates and authorship).
        if frameCount == 1 {
            options[kCGImagePropertyPNGDictionary] = null
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        if let orientation = properties?[kCGImagePropertyOrientation] as? UInt32 {
            options[kCGImagePropertyOrientation] = orientation
        }

        for frame in 0..<frameCount {
            CGImageDestinationAddImageFromSource(destination, source, frame, options as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: outputURL)
            return try reencode(source: source, to: outputURL)
        }
        return outputURL
    }

    /// Last-resort fallback: decode the (orientation-corrected) pixels and
    /// encode a fresh JPEG with no metadata at all.
    private static func reencode(source: CGImageSource, to outputURL: URL) throws -> URL {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let maxDimension = max(width, height, 16_384)

        let decodeOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, decodeOptions as CFDictionary) else {
            throw ScrubError.unreadable
        }

        let finalURL = outputURL.deletingPathExtension().appendingPathExtension("jpg")
        guard let destination = CGImageDestinationCreateWithURL(finalURL as CFURL,
                                                                UTType.jpeg.identifier as CFString,
                                                                1, nil) else {
            throw ScrubError.writeFailed
        }
        let encodeOptions: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.92]
        CGImageDestinationAddImage(destination, image, encodeOptions as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: finalURL)
            throw ScrubError.writeFailed
        }
        return finalURL
    }

    // MARK: - Videos

    /// Rewrites the video container without transcoding, writing no metadata,
    /// and returns the URL of the clean copy.
    static func scrubVideo(at url: URL) async throws -> URL {
        let ext = url.pathExtension.lowercased()
        let preferMP4 = ext == "mp4" || ext == "m4v"

        do {
            return try await remux(url: url,
                                   as: preferMP4 ? .mp4 : .mov,
                                   fileExtension: preferMP4 ? "mp4" : "mov")
        } catch where preferMP4 {
            // Some codecs are only valid in QuickTime containers.
            return try await remux(url: url, as: .mov, fileExtension: "mov")
        }
    }

    private static func remux(url: URL, as fileType: AVFileType, fileExtension: String) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let reader = try AVAssetReader(asset: asset)

        let outputURL = try cleanedDestination(for: url)
            .deletingPathExtension()
            .appendingPathExtension(fileExtension)
        try? FileManager.default.removeItem(at: outputURL)

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: fileType)
        writer.metadata = []
        writer.shouldOptimizeForNetworkUse = true

        // Copy only playable content; timed-metadata and timecode tracks are
        // exactly what we're trying to remove.
        let copyableTypes: Set<AVMediaType> = [.video, .audio, .subtitle, .closedCaption]
        var pairs: [(output: AVAssetReaderTrackOutput, input: AVAssetWriterInput)] = []
        for track in try await asset.load(.tracks) where copyableTypes.contains(track.mediaType) {
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            guard reader.canAdd(output) else { continue }
            reader.add(output)

            let hint = try await track.load(.formatDescriptions).first
            let input = AVAssetWriterInput(mediaType: track.mediaType, outputSettings: nil, sourceFormatHint: hint)
            input.expectsMediaDataInRealTime = false
            guard writer.canAdd(input) else { throw ScrubError.exportUnavailable }
            writer.add(input)
            pairs.append((output, input))
        }
        guard !pairs.isEmpty else { throw ScrubError.exportUnavailable }

        guard reader.startReading() else { throw reader.error ?? ScrubError.exportUnavailable }
        guard writer.startWriting() else { throw writer.error ?? ScrubError.writeFailed }
        writer.startSession(atSourceTime: .zero)

        // All tracks must be pumped concurrently — the writer interleaves
        // samples and stops accepting data on one input while it waits for
        // another, so a sequential copy would deadlock.
        await withTaskGroup(of: Void.self) { group in
            for pair in pairs {
                group.addTask {
                    await copySamples(from: pair.output, to: pair.input)
                }
            }
        }

        if reader.status == .failed {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            throw reader.error ?? ScrubError.exportUnavailable
        }
        await writer.finishWriting()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: outputURL)
            throw writer.error ?? ScrubError.writeFailed
        }
        return outputURL
    }

    private static func copySamples(from output: AVAssetReaderTrackOutput,
                                    to input: AVAssetWriterInput) async {
        // Safe: this pair is only ever touched from this one serial queue.
        nonisolated(unsafe) let output = output
        nonisolated(unsafe) let input = input
        let queue = DispatchQueue(label: "gg.timothy.metascrub.remux")
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            nonisolated(unsafe) var finished = false
            input.requestMediaDataWhenReady(on: queue) {
                guard !finished else { return }
                while input.isReadyForMoreMediaData {
                    guard let sample = output.copyNextSampleBuffer(), input.append(sample) else {
                        finished = true
                        input.markAsFinished()
                        continuation.resume()
                        return
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    /// Cleaned copies keep the original file name inside a "Cleaned" folder
    /// next to the original, so shared files look natural.
    private static func cleanedDestination(for url: URL) throws -> URL {
        let directory = url.deletingLastPathComponent().appending(path: "Cleaned", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appending(path: url.lastPathComponent)
        try? FileManager.default.removeItem(at: destination)
        return destination
    }
}
