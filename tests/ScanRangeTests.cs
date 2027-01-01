using System;
using System.Collections.Generic;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace EasyIpSwitch
{
    internal static class ScanRangeTests
    {
        private static int _assertions;

        public static int Run()
        {
            CidrSkipsNetworkAndBroadcast();
            Slash31AndSlash32AreUsable();
            ExplicitRangeAndSingleAddress();
            CommaListDeduplicates();
            InvalidInputsAreRejected();
            PrefixAndWideRangesParseCorrectly();
            PartialAndWideCidrParseCorrectly();
            MergeAndTotalCountHandleFullIpv4Space();
            DefaultRangeFormattingAndPrivateClassification();
            CidrFormatting();
            LocalSubnetsAreDeduplicated();
            ArpAddressUsesNetworkByteOrder();
            LocalDiscoveryParsersWork();
            TargetPlannersNeverScanInternetPublicSpace();
            ScanHostMergePreservesKnownFields();
            ScanViewLivePreviewAndSuggestions();
            LoopbackScanCompletes();
            return _assertions;
        }

        private static void CidrSkipsNetworkAndBroadcast()
        {
            List<ScanRange> ranges;
            ScanRangeParseError error;
            string token;
            Assert(ScanRangeParser.TryParse("192.168.1.0/24", out ranges, out error, out token),
                "A /24 range must parse.");
            Assert(ranges.Count == 1 && ranges[0].Start == 0xC0A80101u && ranges[0].End == 0xC0A801FEu,
                "A /24 range must cover .1 to .254.");
            Assert(ranges[0].Count == 254, "A /24 range must contain 254 usable addresses.");

            List<uint> addresses = ScanRangeParser.Expand(ranges);
            Assert(addresses.Count == 254, "Expanding a /24 range must produce 254 addresses.");
            Assert(addresses[0] == 0xC0A80101u && addresses[addresses.Count - 1] == 0xC0A801FEu,
                "Expanded addresses must keep the usable bounds.");
        }

        private static void Slash31AndSlash32AreUsable()
        {
            List<ScanRange> ranges;
            ScanRangeParseError error;
            string token;
            Assert(ScanRangeParser.TryParse("192.168.1.10/31", out ranges, out error, out token)
                && ranges[0].Count == 2, "A /31 range must keep both addresses.");
            Assert(ScanRangeParser.TryParse("192.168.1.10/32", out ranges, out error, out token)
                && ranges[0].Count == 1, "A /32 range must keep its single address.");
        }

        private static void ExplicitRangeAndSingleAddress()
        {
            List<ScanRange> ranges;
            ScanRangeParseError error;
            string token;
            Assert(ScanRangeParser.TryParse("192.168.1.10-50", out ranges, out error, out token),
                "An explicit range must parse.");
            Assert(ranges[0].Start == 0xC0A8010Au && ranges[0].End == 0xC0A80132u && ranges[0].Count == 41,
                "An explicit range must cover both bounds.");
            Assert(ScanRangeParser.TryParse("192.168.1.42", out ranges, out error, out token)
                && ranges[0].Count == 1, "A single address must parse.");
        }

        private static void CommaListDeduplicates()
        {
            List<ScanRange> ranges;
            ScanRangeParseError error;
            string token;
            Assert(ScanRangeParser.TryParse("192.168.1.1, 192.168.1.1-3", out ranges, out error, out token),
                "A comma list must parse.");
            List<uint> addresses = ScanRangeParser.Expand(ranges);
            Assert(addresses.Count == 3, "Overlapping entries must be deduplicated.");
        }

        private static void InvalidInputsAreRejected()
        {
            List<ScanRange> ranges;
            ScanRangeParseError error;
            string token;

            Assert(!ScanRangeParser.TryParse("", out ranges, out error, out token)
                && error == ScanRangeParseError.Empty, "An empty range must be rejected.");
            Assert(!ScanRangeParser.TryParse("192.168.1.300", out ranges, out error, out token)
                && error == ScanRangeParseError.InvalidToken, "An invalid address must be rejected.");
            Assert(!ScanRangeParser.TryParse("192.168.1.0/33", out ranges, out error, out token)
                && error == ScanRangeParseError.InvalidPrefix, "A prefix above 32 must be rejected.");
            Assert(!ScanRangeParser.TryParse("192.168.1.50-10", out ranges, out error, out token)
                && error == ScanRangeParseError.StartAfterEnd, "A reversed range must be rejected.");
            Assert(!ScanRangeParser.TryParse("0.0.0.0", out ranges, out error, out token)
                && error == ScanRangeParseError.InvalidToken, "0.0.0.0 must be rejected.");
            Assert(!ScanRangeParser.TryParse("255.255.255.255", out ranges, out error, out token)
                && error == ScanRangeParseError.InvalidToken, "255.255.255.255 must be rejected.");
            Assert(!ScanRangeParser.TryParse("192.*.1", out ranges, out error, out token)
                && error == ScanRangeParseError.InvalidToken, "Wildcard in the middle must be rejected.");
        }

        private static void PrefixAndWideRangesParseCorrectly()
        {
            List<ScanRange> ranges;
            ScanRangeParseError error;
            string token;

            Assert(ScanRangeParser.TryParse("192", out ranges, out error, out token)
                && ranges[0].Start == 0xC0000000u && ranges[0].End == 0xC0FFFFFFu
                && ranges[0].Count == 16777216L,
                "Prefix '192' must cover 192.0.0.0 to 192.255.255.255.");

            Assert(ScanRangeParser.TryParse("192.168", out ranges, out error, out token)
                && ranges[0].Start == 0xC0A80000u && ranges[0].End == 0xC0A8FFFFu
                && ranges[0].Count == 65536L,
                "Prefix '192.168' must cover 192.168.0.0 to 192.168.255.255.");

            Assert(ScanRangeParser.TryParse("192.168.1", out ranges, out error, out token)
                && ranges[0].Start == 0xC0A80100u && ranges[0].End == 0xC0A801FFu
                && ranges[0].Count == 256L,
                "Prefix '192.168.1' must cover 192.168.1.0 to 192.168.1.255.");

            Assert(ScanRangeParser.TryParse("10.", out ranges, out error, out token)
                && ranges[0].Start == 0x0A000000u && ranges[0].End == 0x0AFFFFFFu,
                "Trailing dot prefix '10.' must parse.");

            Assert(ScanRangeParser.TryParse("192.*", out ranges, out error, out token)
                && ranges[0].Start == 0xC0000000u && ranges[0].End == 0xC0FFFFFFu,
                "Wildcard prefix '192.*' must parse.");

            Assert(ScanRangeParser.TryParse("192.168.*.*", out ranges, out error, out token)
                && ranges[0].Start == 0xC0A80000u && ranges[0].End == 0xC0A8FFFFu,
                "Wildcard prefix '192.168.*.*' must parse.");

            Assert(ScanRangeParser.TryParse("0-255", out ranges, out error, out token)
                && ranges[0].Start == 0u && ranges[0].End == 0xFFFFFFFFu
                && ranges[0].Count == 4294967296L,
                "Range '0-255' must cover the entire IPv4 space.");

            Assert(ScanRangeParser.TryParse("0 \u00e0 255", out ranges, out error, out token)
                && ranges[0].Start == 0u && ranges[0].End == 0xFFFFFFFFu,
                "French range '0 à 255' must parse.");

            Assert(ScanRangeParser.TryParse("*", out ranges, out error, out token)
                && ranges[0].Start == 0u && ranges[0].End == 0xFFFFFFFFu,
                "Wildcard '*' must cover 0.0.0.0 to 255.255.255.255.");

            Assert(ScanRangeParser.TryParse("10-192", out ranges, out error, out token)
                && ranges[0].Start == 0x0A000000u && ranges[0].End == 0xC0FFFFFFu,
                "Range '10-192' must span 10.0.0.0 to 192.255.255.255.");

            Assert(ScanRangeParser.TryParse("172.16-172.31", out ranges, out error, out token)
                && ranges[0].Start == 0xAC100000u && ranges[0].End == 0xAC1FFFFFu,
                "Range '172.16-172.31' must cover 172.16.0.0 to 172.31.255.255.");

            Assert(ScanRangeParser.TryParse("192.168.0-10", out ranges, out error, out token)
                && ranges[0].Start == 0xC0A80000u && ranges[0].End == 0xC0A80AFFu,
                "Shortcut '192.168.0-10' must cover 192.168.0.0 to 192.168.10.255.");

            Assert(ScanRangeParser.TryParse("192.168.0-192.168.10", out ranges, out error, out token)
                && ranges[0].Start == 0xC0A80000u && ranges[0].End == 0xC0A80AFFu,
                "Explicit prefix range '192.168.0-192.168.10' must cover 192.168.0.0 to 192.168.10.255.");

            Assert(ScanRangeParser.TryParse("192.168-170", out ranges, out error, out token)
                && ranges[0].Start == 0xC0A80000u && ranges[0].End == 0xC0AAFFFFu,
                "Shortcut '192.168-170' must cover 192.168.0.0 to 192.170.255.255.");
        }

        private static void PartialAndWideCidrParseCorrectly()
        {
            List<ScanRange> ranges;
            ScanRangeParseError error;
            string token;

            Assert(ScanRangeParser.TryParse("10.0.0.0/8", out ranges, out error, out token)
                && ranges[0].Start == 0x0A000001u && ranges[0].End == 0x0AFFFFFEu,
                "10.0.0.0/8 must now be accepted without rejection.");
            Assert(ScanRangeParser.TryParse("192/8", out ranges, out error, out token)
                && ranges[0].Start == 0xC0000001u && ranges[0].End == 0xC0FFFFFEu,
                "Partial CIDR '192/8' must parse.");
            Assert(ScanRangeParser.TryParse("192.168/16", out ranges, out error, out token)
                && ranges[0].Start == 0xC0A80001u && ranges[0].End == 0xC0A8FFFEu,
                "Partial CIDR '192.168/16' must parse.");
            Assert(ScanRangeParser.TryParse("0.0.0.0/0", out ranges, out error, out token)
                && ranges[0].Start == 0u && ranges[0].End == 0xFFFFFFFFu,
                "0.0.0.0/0 must cover the full IPv4 space.");
        }

        private static void MergeAndTotalCountHandleFullIpv4Space()
        {
            List<ScanRange> ranges;
            ScanRangeParseError error;
            string token;
            Assert(ScanRangeParser.TryParse("0-127, 128-255", out ranges, out error, out token),
                "Adjacent full-space halves must parse.");

            List<ScanRange> merged = ScanRangeParser.Merge(ranges);
            Assert(merged.Count == 1 && merged[0].Start == 0u && merged[0].End == 0xFFFFFFFFu,
                "Adjacent ranges touching at 127.255.255.255 / 128.0.0.0 must merge cleanly without uint overflow.");
            Assert(ScanRangeParser.TotalCount(ranges) == 4294967296L,
                "TotalCount must return 2^32 for 0-255.");
            Assert(ScanRangeParser.IsSmartMode(ranges),
                "0-255 must select smart hybrid mode.");
            Assert(ScanRangeParser.Contains(merged, 0xC0A8012Au),
                "Merged 0-255 must contain 192.168.1.42.");
            Assert(!ScanRangeParser.Contains(merged, 0u) && !ScanRangeParser.Contains(merged, 0xFFFFFFFFu),
                "Contains must always exclude 0.0.0.0 and 255.255.255.255.");
        }

        private static void DefaultRangeFormattingAndPrivateClassification()
        {
            Assert(ScanRangeParser.FormatDefaultRange("192.168.1.42", "255.255.255.0", true) == "192.168.1",
                "A /24 adapter must default to its 3-octet prefix.");
            Assert(ScanRangeParser.FormatDefaultRange("169.254.10.5", "255.255.0.0", true) == "169.254",
                "An APIPA /16 adapter must default to 169.254 when includeApipa is true.");
            Assert(ScanRangeParser.FormatDefaultRange("10.2.3.4", "255.0.0.0", true) == "10",
                "A /8 adapter must default to 10.");
            Assert(ScanRangeParser.FormatDefaultRange("10.1.2.3", "255.255.240.0", true) == "10.1.0.0/20",
                "A non-octet-aligned mask must default to CIDR.");

            Assert(ScanRangeParser.IsPrivateOrLinkLocal(0xC0A80101u), "192.168.1.1 is private.");
            Assert(ScanRangeParser.IsPrivateOrLinkLocal(0x0A000001u), "10.0.0.1 is private.");
            Assert(ScanRangeParser.IsPrivateOrLinkLocal(0xAC100001u), "172.16.0.1 is private.");
            Assert(ScanRangeParser.IsPrivateOrLinkLocal(0xA9FE0101u), "169.254.1.1 is link-local.");
            Assert(!ScanRangeParser.IsPrivateOrLinkLocal(0x08080808u), "8.8.8.8 is public.");
        }

        private static void CidrFormatting()
        {
            Assert(NetworkScanner.ToCidr("192.168.1.42", "255.255.255.0") == "192.168.1.0/24",
                "A /24 subnet must be formatted as CIDR.");
            Assert(NetworkScanner.ToCidr("10.1.2.3", "255.255.240.0") == "10.1.0.0/20",
                "A /20 subnet must be formatted as CIDR.");
            Assert(NetworkScanner.ToCidr("169.254.1.2", "255.255.0.0") == "",
                "An APIPA address must not produce a subnet.");
            Assert(NetworkScanner.ToCidr("192.168.1.1", "255.0.255.0") == "",
                "A non-contiguous mask must not produce a subnet.");
        }

        private static void LocalSubnetsAreDeduplicated()
        {
            List<AdapterInfo> adapters = new List<AdapterInfo>();

            AdapterInfo first = new AdapterInfo();
            first.Name = "Ethernet";
            first.Enabled = true;
            first.EnabledKnown = true;
            first.Ip = "192.168.1.42";
            first.Mask = "255.255.255.0";
            first.Mac = "AA-BB-CC-DD-EE-FF";
            adapters.Add(first);

            AdapterInfo duplicate = new AdapterInfo();
            duplicate.Name = "Wi-Fi";
            duplicate.Enabled = true;
            duplicate.EnabledKnown = true;
            duplicate.Ip = "192.168.1.43";
            duplicate.Mask = "255.255.255.0";
            adapters.Add(duplicate);

            AdapterInfo disabled = new AdapterInfo();
            disabled.Name = "Disabled";
            disabled.Enabled = false;
            disabled.EnabledKnown = true;
            disabled.Ip = "10.0.0.2";
            disabled.Mask = "255.255.255.0";
            adapters.Add(disabled);

            List<LocalSubnet> subnets = NetworkScanner.LocalSubnets(adapters);
            Assert(subnets.Count == 1, "Duplicate and disabled adapters must not add subnets.");
            Assert(subnets[0].Network == 0xC0A80100u && subnets[0].Prefix == 24
                && subnets[0].SourceIp == 0xC0A8012Au,
                "The local subnet must keep its network, prefix and source address.");
        }

        private static void ArpAddressUsesNetworkByteOrder()
        {
            Assert(NetworkScanner.ToNativeAddress(0xC0A8012Au) == 0x2A01A8C0u,
                "SendARP must receive IPv4 bytes in network order.");
        }

        private static void LocalDiscoveryParsersWork()
        {
            // ArtPollReply synthetique (207 octets)
            byte[] art = new byte[207];
            Encoding.ASCII.GetBytes("Art-Net\0").CopyTo(art, 0);
            art[8] = 0x00;
            art[9] = 0x21; // 0x2100 LE
            art[10] = 2; art[11] = 0; art[12] = 0; art[13] = 10; // 2.0.0.10
            Encoding.ASCII.GetBytes("ConsoleDMX").CopyTo(art, 26);
            art[201] = 0xAA; art[202] = 0xBB; art[203] = 0xCC;
            art[204] = 0x11; art[205] = 0x22; art[206] = 0x33;

            uint artIp;
            string artName;
            string artMac;
            Assert(LocalDiscovery.ParseArtPollReply(art, art.Length, out artIp, out artName, out artMac)
                && artIp == 0x0200000Au && artName == "ConsoleDMX" && artMac == "AA:BB:CC:11:22:33",
                "ArtPollReply parser must extract IP, short name and MAC.");

            // Reponse mDNS synthetique (A record pour Printer-1.local + nom _ipp._tcp.local)
            List<byte> mdns = new List<byte>();
            mdns.AddRange(new byte[] { 0x00, 0x00, 0x84, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00 });
            byte[] l1 = Encoding.ASCII.GetBytes("Printer-1");
            mdns.Add((byte)l1.Length); mdns.AddRange(l1);
            byte[] l2 = Encoding.ASCII.GetBytes("local");
            mdns.Add((byte)l2.Length); mdns.AddRange(l2);
            mdns.Add(0x00);
            mdns.AddRange(new byte[] { 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x78, 0x00, 0x04, 192, 168, 1, 80 });
            byte[] mdnsBytes = mdns.ToArray();

            string mdnsHost;
            HostSystem mdnsSys;
            Assert(LocalDiscovery.ParseMdnsResponse(mdnsBytes, mdnsBytes.Length, out mdnsHost, out mdnsSys)
                && mdnsHost == "Printer-1",
                "mDNS parser must extract hostname without .local suffix.");

            HostSystem ssdpSys;
            Assert(LocalDiscovery.ParseSsdpResponse("HTTP/1.1 200 OK\r\nSERVER: Linux/5.4 UPnP/1.0 Synology/DSM\r\n", out ssdpSys)
                && ssdpSys == HostSystem.MacOrLinux,
                "SSDP parser must infer system hint from SERVER header.");

            // Paquet IPv4 passif : 2.0.0.10 -> 255.255.255.255 accepte, 142.250.1.1 -> 192.168.1.42 rejete
            List<LocalSubnet> subnets = new List<LocalSubnet>();
            LocalSubnet local = new LocalSubnet();
            local.Network = 0xC0A80100u;
            local.Mask = 0xFFFFFF00u;
            local.SourceIp = 0xC0A8012Au;
            local.Prefix = 24;
            subnets.Add(local);

            byte[] pktBroadcast = new byte[20];
            pktBroadcast[0] = 0x45;
            pktBroadcast[12] = 2; pktBroadcast[13] = 0; pktBroadcast[14] = 0; pktBroadcast[15] = 10;
            pktBroadcast[16] = 255; pktBroadcast[17] = 255; pktBroadcast[18] = 255; pktBroadcast[19] = 255;
            uint passiveIp;
            Assert(LocalDiscovery.TryExtractLocalPassiveSource(pktBroadcast, pktBroadcast.Length, subnets, out passiveIp)
                && passiveIp == 0x0200000Au,
                "Passive listener must capture off-subnet broadcast sources (e.g. 2.0.0.10).");

            byte[] pktInternet = new byte[20];
            pktInternet[0] = 0x45;
            pktInternet[12] = 142; pktInternet[13] = 250; pktInternet[14] = 1; pktInternet[15] = 1;
            pktInternet[16] = 192; pktInternet[17] = 168; pktInternet[18] = 1; pktInternet[19] = 42;
            Assert(!LocalDiscovery.TryExtractLocalPassiveSource(pktInternet, pktInternet.Length, subnets, out passiveIp),
                "Passive listener must ignore public Internet unicast traffic.");
        }

        private static void TargetPlannersNeverScanInternetPublicSpace()
        {
            List<LocalSubnet> subnets = new List<LocalSubnet>();
            LocalSubnet local = new LocalSubnet();
            local.Network = 0xC0A80100u;
            local.Mask = 0xFFFFFF00u;
            local.SourceIp = 0xC0A8012Au;
            local.Prefix = 24;
            subnets.Add(local);

            List<ScanRange> ranges0to255;
            ScanRangeParseError error;
            string token;
            Assert(ScanRangeParser.TryParse("0-255", out ranges0to255, out error, out token), "0-255 must parse.");

            List<uint> sentinels = NetworkScanner.BuildSentinelProbes(ranges0to255, subnets, new List<uint>(), true);
            for (int i = 0; i < sentinels.Count; i++)
            {
                Assert(ScanRangeParser.IsPrivateOrLinkLocal(sentinels[i]),
                    "Sentinel probes must stay strictly within private space.");
            }

            List<uint> discovered = new List<uint>();
            discovered.Add(0x0200000Au); // 2.0.0.10 decouvert localement (Art-Net)
            discovered.Add(0xC0A83201u); // 192.168.50.1 decouvert
            discovered.Add(0x08080808u); // hypothetique IP publique

            List<uint> smartTargets = NetworkScanner.BuildSmartActiveTargets(ranges0to255, subnets, discovered);
            Assert(smartTargets.Contains(0x0200000Au), "Discovered off-subnet host 2.0.0.10 must be kept.");
            Assert(smartTargets.Contains(0xC0A80101u), "Local subnet hosts must be included.");
            Assert(smartTargets.Contains(0xC0A8320Au), "Discovered private /24 (192.168.50.0/24) must be expanded.");
            Assert(!smartTargets.Contains(0x08080809u), "Public /24 must never be expanded.");

            // En mode FullActive (> 4096), ex: 8.8.0.0/16 -> ne doit pas scanner Internet en actif
            List<ScanRange> publicSlash16;
            Assert(ScanRangeParser.TryParse("8.8/16", out publicSlash16, out error, out token), "8.8/16 must parse.");
            List<uint> fullFiltered = NetworkScanner.BuildFullActiveTargets(publicSlash16, subnets,
                ScanRangeParser.TotalCount(publicSlash16));
            Assert(fullFiltered.Count == 0, "Public /16 above 4096 must not emit active Internet pings.");
        }

        private static void ScanHostMergePreservesKnownFields()
        {
            ScanHost a = new ScanHost();
            a.Address = 0xC0A80110u;
            a.Ip = "192.168.1.16";
            a.Mac = "AA:BB:CC:DD:EE:FF";
            a.Arp = true;
            a.Sources = DiscoverySources.ArpCache;

            ScanHost b = new ScanHost();
            b.Address = 0xC0A80110u;
            b.Ip = "192.168.1.16";
            b.Name = "NAS-SALON";
            b.System = HostSystem.MacOrLinux;
            b.Icmp = true;
            b.RttMs = 2;
            b.Ttl = 64;
            b.Sources = DiscoverySources.Mdns | DiscoverySources.Icmp;

            a.MergeFrom(b);
            Assert(a.Mac == "AA:BB:CC:DD:EE:FF" && a.Name == "NAS-SALON"
                && a.System == HostSystem.MacOrLinux && a.Arp && a.Icmp && a.RttMs == 2
                && (a.Sources & DiscoverySources.ArpCache) != 0
                && (a.Sources & DiscoverySources.Mdns) != 0,
                "MergeFrom must combine MAC, name, system, RTT and discovery sources.");
        }

        private static void ScanViewLivePreviewAndSuggestions()
        {
            L.SetLanguage(AppLanguage.French, false);
            using (ScanView view = new ScanView())
            {
                InputBox range = (InputBox)typeof(ScanView).GetField("_range",
                    BindingFlags.Instance | BindingFlags.NonPublic).GetValue(view);
                Label preview = (Label)typeof(ScanView).GetField("_lblRangePreview",
                    BindingFlags.Instance | BindingFlags.NonPublic).GetValue(view);

                Assert(range.Suggestions != null && range.Suggestions.Length >= 5
                    && range.Suggestions[0] == "192.168.0",
                    "Range InputBox must expose quick prefix presets starting with 192.168.0.");

                range.Value = "192";
                typeof(ScanView).GetMethod("UpdateRangePreview",
                    BindingFlags.Instance | BindingFlags.NonPublic).Invoke(view, null);
                Assert(preview.Text.IndexOf("192.0.0.0", StringComparison.Ordinal) >= 0
                    && preview.Text.IndexOf("192.255.255.255", StringComparison.Ordinal) >= 0
                    && preview.Text.IndexOf("Scan intelligent", StringComparison.Ordinal) >= 0,
                    "Live preview for '192' must show resolved bounds and smart mode.");

                range.Value = "192.168.1";
                typeof(ScanView).GetMethod("UpdateRangePreview",
                    BindingFlags.Instance | BindingFlags.NonPublic).Invoke(view, null);
                Assert(preview.Text.IndexOf("Scan complet", StringComparison.Ordinal) >= 0,
                    "Live preview for '192.168.1' must show full scan mode.");
            }
        }

        private static void LoopbackScanCompletes()
        {
            ScanRequest request = new ScanRequest();
            request.Addresses.Add(0x7F000001u);
            request.ResolveNames = false;
            request.TimeoutMs = 300;
            request.Concurrency = 1;

            bool found = false;
            bool progressed = false;
            NetworkScanner.Scan(request, CancellationToken.None,
                delegate(ScanHost host) { found = host != null && host.Ip == "127.0.0.1"; },
                delegate(int done, int total) { progressed = done == 1 && total == 1; });

            Assert(found, "A loopback ping must be discovered by the scan.");
            Assert(progressed, "A one-address scan must report completion.");
        }

        private static void Assert(bool condition, string message)
        {
            _assertions++;
            if (!condition)
            {
                throw new InvalidOperationException(message);
            }
        }
    }
}
