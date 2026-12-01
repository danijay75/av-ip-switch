import Darwin
import Foundation
import SystemConfiguration

enum HostSystem: Equatable, Sendable {
    case unknown
    case windows
    case macOrLinux
    case networkDevice
}

struct LocalSubnet: Equatable, Sendable {
    let adapterName: String
    let device: String
    let mac: String
    let network: UInt32
    let mask: UInt32
    let sourceIP: UInt32
    let prefix: Int
}

struct ScanHost: Identifiable, Equatable, Sendable {
    var id: String { ip }
    let address: UInt32
    let ip: String
    var name: String
    var mac: String
    var system: HostSystem
    var lastSeen: Date
    var rttMs: Int
    var ttl: Int
    var arp: Bool
    var icmp: Bool
}

struct ScanRequest: Sendable {
    var addresses: [UInt32] = []
    var subnets: [LocalSubnet] = []
    var resolveNames = true
    var timeoutMs = 500
    var concurrency = 48
}

struct ProbeReply: Sendable {
    let icmp: Bool
    let rttMs: Int
    let ttl: Int
}

enum NetworkScanner {
    typealias ProbeHandler = @Sendable (UInt32, Int) async -> ProbeReply
    typealias ArpTableProvider = @Sendable () -> [UInt32: String]
    typealias NameResolver = @Sendable (String) async -> String

    static func localSubnets(from adapters: [AdapterInfo]) -> [LocalSubnet] {
        var result: [LocalSubnet] = []
        var seen = Set<String>()

        for info in adapters {
            guard info.enabled, !info.ip.isEmpty, !info.mask.isEmpty else { continue }
            guard let ip = IPv4.parse(info.ip), let mask = IPv4.parse(info.mask) else { continue }
            guard !IPv4.isForbidden(ip), !IPv4.isAPIPA(ip), IPv4.isValidMask(mask) else { continue }

            let network = ip & mask
            let prefix = mask.nonzeroBitCount
            let key = "\(IPv4.format(network))/\(prefix)".lowercased()
            guard seen.insert(key).inserted else { continue }

            result.append(LocalSubnet(
                adapterName: info.serviceName,
                device: info.device,
                mac: IPv4.formatMAC(info.mac),
                network: network,
                mask: mask,
                sourceIP: ip,
                prefix: prefix
            ))
        }
        return result
    }

    static func toCIDR(ip ipText: String, mask maskText: String) -> String {
        guard let ip = IPv4.parse(ipText), let mask = IPv4.parse(maskText) else {
            return ""
        }
        guard !IPv4.isForbidden(ip), !IPv4.isAPIPA(ip), IPv4.isValidMask(mask) else {
            return ""
        }
        return "\(IPv4.format(ip & mask))/\(mask.nonzeroBitCount)"
    }

    static func systemFromTTL(_ ttl: Int, icmp: Bool) -> HostSystem {
        guard icmp, ttl > 0 else { return .unknown }
        if ttl >= 200 { return .networkDevice }
        if ttl >= 100 { return .windows }
        if ttl >= 32 { return .macOrLinux }
        return .unknown
    }

    static func parseArpTable(_ output: String) -> [UInt32: String] {
        var table: [UInt32: String] = [:]
        for line in output.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let text = String(line)
            guard let openParen = text.firstIndex(of: "("),
                  let closeParen = text.firstIndex(of: ")"),
                  openParen < closeParen else {
                continue
            }
            let ipText = String(text[text.index(after: openParen)..<closeParen])
            guard let ip = IPv4.parse(ipText) else { continue }

            let rest = text[text.index(after: closeParen)...]
            guard let atRange = rest.range(of: " at ") else { continue }
            let afterAt = rest[atRange.upperBound...].trimmingCharacters(in: .whitespaces)
            let macToken = afterAt.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? ""
            let mac = IPv4.formatMAC(macToken, rejectSpecial: true)
            guard !mac.isEmpty else { continue }
            table[ip] = mac
        }
        return table
    }

    static func readSystemArpTable() -> [UInt32: String] {
        let result = Shell.run("/usr/sbin/arp", ["-an"])
        guard result.status == 0 else { return [:] }
        return parseArpTable(result.output)
    }

    static func scan(
        _ request: ScanRequest,
        prober: ProbeHandler? = nil,
        arpTableProvider: ArpTableProvider? = nil,
        nameResolver: NameResolver? = nil,
        onHost: @escaping @Sendable (ScanHost) -> Void,
        onProgress: @escaping @Sendable (Int, Int) -> Void
    ) async {
        guard !request.addresses.isEmpty else { return }

        let total = request.addresses.count
        let maxConcurrency = max(1, min(request.concurrency, total))
        let arpCache = ThrottledArpCache(provider: arpTableProvider ?? { readSystemArpTable() })
        let activeProber: ProbeHandler = prober ?? { address, timeoutMs in
            await probeICMP(address: address, timeoutMs: timeoutMs)
        }
        let activeResolver: NameResolver = nameResolver ?? { ip in
            await resolveName(ip: ip)
        }

        let collector = DiscoveredAddressSet()
        var done = 0
        var nextIndex = 0

        await withTaskGroup(of: ScanHost?.self) { group in
            func enqueueNext() {
                guard !Task.isCancelled, nextIndex < total else { return }
                let address = request.addresses[nextIndex]
                nextIndex += 1
                group.addTask {
                    guard !Task.isCancelled else { return nil }
                    return await probeHost(
                        address: address,
                        request: request,
                        arpCache: arpCache,
                        prober: activeProber,
                        nameResolver: activeResolver
                    )
                }
            }

            for _ in 0..<maxConcurrency {
                enqueueNext()
            }

            while let host = await group.next() {
                if let host {
                    await collector.insert(host.address)
                    onHost(host)
                }
                done += 1
                onProgress(done, total)
                if !Task.isCancelled {
                    enqueueNext()
                }
            }
        }

        // Final ARP sweep for local-subnet addresses that may have resolved
        // slightly after their UDP/ICMP probe returned.
        guard !Task.isCancelled, !request.subnets.isEmpty else { return }
        let finalArp = arpCache.refreshNow()
        guard !finalArp.isEmpty else { return }

        for address in request.addresses {
            guard !Task.isCancelled else { break }
            guard let mac = finalArp[address],
                  let local = findSubnet(address: address, subnets: request.subnets) else {
                continue
            }
            let alreadyFound = await collector.contains(address)
            if alreadyFound { continue }

            let ip = IPv4.format(address)
            let isLocal = local.sourceIP == address
            var name = ""
            if isLocal {
                name = localMachineName()
            } else if request.resolveNames && !Task.isCancelled {
                name = await activeResolver(ip)
            }

            let host = ScanHost(
                address: address,
                ip: ip,
                name: name,
                mac: mac,
                system: isLocal ? .macOrLinux : .unknown,
                lastSeen: Date(),
                rttMs: -1,
                ttl: -1,
                arp: true,
                icmp: false
            )
            await collector.insert(address)
            onHost(host)
        }
    }

    private static func probeHost(
        address: UInt32,
        request: ScanRequest,
        arpCache: ThrottledArpCache,
        prober: ProbeHandler,
        nameResolver: NameResolver
    ) async -> ScanHost? {
        let ip = IPv4.format(address)
        let local = findSubnet(address: address, subnets: request.subnets)
        let isLocal = local?.sourceIP == address

        let reply = await prober(address, request.timeoutMs)
        if Task.isCancelled { return nil }

        var mac = ""
        var arp = false

        if local != nil && !reply.icmp && !isLocal {
            solicitArp(address: address)
            try? await Task.sleep(nanoseconds: 25_000_000)
            if Task.isCancelled { return nil }
        }

        if local != nil {
            let arpTable = arpCache.snapshot()
            if let foundMac = arpTable[address] {
                mac = foundMac
                arp = true
            }
        }

        if !arp && !reply.icmp && !isLocal {
            return nil
        }

        let rttMs = reply.icmp ? max(0, reply.rttMs) : -1
        let ttl = reply.icmp ? reply.ttl : -1

        if isLocal {
            let localMac = mac.isEmpty ? (local?.mac ?? "") : mac
            return ScanHost(
                address: address,
                ip: ip,
                name: localMachineName(),
                mac: localMac,
                system: .macOrLinux,
                lastSeen: Date(),
                rttMs: rttMs,
                ttl: ttl,
                arp: arp || !localMac.isEmpty,
                icmp: reply.icmp
            )
        }

        var name = ""
        if request.resolveNames && !Task.isCancelled {
            name = await nameResolver(ip)
        }

        return ScanHost(
            address: address,
            ip: ip,
            name: name,
            mac: mac,
            system: systemFromTTL(ttl, icmp: reply.icmp),
            lastSeen: Date(),
            rttMs: rttMs,
            ttl: ttl,
            arp: arp,
            icmp: reply.icmp
        )
    }

    private static func findSubnet(address: UInt32, subnets: [LocalSubnet]) -> LocalSubnet? {
        for subnet in subnets {
            if (address & subnet.mask) == subnet.network {
                return subnet
            }
        }
        return nil
    }

    /// Triggers kernel ARP resolution on the local segment by sending a 1-byte
    /// UDP datagram to an unused port (non-blocking, closed immediately).
    private static func solicitArp(address: UInt32) {
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return }
        defer { Darwin.close(fd) }

        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(33434).bigEndian
        addr.sin_addr = in_addr(s_addr: address.bigEndian)

        var byte: UInt8 = 0
        withUnsafePointer(to: &addr) { addrPtr in
            addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                _ = Darwin.sendto(fd, &byte, 1, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    /// Unprivileged ICMP echo probe using BSD `SOCK_DGRAM` + `IPPROTO_ICMP`,
    /// falling back to `/sbin/ping` if datagram ICMP is unavailable.
    private static func probeICMP(address: UInt32, timeoutMs: Int) async -> ProbeReply {
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        if fd < 0 {
            return await probeWithPingCommand(ip: IPv4.format(address), timeoutMs: timeoutMs)
        }
        defer { Darwin.close(fd) }

        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        let seq = UInt16.random(in: 1...UInt16.max)
        var packet: [UInt8] = [
            8, 0, 0, 0,
            0x41, 0x56,
            UInt8(seq >> 8), UInt8(seq & 0xFF),
            0x41, 0x56, 0x49, 0x50, 0x53, 0x57, 0x31, 0x34
        ]
        let checksum = internetChecksum(packet)
        packet[2] = UInt8(checksum >> 8)
        packet[3] = UInt8(checksum & 0xFF)

        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_addr = in_addr(s_addr: address.bigEndian)

        let startNs = DispatchTime.now().uptimeNanoseconds
        let sent = packet.withUnsafeBytes { ptr in
            withUnsafePointer(to: &dest) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.sendto(fd, ptr.baseAddress, ptr.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent == packet.count else {
            return ProbeReply(icmp: false, rttMs: -1, ttl: -1)
        }

        let deadlineNs = startNs + UInt64(max(100, timeoutMs)) * 1_000_000
        var buffer = [UInt8](repeating: 0, count: 512)

        while DispatchTime.now().uptimeNanoseconds < deadlineNs {
            if Task.isCancelled {
                return ProbeReply(icmp: false, rttMs: -1, ttl: -1)
            }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let remainingMs = Int32(max(1, min(50, Int((deadlineNs - DispatchTime.now().uptimeNanoseconds) / 1_000_000))))
            let ready = Darwin.poll(&pfd, 1, remainingMs)
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 {
                try? await Task.sleep(nanoseconds: 1_000_000)
                continue
            }

            var sender = sockaddr_in()
            var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let received = withUnsafeMutablePointer(to: &sender) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.recvfrom(fd, &buffer, buffer.count, 0, sockPtr, &senderLen)
                }
            }
            if received <= 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK { continue }
                break
            }

            let senderIP = UInt32(bigEndian: sender.sin_addr.s_addr)
            guard senderIP == address else { continue }

            if let parsed = parseICMPEchoReply(buffer: buffer, length: received, expectedSeq: seq) {
                let elapsedMs = Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000)
                return ProbeReply(icmp: true, rttMs: max(0, elapsedMs), ttl: parsed.ttl)
            }
        }

        return ProbeReply(icmp: false, rttMs: -1, ttl: -1)
    }

    private static func parseICMPEchoReply(buffer: [UInt8], length: Int, expectedSeq: UInt16) -> (ttl: Int, Void)? {
        guard length >= 8 else { return nil }

        // Darwin SOCK_DGRAM IPPROTO_ICMP typically prepends the IPv4 header.
        if (buffer[0] >> 4) == 4 {
            let ihl = Int(buffer[0] & 0x0F) * 4
            guard ihl >= 20, length >= ihl + 8 else { return nil }
            let icmpType = buffer[ihl]
            let icmpCode = buffer[ihl + 1]
            let seq = (UInt16(buffer[ihl + 6]) << 8) | UInt16(buffer[ihl + 7])
            guard icmpType == 0, icmpCode == 0, seq == expectedSeq else { return nil }
            return (Int(buffer[8]), ())
        }

        // Stripped-header fallback
        let icmpType = buffer[0]
        let icmpCode = buffer[1]
        let seq = (UInt16(buffer[6]) << 8) | UInt16(buffer[7])
        guard icmpType == 0, icmpCode == 0, seq == expectedSeq else { return nil }
        return (-1, ())
    }

    private static func internetChecksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i + 1 < bytes.count {
            sum += (UInt32(bytes[i]) << 8) | UInt32(bytes[i + 1])
            i += 2
        }
        if i < bytes.count {
            sum += UInt32(bytes[i]) << 8
        }
        while (sum >> 16) != 0 {
            sum = (sum & 0xFFFF) + (sum >> 16)
        }
        return ~UInt16(sum & 0xFFFF)
    }

    private static func probeWithPingCommand(ip: String, timeoutMs: Int) async -> ProbeReply {
        let clampedWait = max(100, timeoutMs)
        let result = await runPingProcess(ip: ip, waitMs: clampedWait)

        guard result.status == 0 else {
            return ProbeReply(icmp: false, rttMs: -1, ttl: -1)
        }

        var ttl = -1
        if let ttlRegex = try? NSRegularExpression(pattern: "ttl=([0-9]+)", options: .caseInsensitive),
           let match = ttlRegex.firstMatch(in: result.output, range: NSRange(result.output.startIndex..<result.output.endIndex, in: result.output)),
           let range = Range(match.range(at: 1), in: result.output),
           let parsedTtl = Int(result.output[range]) {
            ttl = parsedTtl
        }

        var rtt = 0
        if let timeRegex = try? NSRegularExpression(pattern: "time=([0-9.,]+)\\s*ms", options: .caseInsensitive),
           let match = timeRegex.firstMatch(in: result.output, range: NSRange(result.output.startIndex..<result.output.endIndex, in: result.output)),
           let range = Range(match.range(at: 1), in: result.output),
           let parsedTime = Double(result.output[range].replacingOccurrences(of: ",", with: ".")) {
            rtt = max(0, Int(parsedTime.rounded()))
        }

        return ProbeReply(icmp: true, rttMs: rtt, ttl: ttl)
    }

    private static func runPingProcess(ip: String, waitMs: Int) async -> CommandResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Shell.run("/sbin/ping", ["-n", "-c", "1", "-W", String(waitMs), ip])
                continuation.resume(returning: result)
            }
        }
    }

    private static func localMachineName() -> String {
        if let local = SCDynamicStoreCopyLocalHostName(nil) as String?, !local.isEmpty {
            return local
        }
        let host = ProcessInfo.processInfo.hostName
        if let dot = host.firstIndex(of: ".") {
            return String(host[..<dot])
        }
        return host
    }

    private static func resolveName(ip: String) async -> String {
        let nbName = queryNetBIOSName(ip: ip, timeoutMs: 200)
        if !nbName.isEmpty {
            return nbName
        }
        if Task.isCancelled { return "" }
        return await reverseDNS(ip: ip, timeoutMs: 750)
    }

    /// NetBIOS NBSTAT (UDP 137) best-effort resolution, ported from `src/NetBios.cs`.
    private static func queryNetBIOSName(ip: String, timeoutMs: Int) -> String {
        guard let address = IPv4.parse(ip) else { return "" }

        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return "" }
        defer { Darwin.close(fd) }

        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        var request: [UInt8] = [0x82, 0x28, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x20]
        var rawName = [UInt8](repeating: 0, count: 16)
        rawName[0] = UInt8(ascii: "*")
        for byte in rawName {
            request.append(UInt8(ascii: "A") + ((byte >> 4) & 0x0F))
            request.append(UInt8(ascii: "A") + (byte & 0x0F))
        }
        request.append(0x00)
        request.append(contentsOf: [0x00, 0x21, 0x00, 0x01])

        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = UInt16(137).bigEndian
        dest.sin_addr = in_addr(s_addr: address.bigEndian)

        let sent = request.withUnsafeBytes { ptr in
            withUnsafePointer(to: &dest) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.sendto(fd, ptr.baseAddress, ptr.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent == request.count else { return "" }

        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let ready = Darwin.poll(&pfd, 1, Int32(max(50, timeoutMs)))
        guard ready > 0 else { return "" }

        var response = [UInt8](repeating: 0, count: 1024)
        let received = Darwin.recv(fd, &response, response.count, 0)
        guard received >= 12 else { return "" }

        return parseNetBIOSResponse(Array(response.prefix(received)))
    }

    static func parseNetBIOSResponse(_ response: [UInt8]) -> String {
        guard response.count >= 12 else { return "" }
        var offset = 12
        guard offset < response.count, response[offset] == 0x20 else { return "" }
        offset += 1 + 32 + 1
        guard offset + 10 <= response.count else { return "" }

        offset += 2 // type
        offset += 2 // class
        offset += 4 // TTL
        let length = (Int(response[offset]) << 8) | Int(response[offset + 1])
        offset += 2
        guard length > 0, offset < response.count, offset + length <= response.count else { return "" }

        let count = Int(response[offset])
        offset += 1
        var fallback = ""

        for _ in 0..<count {
            guard offset + 18 <= response.count else { break }
            let slice = response[offset..<(offset + 15)]
            let name = (String(bytes: slice, encoding: .ascii) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = response[offset + 15]
            let flags = (Int(response[offset + 16]) << 8) | Int(response[offset + 17])
            offset += 18

            guard !name.isEmpty else { continue }
            let isGroup = (flags & 0x8000) != 0
            if !isGroup && (suffix == 0x00 || suffix == 0x20) {
                return name
            }
            if !isGroup && fallback.isEmpty {
                fallback = name
            }
        }
        return fallback
    }

    private static func reverseDNS(ip: String, timeoutMs: Int) async -> String {
        guard let ipv4 = IPv4.parse(ip) else { return "" }

        let state = ReverseDNSState()
        DispatchQueue.global(qos: .utility).async {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_addr = in_addr(s_addr: ipv4.bigEndian)

            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let status = withUnsafePointer(to: &addr) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.getnameinfo(
                        sockPtr,
                        socklen_t(MemoryLayout<sockaddr_in>.size),
                        &hostBuffer,
                        socklen_t(hostBuffer.count),
                        nil,
                        0,
                        NI_NAMEREQD
                    )
                }
            }

            if status == 0 {
                let raw = String(cString: hostBuffer)
                if !raw.isEmpty, raw.caseInsensitiveCompare(ip) != .orderedSame {
                    let shortName: String
                    if let dot = raw.firstIndex(of: ".") {
                        shortName = String(raw[..<dot])
                    } else {
                        shortName = raw
                    }
                    state.complete(with: shortName)
                    return
                }
            }
            state.complete(with: "")
        }

        let slices = max(1, timeoutMs / 50)
        for _ in 0..<slices {
            if let value = state.valueIfReady() {
                return value
            }
            if Task.isCancelled {
                return ""
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return state.valueIfReady() ?? ""
    }
}

private final class ReverseDNSState: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false
    private var result = ""

    func complete(with value: String) {
        lock.lock()
        completed = true
        result = value
        lock.unlock()
    }

    func valueIfReady() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return completed ? result : nil
    }
}

private final class ThrottledArpCache: @unchecked Sendable {
    private let lock = NSLock()
    private let provider: NetworkScanner.ArpTableProvider
    private var cached: [UInt32: String] = [:]
    private var lastRefreshNs: UInt64 = 0
    private let minIntervalNs: UInt64 = 200_000_000

    init(provider: @escaping NetworkScanner.ArpTableProvider) {
        self.provider = provider
    }

    func snapshot() -> [UInt32: String] {
        let now = DispatchTime.now().uptimeNanoseconds
        lock.lock()
        let needsRefresh = lastRefreshNs == 0 || (now - lastRefreshNs) >= minIntervalNs
        if !needsRefresh {
            let copy = cached
            lock.unlock()
            return copy
        }
        lock.unlock()

        let fresh = provider()
        lock.lock()
        cached = fresh
        lastRefreshNs = DispatchTime.now().uptimeNanoseconds
        lock.unlock()
        return fresh
    }

    func refreshNow() -> [UInt32: String] {
        let fresh = provider()
        lock.lock()
        cached = fresh
        lastRefreshNs = DispatchTime.now().uptimeNanoseconds
        lock.unlock()
        return fresh
    }
}

private actor DiscoveredAddressSet {
    private var addresses = Set<UInt32>()

    func insert(_ address: UInt32) {
        addresses.insert(address)
    }

    func contains(_ address: UInt32) -> Bool {
        addresses.contains(address)
    }
}
