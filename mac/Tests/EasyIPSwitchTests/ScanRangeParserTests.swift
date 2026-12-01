import Foundation
import Testing
@testable import EasyIPSwitch

@Suite("Scan réseaux — Plages et moteur")
struct ScanRangeParserTests {
    @Test("CIDR /24 ignore réseau et broadcast")
    func cidrSkipsNetworkAndBroadcast() throws {
        let parsed = ScanRangeParser.parse("192.168.1.0/24")
        #expect(parsed.ok)
        #expect(parsed.error == .none)
        #expect(parsed.ranges.count == 1)
        #expect(parsed.ranges[0].start == 0xC0A8_0101)
        #expect(parsed.ranges[0].end == 0xC0A8_01FE)
        #expect(parsed.ranges[0].count == 254)

        let addresses = ScanRangeParser.expand(parsed.ranges)
        #expect(addresses.count == 254)
        #expect(addresses.first == 0xC0A8_0101)
        #expect(addresses.last == 0xC0A8_01FE)
    }

    @Test("CIDR /31 et /32 conservent leurs bornes")
    func slash31AndSlash32AreUsable() {
        let slash31 = ScanRangeParser.parse("192.168.1.10/31")
        #expect(slash31.ok)
        #expect(slash31.ranges.count == 1)
        #expect(slash31.ranges[0].count == 2)

        let slash32 = ScanRangeParser.parse("192.168.1.10/32")
        #expect(slash32.ok)
        #expect(slash32.ranges.count == 1)
        #expect(slash32.ranges[0].count == 1)
    }

    @Test("Intervalles explicites et adresse unique")
    func explicitRangeAndSingleAddress() {
        let shortRange = ScanRangeParser.parse("192.168.1.10-50")
        #expect(shortRange.ok)
        #expect(shortRange.ranges[0].start == 0xC0A8_010A)
        #expect(shortRange.ranges[0].end == 0xC0A8_0132)
        #expect(shortRange.ranges[0].count == 41)

        let fullRange = ScanRangeParser.parse("192.168.1.10-192.168.1.50")
        #expect(fullRange.ok)
        #expect(fullRange.ranges == shortRange.ranges)

        let single = ScanRangeParser.parse("192.168.1.42")
        #expect(single.ok)
        #expect(single.ranges[0].count == 1)
        #expect(single.ranges[0].start == 0xC0A8_012A)
    }

    @Test("Listes séparées par virgule ou point-virgule dédupliquées")
    func commaAndSemicolonListsDeduplicate() {
        let parsed = ScanRangeParser.parse("192.168.1.1, 192.168.1.1-3; 192.168.1.2")
        #expect(parsed.ok)
        let addresses = ScanRangeParser.expand(parsed.ranges)
        #expect(addresses == [0xC0A8_0101, 0xC0A8_0102, 0xC0A8_0103])
    }

    @Test("Entrées invalides rejetées avec erreur explicite")
    func invalidInputsAreRejected() {
        #expect(ScanRangeParser.parse("").error == .empty)
        #expect(ScanRangeParser.parse("   ").error == .empty)
        #expect(ScanRangeParser.parse("192.168.1.300").error == .invalidToken)
        #expect(ScanRangeParser.parse("192.168.1.0/33").error == .invalidPrefix)
        #expect(ScanRangeParser.parse("192.168.1.0/abc").error == .invalidPrefix)
        #expect(ScanRangeParser.parse("192.168.1.50-10").error == .startAfterEnd)
        #expect(ScanRangeParser.parse("0.0.0.0").error == .invalidToken)
        #expect(ScanRangeParser.parse("255.255.255.255").error == .invalidToken)
        #expect(ScanRangeParser.parse("192.168.1.0/24/1").error == .invalidToken)
    }

    @Test("Plages dépassant 65 536 adresses rejetées")
    func largeRangesAreRejected() {
        let tooLargeSingle = ScanRangeParser.parse("10.0.0.0/8")
        #expect(!tooLargeSingle.ok)
        #expect(tooLargeSingle.error == .rangeTooLarge)

        let tooLargeTotal = ScanRangeParser.parse("10.0.0.0/16, 10.1.0.0/16")
        #expect(!tooLargeTotal.ok)
        #expect(tooLargeTotal.error == .totalTooLarge)
    }

    @Test("Formatage CIDR et déduplication des sous-réseaux locaux")
    func cidrAndLocalSubnets() {
        #expect(NetworkScanner.toCIDR(ip: "192.168.1.42", mask: "255.255.255.0") == "192.168.1.0/24")
        #expect(NetworkScanner.toCIDR(ip: "10.1.2.3", mask: "255.255.240.0") == "10.1.0.0/20")
        #expect(NetworkScanner.toCIDR(ip: "169.254.1.2", mask: "255.255.0.0") == "")
        #expect(NetworkScanner.toCIDR(ip: "192.168.1.1", mask: "255.0.255.0") == "")

        let adapters = [
            AdapterInfo(
                id: "1", serviceName: "Ethernet", device: "en1", hardwareName: "Ethernet",
                kind: .ethernet, enabled: true, connected: true, dhcp: false,
                ip: "192.168.1.42", mask: "255.255.255.0", router: "192.168.1.1",
                mac: "aa-bb-cc-dd-ee-ff"
            ),
            AdapterInfo(
                id: "2", serviceName: "Wi-Fi", device: "en0", hardwareName: "Wi-Fi",
                kind: .wifi, enabled: true, connected: true, dhcp: true,
                ip: "192.168.1.43", mask: "255.255.255.0", router: "192.168.1.1",
                mac: "11:22:33:44:55:66"
            ),
            AdapterInfo(
                id: "3", serviceName: "Disabled", device: "en2", hardwareName: "USB",
                kind: .ethernet, enabled: false, connected: false, dhcp: false,
                ip: "10.0.0.2", mask: "255.255.255.0", router: ""
            )
        ]

        let subnets = NetworkScanner.localSubnets(from: adapters)
        #expect(subnets.count == 1)
        #expect(subnets[0].network == 0xC0A8_0100)
        #expect(subnets[0].prefix == 24)
        #expect(subnets[0].sourceIP == 0xC0A8_012A)
        #expect(subnets[0].mac == "AA:BB:CC:DD:EE:FF")
    }

    @Test("Heuristique OS par TTL et parsing ARP macOS")
    func ttlHeuristicsAndArpParsing() {
        #expect(NetworkScanner.systemFromTTL(128, icmp: true) == .windows)
        #expect(NetworkScanner.systemFromTTL(64, icmp: true) == .macOrLinux)
        #expect(NetworkScanner.systemFromTTL(255, icmp: true) == .networkDevice)
        #expect(NetworkScanner.systemFromTTL(64, icmp: false) == .unknown)

        #expect(IPv4.formatMAC("0:1a:2b:3:4:ff") == "00:1A:2B:03:04:FF")
        #expect(IPv4.formatMAC("00:00:00:00:00:00", rejectSpecial: true) == "")
        #expect(IPv4.formatMAC("(incomplete)", rejectSpecial: true) == "")

        let arpSample = """
        ? (192.168.1.1) at 0:1a:2b:3:4:ff on en0 ifscope [ethernet]
        ? (192.168.1.5) at (incomplete) on en0 ifscope [ethernet]
        ? (192.168.1.255) at ff:ff:ff:ff:ff:ff on en0 ifscope [ethernet]
        """
        let parsed = NetworkScanner.parseArpTable(arpSample)
        #expect(parsed.count == 1)
        #expect(parsed[0xC0A8_0101] == "00:1A:2B:03:04:FF")
    }

    @Test("Scan simulé fusionne ICMP et ARP et rapporte la progression")
    func simulatedScanMergesIcmpAndArp() async {
        let subnet = LocalSubnet(
            adapterName: "Wi-Fi", device: "en0", mac: "11:22:33:44:55:66",
            network: 0xC0A8_0100, mask: 0xFFFF_FF00, sourceIP: 0xC0A8_010A, prefix: 24
        )
        let request = ScanRequest(
            addresses: [0xC0A8_0101, 0xC0A8_0102, 0xC0A8_0103],
            subnets: [subnet],
            resolveNames: false,
            timeoutMs: 100,
            concurrency: 2
        )

        let collector = ScanCollector()
        await NetworkScanner.scan(
            request,
            prober: { address, _ in
                if address == 0xC0A8_0101 {
                    return ProbeReply(icmp: true, rttMs: 4, ttl: 64)
                }
                return ProbeReply(icmp: false, rttMs: -1, ttl: -1)
            },
            arpTableProvider: {
                [
                    0xC0A8_0101: "00:11:22:33:44:55",
                    0xC0A8_0102: "66:77:88:99:AA:BB"
                ]
            },
            nameResolver: { _ in "" },
            onHost: { host in
                collector.addHost(host)
            },
            onProgress: { done, total in
                collector.recordProgress(done: done, total: total)
            }
        )

        let hosts = collector.hosts
        #expect(hosts.count == 2)
        let router = hosts.first(where: { $0.ip == "192.168.1.1" })
        #expect(router?.icmp == true)
        #expect(router?.arp == true)
        #expect(router?.mac == "00:11:22:33:44:55")
        #expect(router?.system == .macOrLinux)

        let arpOnly = hosts.first(where: { $0.ip == "192.168.1.2" })
        #expect(arpOnly?.icmp == false)
        #expect(arpOnly?.arp == true)
        #expect(arpOnly?.mac == "66:77:88:99:AA:BB")
        #expect(collector.lastProgress == (3, 3))
    }
}

private final class ScanCollector: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var hosts: [ScanHost] = []
    private(set) var lastProgress: (Int, Int) = (0, 0)

    func addHost(_ host: ScanHost) {
        lock.lock()
        hosts.append(host)
        lock.unlock()
    }

    func recordProgress(done: Int, total: Int) {
        lock.lock()
        lastProgress = (done, total)
        lock.unlock()
    }
}
