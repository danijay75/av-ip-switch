import Darwin
import Foundation
import SystemConfiguration

enum HostSystem: Equatable, Sendable {
    case unknown
    case windows
    case macOrLinux
    case networkDevice
}

enum ScanPhase: Equatable, Sendable {
    case discovering
    case probingSubnets
    case scanning
}

struct ScanProgress: Equatable, Sendable {
    let phase: ScanPhase
    let done: Int
    let total: Int
    let found: Int
    let smartMode: Bool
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
    var sources: DiscoverySources

    init(
        address: UInt32,
        ip: String,
        name: String,
        mac: String,
        system: HostSystem,
        lastSeen: Date,
        rttMs: Int,
        ttl: Int,
        arp: Bool,
        icmp: Bool,
        sources: DiscoverySources = []
    ) {
        self.address = address
        self.ip = ip
        self.name = name
        self.mac = mac
        self.system = system
        self.lastSeen = lastSeen
        self.rttMs = rttMs
        self.ttl = ttl
        self.arp = arp
        self.icmp = icmp
        self.sources = sources
    }

    mutating func merge(from incoming: ScanHost) {
        if !incoming.name.isEmpty && name.isEmpty {
            name = incoming.name
        }
        if !incoming.mac.isEmpty && mac.isEmpty {
            mac = incoming.mac
        }
        if incoming.system != .unknown && system == .unknown {
            system = incoming.system
        }
        if incoming.rttMs >= 0 && (rttMs < 0 || incoming.icmp) {
            rttMs = incoming.rttMs
        }
        if incoming.ttl > 0 && (ttl <= 0 || incoming.icmp) {
            ttl = incoming.ttl
        }
        arp = arp || incoming.arp
        icmp = icmp || incoming.icmp
        sources.formUnion(incoming.sources)
        if incoming.arp {
            sources.insert(.arp)
        }
        if incoming.icmp {
            sources.insert(.icmp)
        }
        if incoming.lastSeen > lastSeen {
            lastSeen = incoming.lastSeen
        }
    }
}

struct ScanRequest: Sendable {
    var addresses: [UInt32]
    var ranges: [ScanRange]
    var subnets: [LocalSubnet]
    var resolveNames: Bool
    var timeoutMs: Int
    var concurrency: Int

    init(
        addresses: [UInt32] = [],
        ranges: [ScanRange] = [],
        subnets: [LocalSubnet] = [],
        resolveNames: Bool = true,
        timeoutMs: Int = 300,
        concurrency: Int = 64
    ) {
        self.addresses = addresses
        self.ranges = ranges
        self.subnets = subnets
        self.resolveNames = resolveNames
        self.timeoutMs = timeoutMs
        self.concurrency = concurrency
    }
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
    typealias DiscoveryProvider = @Sendable ([LocalSubnet], [ScanRange], Int, @escaping @Sendable (ScanHost) -> Void) async -> Void
    typealias RouteGatewayProvider = @Sendable (Set<String>?) -> (gateways: [UInt32], hasDefaultGateway: Bool)

    private static let smartExtraSlash24Limit = 16
    private static let arpLocalLimit = 1024
    /// Plafond de sockets ICMP simultanées pour rester sous `ulimit -n` macOS.
    private static let maxSocketConcurrency = 64

    static func localSubnets(from adapters: [AdapterInfo], includeApipa: Bool = false) -> [LocalSubnet] {
        var result: [LocalSubnet] = []
        var seen = Set<String>()

        for info in adapters {
            guard info.enabled, !info.ip.isEmpty, !info.mask.isEmpty else { continue }
            guard let ip = IPv4.parse(info.ip), let mask = IPv4.parse(info.mask) else { continue }
            guard !IPv4.isForbidden(ip), (includeApipa || !IPv4.isAPIPA(ip)), IPv4.isValidMask(mask) else { continue }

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

    static func readSystemArpTable(allowedDevices: Set<String>? = nil) -> [UInt32: String] {
        let entries = LocalDiscovery.readArpCache(allowedDevices: allowedDevices)
        var table: [UInt32: String] = [:]
        for host in entries where !host.mac.isEmpty {
            table[host.address] = host.mac
        }
        return table
    }

    // MARK: - Point d'entrée scan (surcharge legacy + hybride)

    static func scan(
        _ request: ScanRequest,
        prober: ProbeHandler? = nil,
        arpTableProvider: ArpTableProvider? = nil,
        nameResolver: NameResolver? = nil,
        onHost: @escaping @Sendable (ScanHost) -> Void,
        onProgress: @escaping @Sendable (Int, Int) -> Void
    ) async {
        await scan(
            request,
            prober: prober,
            arpTableProvider: arpTableProvider,
            nameResolver: nameResolver,
            discoveryProvider: nil,
            routeGatewayProvider: nil,
            onHost: onHost,
            onProgress: { progress in
                onProgress(progress.done, progress.total)
            }
        )
    }

    static func scan(
        _ request: ScanRequest,
        prober: ProbeHandler? = nil,
        arpTableProvider: ArpTableProvider? = nil,
        nameResolver: NameResolver? = nil,
        discoveryProvider: DiscoveryProvider? = nil,
        routeGatewayProvider: RouteGatewayProvider? = nil,
        onHost: @escaping @Sendable (ScanHost) -> Void,
        onProgress: @escaping @Sendable (ScanProgress) -> Void
    ) async {
        // Mode direct par liste explicite d'adresses (tests unitaires / appels legacy)
        if request.ranges.isEmpty {
            guard !request.addresses.isEmpty else { return }
            await runLegacyAddressScan(
                request,
                prober: prober,
                arpTableProvider: arpTableProvider,
                nameResolver: nameResolver,
                onHost: onHost,
                onProgress: onProgress
            )
            return
        }

        let mergedRanges = ScanRangeParser.merge(request.ranges)
        guard !mergedRanges.isEmpty else { return }

        let totalCount = ScanRangeParser.totalCount(mergedRanges)
        let smartMode = totalCount > ScanRangeParser.fullActiveThreshold
        let registry = HostRegistry()
        let allowedDevices = Set(request.subnets.map(\.device).filter { !$0.isEmpty })

        let activeProber: ProbeHandler = prober ?? { address, timeoutMs in
            await probeICMP(address: address, timeoutMs: timeoutMs)
        }
        let activeArpProvider: ArpTableProvider = arpTableProvider ?? {
            readSystemArpTable(allowedDevices: allowedDevices.isEmpty ? nil : allowedDevices)
        }
        let activeResolver: NameResolver = nameResolver ?? { ip in
            await resolveName(ip: ip)
        }
        let activeDiscovery: DiscoveryProvider = discoveryProvider ?? { subnets, ranges, durationMs, emit in
            await LocalDiscovery.discover(subnets: subnets, ranges: ranges, durationMs: durationMs, onHost: emit)
        }
        let activeRouteProvider: RouteGatewayProvider = routeGatewayProvider ?? { devices in
            LocalDiscovery.readRouteGateways(allowedDevices: devices)
        }

        let recordHost: @Sendable (ScanHost) -> Void = { incoming in
            let merged = registry.record(incoming)
            onHost(merged)
        }

        if !smartMode {
            await runFullActiveScan(
                mergedRanges: mergedRanges,
                totalCount: totalCount,
                request: request,
                registry: registry,
                prober: activeProber,
                arpTableProvider: activeArpProvider,
                nameResolver: activeResolver,
                discoveryProvider: activeDiscovery,
                recordHost: recordHost,
                onProgress: onProgress
            )
        } else {
            await runSmartHybridScan(
                mergedRanges: mergedRanges,
                request: request,
                registry: registry,
                allowedDevices: allowedDevices,
                prober: activeProber,
                arpTableProvider: activeArpProvider,
                nameResolver: activeResolver,
                discoveryProvider: activeDiscovery,
                routeGatewayProvider: activeRouteProvider,
                recordHost: recordHost,
                onProgress: onProgress
            )
        }
    }

    // MARK: - Modes de scan

    private static func runLegacyAddressScan(
        _ request: ScanRequest,
        prober: ProbeHandler?,
        arpTableProvider: ArpTableProvider?,
        nameResolver: NameResolver?,
        onHost: @escaping @Sendable (ScanHost) -> Void,
        onProgress: @escaping @Sendable (ScanProgress) -> Void
    ) async {
        let total = request.addresses.count
        let maxConc = max(1, min(min(request.concurrency, maxSocketConcurrency), total))
        let arpCache = ThrottledArpCache(provider: arpTableProvider ?? { readSystemArpTable() })
        let activeProber: ProbeHandler = prober ?? { address, timeoutMs in
            await probeICMP(address: address, timeoutMs: timeoutMs)
        }
        let activeResolver: NameResolver = nameResolver ?? { ip in
            await resolveName(ip: ip)
        }

        let collector = DiscoveredAddressSet()
        var done = 0
        var found = 0
        var nextIndex = 0

        await withTaskGroup(of: ScanHost?.self) { group in
            func enqueueNext() {
                guard !Task.isCancelled, nextIndex < total else { return }
                let address = request.addresses[nextIndex]
                nextIndex += 1
                group.addTask {
                    guard !Task.isCancelled else { return nil }
                    return await probeLegacyHost(
                        address: address,
                        request: request,
                        arpCache: arpCache,
                        prober: activeProber,
                        nameResolver: activeResolver
                    )
                }
            }

            for _ in 0..<maxConc {
                enqueueNext()
            }

            while let host = await group.next() {
                if let host {
                    await collector.insert(host.address)
                    found += 1
                    onHost(host)
                }
                done += 1
                onProgress(ScanProgress(phase: .scanning, done: done, total: total, found: found, smartMode: false))
                if !Task.isCancelled {
                    enqueueNext()
                }
            }
        }

        // Passe ARP finale pour les adresses locales résolues après la sonde ICMP/UDP
        guard !Task.isCancelled, !request.subnets.isEmpty else { return }
        let finalArp = arpCache.refreshNow()
        guard !finalArp.isEmpty else { return }

        for address in request.addresses {
            guard !Task.isCancelled else { break }
            guard let mac = finalArp[address],
                  let local = findSubnet(address: address, subnets: request.subnets) else {
                continue
            }
            if await collector.contains(address) { continue }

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
                icmp: false,
                sources: [.arp]
            )
            await collector.insert(address)
            onHost(host)
        }
    }

    private static func runFullActiveScan(
        mergedRanges: [ScanRange],
        totalCount: Int64,
        request: ScanRequest,
        registry: HostRegistry,
        prober: @escaping ProbeHandler,
        arpTableProvider: @escaping ArpTableProvider,
        nameResolver: @escaping NameResolver,
        discoveryProvider: @escaping DiscoveryProvider,
        recordHost: @escaping @Sendable (ScanHost) -> Void,
        onProgress: @escaping @Sendable (ScanProgress) -> Void
    ) async {
        let targets = buildFullActiveTargets(mergedRanges: mergedRanges, subnets: request.subnets, totalCount: totalCount)
        if targets.isEmpty {
            onProgress(ScanProgress(phase: .discovering, done: 0, total: 1, found: registry.count, smartMode: false))
            await discoveryProvider(request.subnets, mergedRanges, 1500, recordHost)
            onProgress(ScanProgress(phase: .scanning, done: 1, total: 1, found: registry.count, smartMode: false))
            return
        }

        let pingTimeout = targets.count > 4096 ? 150 : (targets.count > 1024 ? 200 : max(200, request.timeoutMs))
        let concurrency = min(maxSocketConcurrency, max(32, request.concurrency))

        // Lancer la découverte locale en parallèle du scan actif
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await discoveryProvider(request.subnets, mergedRanges, 1800, recordHost)
            }
            group.addTask {
                await executeActivePhase(
                    targets: targets,
                    request: request,
                    pingTimeoutMs: pingTimeout,
                    concurrency: concurrency,
                    smartMode: false,
                    registry: registry,
                    prober: prober,
                    arpTableProvider: arpTableProvider,
                    nameResolver: nameResolver,
                    recordHost: recordHost,
                    onProgress: onProgress
                )
            }
        }
    }

    private static func runSmartHybridScan(
        mergedRanges: [ScanRange],
        request: ScanRequest,
        registry: HostRegistry,
        allowedDevices: Set<String>,
        prober: @escaping ProbeHandler,
        arpTableProvider: @escaping ArpTableProvider,
        nameResolver: @escaping NameResolver,
        discoveryProvider: @escaping DiscoveryProvider,
        routeGatewayProvider: @escaping RouteGatewayProvider,
        recordHost: @escaping @Sendable (ScanHost) -> Void,
        onProgress: @escaping @Sendable (ScanProgress) -> Void
    ) async {
        // Phase 1 : Découverte locale multi-protocoles
        onProgress(ScanProgress(phase: .discovering, done: 0, total: 1, found: 0, smartMode: true))
        await discoveryProvider(request.subnets, mergedRanges, 2500, recordHost)
        guard !Task.isCancelled else { return }
        onProgress(ScanProgress(phase: .discovering, done: 1, total: 1, found: registry.count, smartMode: true))

        // Phase 2 : Sondes sentinelles (.1 et .254) sur les /24 privés pertinents si une passerelle existe
        let routeInfo = routeGatewayProvider(allowedDevices.isEmpty ? nil : allowedDevices)
        let sentinels = buildSentinelProbes(
            mergedRanges: mergedRanges,
            subnets: request.subnets,
            gateways: routeInfo.gateways,
            hasDefaultGateway: routeInfo.hasDefaultGateway
        )
        if !sentinels.isEmpty && !Task.isCancelled {
            let totalSentinels = sentinels.count
            var sentDone = 0
            onProgress(ScanProgress(phase: .probingSubnets, done: 0, total: totalSentinels, found: registry.count, smartMode: true))

            await runAsyncPingBatch(
                targets: sentinels,
                timeoutMs: 150,
                concurrency: maxSocketConcurrency,
                prober: prober
            ) { ip, reply in
                if reply.icmp {
                    recordHost(buildIcmpHost(address: ip, reply: reply, subnets: request.subnets))
                }
                sentDone += 1
                if sentDone == totalSentinels || (sentDone & 31) == 0 {
                    onProgress(ScanProgress(
                        phase: .probingSubnets,
                        done: sentDone,
                        total: totalSentinels,
                        found: registry.count,
                        smartMode: true
                    ))
                }
            }
        }

        guard !Task.isCancelled else { return }

        // Phase 3 : Scan actif ciblé sur les sous-réseaux locaux et les /24 actifs découverts
        let discoveredIPs = registry.addresses
        let activeTargets = buildSmartActiveTargets(
            mergedRanges: mergedRanges,
            subnets: request.subnets,
            discoveredAddresses: discoveredIPs
        )
        if activeTargets.isEmpty {
            onProgress(ScanProgress(phase: .scanning, done: 1, total: 1, found: registry.count, smartMode: true))
            return
        }

        let pingTimeout = activeTargets.count > 2048 ? 150 : 220
        await executeActivePhase(
            targets: activeTargets,
            request: request,
            pingTimeoutMs: pingTimeout,
            concurrency: maxSocketConcurrency,
            smartMode: true,
            registry: registry,
            prober: prober,
            arpTableProvider: arpTableProvider,
            nameResolver: nameResolver,
            recordHost: recordHost,
            onProgress: onProgress
        )
    }

    private static func executeActivePhase(
        targets: [UInt32],
        request: ScanRequest,
        pingTimeoutMs: Int,
        concurrency: Int,
        smartMode: Bool,
        registry: HostRegistry,
        prober: @escaping ProbeHandler,
        arpTableProvider: @escaping ArpTableProvider,
        nameResolver: @escaping NameResolver,
        recordHost: @escaping @Sendable (ScanHost) -> Void,
        onProgress: @escaping @Sendable (ScanProgress) -> Void
    ) async {
        let total = targets.count
        var done = 0
        onProgress(ScanProgress(phase: .scanning, done: 0, total: total, found: registry.count, smartMode: smartMode))

        let localTargets = targets.filter { findSubnet(address: $0, subnets: request.subnets) != nil }
        let allowArpSolicit = !localTargets.isEmpty && localTargets.count <= arpLocalLimit
        let localSet = allowArpSolicit ? Set(localTargets) : Set<UInt32>()

        let aliveCollector = SyncAddressSet()
        let maxConc = max(1, min(concurrency, maxSocketConcurrency))

        await runAsyncPingBatch(
            targets: targets,
            timeoutMs: pingTimeoutMs,
            concurrency: maxConc,
            prober: { ip, timeoutMs in
                let reply = await prober(ip, timeoutMs)
                if !reply.icmp && localSet.contains(ip) && !Task.isCancelled {
                    solicitArp(address: ip)
                }
                return reply
            }
        ) { ip, reply in
            if reply.icmp {
                recordHost(buildIcmpHost(address: ip, reply: reply, subnets: request.subnets))
                aliveCollector.insert(ip)
            }
            done += 1
            if done == total || (done & 15) == 0 {
                onProgress(ScanProgress(
                    phase: .scanning,
                    done: done,
                    total: total,
                    found: registry.count,
                    smartMode: smartMode
                ))
            }
        }

        guard !Task.isCancelled else { return }

        // Passe ARP globale unique en fin de batch pour enrichir les MAC et capter les hôtes ARP-only
        var arpTable: [UInt32: String] = [:]
        if !request.subnets.isEmpty {
            arpTable = arpTableProvider()
            let now = Date()
            let localName = localMachineName()
            for target in targets {
                guard let mac = arpTable[target],
                      let local = findSubnet(address: target, subnets: request.subnets) else {
                    continue
                }
                let isLocal = local.sourceIP == target
                let host = ScanHost(
                    address: target,
                    ip: IPv4.format(target),
                    name: isLocal ? localName : "",
                    mac: isLocal ? (local.mac.isEmpty ? mac : local.mac) : mac,
                    system: isLocal ? .macOrLinux : .unknown,
                    lastSeen: now,
                    rttMs: -1,
                    ttl: -1,
                    arp: true,
                    icmp: false,
                    sources: [.arp]
                )
                recordHost(host)
                aliveCollector.insert(target)
            }
        }

        // Enrichissement des noms NetBIOS / DNS inverse sur les hôtes vivants sans nom
        if request.resolveNames && !Task.isCancelled {
            var toResolve: [UInt32] = []
            var seenResolve = Set<UInt32>()

            for ip in registry.addressesNeedingName() {
                if seenResolve.insert(ip).inserted {
                    toResolve.append(ip)
                }
            }
            for ip in aliveCollector.all() {
                if let existing = registry.host(for: ip), !existing.name.isEmpty {
                    continue
                }
                if seenResolve.insert(ip).inserted {
                    toResolve.append(ip)
                }
            }

            if !toResolve.isEmpty {
                await enrichNames(
                    ips: toResolve,
                    subnets: request.subnets,
                    arpTable: arpTable,
                    nameResolver: nameResolver,
                    recordHost: recordHost
                )
            }
        }

        onProgress(ScanProgress(phase: .scanning, done: total, total: total, found: registry.count, smartMode: smartMode))
    }

    private static func enrichNames(
        ips: [UInt32],
        subnets: [LocalSubnet],
        arpTable: [UInt32: String],
        nameResolver: @escaping NameResolver,
        recordHost: @escaping @Sendable (ScanHost) -> Void
    ) async {
        let maxConc = min(32, ips.count)
        let localName = localMachineName()
        var nextIndex = 0

        await withTaskGroup(of: Void.self) { group in
            func enqueueNext() {
                guard !Task.isCancelled, nextIndex < ips.count else { return }
                let ip = ips[nextIndex]
                nextIndex += 1
                group.addTask {
                    guard !Task.isCancelled else { return }
                    let local = findSubnet(address: ip, subnets: subnets)
                    let isLocal = local?.sourceIP == ip
                    let name = isLocal ? localName : await nameResolver(IPv4.format(ip))
                    let mac = isLocal ? (local?.mac ?? "") : (arpTable[ip] ?? "")
                    let hasArp = !mac.isEmpty
                    if !name.isEmpty || hasArp {
                        recordHost(ScanHost(
                            address: ip,
                            ip: IPv4.format(ip),
                            name: name,
                            mac: mac,
                            system: isLocal ? .macOrLinux : .unknown,
                            lastSeen: Date(),
                            rttMs: -1,
                            ttl: -1,
                            arp: hasArp,
                            icmp: false,
                            sources: hasArp ? [.arp] : []
                        ))
                    }
                }
            }

            for _ in 0..<maxConc {
                enqueueNext()
            }
            while await group.next() != nil {
                if !Task.isCancelled {
                    enqueueNext()
                }
            }
        }
    }

    private static func runAsyncPingBatch(
        targets: [UInt32],
        timeoutMs: Int,
        concurrency: Int,
        prober: @escaping ProbeHandler,
        onResult: (UInt32, ProbeReply) -> Void
    ) async {
        guard !targets.isEmpty, !Task.isCancelled else { return }

        let total = targets.count
        let workerCount = max(1, min(min(concurrency, maxSocketConcurrency), total))
        var nextIndex = 0

        await withTaskGroup(of: (UInt32, ProbeReply).self) { group in
            func enqueueNext() {
                guard !Task.isCancelled, nextIndex < total else { return }
                let ip = targets[nextIndex]
                nextIndex += 1
                group.addTask {
                    guard !Task.isCancelled else {
                        return (ip, ProbeReply(icmp: false, rttMs: -1, ttl: -1))
                    }
                    let reply = await prober(ip, timeoutMs)
                    return (ip, reply)
                }
            }

            for _ in 0..<workerCount {
                enqueueNext()
            }

            while let (ip, reply) = await group.next() {
                if Task.isCancelled { break }
                onResult(ip, reply)
                enqueueNext()
            }
        }
    }

    // MARK: - Planificateurs de cibles (alignés sur src/NetworkScanner.cs)

    static func buildFullActiveTargets(
        mergedRanges: [ScanRange],
        subnets: [LocalSubnet],
        totalCount: Int64
    ) -> [UInt32] {
        var localFirst: [UInt32] = []
        var others: [UInt32] = []
        guard !mergedRanges.isEmpty else { return localFirst }

        let filterPublic = totalCount > ScanRangeParser.publicFilterThreshold
        var seen = Set<UInt32>()

        for range in mergedRanges {
            var value = range.start
            while true {
                if !ScanRangeParser.isMulticastOrReserved(value) && !isSubnetBoundary(value, subnets: subnets) {
                    let inLocal = findSubnet(address: value, subnets: subnets) != nil
                    if (!filterPublic || inLocal || ScanRangeParser.isPrivateOrLinkLocal(value))
                        && seen.insert(value).inserted {
                        if inLocal {
                            localFirst.append(value)
                        } else {
                            others.append(value)
                        }
                    }
                }
                if value == range.end {
                    break
                }
                value &+= 1
            }
        }

        localFirst.append(contentsOf: others)
        return localFirst
    }

    static func buildSentinelProbes(
        mergedRanges: [ScanRange],
        subnets: [LocalSubnet],
        gateways: [UInt32],
        hasDefaultGateway: Bool
    ) -> [UInt32] {
        var probes: [UInt32] = []
        guard !mergedRanges.isEmpty else { return probes }

        var seen = Set<UInt32>()
        for gw in gateways {
            if ScanRangeParser.contains(mergedRanges, address: gw),
               findSubnet(address: gw, subnets: subnets) == nil,
               seen.insert(gw).inserted {
                probes.append(gw)
            }
        }

        let hasLargeLocal = subnets.contains(where: { $0.prefix < 24 })
        guard hasDefaultGateway || hasLargeLocal else {
            return probes
        }

        // 192.168.0..255.{1, 254}
        for c in UInt32(0)...255 {
            let net = (UInt32(192) << 24) | (UInt32(168) << 16) | (c << 8)
            addSentinelPair(slash24Net: net, mergedRanges: mergedRanges, subnets: subnets, seen: &seen, probes: &probes)
        }
        // 10.0.0..31.{1, 254}
        for c in UInt32(0)...31 {
            let net = (UInt32(10) << 24) | (c << 8)
            addSentinelPair(slash24Net: net, mergedRanges: mergedRanges, subnets: subnets, seen: &seen, probes: &probes)
        }
        // 10.1..20.{0, 1}.{1, 254}
        for b in UInt32(1)...20 {
            addSentinelPair(slash24Net: (UInt32(10) << 24) | (b << 16), mergedRanges: mergedRanges, subnets: subnets, seen: &seen, probes: &probes)
            addSentinelPair(slash24Net: (UInt32(10) << 24) | (b << 16) | (1 << 8), mergedRanges: mergedRanges, subnets: subnets, seen: &seen, probes: &probes)
        }
        // 172.16..31.{0, 1}.{1, 254}
        for b in UInt32(16)...31 {
            addSentinelPair(slash24Net: (UInt32(172) << 24) | (b << 16), mergedRanges: mergedRanges, subnets: subnets, seen: &seen, probes: &probes)
            addSentinelPair(slash24Net: (UInt32(172) << 24) | (b << 16) | (1 << 8), mergedRanges: mergedRanges, subnets: subnets, seen: &seen, probes: &probes)
        }

        return probes
    }

    private static func addSentinelPair(
        slash24Net: UInt32,
        mergedRanges: [ScanRange],
        subnets: [LocalSubnet],
        seen: inout Set<UInt32>,
        probes: inout [UInt32]
    ) {
        let first = slash24Net | 1
        let last = slash24Net | 254
        if ScanRangeParser.contains(mergedRanges, address: first),
           findSubnet(address: first, subnets: subnets) == nil,
           seen.insert(first).inserted {
            probes.append(first)
        }
        if ScanRangeParser.contains(mergedRanges, address: last),
           findSubnet(address: last, subnets: subnets) == nil,
           seen.insert(last).inserted {
            probes.append(last)
        }
    }

    static func buildSmartActiveTargets(
        mergedRanges: [ScanRange],
        subnets: [LocalSubnet],
        discoveredAddresses: [UInt32]
    ) -> [UInt32] {
        var targets: [UInt32] = []
        guard !mergedRanges.isEmpty else { return targets }

        var seen = Set<UInt32>()

        // 1. Toutes les adresses déjà découvertes dans la plage demandée
        for ip in discoveredAddresses {
            if !ScanRangeParser.isMulticastOrReserved(ip),
               (ip >> 24) != 127,
               ScanRangeParser.contains(mergedRanges, address: ip),
               seen.insert(ip).inserted {
                targets.append(ip)
            }
        }

        // 2. Sous-réseaux locaux intersectant la plage
        for sub in subnets {
            if sub.prefix >= 20 {
                let start = sub.prefix >= 31 ? sub.network : (sub.network &+ 1)
                let end = sub.prefix >= 31 ? (sub.network | ~sub.mask) : ((sub.network | ~sub.mask) &- 1)
                addIntersectedRange(start: start, end: end, mergedRanges: mergedRanges, seen: &seen, targets: &targets)
            } else {
                let local24 = sub.sourceIP & 0xFFFF_FF00
                addIntersectedRange(start: local24 &+ 1, end: local24 &+ 254, mergedRanges: mergedRanges, seen: &seen, targets: &targets)
            }
        }

        // 3. /24 privés ou locaux contenant des hôtes découverts (plafonné à 16 /24)
        var expanded24 = Set<UInt32>()
        for ip in discoveredAddresses {
            if expanded24.count >= smartExtraSlash24Limit { break }
            if ScanRangeParser.isMulticastOrReserved(ip) || (ip >> 24) == 127 {
                continue
            }
            if !ScanRangeParser.isPrivateOrLinkLocal(ip) && findSubnet(address: ip, subnets: subnets) == nil {
                continue
            }

            let net24 = ip & 0xFFFF_FF00
            guard expanded24.insert(net24).inserted else { continue }
            addIntersectedRange(start: net24 &+ 1, end: net24 &+ 254, mergedRanges: mergedRanges, seen: &seen, targets: &targets)
        }

        return targets
    }

    private static func addIntersectedRange(
        start: UInt32,
        end: UInt32,
        mergedRanges: [ScanRange],
        seen: inout Set<UInt32>,
        targets: inout [UInt32]
    ) {
        guard start <= end else { return }
        for range in mergedRanges {
            let lo = max(start, range.start)
            let hi = min(end, range.end)
            if lo > hi { continue }
            var v = lo
            while true {
                if !ScanRangeParser.isMulticastOrReserved(v), seen.insert(v).inserted {
                    targets.append(v)
                }
                if v == hi { break }
                v &+= 1
            }
        }
    }

    private static func isSubnetBoundary(_ address: UInt32, subnets: [LocalSubnet]) -> Bool {
        for sub in subnets where sub.prefix <= 30 {
            let bcast = sub.network | ~sub.mask
            if address == sub.network || address == bcast {
                return true
            }
        }
        return false
    }

    private static func buildIcmpHost(address: UInt32, reply: ProbeReply, subnets: [LocalSubnet]) -> ScanHost {
        let local = findSubnet(address: address, subnets: subnets)
        let isLocal = local?.sourceIP == address
        return ScanHost(
            address: address,
            ip: IPv4.format(address),
            name: isLocal ? localMachineName() : "",
            mac: isLocal ? (local?.mac ?? "") : "",
            system: isLocal ? .macOrLinux : systemFromTTL(reply.ttl, icmp: true),
            lastSeen: Date(),
            rttMs: max(0, reply.rttMs),
            ttl: reply.ttl,
            arp: false,
            icmp: true,
            sources: [.icmp]
        )
    }

    private static func probeLegacyHost(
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
            let hasArp = arp || !localMac.isEmpty
            var sources: DiscoverySources = []
            if hasArp { sources.insert(.arp) }
            if reply.icmp { sources.insert(.icmp) }
            return ScanHost(
                address: address,
                ip: ip,
                name: localMachineName(),
                mac: localMac,
                system: .macOrLinux,
                lastSeen: Date(),
                rttMs: rttMs,
                ttl: ttl,
                arp: hasArp,
                icmp: reply.icmp,
                sources: sources
            )
        }

        var name = ""
        if request.resolveNames && !Task.isCancelled {
            name = await nameResolver(ip)
        }

        var sources: DiscoverySources = []
        if arp { sources.insert(.arp) }
        if reply.icmp { sources.insert(.icmp) }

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
            icmp: reply.icmp,
            sources: sources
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
            0x41, 0x56, 0x49, 0x50, 0x53, 0x57, 0x31, 0x35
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

    static func localMachineName() -> String {
        if let local = SCDynamicStoreCopyLocalHostName(nil) as String?, !local.isEmpty {
            return local
        }
        let host = ProcessInfo.processInfo.hostName
        if let dot = host.firstIndex(of: ".") {
            return String(host[..<dot])
        }
        return host
    }

    static func buildNetBIOSRequest() -> [UInt8] {
        var request: [UInt8] = [0x82, 0x28, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x20]
        var rawName = [UInt8](repeating: 0, count: 16)
        rawName[0] = UInt8(ascii: "*")
        for byte in rawName {
            request.append(UInt8(ascii: "A") + ((byte >> 4) & 0x0F))
            request.append(UInt8(ascii: "A") + (byte & 0x0F))
        }
        request.append(0x00)
        request.append(contentsOf: [0x00, 0x21, 0x00, 0x01])
        return request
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

        let request = buildNetBIOSRequest()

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

private final class HostRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var hosts: [UInt32: ScanHost] = [:]

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return hosts.count
    }

    var addresses: [UInt32] {
        lock.lock()
        defer { lock.unlock() }
        return Array(hosts.keys)
    }

    func host(for address: UInt32) -> ScanHost? {
        lock.lock()
        defer { lock.unlock() }
        return hosts[address]
    }

    func addressesNeedingName() -> [UInt32] {
        lock.lock()
        defer { lock.unlock() }
        return hosts.compactMap { $0.value.name.isEmpty ? $0.key : nil }
    }

    func record(_ incoming: ScanHost) -> ScanHost {
        lock.lock()
        defer { lock.unlock() }
        if var existing = hosts[incoming.address] {
            existing.merge(from: incoming)
            hosts[incoming.address] = existing
            return existing
        }
        var copy = incoming
        if copy.arp {
            copy.sources.insert(.arp)
        }
        if copy.icmp {
            copy.sources.insert(.icmp)
        }
        hosts[copy.address] = copy
        return copy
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

private final class SyncAddressSet: @unchecked Sendable {
    private let lock = NSLock()
    private var addresses = Set<UInt32>()

    func insert(_ address: UInt32) {
        lock.lock()
        addresses.insert(address)
        lock.unlock()
    }

    func all() -> [UInt32] {
        lock.lock()
        defer { lock.unlock() }
        return Array(addresses)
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
