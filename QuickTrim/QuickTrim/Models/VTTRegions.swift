//
//  VTTRegions.swift
//  QuickTrim
//
//  Turns VTT-style timestamp lines into regions: each line is a stretch to
//  keep, optionally followed by a name for it; everything else is binned.
//
//      00:01:15.200 --> 00:01:42.800 Name of the region (optional)
//

import Foundation

/// One `start --> end [name]` line.
struct KeepRange: Equatable {
    var start: Double
    var end: Double
    var name: String?
}

enum VTTRegions {

    /// What was found in pasted text.
    struct ParseResult: Equatable {
        var ranges: [KeepRange]
        /// Non-blank lines that aren't timestamp lines (e.g. a "WEBVTT"
        /// header, cue numbers or caption text).
        var unrecognisedLines: Int
    }

    /// Regions built for a file, plus how many ranges couldn't be used.
    struct Plan: Equatable {
        var regions: [Region]
        /// Ranges that start at or after the end of the file, or that are
        /// empty or backwards.
        var ignoredRanges: Int

        var keptCount: Int { regions.filter { !$0.isBinned }.count }

        static func == (lhs: Plan, rhs: Plan) -> Bool {
            lhs.ignoredRanges == rhs.ignoredRanges
                && lhs.regions.map(\.startTime) == rhs.regions.map(\.startTime)
                && lhs.regions.map(\.endTime) == rhs.regions.map(\.endTime)
                && lhs.regions.map(\.isBinned) == rhs.regions.map(\.isBinned)
                && lhs.regions.map(\.name) == rhs.regions.map(\.name)
        }
    }

    // MARK: Parsing

    // [hh:]mm:ss[.fff] — hours are optional in VTT; SRT's comma is accepted too
    private static let timestamp = #"((?:\d+:)?\d{1,2}:\d{2}(?:[.,]\d+)?)"#
    // "-->", allowing the en/em dash a text field's smart dashes might produce
    private static let linePattern = try! NSRegularExpression(
        pattern: "^" + timestamp + #"\s*(?:-->|[–—]>)\s*"# + timestamp + #"(?:\s+(.*))?$"#
    )

    static func parse(_ text: String) -> ParseResult {
        var ranges: [KeepRange] = []
        var unrecognised = 0

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            let nsRange = NSRange(line.startIndex..., in: line)
            guard let match = linePattern.firstMatch(in: line, range: nsRange),
                  let startText = Range(match.range(at: 1), in: line).map({ String(line[$0]) }),
                  let endText = Range(match.range(at: 2), in: line).map({ String(line[$0]) }),
                  let start = seconds(from: startText),
                  let end = seconds(from: endText) else {
                unrecognised += 1
                continue
            }

            let name = Range(match.range(at: 3), in: line)
                .flatMap { Region.cleanedName(String(line[$0])) }
            ranges.append(KeepRange(start: start, end: end, name: name))
        }
        return ParseResult(ranges: ranges, unrecognisedLines: unrecognised)
    }

    /// "01:02:03.5" → 3723.5. Nil if a field is out of range (e.g. 75 seconds).
    static func seconds(from text: String) -> Double? {
        let parts = text.replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard (2...3).contains(parts.count),
              let secondsPart = Double(parts[parts.count - 1]),
              let minutes = Int(parts[parts.count - 2]),
              secondsPart < 60, minutes < 60 || parts.count == 2 else { return nil }
        let hours = parts.count == 3 ? Int(parts[0]) : 0
        guard let hours else { return nil }
        return Double(hours * 3600 + minutes * 60) + secondsPart
    }

    // MARK: Building regions

    /// Regions for a file of `duration` seconds: the given ranges kept (and
    /// named), everything between and around them binned. Ranges are sorted;
    /// overlapping ones are joined. A range running past the end is cut at
    /// the end; one starting at or after the end is ignored. Gaps, ranges
    /// and edges shorter than `minimumLength` (a frame) are absorbed, so no
    /// sliver regions are made. Returns nil if no range is usable.
    static func plan(for ranges: [KeepRange], duration: Double, minimumLength: Double) -> Plan? {
        guard duration > 0 else { return nil }
        let snap = max(minimumLength, 0.001)

        var usable: [KeepRange] = []
        var ignored = 0
        for var range in ranges {
            guard range.start.isFinite, range.end.isFinite,
                  range.end > range.start, range.start < duration - snap else {
                ignored += 1
                continue
            }
            range.start = max(range.start, 0)
            range.end = min(range.end, duration)
            usable.append(range)
        }

        // Sort and join overlaps (the earlier range's name wins)
        var joined: [KeepRange] = []
        for range in usable.sorted(by: { $0.start < $1.start }) {
            if var last = joined.last, range.start < last.end {
                last.end = max(last.end, range.end)
                last.name = last.name ?? range.name
                joined[joined.count - 1] = last
            } else {
                joined.append(range)
            }
        }

        // Drop sliver ranges, then snap to the file's edges and close tiny
        // gaps (both only ever lengthen a range, so no new slivers appear)
        var kept = joined.filter { range in
            let tooShort = range.end - range.start < snap
            if tooShort { ignored += 1 }
            return !tooShort
        }
        guard !kept.isEmpty else { return nil }
        for index in kept.indices {
            if kept[index].start < snap { kept[index].start = 0 }
            if duration - kept[index].end < snap { kept[index].end = duration }
            if index > 0, kept[index].start - kept[index - 1].end < snap {
                kept[index].start = kept[index - 1].end
            }
        }

        var regions: [Region] = []
        var cursor = 0.0
        for range in kept {
            if range.start > cursor {
                regions.append(Region(startTime: cursor, endTime: range.start, isBinned: true))
            }
            regions.append(Region(startTime: range.start, endTime: range.end, name: range.name))
            cursor = range.end
        }
        if cursor < duration {
            regions.append(Region(startTime: cursor, endTime: duration, isBinned: true))
        }
        return Plan(regions: regions, ignoredRanges: ignored)
    }
}
