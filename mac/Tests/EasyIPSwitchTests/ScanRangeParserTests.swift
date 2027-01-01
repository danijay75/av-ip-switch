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
        #expect(ScanRangeParser.parse("192.*.1").error == .invalidToken)
    }

    @Test("Préfixes courts, wildcards et plages larges")
    func prefixAndWideRangesParseCorrectly() {
        let p192 = ScanRangeParser.parse("192")
        #expect(p192.ok)
        #expect(p192.ranges[0].start == 0xC000_0000)
        #expect(p192.ranges[0].end == 0xC0FF_FFFF)
        #expect(p192.ranges[0].count == 16_777_216)

        let p192168 = ScanRangeParser.parse("192.168")
        #expect(p192168.ok)
        #expect(p192168.ranges[0].start == 0xC0A8_0000)
        #expect(p192168.ranges[0].end == 0xC0A8_FFFF)
        #expect(p192168.ranges[0].count == 65_536)

        let p1921681 = ScanRangeParser.parse("192.168.1")
        #expect(p1921681.ok)
        #expect(p1921681.ranges[0].start == 0xC0A8_0100)
        #expect(p1921681.ranges[0].end == 0xC0A8_01FF)
        #expect(p1921681.ranges[0].count == 256)

        let dot10 = ScanRangeParser.parse("10.")
        #expect(dot10.ok)
        #expect(dot10.ranges[0].start == 0x0A00_0000)
        #expect(dot10.ranges[0].end == 0x0AFF_FFFF)

        let w192 = ScanRangeParser.parse("192.*")
        #expect(w192.ok)
        #expect(w192.ranges[0].start == 0xC000_0000)
        #expect(w192.ranges[0].end == 0xC0FF_FFFF)

        let w192168 = ScanRangeParser.parse("192.168.*.*")
        #expect(w192168.ok)
        #expect(w192168.ranges[0].start == 0xC0A8_0000)
        #expect(w192168.ranges[0].end == 0xC0A8_FFFF)

        let all = ScanRangeParser.parse("0-255")
        #expect(all.ok)
        #expect(all.ranges[0].start == 0)
        #expect(all.ranges[0].end == 0xFFFF_FFFF)
        #expect(all.ranges[0].count == 4_294_967_296)

        let frenchAll = ScanRangeParser.parse("0 \u{00e0} 255")
        #expect(frenchAll.ok)
        #expect(frenchAll.ranges[0].start == 0)
        #expect(frenchAll.ranges[0].end == 0xFFFF_FFFF)

        let star = ScanRangeParser.parse("*")
        #expect(star.ok)
        #expect(star.ranges[0].start == 0)
        #expect(star.ranges[0].end == 0xFFFF_FFFF)

        let r10_192 = ScanRangeParser.parse("10-192")
        #expect(r10_192.ok)
        #expect(r10_192.ranges[0].start == 0x0A00_0000)
        #expect(r10_192.ranges[0].end == 0xC0FF_FFFF)

        let r172 = ScanRangeParser.parse("172.16-172.31")
        #expect(r172.ok)
        #expect(r172.ranges[0].start == 0xAC10_0000)
        #expect(r172.ranges[0].end == 0xAC1F_FFFF)

        let shortcut1 = ScanRangeParser.parse("192.168.0-10")
        #expect(shortcut1.ok)
        #expect(shortcut1.ranges[0].start == 0xC0A8_0000)
        #expect(shortcut1.ranges[0].end == 0xC0A8_0AFF)

        let explicit = ScanRangeParser.parse("192.168.0-192.168.10")
        #expect(explicit.ok)
        #expect(explicit.ranges[0].start == 0xC0A8_0000)
        #expect(explicit.ranges[0].end == 0xC0A8_0AFF)

        let shortcut2 = ScanRangeParser.parse("192.168-170")
        #expect(shortcut2.ok)
        #expect(shortcut2.ranges[0].start == 0xC0A8_0000)
        #expect(shortcut2.ranges[0].end == 0xC0AA_FFFF)
    }

    @Test("CIDR partiels et larges acceptés sans blocage")
    func partialAndWideCidrParseCorrectly() {
        let slash8 = ScanRangeParser.parse("10.0.0.0/8")
        #expect(slash8.ok)
        #expect(slash8.ranges[0].start == 0x0A00_0001)
        #expect(slash8.ranges[0].end == 0x0AFF_FFFE)

        let p192Slash8 = ScanRangeParser.parse("192/8")
        #expect(p192Slash8.ok)
        #expect(p192Slash8.ranges[0].start == 0xC000_0001)
        #expect(p192Slash8.ranges[0].end == 0xC0FF_FFFE)

        let p192168Slash16 = ScanRangeParser.parse("192.168/16")
        #expect(p192168Slash16.ok)
        #expect(p192168Slash16.ranges[0].start == 0xC0A8_0001)
        #expect(p192168Slash16.ranges[0].end == 0xC0A8_FFFE)

        let all = ScanRangeParser.parse("0.0.0.0/0")
        #expect(all.ok)
        #expect(all.ranges[0].start == 0)
        #expect(all.ranges[0].end == 0xFFFF_FFFF)
    }

    @Test("Fusion 64 bits et expand plafonné sur l'espace IPv4 complet")
    func mergeAndTotalCountHandleFullIpv4Space() {
        let parsed = ScanRangeParser.parse("0-127, 128-255")
        #expect(parsed.ok)

        let merged = ScanRangeParser.merge(parsed.ranges)
        #expect(merged.count == 1)
        #expect(merged[0].start == 0)
        #expect(merged[0].end == 0xFFFF_FFFF)
        #expect(ScanRangeParser.totalCount(parsed.ranges) == 4_294_967_296)
        #expect(ScanRangeParser.isSmartMode(parsed.ranges))
        #expect(ScanRangeParser.contains(merged, address: 0xC0A8_012A))
        #expect(!ScanRangeParser.contains(merged, address: 0))
        #expect(!ScanRangeParser.contains(merged, address: 0xFFFF_FFFF))

        let expanded = ScanRangeParser.expand(merged)
        #expect(expanded.count == 65_536)
    }

    @Test("Formatage de plage par défaut (y compris APIPA) et classification privée")
    func defaultRangeFormattingAndPrivateClassification() {
        #expect(ScanRangeParser.formatDefaultRange(ip: "192.168.1.42", mask: "255.255.255.0", includeApipa: true) == "192.168.1")
        #expect(ScanRangeParser.formatDefaultRange(ip: "169.254.10.5", mask: "255.255.0.0", includeApipa: true) == "169.254")
        #expect(ScanRangeParser.formatDefaultRange(ip: "169.254.10.5", mask: "255.255.0.0", includeApipa: false) == "")
        #expect(ScanRangeParser.formatDefaultRange(ip: "10.2.3.4", mask: "255.0.0.0", includeApipa: true) == "10")
        #expect(ScanRangeParser.formatDefaultRange(ip: "10.1.2.3", mask: "255.255.240.0", includeApipa: true) == "10.1.0.0/20")

        #expect(ScanRangeParser.isPrivateOrLinkLocal(0xC0A8_0101))
        #expect(ScanRangeParser.isPrivateOrLinkLocal(0x0A00_0001))
        #expect(ScanRangeParser.isPrivateOrLinkLocal(0xAC10_0001))
        #expect(ScanRangeParser.isPrivateOrLinkLocal(0xA9FE_0101))
        #expect(!ScanRangeParser.isPrivateOrLinkLocal(0x0808_0808))
    }

    @Test("Formatage CIDR et déduplication des sous-réseaux locaux (avec option APIPA)")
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
                id: "3", serviceName: "USB", device: "en3", hardwareName: "USB",
                kind: .ethernet, enabled: true, connected: true, dhcp: true,
                ip: "169.254.10.2", mask: "255.255.0.0", router: ""
            ),
            AdapterInfo(
                id: "4", serviceName: "Disabled", device: "en2", hardwareName: "USB",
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

        let withApipa = NetworkScanner.localSubnets(from: adapters, includeApipa: true)
        #expect(withApipa.count == 2)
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
        ? (10.0.0.9) at aa:bb:cc:dd:ee:01 on en1 ifscope [ethernet]
        """
        let parsed = NetworkScanner.parseArpTable(arpSample)
        #expect(parsed.count == 2)
        #expect(parsed[0xC0A8_0101] == "00:1A:2B:03:04:FF")

        let filtered = LocalDiscovery.parseArpEntries(arpSample, allowedDevices: ["en0"])
        #expect(filtered.count == 1)
        #expect(filtered[0].ip == "192.168.1.1")
        #expect(filtered[0].sources.contains(.arpCache))
    }

    @Test("Parsers LocalDiscovery (ArtPollReply, mDNS, SSDP, routes, passif)")
    func localDiscoveryParsersWork() {
        // ArtPollReply synthétique (207 octets)
        var art = [UInt8](repeating: 0, count: 207)
        let artMagic = Array("Art-Net\0".utf8)
        art.replaceSubrange(0..<artMagic.count, with: artMagic)
        art[8] = 0x00
        art[9] = 0x21 // 0x2100 LE
        art[10] = 2; art[11] = 0; art[12] = 0; art[13] = 10
        let consoleName = Array("ConsoleDMX".utf8)
        art.replaceSubrange(26..<(26 + consoleName.count), with: consoleName)
        art[201] = 0xAA; art[202] = 0xBB; art[203] = 0xCC
        art[204] = 0x11; art[205] = 0x22; art[206] = 0x33

        let artParsed = LocalDiscovery.parseArtPollReply(art)
        #expect(artParsed?.ip == 0x0200_000A)
        #expect(artParsed?.name == "ConsoleDMX")
        #expect(artParsed?.mac == "AA:BB:CC:11:22:33")

        // Réponse mDNS synthétique (A record pour Printer-1.local)
        var mdns: [UInt8] = [0x00, 0x00, 0x84, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00]
        let l1 = Array("Printer-1".utf8)
        mdns.append(UInt8(l1.count)); mdns.append(contentsOf: l1)
        let l2 = Array("local".utf8)
        mdns.append(UInt8(l2.count)); mdns.append(contentsOf: l2)
        mdns.append(0x00)
        mdns.append(contentsOf: [0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x78, 0x00, 0x04, 192, 168, 1, 80])

        let mdnsParsed = LocalDiscovery.parseMdnsResponse(mdns)
        #expect(mdnsParsed?.hostName == "Printer-1")

        // Réponse SSDP
        let ssdpSys = LocalDiscovery.parseSsdpResponse("HTTP/1.1 200 OK\r\nSERVER: Linux/5.4 UPnP/1.0 Synology/DSM\r\n")
        #expect(ssdpSys == .macOrLinux)

        // Parsing netstat -rn -f inet
        let routeSample = """
        Routing tables

        Internet:
        Destination        Gateway            Flags               Netif Expire
        default            192.168.1.1        UGScg                 en0
        192.168.1          link#14            UCS                   en0
        default            10.0.0.1           UGScIg                en1
        """
        let routes = LocalDiscovery.parseRouteGateways(routeSample, allowedDevices: ["en0"])
        #expect(routes.hasDefaultGateway)
        #expect(routes.gateways == [0xC0A8_0101])

        // Paquet IPv4 passif : 2.0.0.10 -> 255.255.255.255 accepté, 142.250.1.1 -> 192.168.1.42 rejeté
        let local = LocalSubnet(
            adapterName: "Wi-Fi", device: "en0", mac: "11:22:33:44:55:66",
            network: 0xC0A8_0100, mask: 0xFFFF_FF00, sourceIP: 0xC0A8_012A, prefix: 24
        )
        var pktBroadcast = [UInt8](repeating: 0, count: 20)
        pktBroadcast[0] = 0x45
        pktBroadcast[12] = 2; pktBroadcast[13] = 0; pktBroadcast[14] = 0; pktBroadcast[15] = 10
        pktBroadcast[16] = 255; pktBroadcast[17] = 255; pktBroadcast[18] = 255; pktBroadcast[19] = 255
        #expect(LocalDiscovery.tryExtractLocalPassiveSource(packet: pktBroadcast, subnets: [local]) == 0x0200_000A)

        var pktInternet = [UInt8](repeating: 0, count: 20)
        pktInternet[0] = 0x45
        pktInternet[12] = 142; pktInternet[13] = 250; pktInternet[14] = 1; pktInternet[15] = 1
        pktInternet[16] = 192; pktInternet[17] = 168; pktInternet[18] = 1; pktInternet[19] = 42
        #expect(LocalDiscovery.tryExtractLocalPassiveSource(packet: pktInternet, subnets: [local]) == nil)
    }

    @Test("Planificateurs : aucun scan actif de l'espace public Internet")
    func targetPlannersNeverScanInternetPublicSpace() {
        let local = LocalSubnet(
            adapterName: "Wi-Fi", device: "en0", mac: "11:22:33:44:55:66",
            network: 0xC0A8_0100, mask: 0xFFFF_FF00, sourceIP: 0xC0A8_012A, prefix: 24
        )
        let parsed0to255 = ScanRangeParser.parse("0-255")
        #expect(parsed0to255.ok)

        let sentinels = NetworkScanner.buildSentinelProbes(
            mergedRanges: parsed0to255.ranges,
            subnets: [local],
            gateways: [],
            hasDefaultGateway: true
        )
        #expect(!sentinels.isEmpty)
        for ip in sentinels {
            #expect(ScanRangeParser.isPrivateOrLinkLocal(ip))
        }

        let discovered: [UInt32] = [0x0200_000A, 0xC0A8_3201, 0x0808_0808]
        let smartTargets = NetworkScanner.buildSmartActiveTargets(
            mergedRanges: parsed0to255.ranges,
            subnets: [local],
            discoveredAddresses: discovered
        )
        #expect(smartTargets.contains(0x0200_000A))
        #expect(smartTargets.contains(0xC0A8_0101))
        #expect(smartTargets.contains(0xC0A8_320A))
        #expect(!smartTargets.contains(0x0808_0809))

        let publicSlash16 = ScanRangeParser.parse("8.8/16")
        #expect(publicSlash16.ok)
        let fullFiltered = NetworkScanner.buildFullActiveTargets(
            mergedRanges: publicSlash16.ranges,
            subnets: [local],
            totalCount: ScanRangeParser.totalCount(publicSlash16.ranges)
        )
        #expect(fullFiltered.isEmpty)
    }

    @Test("ScanHost.merge préserve les champs connus et cumule les sources")
    func scanHostMergePreservesKnownFields() {
        var a = ScanHost(
            address: 0xC0A8_0110, ip: "192.168.1.16", name: "",
            mac: "AA:BB:CC:DD:EE:FF", system: .unknown, lastSeen: Date(timeIntervalSince1970: 100),
            rttMs: -1, ttl: -1, arp: true, icmp: false, sources: [.arpCache]
        )
        let b = ScanHost(
            address: 0xC0A8_0110, ip: "192.168.1.16", name: "NAS-SALON",
            mac: "", system: .macOrLinux, lastSeen: Date(timeIntervalSince1970: 200),
            rttMs: 2, ttl: 64, arp: false, icmp: true, sources: [.mdns, .icmp]
        )

        a.merge(from: b)
        #expect(a.mac == "AA:BB:CC:DD:EE:FF")
        #expect(a.name == "NAS-SALON")
        #expect(a.system == .macOrLinux)
        #expect(a.arp)
        #expect(a.icmp)
        #expect(a.rttMs == 2)
        #expect(a.ttl == 64)
        #expect(a.sources.contains(.arpCache))
        #expect(a.sources.contains(.mdns))
        #expect(a.sources.contains(.icmp))

        let label = ScanView.sourceLabel(a, language: .french)
        #expect(label.contains("ARP"))
        #expect(label.contains("ICMP"))
        #expect(label.contains("Cache ARP"))
        #expect(label.contains("mDNS"))
    }

    @Test("Suggestions démarrant par 192.168.0 et aperçu en direct")
    func scanViewSuggestionsAndLivePreview() {
        let suggestions = ScanView.buildSuggestions(selectedRanges: ["192.168.1"])
        #expect(suggestions.count >= 5)
        #expect(suggestions[0] == "192.168.0")
        #expect(suggestions[1] == "192.168.1")
        #expect(suggestions.contains("0-255"))

        let deduped = ScanView.buildSuggestions(selectedRanges: ["192.168.0"])
        #expect(deduped.filter { $0 == "192.168.0" }.count == 1)

        let preview192 = ScanView.rangePreviewText(for: "192", language: .french)
        #expect(preview192.contains("192.0.0.0"))
        #expect(preview192.contains("192.255.255.255"))
        #expect(preview192.contains("Scan intelligent"))

        let preview24 = ScanView.rangePreviewText(for: "192.168.1", language: .french)
        #expect(preview24.contains("Scan complet"))

        let previewEmpty = ScanView.rangePreviewText(for: "", language: .english)
        #expect(previewEmpty.contains("prefix"))

        let previewInvalid = ScanView.rangePreviewText(for: "192.*.1", language: .french)
        #expect(previewInvalid.contains("192.*.1"))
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

    @Test("Scan hybride intelligent fusionne découverte locale, sentinelles et résolution de nom")
    func simulatedSmartHybridScan() async {
        let subnet = LocalSubnet(
            adapterName: "Wi-Fi", device: "en0", mac: "11:22:33:44:55:66",
            network: 0xC0A8_0100, mask: 0xFFFF_FF00, sourceIP: 0xC0A8_010A, prefix: 24
        )
        let parsed = ScanRangeParser.parse("192")
        #expect(parsed.ok)

        let request = ScanRequest(
            addresses: [],
            ranges: parsed.ranges,
            subnets: [subnet],
            resolveNames: true,
            timeoutMs: 100,
            concurrency: 16
        )

        let collector = ScanCollector()
        await NetworkScanner.scan(
            request,
            prober: { address, _ in
                if address == 0xC0A8_3201 {
                    return ProbeReply(icmp: true, rttMs: 5, ttl: 255)
                }
                if address == 0xC0A8_320A {
                    return ProbeReply(icmp: true, rttMs: 3, ttl: 128)
                }
                return ProbeReply(icmp: false, rttMs: -1, ttl: -1)
            },
            arpTableProvider: {
                [0xC0A8_0101: "00:11:22:33:44:55"]
            },
            nameResolver: { ip in
                ip == "192.168.50.10" ? "PC-BUREAU" : ""
            },
            discoveryProvider: { _, ranges, _, emit in
                if ScanRangeParser.contains(ranges, address: 0xC0A8_0101) {
                    emit(ScanHost(
                        address: 0xC0A8_0101, ip: "192.168.1.1", name: "Box",
                        mac: "", system: .networkDevice, lastSeen: Date(),
                        rttMs: -1, ttl: -1, arp: false, icmp: false, sources: [.ssdp]
                    ))
                }
            },
            routeGatewayProvider: { _ in ([0xC0A8_0101], true) },
            onHost: { host in
                collector.upsertHost(host)
            },
            onProgress: { progress in
                collector.recordPhase(progress.phase)
            }
        )

        #expect(collector.phases.contains(.discovering))
        #expect(collector.phases.contains(.probingSubnets))
        #expect(collector.phases.contains(.scanning))

        let box = collector.hosts.first(where: { $0.ip == "192.168.1.1" })
        #expect(box?.name == "Box")
        #expect(box?.mac == "00:11:22:33:44:55")
        #expect(box?.sources.contains(.ssdp) == true)
        #expect(box?.sources.contains(.arp) == true)

        let pc = collector.hosts.first(where: { $0.ip == "192.168.50.10" })
        #expect(pc?.name == "PC-BUREAU")
        #expect(pc?.system == .windows)
    }
}

private final class ScanCollector: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var hosts: [ScanHost] = []
    private(set) var lastProgress: (Int, Int) = (0, 0)
    private(set) var phases: [ScanPhase] = []

    func addHost(_ host: ScanHost) {
        lock.lock()
        hosts.append(host)
        lock.unlock()
    }

    func upsertHost(_ host: ScanHost) {
        lock.lock()
        if let idx = hosts.firstIndex(where: { $0.ip == host.ip }) {
            hosts[idx].merge(from: host)
        } else {
            hosts.append(host)
        }
        lock.unlock()
    }

    func recordProgress(done: Int, total: Int) {
        lock.lock()
        lastProgress = (done, total)
        lock.unlock()
    }

    func recordPhase(_ phase: ScanPhase) {
        lock.lock()
        if !phases.contains(phase) {
            phases.append(phase)
        }
        lock.unlock()
    }
}
