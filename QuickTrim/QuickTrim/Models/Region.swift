//
//  Region.swift
//  QuickTrim
//

import Foundation

struct Region: Identifiable, Equatable {
    let id = UUID()
    var startTime: Double
    var endTime: Double
    var isBinned: Bool = false
    /// The user's name for the region, or nil to show "Region N".
    var name: String? = nil

    var duration: Double {
        endTime - startTime
    }

    func contains(time: Double) -> Bool {
        time >= startTime && time < endTime
    }

    var middleTime: Double {
        (startTime + endTime) / 2
    }

    /// Tidies a typed name: one line, no surrounding spaces. Empty means
    /// "no name" (back to the numbered default).
    static func cleanedName(_ text: String) -> String? {
        let oneLine = text.components(separatedBy: .newlines).joined(separator: " ")
        let trimmed = oneLine.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
