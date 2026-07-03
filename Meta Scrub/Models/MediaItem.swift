//
//  MediaItem.swift
//  Meta Scrub
//

import Foundation
import SwiftUI
import UIKit

enum MediaKind: String, Sendable {
    case photo = "Photo"
    case video = "Video"

    var symbol: String {
        switch self {
        case .photo: "photo"
        case .video: "video"
        }
    }
}

enum ScrubStatus: Equatable, Sendable {
    case pending
    case cleaning
    case cleaned
    case failed(String)

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

enum MetadataCategory: String, CaseIterable, Identifiable, Sendable {
    case location = "Location"
    case device = "Camera & Device"
    case dates = "Dates & Times"
    case other = "Other"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .location: "location.fill"
        case .device: "camera.fill"
        case .dates: "calendar"
        case .other: "doc.text.magnifyingglass"
        }
    }

    var tint: Color {
        switch self {
        case .location: .red
        case .device: .orange
        case .dates: .blue
        case .other: .gray
        }
    }
}

struct MetadataField: Identifiable, Sendable {
    let id = UUID()
    let category: MetadataCategory
    let name: String
    let value: String
}

struct MetadataReport: Sendable {
    var fields: [MetadataField] = []

    var isEmpty: Bool { fields.isEmpty }
    var count: Int { fields.count }
    var hasLocation: Bool { fields.contains { $0.category == .location } }

    func fields(in category: MetadataCategory) -> [MetadataField] {
        fields.filter { $0.category == category }
    }

    /// Categories that have at least one field, in display order.
    var categories: [MetadataCategory] {
        MetadataCategory.allCases.filter { !fields(in: $0).isEmpty }
    }
}

struct MediaItem: Identifiable, Sendable {
    let id: UUID
    let kind: MediaKind
    let originalURL: URL
    let fileName: String
    let fileSize: Int64
    let thumbnail: UIImage?
    let report: MetadataReport

    var status: ScrubStatus = .pending
    var cleanedURL: URL?
    var cleanedSize: Int64?
    var cleanedReport: MetadataReport?

    var removedFieldCount: Int {
        guard status == .cleaned else { return 0 }
        return max(0, report.count - (cleanedReport?.count ?? 0))
    }
}
