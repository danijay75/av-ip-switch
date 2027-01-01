import Foundation

enum ScanRangeParseError: Equatable, Sendable {
    case none
    case empty
    case invalidToken
    case invalidPrefix
    case startAfterEnd
    case rangeTooLarge
    case totalTooLarge
}

struct ScanRange: Equatable, Sendable {
    var start: UInt32
    var end: UInt32

    var count: Int64 {
        Int64(end) - Int64(start) + 1
    }

    func contains(_ address: UInt32) -> Bool {
        address >= start && address <= end
    }
}

/// Analyse les plages de scan : préfixes numériques (192, 192.168, 192.168.1),
/// intervalles de préfixes ou d'adresses (0-255, 10-192, 192.168.0-10, 192.168.1.10-50),
/// CIDR (192.168.1.0/24, 192/8), wildcards (192.168.*.*) et listes séparées par des virgules.
enum ScanRangeParser {
    static let fullActiveThreshold: Int64 = 65_536
    static let publicFilterThreshold: Int64 = 4_096
    static let maxAddressesPerRange = 65_536
    static let maxAddressesTotal = 65_536
    static let warningThreshold = 4_096

    static func parse(_ text: String?) -> (ok: Bool, ranges: [ScanRange], error: ScanRangeParseError, token: String) {
        guard let raw = text else {
            return (false, [], .empty, "")
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (false, [], .empty, "")
        }

        let parts = trimmed.split(whereSeparator: { $0 == "," || $0 == ";" })
        guard !parts.isEmpty else {
            return (false, [], .empty, "")
        }

        var ranges: [ScanRange] = []

        for rawPart in parts {
            let part = rawPart.trimmingCharacters(in: .whitespacesAndNewlines)
            if part.isEmpty {
                continue
            }

            let parsed = parsePart(part)
            guard let range = parsed.range else {
                return (false, [], parsed.error, part)
            }
            ranges.append(range)
        }

        if ranges.isEmpty {
            return (false, [], .empty, "")
        }
        return (true, ranges, .none, "")
    }

    private static func parsePart(_ part: String) -> (range: ScanRange?, error: ScanRangeParseError) {
        if let slash = part.firstIndex(of: "/") {
            if slash != part.lastIndex(of: "/") {
                return (nil, .invalidToken)
            }

            let addressText = part[..<slash].trimmingCharacters(in: .whitespacesAndNewlines)
            let prefixText = part[part.index(after: slash)...].trimmingCharacters(in: .whitespacesAndNewlines)

            let address: UInt32
            if let full = IPv4.parse(addressText) {
                address = full
            } else if let pref = parsePrefix(addressText), pref.count > 0 {
                address = packMin(pref.octets, count: pref.count)
            } else {
                return (nil, .invalidToken)
            }

            guard !prefixText.isEmpty,
                  prefixText.allSatisfy({ $0 >= "0" && $0 <= "9" }),
                  let prefix = Int(prefixText),
                  prefix >= 0, prefix <= 32 else {
                return (nil, .invalidPrefix)
            }

            let mask: UInt32 = prefix == 0 ? 0 : (0xFFFF_FFFF << (32 - prefix))
            let network = address & mask
            let broadcast = network | ~mask
            let start: UInt32
            let end: UInt32
            if prefix >= 31 || prefix <= 1 {
                start = network
                end = broadcast
            } else {
                start = network &+ 1
                end = broadcast &- 1
            }
            guard start <= end else {
                return (nil, .invalidToken)
            }
            return (ScanRange(start: start, end: end), .none)
        }

        if let (leftText, rightText) = splitRange(part) {
            guard let left = parsePrefix(leftText), left.count > 0,
                  let right = parsePrefix(rightText), right.count > 0 else {
                return (nil, .invalidToken)
            }

            let start = packMin(left.octets, count: left.count)
            let end: UInt32
            if right.count == 1 && !right.hasWildcardOrDot && left.count > 1 {
                var combined: [UInt8] = [0, 0, 0, 0]
                for i in 0..<(left.count - 1) {
                    combined[i] = left.octets[i]
                }
                combined[left.count - 1] = right.octets[0]
                for i in left.count..<4 {
                    combined[i] = 255
                }
                end = packBytes(combined)
            } else {
                end = packMax(right.octets, count: right.count)
            }

            if start > end {
                return (nil, .startAfterEnd)
            }
            return (ScanRange(start: start, end: end), .none)
        }

        if part == "*" {
            return (ScanRange(start: 0, end: 0xFFFF_FFFF), .none)
        }

        guard let singlePrefix = parsePrefix(part), singlePrefix.count > 0 else {
            return (nil, .invalidToken)
        }

        if singlePrefix.count == 4 && !singlePrefix.hasWildcardOrDot {
            let single = packBytes(singlePrefix.octets)
            if IPv4.isForbidden(single) {
                return (nil, .invalidToken)
            }
            return (ScanRange(start: single, end: single), .none)
        }

        let start = packMin(singlePrefix.octets, count: singlePrefix.count)
        let end = packMax(singlePrefix.octets, count: singlePrefix.count)
        return (ScanRange(start: start, end: end), .none)
    }

    private static func splitRange(_ part: String) -> (left: String, right: String)? {
        let separators = ["..", "-", "\u{2013}", " \u{00e0} ", " to ", " bis ", " a "]
        for sep in separators {
            guard let range = part.range(of: sep, options: .caseInsensitive) else {
                continue
            }
            if part.range(of: sep, options: .caseInsensitive, range: range.upperBound..<part.endIndex) != nil {
                return nil
            }
            let left = part[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            let right = part[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !left.isEmpty && !right.isEmpty else {
                return nil
            }
            return (left, right)
        }
        return nil
    }

    static func parsePrefix(_ text: String) -> (octets: [UInt8], count: Int, hasWildcardOrDot: Bool)? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        var hasWildcardOrDot = false
        if trimmed.hasSuffix(".") {
            hasWildcardOrDot = true
            trimmed.removeLast()
            guard !trimmed.isEmpty else {
                return nil
            }
        }

        let segments = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard !segments.isEmpty && segments.count <= 4 else {
            return nil
        }

        var octets: [UInt8] = [0, 0, 0, 0]
        var count = 0
        var seenWildcard = false

        for rawSegment in segments {
            let segment = rawSegment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !segment.isEmpty else {
                return nil
            }
            if segment == "*" {
                seenWildcard = true
                hasWildcardOrDot = true
                continue
            }
            if seenWildcard {
                return nil
            }
            guard segment.count <= 3 else {
                return nil
            }
            var value = 0
            for scalar in segment.unicodeScalars {
                guard scalar.value >= 48 && scalar.value <= 57 else {
                    return nil
                }
                value = value * 10 + Int(scalar.value - 48)
            }
            guard value <= 255 else {
                return nil
            }
            octets[count] = UInt8(value)
            count += 1
        }

        guard count > 0 else {
            return nil
        }
        return (octets, count, hasWildcardOrDot)
    }

    private static func packMin(_ octets: [UInt8], count: Int) -> UInt32 {
        var full: [UInt8] = [0, 0, 0, 0]
        for i in 0..<count {
            full[i] = octets[i]
        }
        return packBytes(full)
    }

    private static func packMax(_ octets: [UInt8], count: Int) -> UInt32 {
        var full: [UInt8] = [0, 0, 0, 0]
        for i in 0..<4 {
            full[i] = i < count ? octets[i] : 255
        }
        return packBytes(full)
    }

    private static func packBytes(_ bytes: [UInt8]) -> UInt32 {
        (UInt32(bytes[0]) << 24)
            | (UInt32(bytes[1]) << 16)
            | (UInt32(bytes[2]) << 8)
            | UInt32(bytes[3])
    }

    static func merge(_ ranges: [ScanRange]) -> [ScanRange] {
        guard !ranges.isEmpty else { return [] }

        let valid = ranges.filter { $0.start <= $0.end }
        guard !valid.isEmpty else { return [] }

        let sorted = valid.sorted { a, b in
            if a.start != b.start {
                return a.start < b.start
            }
            return a.end < b.end
        }

        var merged: [ScanRange] = []
        var current = sorted[0]

        for i in 1..<sorted.count {
            let next = sorted[i]
            if Int64(next.start) <= Int64(current.end) + 1 {
                if next.end > current.end {
                    current.end = next.end
                }
            } else {
                merged.append(current)
                current = next
            }
        }
        merged.append(current)
        return merged
    }

    static func totalCount(_ ranges: [ScanRange]) -> Int64 {
        let merged = merge(ranges)
        var total: Int64 = 0
        for range in merged {
            total += range.count
        }
        return total
    }

    static func isSmartMode(_ ranges: [ScanRange]) -> Bool {
        totalCount(ranges) > fullActiveThreshold
    }

    static func contains(_ ranges: [ScanRange], address: UInt32) -> Bool {
        guard !IPv4.isForbidden(address) else { return false }
        for range in ranges {
            if range.contains(address) {
                return true
            }
        }
        return false
    }

    static func isPrivateOrLinkLocal(_ address: UInt32) -> Bool {
        let first = UInt8((address >> 24) & 0xFF)
        let second = UInt8((address >> 16) & 0xFF)
        if first == 10 || first == 127 {
            return true
        }
        if first == 192 && second == 168 {
            return true
        }
        if first == 172 && second >= 16 && second <= 31 {
            return true
        }
        if first == 169 && second == 254 {
            return true
        }
        if first == 100 && second >= 64 && second <= 127 {
            return true
        }
        return false
    }

    static func isMulticastOrReserved(_ address: UInt32) -> Bool {
        address == 0 || address == 0xFFFF_FFFF || address >= 0xE000_0000
    }

    static func formatDefaultRange(ip ipText: String, mask maskText: String, includeApipa: Bool) -> String {
        guard let ip = IPv4.parse(ipText), let mask = IPv4.parse(maskText) else {
            return ""
        }
        guard !IPv4.isForbidden(ip), IPv4.isValidMask(mask) else {
            return ""
        }
        if !includeApipa && IPv4.isAPIPA(ip) {
            return ""
        }

        let network = ip & mask
        let prefix = mask.nonzeroBitCount

        if prefix == 24 {
            return "\((network >> 24) & 255).\((network >> 16) & 255).\((network >> 8) & 255)"
        }
        if prefix == 16 {
            return "\((network >> 24) & 255).\((network >> 16) & 255)"
        }
        if prefix == 8 {
            return "\((network >> 24) & 255)"
        }
        return "\(IPv4.format(network))/\(prefix)"
    }

    /// Développe les plages en adresses uniques, dans l'ordre, en ignorant
    /// 0.0.0.0 et 255.255.255.255 (plafonné au seuil de scan complet).
    static func expand(_ ranges: [ScanRange]) -> [UInt32] {
        guard !ranges.isEmpty else { return [] }

        var addresses: [UInt32] = []
        var seen = Set<UInt32>()
        let limit = Int(fullActiveThreshold)

        for range in ranges {
            var value = range.start
            while true {
                if !IPv4.isForbidden(value), seen.insert(value).inserted {
                    addresses.append(value)
                    if addresses.count >= limit {
                        return addresses
                    }
                }
                if value == range.end {
                    break
                }
                value &+= 1
            }
        }
        return addresses
    }
}
