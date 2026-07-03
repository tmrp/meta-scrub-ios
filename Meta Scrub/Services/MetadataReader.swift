//
//  MetadataReader.swift
//  Meta Scrub
//
//  Reads the metadata embedded in photos and videos so the app can show
//  the user exactly what is hidden inside a file before (and after) cleaning.
//

import Foundation
import ImageIO
import AVFoundation

nonisolated enum MetadataReader {

    // MARK: - Images

    static func report(forImageAt url: URL) -> MetadataReport {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return MetadataReport()
        }

        var fields: [MetadataField] = []

        if let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] {
            fields.append(contentsOf: gpsFields(from: gps))
        }
        if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            fields.append(contentsOf: mappedFields(from: exif, using: exifSpecs))
        }
        if let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            fields.append(contentsOf: mappedFields(from: tiff, using: tiffSpecs))
        }
        if let iptc = properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any] {
            fields.append(contentsOf: mappedFields(from: iptc, using: iptcSpecs))
        }
        if let exifAux = properties[kCGImagePropertyExifAuxDictionary] as? [CFString: Any], !exifAux.isEmpty {
            fields.append(MetadataField(category: .device,
                                        name: "Lens & accessory data",
                                        value: "\(exifAux.count) fields"))
        }
        if let makerApple = properties[kCGImagePropertyMakerAppleDictionary] as? [CFString: Any], !makerApple.isEmpty {
            fields.append(MetadataField(category: .device,
                                        name: "Apple maker data",
                                        value: "\(makerApple.count) proprietary fields"))
        }
        if let png = properties[kCGImagePropertyPNGDictionary] as? [CFString: Any] {
            fields.append(contentsOf: mappedFields(from: png, using: pngSpecs))
        }
        for aggregate in [(kCGImageProperty8BIMDictionary, "Photoshop data"),
                          (kCGImagePropertyDNGDictionary, "DNG raw data"),
                          (kCGImagePropertyCIFFDictionary, "Camera raw data")] {
            if let dict = properties[aggregate.0] as? [CFString: Any], !dict.isEmpty {
                fields.append(MetadataField(category: .other,
                                            name: aggregate.1,
                                            value: "\(dict.count) fields"))
            }
        }

        return MetadataReport(fields: fields)
    }

    // MARK: - Videos

    static func report(forVideoAt url: URL) async -> MetadataReport {
        let asset = AVURLAsset(url: url)
        var fields: [MetadataField] = []

        let metadata = (try? await asset.load(.metadata)) ?? []
        for item in metadata {
            guard let field = await field(for: item) else { continue }
            fields.append(field)
        }

        if !fields.contains(where: { $0.category == .dates }),
           let creation = try? await asset.load(.creationDate),
           let date = try? await creation.load(.dateValue) {
            fields.append(MetadataField(category: .dates,
                                        name: "Created",
                                        value: date.formatted(date: .abbreviated, time: .shortened)))
        }

        return MetadataReport(fields: fields)
    }

    private static func field(for item: AVMetadataItem) async -> MetadataField? {
        let value: String
        if let string = try? await item.load(.stringValue), !string.isEmpty {
            value = string
        } else if let date = try? await item.load(.dateValue) {
            value = date.formatted(date: .abbreviated, time: .shortened)
        } else if let number = try? await item.load(.numberValue) {
            value = number.stringValue
        } else {
            value = "Present"
        }

        guard let identifier = item.identifier else {
            return MetadataField(category: .other, name: "Untitled metadata", value: value)
        }

        switch identifier {
        case .commonIdentifierLocation, .quickTimeMetadataLocationISO6709, .quickTimeUserDataLocationISO6709:
            return MetadataField(category: .location, name: "GPS location", value: prettyISO6709(value))
        case .commonIdentifierCreationDate, .quickTimeMetadataCreationDate:
            return MetadataField(category: .dates, name: "Created", value: value)
        case .commonIdentifierMake, .quickTimeMetadataMake, .quickTimeUserDataMake:
            return MetadataField(category: .device, name: "Device make", value: value)
        case .commonIdentifierModel, .quickTimeMetadataModel, .quickTimeUserDataModel:
            return MetadataField(category: .device, name: "Device model", value: value)
        case .commonIdentifierSoftware, .quickTimeMetadataSoftware, .quickTimeUserDataSoftware:
            return MetadataField(category: .device, name: "Software", value: value)
        default:
            let raw = identifier.rawValue
            let name = raw.components(separatedBy: CharacterSet(charactersIn: "./")).last ?? raw
            return MetadataField(category: .other, name: name, value: value)
        }
    }

    /// Turns "+37.3349-122.0090+000.000/" into "37.3349°, -122.0090°".
    private static func prettyISO6709(_ raw: String) -> String {
        let scanner = Scanner(string: raw)
        var numbers: [Double] = []
        while !scanner.isAtEnd, numbers.count < 2 {
            if let value = scanner.scanDouble() {
                numbers.append(value)
            } else {
                _ = scanner.scanCharacter()
            }
        }
        guard numbers.count == 2 else { return raw }
        return String(format: "%.4f°, %.4f°", numbers[0], numbers[1])
    }

    // MARK: - Image field mapping

    private struct KeySpec {
        let name: String
        let category: MetadataCategory
        var format: (@Sendable (Any) -> String)? = nil
    }

    private static func mappedFields(from dictionary: [CFString: Any],
                                     using specs: [CFString: KeySpec]) -> [MetadataField] {
        var fields: [MetadataField] = []
        for (key, value) in dictionary {
            if let spec = specs[key] {
                let text = spec.format?(value) ?? string(from: value)
                fields.append(MetadataField(category: spec.category, name: spec.name, value: text))
            } else {
                fields.append(MetadataField(category: .other,
                                            name: key as String,
                                            value: string(from: value)))
            }
        }
        return fields.sorted { $0.name < $1.name }
    }

    private static func gpsFields(from gps: [CFString: Any]) -> [MetadataField] {
        var fields: [MetadataField] = []
        var consumed: Set<CFString> = []

        if let lat = gps[kCGImagePropertyGPSLatitude] as? Double,
           let lon = gps[kCGImagePropertyGPSLongitude] as? Double {
            let latRef = gps[kCGImagePropertyGPSLatitudeRef] as? String ?? "N"
            let lonRef = gps[kCGImagePropertyGPSLongitudeRef] as? String ?? "E"
            fields.append(MetadataField(category: .location,
                                        name: "GPS coordinates",
                                        value: String(format: "%.4f° %@, %.4f° %@", lat, latRef, lon, lonRef)))
            consumed.formUnion([kCGImagePropertyGPSLatitude, kCGImagePropertyGPSLatitudeRef,
                                kCGImagePropertyGPSLongitude, kCGImagePropertyGPSLongitudeRef])
        }
        if let altitude = gps[kCGImagePropertyGPSAltitude] as? Double {
            let below = (gps[kCGImagePropertyGPSAltitudeRef] as? Int) == 1
            fields.append(MetadataField(category: .location,
                                        name: "Altitude",
                                        value: String(format: "%@%.1f m", below ? "-" : "", altitude)))
            consumed.formUnion([kCGImagePropertyGPSAltitude, kCGImagePropertyGPSAltitudeRef])
        }

        let named: [CFString: String] = [
            kCGImagePropertyGPSSpeed: "Speed",
            kCGImagePropertyGPSImgDirection: "Camera direction",
            kCGImagePropertyGPSDestBearing: "Bearing",
            kCGImagePropertyGPSDateStamp: "GPS date",
            kCGImagePropertyGPSTimeStamp: "GPS time",
            kCGImagePropertyGPSHPositioningError: "Position accuracy",
        ]
        let skipped: Set<CFString> = [kCGImagePropertyGPSSpeedRef, kCGImagePropertyGPSImgDirectionRef,
                                      kCGImagePropertyGPSDestBearingRef]
        for (key, value) in gps where !consumed.contains(key) && !skipped.contains(key) {
            let name = named[key] ?? (key as String)
            fields.append(MetadataField(category: .location, name: name, value: string(from: value)))
        }
        return fields
    }

    private static let exifSpecs: [CFString: KeySpec] = [
        kCGImagePropertyExifDateTimeOriginal: KeySpec(name: "Date taken", category: .dates),
        kCGImagePropertyExifDateTimeDigitized: KeySpec(name: "Date digitized", category: .dates),
        kCGImagePropertyExifOffsetTime: KeySpec(name: "Time zone", category: .dates),
        kCGImagePropertyExifOffsetTimeOriginal: KeySpec(name: "Time zone (original)", category: .dates),
        kCGImagePropertyExifOffsetTimeDigitized: KeySpec(name: "Time zone (digitized)", category: .dates),
        kCGImagePropertyExifSubsecTimeOriginal: KeySpec(name: "Subsecond time", category: .dates),
        kCGImagePropertyExifSubsecTimeDigitized: KeySpec(name: "Subsecond time (digitized)", category: .dates),
        kCGImagePropertyExifLensModel: KeySpec(name: "Lens", category: .device),
        kCGImagePropertyExifLensMake: KeySpec(name: "Lens make", category: .device),
        kCGImagePropertyExifLensSerialNumber: KeySpec(name: "Lens serial number", category: .device),
        kCGImagePropertyExifBodySerialNumber: KeySpec(name: "Camera serial number", category: .device),
        kCGImagePropertyExifCameraOwnerName: KeySpec(name: "Owner name", category: .device),
        kCGImagePropertyExifUserComment: KeySpec(name: "User comment", category: .other),
        kCGImagePropertyExifExposureTime: KeySpec(name: "Shutter speed", category: .device) { value in
            if let seconds = value as? Double, seconds > 0, seconds < 1 {
                return "1/\(Int((1 / seconds).rounded())) s"
            }
            return string(from: value) + " s"
        },
        kCGImagePropertyExifFNumber: KeySpec(name: "Aperture", category: .device) { value in
            "f/\(string(from: value))"
        },
        kCGImagePropertyExifFocalLength: KeySpec(name: "Focal length", category: .device) { value in
            "\(string(from: value)) mm"
        },
        kCGImagePropertyExifISOSpeedRatings: KeySpec(name: "ISO", category: .device),
    ]

    private static let tiffSpecs: [CFString: KeySpec] = [
        kCGImagePropertyTIFFMake: KeySpec(name: "Camera make", category: .device),
        kCGImagePropertyTIFFModel: KeySpec(name: "Camera model", category: .device),
        kCGImagePropertyTIFFSoftware: KeySpec(name: "Software", category: .device),
        kCGImagePropertyTIFFHostComputer: KeySpec(name: "Host computer", category: .device),
        kCGImagePropertyTIFFDateTime: KeySpec(name: "File date", category: .dates),
        kCGImagePropertyTIFFArtist: KeySpec(name: "Artist", category: .other),
        kCGImagePropertyTIFFCopyright: KeySpec(name: "Copyright", category: .other),
        kCGImagePropertyTIFFImageDescription: KeySpec(name: "Description", category: .other),
    ]

    private static let iptcSpecs: [CFString: KeySpec] = [
        kCGImagePropertyIPTCKeywords: KeySpec(name: "Keywords", category: .other),
        kCGImagePropertyIPTCCaptionAbstract: KeySpec(name: "Caption", category: .other),
        kCGImagePropertyIPTCByline: KeySpec(name: "Creator", category: .other),
        kCGImagePropertyIPTCCopyrightNotice: KeySpec(name: "Copyright", category: .other),
        kCGImagePropertyIPTCCity: KeySpec(name: "City", category: .location),
        kCGImagePropertyIPTCProvinceState: KeySpec(name: "State / province", category: .location),
        kCGImagePropertyIPTCCountryPrimaryLocationName: KeySpec(name: "Country", category: .location),
        kCGImagePropertyIPTCDigitalCreationDate: KeySpec(name: "Creation date", category: .dates),
        kCGImagePropertyIPTCDigitalCreationTime: KeySpec(name: "Creation time", category: .dates),
    ]

    private static let pngSpecs: [CFString: KeySpec] = [
        kCGImagePropertyPNGCreationTime: KeySpec(name: "Creation time", category: .dates),
        kCGImagePropertyPNGModificationTime: KeySpec(name: "Modification time", category: .dates),
        kCGImagePropertyPNGAuthor: KeySpec(name: "Author", category: .other),
        kCGImagePropertyPNGCopyright: KeySpec(name: "Copyright", category: .other),
        kCGImagePropertyPNGDescription: KeySpec(name: "Description", category: .other),
        kCGImagePropertyPNGSoftware: KeySpec(name: "Software", category: .device),
        kCGImagePropertyPNGTitle: KeySpec(name: "Title", category: .other),
    ]

    private static func string(from value: Any) -> String {
        switch value {
        case let text as String:
            return text
        case let number as NSNumber:
            let double = number.doubleValue
            if double == double.rounded() && abs(double) < 1e12 {
                return "\(number.int64Value)"
            }
            return String(format: "%.4g", double)
        case let array as [Any]:
            return array.map { string(from: $0) }.joined(separator: ", ")
        case let dictionary as [String: Any]:
            return "\(dictionary.count) values"
        default:
            return String(describing: value)
        }
    }
}
