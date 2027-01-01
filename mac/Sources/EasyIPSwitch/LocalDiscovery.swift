import Darwin
import Foundation
import SystemConfiguration

struct DiscoverySources: OptionSet, Equatable, Sendable {
    let rawValue: Int

    static let arp = DiscoverySources(rawValue: 1 << 0)
    static let icmp = DiscoverySources(rawValue: 1 << 1)
    static let arpCache = DiscoverySources(rawValue: 1 << 2)
    static let mdns = DiscoverySources(rawValue: 1 << 3)
    static let ssdp = DiscoverySources(rawValue: 1 << 4)
    static let wsDiscovery = DiscoverySources(rawValue: 1 << 5)
    static let netBios = DiscoverySources(rawValue: 1 << 6)
    static let artNet = DiscoverySources(rawValue: 1 << 7)
    static let passive = DiscoverySources(rawValue: 1 << 8)
}

/// Découverte locale multi-protocoles sans privilèges root sur macOS :
/// cache ARP (`/usr/sbin/arp -an`), table de routage (`netstat -rn -f inet`),
/// mDNS, SSDP, WS-Discovery, Art-Net et NetBIOS broadcast.
enum LocalDiscovery {
    private static let mdnsGroup: UInt32 = 0xE000_00FB        // 224.0.0.251
    private static let ssdpGroup: UInt32 = 0xEFFF_FFFA        // 239.255.255.250
    private static let limitedBroadcast: UInt32 = 0xFFFF_FFFF // 255.255.255.255

    // MARK: - Cache ARP

    static func parseArpEntries(_ output: String, allowedDevices: Set<String>? = nil) -> [ScanHost] {
        var results: [ScanHost] = []
        let now = Date()
        let filterDevices: Set<String>? = (allowedDevices?.isEmpty == false)
            ? Set(allowedDevices!.map { $0.lowercased() })
            : nil

        for line in output.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let text = String(line)
            guard let openParen = text.firstIndex(of: "("),
                  let closeParen = text.firstIndex(of: ")"),
                  openParen < closeParen else {
                continue
            }

            let ipText = String(text[text.index(after: openParen)..<closeParen])
            guard let ip = IPv4.parse(ipText) else { continue }
            if ScanRangeParser.isMulticastOrReserved(ip) || (ip >> 24) == 127 {
                continue
            }

            let rest = text[text.index(after: closeParen)...]
            guard let atRange = rest.range(of: " at ") else { continue }
            let afterAt = rest[atRange.upperBound...].trimmingCharacters(in: .whitespaces)
            let macToken = afterAt.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? ""
            let mac = IPv4.formatMAC(macToken, rejectSpecial: true)
            guard !mac.isEmpty else { continue }

            if let allowed = filterDevices {
                guard let onRange = rest.range(of: " on ") else { continue }
                let afterOn = rest[onRange.upperBound...].trimmingCharacters(in: .whitespaces)
                let device = afterOn.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init)?.lowercased() ?? ""
                guard !device.isEmpty, allowed.contains(device) else { continue }
            }

            results.append(ScanHost(
                address: ip,
                ip: IPv4.format(ip),
                name: "",
                mac: mac,
                system: .unknown,
                lastSeen: now,
                rttMs: -1,
                ttl: -1,
                arp: true,
                icmp: false,
                sources: [.arpCache]
            ))
        }

        return results
    }

    static func readArpCache(allowedDevices: Set<String>? = nil) -> [ScanHost] {
        let result = Shell.run("/usr/sbin/arp", ["-an"])
        guard result.status == 0 else { return [] }
        return parseArpEntries(result.output, allowedDevices: allowedDevices)
    }

    // MARK: - Table de routage & passerelles

    static func parseRouteGateways(_ output: String, allowedDevices: Set<String>? = nil) -> (gateways: [UInt32], hasDefaultGateway: Bool) {
        var hasDefaultGateway = false
        var gateways: [UInt32] = []
        var seen = Set<UInt32>()
        var netifColumnIndex: Int?
        let filterDevices: Set<String>? = (allowedDevices?.isEmpty == false)
            ? Set(allowedDevices!.map { $0.lowercased() })
            : nil

        for rawLine in output.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let columns = rawLine.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard columns.count >= 2 else { continue }

            if columns[0].caseInsensitiveCompare("Destination") == .orderedSame {
                netifColumnIndex = columns.firstIndex(where: { $0.caseInsensitiveCompare("Netif") == .orderedSame })
                continue
            }

            let destination = columns[0]
            let gatewayText = columns[1]

            if let allowed = filterDevices, let idx = netifColumnIndex, idx < columns.count {
                if !allowed.contains(columns[idx].lowercased()) {
                    continue
                }
            }

            let isDefault = destination.caseInsensitiveCompare("default") == .orderedSame
                || destination == "0.0.0.0"
                || destination == "0.0.0.0/0"
            if isDefault {
                hasDefaultGateway = true
            }

            if let gw = IPv4.parse(gatewayText),
               gw != 0,
               !ScanRangeParser.isMulticastOrReserved(gw),
               (gw >> 24) != 127,
               seen.insert(gw).inserted {
                gateways.append(gw)
            }
        }

        return (gateways, hasDefaultGateway)
    }

    static func readRouteGateways(allowedDevices: Set<String>? = nil) -> (gateways: [UInt32], hasDefaultGateway: Bool) {
        let result = Shell.run("/usr/sbin/netstat", ["-rn", "-f", "inet"])
        var parsed: (gateways: [UInt32], hasDefaultGateway: Bool) = result.status == 0
            ? parseRouteGateways(result.output, allowedDevices: allowedDevices)
            : ([], false)

        if !parsed.hasDefaultGateway || parsed.gateways.isEmpty {
            if let dict = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any] {
                let primaryIf = (dict["PrimaryInterface"] as? String)?.lowercased()
                let matchesFilter: Bool = {
                    guard let allowed = allowedDevices, !allowed.isEmpty else { return true }
                    guard let iface = primaryIf, !iface.isEmpty else { return false }
                    return allowed.contains { $0.lowercased() == iface }
                }()

                if matchesFilter,
                   let routerText = dict["Router"] as? String,
                   let routerIP = IPv4.parse(routerText),
                   routerIP != 0,
                   !ScanRangeParser.isMulticastOrReserved(routerIP),
                   (routerIP >> 24) != 127 {
                    parsed.hasDefaultGateway = true
                    if !parsed.gateways.contains(routerIP) {
                        parsed.gateways.append(routerIP)
                    }
                }
            }
        }

        return parsed
    }

    // MARK: - Découverte multi-protocoles

    static func discover(
        subnets: [LocalSubnet],
        ranges: [ScanRange],
        durationMs: Int,
        onHost: @escaping @Sendable (ScanHost) -> Void
    ) async {
        guard !Task.isCancelled else { return }

        let allowedDevices = Set(subnets.map(\.device).filter { !$0.isEmpty })

        // 1. Machines locales elles-mêmes
        let now = Date()
        let localName = NetworkScanner.localMachineName()
        for sub in subnets {
            if ScanRangeParser.contains(ranges, address: sub.sourceIP) {
                onHost(ScanHost(
                    address: sub.sourceIP,
                    ip: IPv4.format(sub.sourceIP),
                    name: localName,
                    mac: IPv4.formatMAC(sub.mac),
                    system: .macOrLinux,
                    lastSeen: now,
                    rttMs: -1,
                    ttl: -1,
                    arp: true,
                    icmp: false,
                    sources: [.arpCache]
                ))
            }
        }

        // 2. Cache ARP existant
        let cached = readArpCache(allowedDevices: allowedDevices.isEmpty ? nil : allowedDevices)
        for host in cached {
            if isSubnetBroadcast(host.address, subnets: subnets) {
                continue
            }
            if ScanRangeParser.contains(ranges, address: host.address) {
                onHost(host)
            }
        }

        guard durationMs > 0, !Task.isCancelled else { return }

        let cancelFlag = DiscoveryCancelFlag()
        let emitIfMatched: @Sendable (ScanHost) -> Void = { host in
            if cancelFlag.isCancelled { return }
            if ScanRangeParser.isMulticastOrReserved(host.address) || (host.address >> 24) == 127 {
                return
            }
            if isSubnetBroadcast(host.address, subnets: subnets) {
                return
            }
            if ScanRangeParser.contains(ranges, address: host.address) {
                onHost(host)
            }
        }

        await withTaskCancellationHandler {
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    await runBlockingProbe {
                        probeMdns(subnets: subnets, durationMs: durationMs, cancelFlag: cancelFlag, emit: emitIfMatched)
                    }
                }
                group.addTask {
                    await runBlockingProbe {
                        probeSsdp(subnets: subnets, durationMs: durationMs, cancelFlag: cancelFlag, emit: emitIfMatched)
                    }
                }
                group.addTask {
                    await runBlockingProbe {
                        probeWsDiscovery(subnets: subnets, durationMs: durationMs, cancelFlag: cancelFlag, emit: emitIfMatched)
                    }
                }
                group.addTask {
                    await runBlockingProbe {
                        probeArtNet(subnets: subnets, durationMs: durationMs, cancelFlag: cancelFlag, emit: emitIfMatched)
                    }
                }
                group.addTask {
                    await runBlockingProbe {
                        probeNetBiosBroadcast(subnets: subnets, durationMs: durationMs, cancelFlag: cancelFlag, emit: emitIfMatched)
                    }
                }
            }
        } onCancel: {
            cancelFlag.cancel()
        }
    }

    private static func runBlockingProbe(_ work: @escaping @Sendable () -> Void) async {
        await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "com.angelivisions.avipswitch.discovery.\(UUID().uuidString)", qos: .utility)
            queue.async {
                work()
                continuation.resume()
            }
        }
    }

    // MARK: - Sondes UDP

    private static func probeMdns(
        subnets: [LocalSubnet],
        durationMs: Int,
        cancelFlag: DiscoveryCancelFlag,
        emit: @escaping @Sendable (ScanHost) -> Void
    ) {
        let query = buildMdnsPtrQuery("_services._dns-sd._udp.local")
        var sockets: [Int32] = []
        defer { closeAll(sockets) }

        if subnets.isEmpty {
            if let fd = createUdpBroadcastSocket(bindIP: 0, port: 0) {
                sockets.append(fd)
                trySendTo(fd: fd, data: query, destIP: mdnsGroup, port: 5353)
            }
        } else {
            for sub in subnets {
                if let fd = createUdpBroadcastSocket(bindIP: sub.sourceIP, port: 0) {
                    sockets.append(fd)
                    setMulticastInterface(fd: fd, interfaceIP: sub.sourceIP)
                    trySendTo(fd: fd, data: query, destIP: mdnsGroup, port: 5353)
                }
            }
        }

        if let listener = createMulticastListener(groupIP: mdnsGroup, port: 5353) {
            sockets.append(listener)
        }

        receiveUdpLoop(sockets: sockets, durationMs: durationMs, cancelFlag: cancelFlag) { remoteIP, data in
            let parsed = parseMdnsResponse(data)
            emit(ScanHost(
                address: remoteIP,
                ip: IPv4.format(remoteIP),
                name: parsed?.hostName ?? "",
                mac: "",
                system: parsed?.systemHint ?? .unknown,
                lastSeen: Date(),
                rttMs: -1,
                ttl: -1,
                arp: false,
                icmp: false,
                sources: [.mdns]
            ))
        }
    }

    private static func probeSsdp(
        subnets: [LocalSubnet],
        durationMs: Int,
        cancelFlag: DiscoveryCancelFlag,
        emit: @escaping @Sendable (ScanHost) -> Void
    ) {
        let message = "M-SEARCH * HTTP/1.1\r\n"
            + "HOST: 239.255.255.250:1900\r\n"
            + "MAN: \"ssdp:discover\"\r\n"
            + "MX: 2\r\n"
            + "ST: ssdp:all\r\n\r\n"
        let query = Array(message.utf8)
        var sockets: [Int32] = []
        defer { closeAll(sockets) }

        if subnets.isEmpty {
            if let fd = createUdpBroadcastSocket(bindIP: 0, port: 0) {
                sockets.append(fd)
                trySendTo(fd: fd, data: query, destIP: ssdpGroup, port: 1900)
            }
        } else {
            for sub in subnets {
                if let fd = createUdpBroadcastSocket(bindIP: sub.sourceIP, port: 0) {
                    sockets.append(fd)
                    setMulticastInterface(fd: fd, interfaceIP: sub.sourceIP)
                    trySendTo(fd: fd, data: query, destIP: ssdpGroup, port: 1900)
                }
            }
        }

        receiveUdpLoop(sockets: sockets, durationMs: durationMs, cancelFlag: cancelFlag) { remoteIP, data in
            let text = String(decoding: data, as: UTF8.self)
            let hint = parseSsdpResponse(text) ?? .unknown
            emit(ScanHost(
                address: remoteIP,
                ip: IPv4.format(remoteIP),
                name: "",
                mac: "",
                system: hint,
                lastSeen: Date(),
                rttMs: -1,
                ttl: -1,
                arp: false,
                icmp: false,
                sources: [.ssdp]
            ))
        }
    }

    private static func probeWsDiscovery(
        subnets: [LocalSubnet],
        durationMs: Int,
        cancelFlag: DiscoveryCancelFlag,
        emit: @escaping @Sendable (ScanHost) -> Void
    ) {
        let messageId = "urn:uuid:\(UUID().uuidString.lowercased())"
        let soap = "<?xml version=\"1.0\" encoding=\"utf-8\"?>"
            + "<soap:Envelope xmlns:soap=\"http://www.w3.org/2003/05/soap-envelope\" "
            + "xmlns:wsa=\"http://schemas.xmlsoap.org/ws/2004/08/addressing\" "
            + "xmlns:wsd=\"http://schemas.xmlsoap.org/ws/2005/04/discovery\">"
            + "<soap:Header>"
            + "<wsa:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</wsa:Action>"
            + "<wsa:MessageID>\(messageId)</wsa:MessageID>"
            + "<wsa:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</wsa:To>"
            + "</soap:Header>"
            + "<soap:Body><wsd:Probe/></soap:Body>"
            + "</soap:Envelope>"
        let query = Array(soap.utf8)
        var sockets: [Int32] = []
        defer { closeAll(sockets) }

        if subnets.isEmpty {
            if let fd = createUdpBroadcastSocket(bindIP: 0, port: 0) {
                sockets.append(fd)
                trySendTo(fd: fd, data: query, destIP: ssdpGroup, port: 3702)
            }
        } else {
            for sub in subnets {
                if let fd = createUdpBroadcastSocket(bindIP: sub.sourceIP, port: 0) {
                    sockets.append(fd)
                    setMulticastInterface(fd: fd, interfaceIP: sub.sourceIP)
                    trySendTo(fd: fd, data: query, destIP: ssdpGroup, port: 3702)
                }
            }
        }

        receiveUdpLoop(sockets: sockets, durationMs: durationMs, cancelFlag: cancelFlag) { remoteIP, data in
            let lower = String(decoding: data, as: UTF8.self).lowercased()
            let hint: HostSystem
            if lower.contains("print") || lower.contains("scanner") || lower.contains("onvif") || lower.contains("camera") {
                hint = .networkDevice
            } else {
                hint = .unknown
            }
            emit(ScanHost(
                address: remoteIP,
                ip: IPv4.format(remoteIP),
                name: "",
                mac: "",
                system: hint,
                lastSeen: Date(),
                rttMs: -1,
                ttl: -1,
                arp: false,
                icmp: false,
                sources: [.wsDiscovery]
            ))
        }
    }

    private static func probeArtNet(
        subnets: [LocalSubnet],
        durationMs: Int,
        cancelFlag: DiscoveryCancelFlag,
        emit: @escaping @Sendable (ScanHost) -> Void
    ) {
        let artPoll: [UInt8] = [
            UInt8(ascii: "A"), UInt8(ascii: "r"), UInt8(ascii: "t"), UInt8(ascii: "-"),
            UInt8(ascii: "N"), UInt8(ascii: "e"), UInt8(ascii: "t"), 0x00,
            0x00, 0x20, // OpPoll (0x2000 little-endian)
            0x00, 0x0E, // ProtVer 14
            0x02, 0x00  // TalkToMe, Priority
        ]
        var sockets: [Int32] = []
        defer { closeAll(sockets) }

        if subnets.isEmpty {
            if let fd = createUdpBroadcastSocket(bindIP: 0, port: 6454) ?? createUdpBroadcastSocket(bindIP: 0, port: 0) {
                sockets.append(fd)
                trySendTo(fd: fd, data: artPoll, destIP: limitedBroadcast, port: 6454)
            }
        } else {
            for sub in subnets {
                if let fd = createUdpBroadcastSocket(bindIP: sub.sourceIP, port: 0) {
                    sockets.append(fd)
                    let bcast = sub.network | ~sub.mask
                    trySendTo(fd: fd, data: artPoll, destIP: bcast, port: 6454)
                    trySendTo(fd: fd, data: artPoll, destIP: limitedBroadcast, port: 6454)
                }
            }
            if let listener = createUdpBroadcastSocket(bindIP: 0, port: 6454) {
                sockets.append(listener)
            }
        }

        receiveUdpLoop(sockets: sockets, durationMs: durationMs, cancelFlag: cancelFlag) { remoteIP, data in
            if let reply = parseArtPollReply(data) {
                emit(ScanHost(
                    address: reply.ip,
                    ip: IPv4.format(reply.ip),
                    name: reply.name,
                    mac: reply.mac,
                    system: .networkDevice,
                    lastSeen: Date(),
                    rttMs: -1,
                    ttl: -1,
                    arp: false,
                    icmp: false,
                    sources: [.artNet]
                ))
            } else if data.count >= 10,
                      data[0] == UInt8(ascii: "A"),
                      data[1] == UInt8(ascii: "r"),
                      data[2] == UInt8(ascii: "t") {
                emit(ScanHost(
                    address: remoteIP,
                    ip: IPv4.format(remoteIP),
                    name: "",
                    mac: "",
                    system: .networkDevice,
                    lastSeen: Date(),
                    rttMs: -1,
                    ttl: -1,
                    arp: false,
                    icmp: false,
                    sources: [.artNet]
                ))
            }
        }
    }

    private static func probeNetBiosBroadcast(
        subnets: [LocalSubnet],
        durationMs: Int,
        cancelFlag: DiscoveryCancelFlag,
        emit: @escaping @Sendable (ScanHost) -> Void
    ) {
        let request = NetworkScanner.buildNetBIOSRequest()
        var sockets: [Int32] = []
        defer { closeAll(sockets) }

        if subnets.isEmpty {
            if let fd = createUdpBroadcastSocket(bindIP: 0, port: 0) {
                sockets.append(fd)
                trySendTo(fd: fd, data: request, destIP: limitedBroadcast, port: 137)
            }
        } else {
            for sub in subnets {
                if let fd = createUdpBroadcastSocket(bindIP: sub.sourceIP, port: 0) {
                    sockets.append(fd)
                    let bcast = sub.network | ~sub.mask
                    trySendTo(fd: fd, data: request, destIP: bcast, port: 137)
                    trySendTo(fd: fd, data: request, destIP: limitedBroadcast, port: 137)
                }
            }
        }

        receiveUdpLoop(sockets: sockets, durationMs: durationMs, cancelFlag: cancelFlag) { remoteIP, data in
            let name = NetworkScanner.parseNetBIOSResponse(data)
            emit(ScanHost(
                address: remoteIP,
                ip: IPv4.format(remoteIP),
                name: name,
                mac: "",
                system: .unknown,
                lastSeen: Date(),
                rttMs: -1,
                ttl: -1,
                arp: false,
                icmp: false,
                sources: [.netBios]
            ))
        }
    }

    // MARK: - Parsers statiques testables

    static func tryExtractLocalPassiveSource(packet: [UInt8], subnets: [LocalSubnet]) -> UInt32? {
        guard packet.count >= 20 else { return nil }
        let version = (packet[0] >> 4) & 0x0F
        let headerLen = Int(packet[0] & 0x0F) * 4
        guard version == 4, headerLen >= 20, packet.count >= headerLen else {
            return nil
        }

        let src = readUInt32BigEndian(packet, offset: 12)
        let dst = readUInt32BigEndian(packet, offset: 16)
        if ScanRangeParser.isMulticastOrReserved(src) || (src >> 24) == 127 {
            return nil
        }

        for sub in subnets where sub.sourceIP == src {
            return nil
        }

        let dstBroadcastOrMulticast = dst == 0xFFFF_FFFF
            || dst >= 0xE000_0000
            || isSubnetBroadcast(dst, subnets: subnets)
        let srcPrivateOrLocal = ScanRangeParser.isPrivateOrLinkLocal(src)
            || isInLocalSubnet(src, subnets: subnets)
        guard dstBroadcastOrMulticast || srcPrivateOrLocal else {
            return nil
        }

        return src
    }

    static func parseArtPollReply(_ packet: [UInt8]) -> (ip: UInt32, name: String, mac: String)? {
        guard packet.count >= 207 else { return nil }
        let magic = Array("Art-Net\0".utf8)
        guard Array(packet[0..<8]) == magic else { return nil }

        let opCode = Int(packet[8]) | (Int(packet[9]) << 8)
        guard opCode == 0x2100 else { return nil }

        let ip = readUInt32BigEndian(packet, offset: 10)
        guard !ScanRangeParser.isMulticastOrReserved(ip), (ip >> 24) != 127 else {
            return nil
        }

        var name = readNullTerminatedASCII(packet, offset: 26, maxLen: 18)
        if name.isEmpty {
            name = readNullTerminatedASCII(packet, offset: 44, maxLen: 64)
        }
        let mac = formatMacBytes(packet, offset: 201, length: 6)
        return (ip, name, mac)
    }

    static func parseMdnsResponse(_ packet: [UInt8]) -> (hostName: String, systemHint: HostSystem)? {
        guard packet.count >= 12 else { return nil }
        let flags = (Int(packet[2]) << 8) | Int(packet[3])
        guard (flags & 0x8000) != 0 else { return nil }

        let qdCount = (Int(packet[4]) << 8) | Int(packet[5])
        let anCount = (Int(packet[6]) << 8) | Int(packet[7])
        let nsCount = (Int(packet[8]) << 8) | Int(packet[9])
        let arCount = (Int(packet[10]) << 8) | Int(packet[11])

        var offset = 12
        for _ in 0..<qdCount {
            guard offset < packet.count else { break }
            guard skipDnsName(packet, offset: &offset) != nil, offset + 4 <= packet.count else {
                return nil
            }
            offset += 4
        }

        var candidateHost = ""
        var systemHint: HostSystem = .unknown
        let totalRecords = min(64, anCount + nsCount + arCount)

        for _ in 0..<totalRecords {
            guard offset < packet.count else { break }
            guard let rrName = skipDnsName(packet, offset: &offset), offset + 10 <= packet.count else {
                break
            }
            let rrType = (Int(packet[offset]) << 8) | Int(packet[offset + 1])
            let rdLength = (Int(packet[offset + 8]) << 8) | Int(packet[offset + 9])
            offset += 10
            guard rdLength >= 0, offset + rdLength <= packet.count else {
                break
            }

            let lowerName = rrName.lowercased()
            if lowerName.contains("_ipp") || lowerName.contains("_printer") || lowerName.contains("_pdl-datastream") {
                systemHint = .networkDevice
            } else if lowerName.contains("_apple-mobdev") || lowerName.contains("_companion-link") || lowerName.contains("_airplay") {
                if systemHint == .unknown {
                    systemHint = .macOrLinux
                }
            }

            if rrType == 1 && candidateHost.isEmpty && !rrName.isEmpty {
                candidateHost = stripLocalSuffix(rrName)
            } else if (rrType == 12 || rrType == 33) && rdLength > 0 {
                var targetOffset = rrType == 33 ? (offset + 6) : offset
                if targetOffset < offset + rdLength,
                   let target = skipDnsName(packet, offset: &targetOffset),
                   !target.isEmpty {
                    let lowerTarget = target.lowercased()
                    if lowerTarget.hasSuffix(".local") && !lowerTarget.contains("._") {
                        candidateHost = stripLocalSuffix(target)
                    }
                }
            }

            offset += rdLength
        }

        guard !candidateHost.isEmpty || systemHint != .unknown else {
            return nil
        }
        return (candidateHost, systemHint)
    }

    static func parseSsdpResponse(_ response: String) -> HostSystem? {
        guard !response.isEmpty else { return nil }
        let lower = response.lowercased()
        if lower.contains("windows") {
            return .windows
        }
        if lower.contains("darwin") || lower.contains("macos") || lower.contains("linux")
            || lower.contains("synology") || lower.contains("qnap") {
            return .macOrLinux
        }
        if lower.contains("printer") || lower.contains("internetgatewaydevice")
            || lower.contains("wanipconnection") || lower.contains("router") {
            return .networkDevice
        }
        return .unknown
    }

    static func buildMdnsPtrQuery(_ name: String) -> [UInt8] {
        var packet: [UInt8] = [0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
        for label in name.split(separator: ".") {
            let bytes = Array(label.utf8)
            packet.append(UInt8(min(63, bytes.count)))
            packet.append(contentsOf: bytes.prefix(63))
        }
        packet.append(0x00)
        // QTYPE PTR (12), QCLASS IN + QU bit (0x8001)
        packet.append(contentsOf: [0x00, 0x0C, 0x80, 0x01])
        return packet
    }

    // MARK: - Utilitaires DNS / sockets / réseau

    private static func skipDnsName(_ packet: [UInt8], offset: inout Int) -> String? {
        var labels: [String] = []
        var pos = offset
        var jumps = 0
        var jumped = false

        while pos < packet.count {
            let len = Int(packet[pos])
            if len == 0 {
                if !jumped {
                    offset = pos + 1
                }
                return labels.joined(separator: ".")
            }
            if (len & 0xC0) == 0xC0 {
                guard pos + 1 < packet.count, jumps <= 8 else { return nil }
                let ptr = ((len & 0x3F) << 8) | Int(packet[pos + 1])
                guard ptr < packet.count else { return nil }
                if !jumped {
                    offset = pos + 2
                    jumped = true
                }
                pos = ptr
                jumps += 1
                continue
            }
            guard len <= 63, pos + 1 + len <= packet.count else { return nil }
            let slice = packet[(pos + 1)..<(pos + 1 + len)]
            labels.append(String(decoding: slice, as: UTF8.self))
            pos += 1 + len
        }
        return nil
    }

    private static func stripLocalSuffix(_ name: String) -> String {
        guard name.lowercased().hasSuffix(".local") else { return name }
        return String(name.dropLast(6))
    }

    private static func createUdpBroadcastSocket(bindIP: UInt32, port: UInt16) -> Int32? {
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }

        var one: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &one, socklen_t(MemoryLayout<Int32>.size))

        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: bindIP.bigEndian)

        let bindStatus = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if bindStatus != 0 {
            Darwin.close(fd)
            return nil
        }
        return fd
    }

    private static func createMulticastListener(groupIP: UInt32, port: UInt16) -> Int32? {
        guard let fd = createUdpBroadcastSocket(bindIP: 0, port: port) else {
            return nil
        }
        var mreq = ip_mreq(
            imr_multiaddr: in_addr(s_addr: groupIP.bigEndian),
            imr_interface: in_addr(s_addr: 0)
        )
        let status = Darwin.setsockopt(fd, IPPROTO_IP, IP_ADD_MEMBERSHIP, &mreq, socklen_t(MemoryLayout<ip_mreq>.size))
        if status != 0 {
            Darwin.close(fd)
            return nil
        }
        return fd
    }

    private static func setMulticastInterface(fd: Int32, interfaceIP: UInt32) {
        var iface = in_addr(s_addr: interfaceIP.bigEndian)
        _ = Darwin.setsockopt(fd, IPPROTO_IP, IP_MULTICAST_IF, &iface, socklen_t(MemoryLayout<in_addr>.size))
    }

    private static func trySendTo(fd: Int32, data: [UInt8], destIP: UInt32, port: UInt16) {
        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = port.bigEndian
        dest.sin_addr = in_addr(s_addr: destIP.bigEndian)

        _ = data.withUnsafeBytes { ptr in
            withUnsafePointer(to: &dest) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.sendto(fd, ptr.baseAddress, ptr.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    private static func receiveUdpLoop(
        sockets: [Int32],
        durationMs: Int,
        cancelFlag: DiscoveryCancelFlag,
        handler: (UInt32, [UInt8]) -> Void
    ) {
        guard !sockets.isEmpty else { return }

        let deadlineNs = DispatchTime.now().uptimeNanoseconds + UInt64(max(1, durationMs)) * 1_000_000
        var buffer = [UInt8](repeating: 0, count: 4096)

        while !cancelFlag.isCancelled {
            let nowNs = DispatchTime.now().uptimeNanoseconds
            if nowNs >= deadlineNs { break }

            var pfds = sockets.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            let remainingMs = Int32(max(1, min(25, Int((deadlineNs - nowNs) / 1_000_000))))
            let ready = pfds.withUnsafeMutableBufferPointer { ptr in
                Darwin.poll(ptr.baseAddress, nfds_t(ptr.count), remainingMs)
            }
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 {
                continue
            }

            for pfd in pfds where (pfd.revents & Int16(POLLIN)) != 0 {
                if cancelFlag.isCancelled { break }
                while !cancelFlag.isCancelled {
                    var sender = sockaddr_in()
                    var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                    let received = withUnsafeMutablePointer(to: &sender) { addrPtr in
                        addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                            Darwin.recvfrom(pfd.fd, &buffer, buffer.count, 0, sockPtr, &senderLen)
                        }
                    }
                    if received <= 0 {
                        break
                    }
                    let remoteIP = UInt32(bigEndian: sender.sin_addr.s_addr)
                    let packet = Array(buffer.prefix(received))
                    handler(remoteIP, packet)
                }
            }
        }
    }

    private static func closeAll(_ sockets: [Int32]) {
        for fd in sockets {
            Darwin.close(fd)
        }
    }

    private static func isSubnetBroadcast(_ address: UInt32, subnets: [LocalSubnet]) -> Bool {
        for sub in subnets where sub.prefix <= 30 {
            if address == (sub.network | ~sub.mask) {
                return true
            }
        }
        return false
    }

    private static func isInLocalSubnet(_ address: UInt32, subnets: [LocalSubnet]) -> Bool {
        for sub in subnets {
            if (address & sub.mask) == sub.network {
                return true
            }
        }
        return false
    }

    private static func readNullTerminatedASCII(_ buffer: [UInt8], offset: Int, maxLen: Int) -> String {
        guard offset >= 0, offset < buffer.count else { return "" }
        let limit = min(buffer.count, offset + maxLen)
        var end = offset
        while end < limit && buffer[end] != 0 {
            end += 1
        }
        guard end > offset else { return "" }
        return String(decoding: buffer[offset..<end], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func formatMacBytes(_ bytes: [UInt8], offset: Int, length: Int) -> String {
        guard offset >= 0, length >= 6, offset + length <= bytes.count else { return "" }
        var allZero = true
        var parts: [String] = []
        parts.reserveCapacity(6)
        for i in 0..<6 {
            let b = bytes[offset + i]
            if b != 0 { allZero = false }
            parts.append(String(format: "%02X", b))
        }
        guard !allZero else { return "" }
        let result = parts.joined(separator: ":")
        return result == "FF:FF:FF:FF:FF:FF" ? "" : result
    }

    private static func readUInt32BigEndian(_ buffer: [UInt8], offset: Int) -> UInt32 {
        (UInt32(buffer[offset]) << 24)
            | (UInt32(buffer[offset + 1]) << 16)
            | (UInt32(buffer[offset + 2]) << 8)
            | UInt32(buffer[offset + 3])
    }
}

private final class DiscoveryCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}
