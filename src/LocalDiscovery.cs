using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace EasyIpSwitch
{
    [Flags]
    internal enum DiscoverySources
    {
        None = 0,
        Arp = 1,
        Icmp = 2,
        ArpCache = 4,
        Mdns = 8,
        Ssdp = 16,
        WsDiscovery = 32,
        NetBios = 64,
        ArtNet = 128,
        Passive = 256
    }

    internal static class LocalDiscovery
    {
        private const int ErrorInsufficientBuffer = 122;
        private const int SioRcvAll = unchecked((int)0x98000001);

        [StructLayout(LayoutKind.Sequential)]
        private struct MibIpNetRow
        {
            public uint dwIndex;
            public uint dwPhysAddrLen;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 8)]
            public byte[] bPhysAddr;
            public uint dwAddr;
            public uint dwType;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct MibIpForwardRow
        {
            public uint dwForwardDest;
            public uint dwForwardMask;
            public uint dwForwardPolicy;
            public uint dwForwardNextHop;
            public uint dwForwardIfIndex;
            public uint dwForwardType;
            public uint dwForwardProto;
            public uint dwForwardAge;
            public uint dwForwardNextHopAS;
            public uint dwForwardMetric1;
            public uint dwForwardMetric2;
            public uint dwForwardMetric3;
            public uint dwForwardMetric4;
            public uint dwForwardMetric5;
        }

        [DllImport("iphlpapi.dll", ExactSpelling = true)]
        private static extern int GetIpNetTable(IntPtr pIpNetTable, ref int pdwSize, bool bOrder);

        [DllImport("iphlpapi.dll", ExactSpelling = true)]
        private static extern int GetIpForwardTable(IntPtr pIpForwardTable, ref int pdwSize, bool bOrder);

        public static void ResolveInterfaceIndices(List<LocalSubnet> subnets)
        {
            if (subnets == null || subnets.Count == 0)
            {
                return;
            }

            try
            {
                NetworkInterface[] interfaces = NetworkInterface.GetAllNetworkInterfaces();
                for (int i = 0; i < interfaces.Length; i++)
                {
                    NetworkInterface nic = interfaces[i];
                    IPInterfaceProperties props = nic.GetIPProperties();
                    if (props == null)
                    {
                        continue;
                    }
                    IPv4InterfaceProperties ipv4 = null;
                    try
                    {
                        ipv4 = props.GetIPv4Properties();
                    }
                    catch
                    {
                        ipv4 = null;
                    }
                    if (ipv4 == null)
                    {
                        continue;
                    }

                    UnicastIPAddressInformationCollection unicasts = props.UnicastAddresses;
                    for (int u = 0; u < unicasts.Count; u++)
                    {
                        IPAddress addr = unicasts[u].Address;
                        if (addr.AddressFamily != AddressFamily.InterNetwork)
                        {
                            continue;
                        }
                        uint ip = FromBytes(addr.GetAddressBytes());
                        for (int s = 0; s < subnets.Count; s++)
                        {
                            if (subnets[s].SourceIp == ip)
                            {
                                subnets[s].IfIndex = ipv4.Index;
                            }
                        }
                    }
                }
            }
            catch
            {
            }
        }

        public static List<ScanHost> ReadArpCache(HashSet<int> allowedIfIndices)
        {
            List<ScanHost> results = new List<ScanHost>();
            int size = 0;
            int status = GetIpNetTable(IntPtr.Zero, ref size, false);
            if (status != ErrorInsufficientBuffer && status != 0)
            {
                return results;
            }
            if (size <= 4)
            {
                return results;
            }

            IntPtr buffer = Marshal.AllocHGlobal(size);
            try
            {
                status = GetIpNetTable(buffer, ref size, false);
                if (status != 0)
                {
                    return results;
                }

                int count = Marshal.ReadInt32(buffer);
                int rowSize = Marshal.SizeOf(typeof(MibIpNetRow));
                long basePtr = buffer.ToInt64() + 4;
                DateTime now = DateTime.UtcNow;

                for (int i = 0; i < count; i++)
                {
                    IntPtr rowPtr = new IntPtr(basePtr + (long)i * rowSize);
                    MibIpNetRow row = (MibIpNetRow)Marshal.PtrToStructure(rowPtr, typeof(MibIpNetRow));
                    if (row.dwType != 3u && row.dwType != 4u)
                    {
                        continue;
                    }
                    if (allowedIfIndices != null && allowedIfIndices.Count > 0
                        && !allowedIfIndices.Contains((int)row.dwIndex))
                    {
                        continue;
                    }

                    uint ip = FromNativeAddress(row.dwAddr);
                    if (ScanRangeParser.IsMulticastOrReserved(ip) || (ip >> 24) == 127u)
                    {
                        continue;
                    }
                    if (row.dwPhysAddrLen < 6u || row.bPhysAddr == null || row.bPhysAddr.Length < 6)
                    {
                        continue;
                    }

                    string mac = FormatMacBytes(row.bPhysAddr, 6);
                    if (mac.Length == 0 || mac == "FF:FF:FF:FF:FF:FF")
                    {
                        continue;
                    }

                    ScanHost host = new ScanHost();
                    host.Address = ip;
                    host.Ip = IpUtil.Format(ip);
                    host.Mac = mac;
                    host.Arp = true;
                    host.Sources = DiscoverySources.ArpCache;
                    host.LastSeenUtc = now;
                    results.Add(host);
                }
            }
            catch
            {
            }
            finally
            {
                Marshal.FreeHGlobal(buffer);
            }
            return results;
        }

        public static List<uint> ReadRouteGateways(HashSet<int> allowedIfIndices, out bool hasDefaultGateway)
        {
            hasDefaultGateway = false;
            List<uint> gateways = new List<uint>();
            HashSet<uint> seen = new HashSet<uint>();

            int size = 0;
            int status = GetIpForwardTable(IntPtr.Zero, ref size, false);
            if (status != ErrorInsufficientBuffer && status != 0)
            {
                return gateways;
            }
            if (size <= 4)
            {
                return gateways;
            }

            IntPtr buffer = Marshal.AllocHGlobal(size);
            try
            {
                status = GetIpForwardTable(buffer, ref size, false);
                if (status != 0)
                {
                    return gateways;
                }

                int count = Marshal.ReadInt32(buffer);
                int rowSize = Marshal.SizeOf(typeof(MibIpForwardRow));
                long basePtr = buffer.ToInt64() + 4;

                for (int i = 0; i < count; i++)
                {
                    IntPtr rowPtr = new IntPtr(basePtr + (long)i * rowSize);
                    MibIpForwardRow row = (MibIpForwardRow)Marshal.PtrToStructure(rowPtr, typeof(MibIpForwardRow));
                    if (allowedIfIndices != null && allowedIfIndices.Count > 0
                        && !allowedIfIndices.Contains((int)row.dwForwardIfIndex))
                    {
                        continue;
                    }

                    if (row.dwForwardDest == 0u && row.dwForwardMask == 0u)
                    {
                        hasDefaultGateway = true;
                    }

                    uint nextHop = FromNativeAddress(row.dwForwardNextHop);
                    if (nextHop != 0u && !ScanRangeParser.IsMulticastOrReserved(nextHop)
                        && (nextHop >> 24) != 127u && seen.Add(nextHop))
                    {
                        gateways.Add(nextHop);
                    }
                }
            }
            catch
            {
            }
            finally
            {
                Marshal.FreeHGlobal(buffer);
            }
            return gateways;
        }

        public static void Discover(List<LocalSubnet> subnets, List<ScanRange> ranges, int durationMs,
            CancellationToken token, Action<ScanHost> onHost)
        {
            if (token.IsCancellationRequested || onHost == null)
            {
                return;
            }

            HashSet<int> allowedIfIndices = new HashSet<int>();
            List<LocalSubnet> activeSubnets = subnets ?? new List<LocalSubnet>();
            for (int i = 0; i < activeSubnets.Count; i++)
            {
                if (activeSubnets[i].IfIndex > 0)
                {
                    allowedIfIndices.Add(activeSubnets[i].IfIndex);
                }
            }

            // 1. Machines locales elles-memes
            DateTime now = DateTime.UtcNow;
            for (int i = 0; i < activeSubnets.Count; i++)
            {
                LocalSubnet sub = activeSubnets[i];
                if (ScanRangeParser.Contains(ranges, sub.SourceIp))
                {
                    ScanHost self = new ScanHost();
                    self.Address = sub.SourceIp;
                    self.Ip = IpUtil.Format(sub.SourceIp);
                    self.Name = Environment.MachineName;
                    self.Mac = IpUtil.FormatMac(sub.Mac);
                    self.System = HostSystem.Windows;
                    self.Arp = true;
                    self.Sources = DiscoverySources.ArpCache;
                    self.LastSeenUtc = now;
                    onHost(self);
                }
            }

            // 2. Cache ARP existant
            List<ScanHost> cached = ReadArpCache(allowedIfIndices);
            for (int i = 0; i < cached.Count; i++)
            {
                ScanHost host = cached[i];
                if (IsSubnetBroadcast(host.Address, activeSubnets))
                {
                    continue;
                }
                if (ScanRangeParser.Contains(ranges, host.Address))
                {
                    onHost(host);
                }
            }

            // 3. Sondes broadcast / multicast + ecoute passive en parallele
            if (durationMs <= 0 || token.IsCancellationRequested)
            {
                return;
            }

            List<Thread> workers = new List<Thread>();
            Action<ScanHost> emitIfMatched = delegate(ScanHost host)
            {
                if (host == null || token.IsCancellationRequested)
                {
                    return;
                }
                if (ScanRangeParser.IsMulticastOrReserved(host.Address) || (host.Address >> 24) == 127u)
                {
                    return;
                }
                if (IsSubnetBroadcast(host.Address, activeSubnets))
                {
                    return;
                }
                if (ScanRangeParser.Contains(ranges, host.Address))
                {
                    onHost(host);
                }
            };

            StartProbeThread(workers, delegate { ProbeMdns(activeSubnets, durationMs, token, emitIfMatched); });
            StartProbeThread(workers, delegate { ProbeSsdp(activeSubnets, durationMs, token, emitIfMatched); });
            StartProbeThread(workers, delegate { ProbeWsDiscovery(activeSubnets, durationMs, token, emitIfMatched); });
            StartProbeThread(workers, delegate { ProbeArtNet(activeSubnets, durationMs, token, emitIfMatched); });
            StartProbeThread(workers, delegate { ProbeNetBiosBroadcast(activeSubnets, durationMs, token, emitIfMatched); });
            StartProbeThread(workers, delegate { ListenPassive(activeSubnets, durationMs, token, emitIfMatched); });

            for (int i = 0; i < workers.Count; i++)
            {
                try
                {
                    workers[i].Join();
                }
                catch
                {
                }
            }
        }

        private static void StartProbeThread(List<Thread> workers, ThreadStart action)
        {
            Thread thread = new Thread(action);
            thread.IsBackground = true;
            thread.Start();
            workers.Add(thread);
        }

        private static void ProbeMdns(List<LocalSubnet> subnets, int durationMs, CancellationToken token, Action<ScanHost> emit)
        {
            byte[] query = BuildMdnsPtrQuery("_services._dns-sd._udp.local");
            IPEndPoint multicastEp = new IPEndPoint(IPAddress.Parse("224.0.0.251"), 5353);

            List<Socket> sockets = new List<Socket>();
            try
            {
                if (subnets.Count == 0)
                {
                    Socket s = CreateUdpBroadcastSocket(IPAddress.Any, 0);
                    if (s != null)
                    {
                        sockets.Add(s);
                        TrySendTo(s, query, multicastEp);
                    }
                }
                else
                {
                    for (int i = 0; i < subnets.Count; i++)
                    {
                        IPAddress src = ToIPAddress(subnets[i].SourceIp);
                        Socket s = CreateUdpBroadcastSocket(src, 0);
                        if (s != null)
                        {
                            sockets.Add(s);
                            try { s.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.MulticastInterface, src.GetAddressBytes()); } catch { }
                            TrySendTo(s, query, multicastEp);
                        }
                    }
                }

                // Ecoute best-effort sur le port multicast 5353 (reponses multicast des appareils)
                Socket listener = CreateMulticastListener(IPAddress.Parse("224.0.0.251"), 5353);
                if (listener != null)
                {
                    sockets.Add(listener);
                }

                ReceiveUdpLoop(sockets, durationMs, token, delegate(EndPoint remote, byte[] data, int len)
                {
                    IPEndPoint ep = remote as IPEndPoint;
                    if (ep == null)
                    {
                        return;
                    }
                    string name;
                    HostSystem hint;
                    ParseMdnsResponse(data, len, out name, out hint);

                    ScanHost host = new ScanHost();
                    host.Address = FromBytes(ep.Address.GetAddressBytes());
                    host.Ip = ep.Address.ToString();
                    host.Name = name;
                    host.System = hint;
                    host.Sources = DiscoverySources.Mdns;
                    host.LastSeenUtc = DateTime.UtcNow;
                    emit(host);
                });
            }
            catch
            {
            }
            finally
            {
                CloseAll(sockets);
            }
        }

        private static void ProbeSsdp(List<LocalSubnet> subnets, int durationMs, CancellationToken token, Action<ScanHost> emit)
        {
            byte[] query = Encoding.ASCII.GetBytes(
                "M-SEARCH * HTTP/1.1\r\n"
                + "HOST: 239.255.255.250:1900\r\n"
                + "MAN: \"ssdp:discover\"\r\n"
                + "MX: 2\r\n"
                + "ST: ssdp:all\r\n\r\n");
            IPEndPoint multicastEp = new IPEndPoint(IPAddress.Parse("239.255.255.250"), 1900);

            List<Socket> sockets = new List<Socket>();
            try
            {
                if (subnets.Count == 0)
                {
                    Socket s = CreateUdpBroadcastSocket(IPAddress.Any, 0);
                    if (s != null)
                    {
                        sockets.Add(s);
                        TrySendTo(s, query, multicastEp);
                    }
                }
                else
                {
                    for (int i = 0; i < subnets.Count; i++)
                    {
                        IPAddress src = ToIPAddress(subnets[i].SourceIp);
                        Socket s = CreateUdpBroadcastSocket(src, 0);
                        if (s != null)
                        {
                            sockets.Add(s);
                            try { s.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.MulticastInterface, src.GetAddressBytes()); } catch { }
                            TrySendTo(s, query, multicastEp);
                        }
                    }
                }

                ReceiveUdpLoop(sockets, durationMs, token, delegate(EndPoint remote, byte[] data, int len)
                {
                    IPEndPoint ep = remote as IPEndPoint;
                    if (ep == null)
                    {
                        return;
                    }
                    string text = Encoding.UTF8.GetString(data, 0, len);
                    HostSystem hint;
                    ParseSsdpResponse(text, out hint);

                    ScanHost host = new ScanHost();
                    host.Address = FromBytes(ep.Address.GetAddressBytes());
                    host.Ip = ep.Address.ToString();
                    host.System = hint;
                    host.Sources = DiscoverySources.Ssdp;
                    host.LastSeenUtc = DateTime.UtcNow;
                    emit(host);
                });
            }
            catch
            {
            }
            finally
            {
                CloseAll(sockets);
            }
        }

        private static void ProbeWsDiscovery(List<LocalSubnet> subnets, int durationMs, CancellationToken token, Action<ScanHost> emit)
        {
            string messageId = "urn:uuid:" + Guid.NewGuid().ToString();
            string soap =
                "<?xml version=\"1.0\" encoding=\"utf-8\"?>"
                + "<soap:Envelope xmlns:soap=\"http://www.w3.org/2003/05/soap-envelope\" "
                + "xmlns:wsa=\"http://schemas.xmlsoap.org/ws/2004/08/addressing\" "
                + "xmlns:wsd=\"http://schemas.xmlsoap.org/ws/2005/04/discovery\">"
                + "<soap:Header>"
                + "<wsa:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</wsa:Action>"
                + "<wsa:MessageID>" + messageId + "</wsa:MessageID>"
                + "<wsa:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</wsa:To>"
                + "</soap:Header>"
                + "<soap:Body><wsd:Probe/></soap:Body>"
                + "</soap:Envelope>";
            byte[] query = Encoding.UTF8.GetBytes(soap);
            IPEndPoint multicastEp = new IPEndPoint(IPAddress.Parse("239.255.255.250"), 3702);

            List<Socket> sockets = new List<Socket>();
            try
            {
                if (subnets.Count == 0)
                {
                    Socket s = CreateUdpBroadcastSocket(IPAddress.Any, 0);
                    if (s != null)
                    {
                        sockets.Add(s);
                        TrySendTo(s, query, multicastEp);
                    }
                }
                else
                {
                    for (int i = 0; i < subnets.Count; i++)
                    {
                        IPAddress src = ToIPAddress(subnets[i].SourceIp);
                        Socket s = CreateUdpBroadcastSocket(src, 0);
                        if (s != null)
                        {
                            sockets.Add(s);
                            try { s.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.MulticastInterface, src.GetAddressBytes()); } catch { }
                            TrySendTo(s, query, multicastEp);
                        }
                    }
                }

                ReceiveUdpLoop(sockets, durationMs, token, delegate(EndPoint remote, byte[] data, int len)
                {
                    IPEndPoint ep = remote as IPEndPoint;
                    if (ep == null)
                    {
                        return;
                    }
                    string xml = Encoding.UTF8.GetString(data, 0, len);
                    HostSystem hint = HostSystem.Unknown;
                    string lower = xml.ToLowerInvariant();
                    if (lower.Contains("print") || lower.Contains("scanner") || lower.Contains("onvif") || lower.Contains("camera"))
                    {
                        hint = HostSystem.NetworkDevice;
                    }

                    ScanHost host = new ScanHost();
                    host.Address = FromBytes(ep.Address.GetAddressBytes());
                    host.Ip = ep.Address.ToString();
                    host.System = hint;
                    host.Sources = DiscoverySources.WsDiscovery;
                    host.LastSeenUtc = DateTime.UtcNow;
                    emit(host);
                });
            }
            catch
            {
            }
            finally
            {
                CloseAll(sockets);
            }
        }

        private static void ProbeArtNet(List<LocalSubnet> subnets, int durationMs, CancellationToken token, Action<ScanHost> emit)
        {
            byte[] artPoll = new byte[]
            {
                (byte)'A', (byte)'r', (byte)'t', (byte)'-', (byte)'N', (byte)'e', (byte)'t', 0,
                0x00, 0x20, // OpPoll (0x2000 little-endian)
                0x00, 0x0E, // ProtVer 14
                0x02, 0x00  // TalkToMe, Priority
            };
            IPEndPoint limitedBroadcast = new IPEndPoint(IPAddress.Broadcast, 6454);

            List<Socket> sockets = new List<Socket>();
            try
            {
                if (subnets.Count == 0)
                {
                    Socket s = CreateUdpBroadcastSocket(IPAddress.Any, 6454);
                    if (s == null)
                    {
                        s = CreateUdpBroadcastSocket(IPAddress.Any, 0);
                    }
                    if (s != null)
                    {
                        sockets.Add(s);
                        TrySendTo(s, artPoll, limitedBroadcast);
                    }
                }
                else
                {
                    for (int i = 0; i < subnets.Count; i++)
                    {
                        IPAddress src = ToIPAddress(subnets[i].SourceIp);
                        Socket s = CreateUdpBroadcastSocket(src, 0);
                        if (s != null)
                        {
                            sockets.Add(s);
                            uint bcast = subnets[i].Network | ~subnets[i].Mask;
                            TrySendTo(s, artPoll, new IPEndPoint(ToIPAddress(bcast), 6454));
                            TrySendTo(s, artPoll, limitedBroadcast);
                        }
                    }
                    // Ecoute best-effort sur 6454 car certains noeuds Art-Net repondent en broadcast sur 6454
                    Socket port6454 = CreateUdpBroadcastSocket(IPAddress.Any, 6454);
                    if (port6454 != null)
                    {
                        sockets.Add(port6454);
                    }
                }

                ReceiveUdpLoop(sockets, durationMs, token, delegate(EndPoint remote, byte[] data, int len)
                {
                    uint ip;
                    string name;
                    string mac;
                    if (ParseArtPollReply(data, len, out ip, out name, out mac))
                    {
                        ScanHost host = new ScanHost();
                        host.Address = ip;
                        host.Ip = IpUtil.Format(ip);
                        host.Name = name;
                        host.Mac = mac;
                        host.System = HostSystem.NetworkDevice;
                        host.Sources = DiscoverySources.ArtNet;
                        host.LastSeenUtc = DateTime.UtcNow;
                        emit(host);
                    }
                    else
                    {
                        IPEndPoint ep = remote as IPEndPoint;
                        if (ep != null && len >= 10 && data[0] == (byte)'A' && data[1] == (byte)'r' && data[2] == (byte)'t')
                        {
                            ScanHost host = new ScanHost();
                            host.Address = FromBytes(ep.Address.GetAddressBytes());
                            host.Ip = ep.Address.ToString();
                            host.System = HostSystem.NetworkDevice;
                            host.Sources = DiscoverySources.ArtNet;
                            host.LastSeenUtc = DateTime.UtcNow;
                            emit(host);
                        }
                    }
                });
            }
            catch
            {
            }
            finally
            {
                CloseAll(sockets);
            }
        }

        private static void ProbeNetBiosBroadcast(List<LocalSubnet> subnets, int durationMs, CancellationToken token, Action<ScanHost> emit)
        {
            byte[] request = NetBios.BuildRequest();
            IPEndPoint limitedBroadcast = new IPEndPoint(IPAddress.Broadcast, 137);

            List<Socket> sockets = new List<Socket>();
            try
            {
                if (subnets.Count == 0)
                {
                    Socket s = CreateUdpBroadcastSocket(IPAddress.Any, 0);
                    if (s != null)
                    {
                        sockets.Add(s);
                        TrySendTo(s, request, limitedBroadcast);
                    }
                }
                else
                {
                    for (int i = 0; i < subnets.Count; i++)
                    {
                        IPAddress src = ToIPAddress(subnets[i].SourceIp);
                        Socket s = CreateUdpBroadcastSocket(src, 0);
                        if (s != null)
                        {
                            sockets.Add(s);
                            uint bcast = subnets[i].Network | ~subnets[i].Mask;
                            TrySendTo(s, request, new IPEndPoint(ToIPAddress(bcast), 137));
                            TrySendTo(s, request, limitedBroadcast);
                        }
                    }
                }

                ReceiveUdpLoop(sockets, durationMs, token, delegate(EndPoint remote, byte[] data, int len)
                {
                    IPEndPoint ep = remote as IPEndPoint;
                    if (ep == null)
                    {
                        return;
                    }
                    ScanHost host = new ScanHost();
                    host.Address = FromBytes(ep.Address.GetAddressBytes());
                    host.Ip = ep.Address.ToString();
                    host.Sources = DiscoverySources.NetBios;
                    host.LastSeenUtc = DateTime.UtcNow;
                    emit(host);
                });
            }
            catch
            {
            }
            finally
            {
                CloseAll(sockets);
            }
        }

        private static void ListenPassive(List<LocalSubnet> subnets, int durationMs, CancellationToken token, Action<ScanHost> emit)
        {
            if (subnets == null || subnets.Count == 0)
            {
                return;
            }

            List<Socket> sockets = new List<Socket>();
            try
            {
                for (int i = 0; i < subnets.Count; i++)
                {
                    Socket raw = null;
                    try
                    {
                        raw = new Socket(AddressFamily.InterNetwork, SocketType.Raw, ProtocolType.IP);
                        raw.Bind(new IPEndPoint(ToIPAddress(subnets[i].SourceIp), 0));
                        raw.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.HeaderIncluded, true);
                        byte[] inValue = new byte[] { 1, 0, 0, 0 };
                        byte[] outValue = new byte[4];
                        raw.IOControl(SioRcvAll, inValue, outValue);
                        raw.Blocking = false;
                        sockets.Add(raw);
                    }
                    catch
                    {
                        if (raw != null)
                        {
                            try { raw.Close(); } catch { }
                        }
                    }
                }

                if (sockets.Count == 0)
                {
                    return;
                }

                Stopwatch watch = Stopwatch.StartNew();
                byte[] buffer = new byte[4096];
                while (!token.IsCancellationRequested && watch.ElapsedMilliseconds < durationMs)
                {
                    bool anyData = false;
                    for (int i = 0; i < sockets.Count; i++)
                    {
                        if (token.IsCancellationRequested)
                        {
                            break;
                        }
                        try
                        {
                            if (sockets[i].Available > 0)
                            {
                                int len = sockets[i].Receive(buffer);
                                uint srcIp;
                                if (TryExtractLocalPassiveSource(buffer, len, subnets, out srcIp))
                                {
                                    ScanHost host = new ScanHost();
                                    host.Address = srcIp;
                                    host.Ip = IpUtil.Format(srcIp);
                                    host.Sources = DiscoverySources.Passive;
                                    host.LastSeenUtc = DateTime.UtcNow;
                                    emit(host);
                                }
                                anyData = true;
                            }
                        }
                        catch
                        {
                        }
                    }
                    if (!anyData)
                    {
                        Thread.Sleep(25);
                    }
                }
            }
            catch
            {
            }
            finally
            {
                CloseAll(sockets);
            }
        }

        internal static bool TryExtractLocalPassiveSource(byte[] packet, int length, List<LocalSubnet> subnets, out uint sourceIp)
        {
            sourceIp = 0u;
            if (packet == null || length < 20)
            {
                return false;
            }
            int version = (packet[0] >> 4) & 0x0F;
            int headerLen = (packet[0] & 0x0F) * 4;
            if (version != 4 || headerLen < 20 || length < headerLen)
            {
                return false;
            }

            uint src = ReadUInt32BigEndian(packet, 12);
            uint dst = ReadUInt32BigEndian(packet, 16);
            if (ScanRangeParser.IsMulticastOrReserved(src) || (src >> 24) == 127u)
            {
                return false;
            }

            // Ignorer nos propres IP locales
            if (subnets != null)
            {
                for (int i = 0; i < subnets.Count; i++)
                {
                    if (subnets[i].SourceIp == src)
                    {
                        return false;
                    }
                }
            }

            // Accepter uniquement si la destination est broadcast/multicast (trafic de lien local,
            // y compris d'appareils hors sous-reseau comme 2.x ou 192.168.50.x) ou si la source
            // est dans un sous-reseau local ou prive (jamais du trafic unicast Internet).
            bool dstBroadcastOrMulticast = dst == 0xFFFFFFFFu || dst >= 0xE0000000u || IsSubnetBroadcast(dst, subnets);
            bool srcPrivateOrLocal = ScanRangeParser.IsPrivateOrLinkLocal(src) || IsInLocalSubnet(src, subnets);
            if (!dstBroadcastOrMulticast && !srcPrivateOrLocal)
            {
                return false;
            }

            sourceIp = src;
            return true;
        }

        internal static bool ParseArtPollReply(byte[] packet, int length, out uint ip, out string name, out string mac)
        {
            ip = 0u;
            name = "";
            mac = "";
            if (packet == null || length < 207)
            {
                return false;
            }

            string magic = Encoding.ASCII.GetString(packet, 0, 8);
            if (magic != "Art-Net\0")
            {
                return false;
            }

            int opCode = packet[8] | (packet[9] << 8);
            if (opCode != 0x2100)
            {
                return false;
            }

            ip = ReadUInt32BigEndian(packet, 10);
            if (ScanRangeParser.IsMulticastOrReserved(ip) || (ip >> 24) == 127u)
            {
                return false;
            }

            name = ReadNullTerminatedAscii(packet, 26, 18);
            if (name.Length == 0)
            {
                name = ReadNullTerminatedAscii(packet, 44, 64);
            }
            mac = FormatMacBytes(packet, 201, 6);
            return true;
        }

        internal static bool ParseMdnsResponse(byte[] packet, int length, out string hostName, out HostSystem systemHint)
        {
            hostName = "";
            systemHint = HostSystem.Unknown;
            if (packet == null || length < 12)
            {
                return false;
            }

            int flags = (packet[2] << 8) | packet[3];
            if ((flags & 0x8000) == 0)
            {
                return false;
            }

            int qdCount = (packet[4] << 8) | packet[5];
            int anCount = (packet[6] << 8) | packet[7];
            int nsCount = (packet[8] << 8) | packet[9];
            int arCount = (packet[10] << 8) | packet[11];

            int offset = 12;
            for (int i = 0; i < qdCount && offset < length; i++)
            {
                string ignored;
                if (!SkipDnsName(packet, length, ref offset, out ignored) || offset + 4 > length)
                {
                    return false;
                }
                offset += 4;
            }

            string candidateHost = "";
            int totalRecords = Math.Min(64, anCount + nsCount + arCount);
            for (int i = 0; i < totalRecords && offset < length; i++)
            {
                string rrName;
                if (!SkipDnsName(packet, length, ref offset, out rrName) || offset + 10 > length)
                {
                    break;
                }
                int rrType = (packet[offset] << 8) | packet[offset + 1];
                int rdLength = (packet[offset + 8] << 8) | packet[offset + 9];
                offset += 10;
                if (rdLength < 0 || offset + rdLength > length)
                {
                    break;
                }

                string lowerName = rrName.ToLowerInvariant();
                if (lowerName.Contains("_ipp") || lowerName.Contains("_printer") || lowerName.Contains("_pdl-datastream"))
                {
                    systemHint = HostSystem.NetworkDevice;
                }
                else if (lowerName.Contains("_apple-mobdev") || lowerName.Contains("_companion-link") || lowerName.Contains("_airplay"))
                {
                    if (systemHint == HostSystem.Unknown)
                    {
                        systemHint = HostSystem.MacOrLinux;
                    }
                }

                if (rrType == 1 && candidateHost.Length == 0 && rrName.Length > 0)
                {
                    candidateHost = StripLocalSuffix(rrName);
                }
                else if ((rrType == 12 || rrType == 33) && rdLength > 0)
                {
                    int targetOffset = rrType == 33 ? offset + 6 : offset;
                    if (targetOffset < offset + rdLength)
                    {
                        string target;
                        if (SkipDnsName(packet, length, ref targetOffset, out target) && target.Length > 0)
                        {
                            string lowerTarget = target.ToLowerInvariant();
                            if (lowerTarget.EndsWith(".local", StringComparison.Ordinal) && !lowerTarget.Contains("._"))
                            {
                                candidateHost = StripLocalSuffix(target);
                            }
                        }
                    }
                }

                offset += rdLength;
            }

            hostName = candidateHost;
            return hostName.Length > 0 || systemHint != HostSystem.Unknown;
        }

        internal static bool ParseSsdpResponse(string response, out HostSystem systemHint)
        {
            systemHint = HostSystem.Unknown;
            if (string.IsNullOrEmpty(response))
            {
                return false;
            }

            string lower = response.ToLowerInvariant();
            if (lower.Contains("windows"))
            {
                systemHint = HostSystem.Windows;
            }
            else if (lower.Contains("darwin") || lower.Contains("macos") || lower.Contains("linux") || lower.Contains("synology") || lower.Contains("qnap"))
            {
                systemHint = HostSystem.MacOrLinux;
            }
            else if (lower.Contains("printer") || lower.Contains("internetgatewaydevice") || lower.Contains("wanipconnection") || lower.Contains("router"))
            {
                systemHint = HostSystem.NetworkDevice;
            }
            return true;
        }

        private static byte[] BuildMdnsPtrQuery(string name)
        {
            List<byte> packet = new List<byte>(64);
            packet.AddRange(new byte[] { 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 });
            string[] labels = name.Split('.');
            for (int i = 0; i < labels.Length; i++)
            {
                byte[] bytes = Encoding.UTF8.GetBytes(labels[i]);
                packet.Add((byte)bytes.Length);
                packet.AddRange(bytes);
            }
            packet.Add(0x00);
            // QTYPE PTR (12), QCLASS IN + QU bit (0x8001)
            packet.AddRange(new byte[] { 0x00, 0x0C, 0x80, 0x01 });
            return packet.ToArray();
        }

        private static bool SkipDnsName(byte[] packet, int length, ref int offset, out string name)
        {
            StringBuilder sb = new StringBuilder();
            int pos = offset;
            int jumps = 0;
            bool jumped = false;

            while (pos < length)
            {
                byte len = packet[pos];
                if (len == 0)
                {
                    if (!jumped)
                    {
                        offset = pos + 1;
                    }
                    name = sb.ToString();
                    return true;
                }
                if ((len & 0xC0) == 0xC0)
                {
                    if (pos + 1 >= length || jumps > 8)
                    {
                        name = "";
                        return false;
                    }
                    int ptr = ((len & 0x3F) << 8) | packet[pos + 1];
                    if (ptr >= length)
                    {
                        name = "";
                        return false;
                    }
                    if (!jumped)
                    {
                        offset = pos + 2;
                        jumped = true;
                    }
                    pos = ptr;
                    jumps++;
                    continue;
                }
                if (len > 63 || pos + 1 + len > length)
                {
                    name = "";
                    return false;
                }
                if (sb.Length > 0)
                {
                    sb.Append('.');
                }
                sb.Append(Encoding.UTF8.GetString(packet, pos + 1, len));
                pos += 1 + len;
            }

            name = "";
            return false;
        }

        private static string StripLocalSuffix(string name)
        {
            if (string.IsNullOrEmpty(name))
            {
                return "";
            }
            if (name.EndsWith(".local", StringComparison.OrdinalIgnoreCase))
            {
                return name.Substring(0, name.Length - 6);
            }
            return name;
        }

        private static Socket CreateUdpBroadcastSocket(IPAddress bindAddress, int port)
        {
            Socket socket = null;
            try
            {
                socket = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp);
                socket.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ReuseAddress, true);
                socket.EnableBroadcast = true;
                socket.Bind(new IPEndPoint(bindAddress, port));
                return socket;
            }
            catch
            {
                if (socket != null)
                {
                    try { socket.Close(); } catch { }
                }
                return null;
            }
        }

        private static Socket CreateMulticastListener(IPAddress group, int port)
        {
            Socket socket = null;
            try
            {
                socket = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp);
                socket.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ReuseAddress, true);
                socket.Bind(new IPEndPoint(IPAddress.Any, port));
                socket.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.AddMembership,
                    new MulticastOption(group, IPAddress.Any));
                return socket;
            }
            catch
            {
                if (socket != null)
                {
                    try { socket.Close(); } catch { }
                }
                return null;
            }
        }

        private static void TrySendTo(Socket socket, byte[] data, EndPoint target)
        {
            try
            {
                socket.SendTo(data, target);
            }
            catch
            {
            }
        }

        private static void ReceiveUdpLoop(List<Socket> sockets, int durationMs, CancellationToken token,
            Action<EndPoint, byte[], int> handler)
        {
            if (sockets.Count == 0)
            {
                return;
            }
            Stopwatch watch = Stopwatch.StartNew();
            byte[] buffer = new byte[4096];
            while (!token.IsCancellationRequested && watch.ElapsedMilliseconds < durationMs)
            {
                bool receivedAny = false;
                for (int i = 0; i < sockets.Count; i++)
                {
                    if (token.IsCancellationRequested)
                    {
                        break;
                    }
                    try
                    {
                        if (sockets[i].Available > 0)
                        {
                            EndPoint remote = new IPEndPoint(IPAddress.Any, 0);
                            int len = sockets[i].ReceiveFrom(buffer, ref remote);
                            if (len > 0)
                            {
                                handler(remote, buffer, len);
                            }
                            receivedAny = true;
                        }
                    }
                    catch
                    {
                    }
                }
                if (!receivedAny)
                {
                    Thread.Sleep(25);
                }
            }
        }

        private static void CloseAll(List<Socket> sockets)
        {
            for (int i = 0; i < sockets.Count; i++)
            {
                try
                {
                    sockets[i].Close();
                }
                catch
                {
                }
            }
        }

        private static bool IsSubnetBroadcast(uint address, List<LocalSubnet> subnets)
        {
            if (subnets == null)
            {
                return false;
            }
            for (int i = 0; i < subnets.Count; i++)
            {
                LocalSubnet sub = subnets[i];
                if (sub.Prefix <= 30 && address == (sub.Network | ~sub.Mask))
                {
                    return true;
                }
            }
            return false;
        }

        private static bool IsInLocalSubnet(uint address, List<LocalSubnet> subnets)
        {
            if (subnets == null)
            {
                return false;
            }
            for (int i = 0; i < subnets.Count; i++)
            {
                if ((address & subnets[i].Mask) == subnets[i].Network)
                {
                    return true;
                }
            }
            return false;
        }

        private static string ReadNullTerminatedAscii(byte[] buffer, int offset, int maxLen)
        {
            if (offset < 0 || offset >= buffer.Length)
            {
                return "";
            }
            int limit = Math.Min(buffer.Length, offset + maxLen);
            int end = offset;
            while (end < limit && buffer[end] != 0)
            {
                end++;
            }
            if (end <= offset)
            {
                return "";
            }
            return Encoding.ASCII.GetString(buffer, offset, end - offset).Trim();
        }

        private static string FormatMacBytes(byte[] bytes, int length)
        {
            return FormatMacBytes(bytes, 0, length);
        }

        private static string FormatMacBytes(byte[] bytes, int offset, int length)
        {
            if (bytes == null || offset + length > bytes.Length || length < 6)
            {
                return "";
            }
            bool allZero = true;
            StringBuilder sb = new StringBuilder(17);
            for (int i = 0; i < 6; i++)
            {
                byte b = bytes[offset + i];
                if (b != 0)
                {
                    allZero = false;
                }
                if (i > 0)
                {
                    sb.Append(':');
                }
                sb.Append(b.ToString("X2", CultureInfo.InvariantCulture));
            }
            return allZero ? "" : sb.ToString();
        }

        private static uint ReadUInt32BigEndian(byte[] buffer, int offset)
        {
            return ((uint)buffer[offset] << 24)
                | ((uint)buffer[offset + 1] << 16)
                | ((uint)buffer[offset + 2] << 8)
                | buffer[offset + 3];
        }

        private static uint FromNativeAddress(uint native)
        {
            byte[] bytes = BitConverter.GetBytes(native);
            return FromBytes(bytes);
        }

        private static uint FromBytes(byte[] bytes)
        {
            if (bytes == null || bytes.Length < 4)
            {
                return 0u;
            }
            return ((uint)bytes[0] << 24)
                | ((uint)bytes[1] << 16)
                | ((uint)bytes[2] << 8)
                | bytes[3];
        }

        private static IPAddress ToIPAddress(uint value)
        {
            return new IPAddress(new byte[]
            {
                (byte)(value >> 24),
                (byte)(value >> 16),
                (byte)(value >> 8),
                (byte)value
            });
        }
    }
}
