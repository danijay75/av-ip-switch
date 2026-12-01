import Foundation

enum ScanRangeParseError: Equatable {
    case none
    case empty
    case invalidToken
    case invalidPrefix
    case startAfterEnd
    case rangeTooLarge
    case totalTooLarge
}

struct ScanRange: Equatable {
    let start: UInt32
    let end: UInt32

    var count: Int64 {
        Int64(end) - Int64(start) + 1
    }
}

/// Analyse les plages de scan : CIDR (192.168.1.0/24), intervalle
/// (192.168.1.10-50 ou 192.168.1.10-192.168.1.50), adresse seule et listes
/// séparées par des virgules ou points-virgules.
enum ScanRangeParser {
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
        var total: Int64 = 0

        for rawPart in parts {
            let part = rawPart.trimmingCharacters(in: .whitespacesAndNewlines)
            if part.isEmpty {
                continue
            }

            let parsed = parsePart(part)
            guard let range = parsed.range else {
                return (false, [], parsed.error, part)
            }
            if range.count > Int64(maxAddressesPerRange) {
                return (false, [], .rangeTooLarge, part)
            }

            total += range.count
            ranges.append(range)
        }

        if ranges.isEmpty {
            return (false, [], .empty, "")
        }
        if total > Int64(maxAddressesTotal) {
            return (false, [], .totalTooLarge, "")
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
            guard let address = IPv4.parse(addressText) else {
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
            if prefix >= 31 {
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

        if let dash = part.firstIndex(of: "-") {
            if dash != part.lastIndex(of: "-") {
                return (nil, .invalidToken)
            }

            let startText = part[..<dash].trimmingCharacters(in: .whitespacesAndNewlines)
            let endText = part[part.index(after: dash)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard let start = IPv4.parse(startText) else {
                return (nil, .invalidToken)
            }

            let end: UInt32
            if let fullEnd = IPv4.parse(endText) {
                end = fullEnd
            } else {
                guard !endText.isEmpty, endText.count <= 3,
                      endText.allSatisfy({ $0 >= "0" && $0 <= "9" }),
                      let lastOctet = UInt32(endText),
                      lastOctet <= 255 else {
                    return (nil, .invalidToken)
                }
                end = (start & 0xFFFF_FF00) | lastOctet
            }

            if start > end {
                return (nil, .startAfterEnd)
            }
            return (ScanRange(start: start, end: end), .none)
        }

        guard let single = IPv4.parse(part), !IPv4.isForbidden(single) else {
            return (nil, .invalidToken)
        }
        return (ScanRange(start: single, end: single), .none)
    }

    /// Développe les plages en adresses uniques, dans l'ordre, en ignorant
    /// 0.0.0.0 et 255.255.255.255.
    static func expand(_ ranges: [ScanRange]) -> [UInt32] {
        guard !ranges.isEmpty else { return [] }

        var addresses: [UInt32] = []
        var seen = Set<UInt32>()

        for range in ranges {
            var value = range.start
            while true {
                if !IPv4.isForbidden(value), seen.insert(value).inserted {
                    addresses.append(value)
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
