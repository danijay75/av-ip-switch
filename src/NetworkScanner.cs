using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Globalization;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace EasyIpSwitch
{
    internal enum HostSystem
    {
        Unknown,
        Windows,
        MacOrLinux,
        NetworkDevice
    }

    internal enum ScanPhase
    {
        Discovering,
        ProbingSubnets,
        Scanning
    }

    internal sealed class ScanProgress
    {
        public ScanPhase Phase;
        public int Done;
        public int Total;
        public int Found;
        public bool SmartMode;
    }

    internal sealed class LocalSubnet
    {
        public string AdapterName = "";
        public string Mac = "";
        public uint Network;
        public uint Mask;
        public uint SourceIp;
        public int Prefix;
        public int IfIndex;
    }

    internal sealed class ScanHost
    {
        public uint Address;
        public string Ip = "";
        public string Name = "";
        public string Mac = "";
        public HostSystem System = HostSystem.Unknown;
        public DateTime LastSeenUtc;
        public long RttMs = -1;
        public int Ttl = -1;
        public bool Arp;
        public bool Icmp;
        public DiscoverySources Sources = DiscoverySources.None;

        public void MergeFrom(ScanHost incoming)
        {
            if (incoming == null)
            {
                return;
            }
            if (incoming.Name != null && incoming.Name.Length > 0 && Name.Length == 0)
            {
                Name = incoming.Name;
            }
            if (incoming.Mac != null && incoming.Mac.Length > 0 && Mac.Length == 0)
            {
                Mac = incoming.Mac;
            }
            if (incoming.System != HostSystem.Unknown && System == HostSystem.Unknown)
            {
                System = incoming.System;
            }
            if (incoming.RttMs >= 0 && (RttMs < 0 || incoming.Icmp))
            {
                RttMs = incoming.RttMs;
            }
            if (incoming.Ttl > 0 && (Ttl <= 0 || incoming.Icmp))
            {
                Ttl = incoming.Ttl;
            }
            Arp = Arp || incoming.Arp;
            Icmp = Icmp || incoming.Icmp;
            Sources |= incoming.Sources;
            if (incoming.Arp)
            {
                Sources |= DiscoverySources.Arp;
            }
            if (incoming.Icmp)
            {
                Sources |= DiscoverySources.Icmp;
            }
            if (incoming.LastSeenUtc > LastSeenUtc)
            {
                LastSeenUtc = incoming.LastSeenUtc;
            }
        }
    }

    internal sealed class ScanRequest
    {
        public List<uint> Addresses = new List<uint>();
        public List<ScanRange> Ranges = new List<ScanRange>();
        public List<LocalSubnet> Subnets = new List<LocalSubnet>();
        public bool ResolveNames = true;
        public int TimeoutMs = 300;
        public int Concurrency = 128;
    }

    internal static class NetworkScanner
    {
        private const int SmartExtraSlash24Limit = 16;
        private const int ArpLocalLimit = 1024;

        [DllImport("iphlpapi.dll", ExactSpelling = true)]
        private static extern int SendARP(uint destIp, uint srcIp, byte[] macAddr, ref uint phyAddrLen);

        public static List<LocalSubnet> LocalSubnets(List<AdapterInfo> adapters)
        {
            return LocalSubnets(adapters, false);
        }

        public static List<LocalSubnet> LocalSubnets(List<AdapterInfo> adapters, bool includeApipa)
        {
            List<LocalSubnet> result = new List<LocalSubnet>();
            if (adapters == null)
            {
                return result;
            }

            HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            for (int i = 0; i < adapters.Count; i++)
            {
                AdapterInfo info = adapters[i];
                if (!info.EnabledKnown || !info.Enabled || info.Ip.Length == 0 || info.Mask.Length == 0)
                {
                    continue;
                }

                uint ip;
                uint mask;
                if (!IpUtil.TryParse(info.Ip, out ip) || !IpUtil.TryParse(info.Mask, out mask))
                {
                    continue;
                }
                if (ip == 0u || ip == 0xFFFFFFFFu || (!includeApipa && IpUtil.IsApipa(ip)) || !IpUtil.IsValidMask(mask))
                {
                    continue;
                }

                uint network = ip & mask;
                int prefix = CountBits(mask);
                string key = IpUtil.Format(network) + "/" + prefix.ToString(CultureInfo.InvariantCulture);
                if (!seen.Add(key))
                {
                    continue;
                }

                LocalSubnet subnet = new LocalSubnet();
                subnet.AdapterName = info.Name;
                subnet.Mac = info.Mac;
                subnet.Network = network;
                subnet.Mask = mask;
                subnet.SourceIp = ip;
                subnet.Prefix = prefix;
                result.Add(subnet);
            }
            return result;
        }

        public static string ToCidr(string ipText, string maskText)
        {
            uint ip;
            uint mask;
            if (!IpUtil.TryParse(ipText, out ip) || !IpUtil.TryParse(maskText, out mask))
            {
                return "";
            }
            if (ip == 0u || ip == 0xFFFFFFFFu || IpUtil.IsApipa(ip) || !IpUtil.IsValidMask(mask))
            {
                return "";
            }
            return IpUtil.Format(ip & mask) + "/" + CountBits(mask).ToString(CultureInfo.InvariantCulture);
        }

        public static void Scan(ScanRequest request, CancellationToken token,
            Action<ScanHost> onHost, Action<int, int> onProgress)
        {
            Scan(request, token, onHost, delegate(ScanProgress progress)
            {
                if (onProgress != null)
                {
                    onProgress(progress.Done, progress.Total);
                }
            });
        }

        public static void Scan(ScanRequest request, CancellationToken token,
            Action<ScanHost> onHost, Action<ScanProgress> onProgress)
        {
            if (request == null)
            {
                return;
            }

            // Mode direct par liste explicite d'adresses (tests unitaires / appels legacy)
            if (request.Ranges == null || request.Ranges.Count == 0)
            {
                if (request.Addresses == null || request.Addresses.Count == 0)
                {
                    return;
                }
                RunLegacyAddressScan(request, token, onHost, onProgress);
                return;
            }

            List<ScanRange> mergedRanges = ScanRangeParser.Merge(request.Ranges);
            if (mergedRanges.Count == 0)
            {
                return;
            }

            List<LocalSubnet> subnets = request.Subnets ?? new List<LocalSubnet>();
            LocalDiscovery.ResolveInterfaceIndices(subnets);

            long totalCount = ScanRangeParser.TotalCount(mergedRanges);
            bool smartMode = totalCount > ScanRangeParser.FullActiveThreshold;

            object gate = new object();
            Dictionary<uint, ScanHost> discovered = new Dictionary<uint, ScanHost>();

            Action<ScanHost> recordHost = delegate(ScanHost incoming)
            {
                if (incoming == null)
                {
                    return;
                }
                ScanHost merged;
                lock (gate)
                {
                    if (discovered.TryGetValue(incoming.Address, out merged))
                    {
                        merged.MergeFrom(incoming);
                    }
                    else
                    {
                        merged = incoming;
                        if (merged.Arp)
                        {
                            merged.Sources |= DiscoverySources.Arp;
                        }
                        if (merged.Icmp)
                        {
                            merged.Sources |= DiscoverySources.Icmp;
                        }
                        discovered[incoming.Address] = merged;
                    }
                }
                if (onHost != null)
                {
                    try
                    {
                        onHost(merged);
                    }
                    catch
                    {
                    }
                }
            };

            Func<int> foundCount = delegate
            {
                lock (gate)
                {
                    return discovered.Count;
                }
            };

            if (!smartMode)
            {
                RunFullActiveScan(mergedRanges, totalCount, subnets, request, token,
                    recordHost, foundCount, onProgress);
            }
            else
            {
                RunSmartHybridScan(mergedRanges, subnets, request, token,
                    recordHost, foundCount, discovered, gate, onProgress);
            }
        }

        private static void RunLegacyAddressScan(ScanRequest request, CancellationToken token,
            Action<ScanHost> onHost, Action<ScanProgress> onProgress)
        {
            int total = request.Addresses.Count;
            int done = 0;
            int found = 0;
            ParallelOptions options = new ParallelOptions();
            options.MaxDegreeOfParallelism = Math.Max(1, request.Concurrency);
            options.CancellationToken = token;

            try
            {
                Parallel.ForEach(request.Addresses, options, delegate(uint address)
                {
                    token.ThrowIfCancellationRequested();
                    ScanHost host = null;
                    try
                    {
                        host = ProbeLegacy(address, request, token);
                    }
                    catch
                    {
                        host = null;
                    }

                    if (host != null)
                    {
                        Interlocked.Increment(ref found);
                        if (onHost != null)
                        {
                            try { onHost(host); } catch { }
                        }
                    }

                    int current = Interlocked.Increment(ref done);
                    EmitProgress(onProgress, ScanPhase.Scanning, current, total,
                        VolatileRead(ref found), false);
                });
            }
            catch (OperationCanceledException)
            {
            }
            catch (AggregateException ex)
            {
                if (!(ex.InnerException is OperationCanceledException))
                {
                    throw;
                }
            }
        }

        private static void RunFullActiveScan(List<ScanRange> mergedRanges, long totalCount,
            List<LocalSubnet> subnets, ScanRequest request, CancellationToken token,
            Action<ScanHost> recordHost, Func<int> foundCount, Action<ScanProgress> onProgress)
        {
            List<uint> targets = BuildFullActiveTargets(mergedRanges, subnets, totalCount);
            if (targets.Count == 0)
            {
                // Lancer quand meme une decouverte rapide si aucune cible active retenue
                EmitProgress(onProgress, ScanPhase.Discovering, 0, 1, foundCount(), false);
                LocalDiscovery.Discover(subnets, mergedRanges, 1500, token, recordHost);
                EmitProgress(onProgress, ScanPhase.Scanning, 1, 1, foundCount(), false);
                return;
            }

            // Lancer la decouverte locale en parallele du scan actif
            Thread discoveryThread = new Thread(delegate()
            {
                LocalDiscovery.Discover(subnets, mergedRanges, 1800, token, recordHost);
            });
            discoveryThread.IsBackground = true;
            discoveryThread.Start();

            int pingTimeout = targets.Count > 4096 ? 150 : (targets.Count > 1024 ? 200 : Math.Max(200, request.TimeoutMs));
            int concurrency = targets.Count > 1024 ? 256 : Math.Max(64, request.Concurrency);

            ExecuteActivePhase(targets, subnets, request, pingTimeout, concurrency, false,
                token, recordHost, foundCount, onProgress);

            if (!token.IsCancellationRequested)
            {
                try { discoveryThread.Join(1000); } catch { }
            }
        }

        private static void RunSmartHybridScan(List<ScanRange> mergedRanges, List<LocalSubnet> subnets,
            ScanRequest request, CancellationToken token,
            Action<ScanHost> recordHost, Func<int> foundCount,
            Dictionary<uint, ScanHost> discovered, object gate, Action<ScanProgress> onProgress)
        {
            // Phase 1 : Decouverte locale multi-protocoles (cache ARP, mDNS, SSDP, WS-Discovery, Art-Net, NetBIOS, passif)
            EmitProgress(onProgress, ScanPhase.Discovering, 0, 1, 0, true);
            LocalDiscovery.Discover(subnets, mergedRanges, 2500, token, recordHost);
            if (token.IsCancellationRequested)
            {
                return;
            }
            EmitProgress(onProgress, ScanPhase.Discovering, 1, 1, foundCount(), true);

            // Phase 2 : Sondes sentinelles (.1 et .254) sur les /24 prives pertinents si une passerelle existe
            HashSet<int> allowedIf = new HashSet<int>();
            for (int i = 0; i < subnets.Count; i++)
            {
                if (subnets[i].IfIndex > 0)
                {
                    allowedIf.Add(subnets[i].IfIndex);
                }
            }
            bool hasDefaultGateway;
            List<uint> gateways = LocalDiscovery.ReadRouteGateways(allowedIf, out hasDefaultGateway);
            List<uint> sentinels = BuildSentinelProbes(mergedRanges, subnets, gateways, hasDefaultGateway);
            if (sentinels.Count > 0 && !token.IsCancellationRequested)
            {
                int sentDone = 0;
                EmitProgress(onProgress, ScanPhase.ProbingSubnets, 0, sentinels.Count, foundCount(), true);
                RunAsyncPingBatch(sentinels, 150, 256, token, delegate(uint ip, PingReply reply)
                {
                    if (reply != null && reply.Status == IPStatus.Success)
                    {
                        ScanHost host = BuildIcmpHost(ip, reply, subnets);
                        recordHost(host);
                    }
                    int d = Interlocked.Increment(ref sentDone);
                    if (d == sentinels.Count || (d & 31) == 0)
                    {
                        EmitProgress(onProgress, ScanPhase.ProbingSubnets, d, sentinels.Count, foundCount(), true);
                    }
                });
            }

            if (token.IsCancellationRequested)
            {
                return;
            }

            // Phase 3 : Scan actif cible sur les sous-reseaux locaux et les /24 actives decouverts
            List<uint> discoveredIps;
            lock (gate)
            {
                discoveredIps = new List<uint>(discovered.Keys);
            }

            List<uint> activeTargets = BuildSmartActiveTargets(mergedRanges, subnets, discoveredIps);
            if (activeTargets.Count == 0)
            {
                EmitProgress(onProgress, ScanPhase.Scanning, 1, 1, foundCount(), true);
                return;
            }

            int pingTimeout = activeTargets.Count > 2048 ? 150 : 220;
            int concurrency = activeTargets.Count > 1024 ? 256 : 128;
            ExecuteActivePhase(activeTargets, subnets, request, pingTimeout, concurrency, true,
                token, recordHost, foundCount, onProgress);
        }

        private static void ExecuteActivePhase(List<uint> targets, List<LocalSubnet> subnets,
            ScanRequest request, int pingTimeoutMs, int concurrency, bool smartMode,
            CancellationToken token, Action<ScanHost> recordHost, Func<int> foundCount,
            Action<ScanProgress> onProgress)
        {
            int total = targets.Count;
            int done = 0;
            EmitProgress(onProgress, ScanPhase.Scanning, 0, total, foundCount(), smartMode);

            // Determiner les adresses locales pour la passe ARP
            List<uint> localArpTargets = new List<uint>();
            for (int i = 0; i < targets.Count; i++)
            {
                if (FindSubnet(targets[i], subnets) != null)
                {
                    localArpTargets.Add(targets[i]);
                }
            }

            // Lancer la passe ARP en parallele uniquement si le volume local reste raisonnable (<= 1024)
            // afin d'eviter le blocage 1-2 s par IP morte sur les tres grands sous-reseaux locaux (/16, /8).
            List<uint> arpOnlyAlive = new List<uint>();
            object arpAliveLock = new object();
            Thread arpThread = null;
            if (localArpTargets.Count > 0 && localArpTargets.Count <= ArpLocalLimit)
            {
                arpThread = new Thread(delegate()
                {
                    RunArpBatch(localArpTargets, subnets, 64, token, delegate(ScanHost arpHost)
                    {
                        recordHost(arpHost);
                        if (arpHost != null && arpHost.Name.Length == 0)
                        {
                            lock (arpAliveLock)
                            {
                                arpOnlyAlive.Add(arpHost.Address);
                            }
                        }
                    });
                });
                arpThread.IsBackground = true;
                arpThread.Start();
            }

            ConcurrentQueue<uint> nameResolveQueue = new ConcurrentQueue<uint>();
            HashSet<uint> aliveIps = new HashSet<uint>();
            object aliveLock = new object();

            RunAsyncPingBatch(targets, pingTimeoutMs, concurrency, token, delegate(uint ip, PingReply reply)
            {
                if (reply != null && reply.Status == IPStatus.Success)
                {
                    ScanHost host = BuildIcmpHost(ip, reply, subnets);
                    recordHost(host);
                    lock (aliveLock)
                    {
                        if (aliveIps.Add(ip))
                        {
                            nameResolveQueue.Enqueue(ip);
                        }
                    }
                }

                int d = Interlocked.Increment(ref done);
                if (d == total || (d & 15) == 0)
                {
                    EmitProgress(onProgress, ScanPhase.Scanning, d, total, foundCount(), smartMode);
                }
            });

            if (arpThread != null && !token.IsCancellationRequested)
            {
                try { arpThread.Join(); } catch { }
            }

            // Enrichir les hotes repondus (MAC via ARP si sur sous-reseau local + resolution de nom)
            if (!token.IsCancellationRequested)
            {
                List<uint> toEnrich = new List<uint>();
                uint item;
                while (nameResolveQueue.TryDequeue(out item))
                {
                    toEnrich.Add(item);
                }
                lock (arpAliveLock)
                {
                    for (int i = 0; i < arpOnlyAlive.Count; i++)
                    {
                        uint arpIp = arpOnlyAlive[i];
                        lock (aliveLock)
                        {
                            if (aliveIps.Add(arpIp))
                            {
                                toEnrich.Add(arpIp);
                            }
                        }
                    }
                }

                if (toEnrich.Count > 0)
                {
                    EnrichAliveHosts(toEnrich, subnets, request.ResolveNames, token, recordHost);
                }
            }

            EmitProgress(onProgress, ScanPhase.Scanning, total, total, foundCount(), smartMode);
        }

        private static void EnrichAliveHosts(List<uint> ips, List<LocalSubnet> subnets, bool resolveNames,
            CancellationToken token, Action<ScanHost> recordHost)
        {
            ParallelOptions options = new ParallelOptions();
            options.MaxDegreeOfParallelism = 32;
            options.CancellationToken = token;

            try
            {
                Parallel.ForEach(ips, options, delegate(uint address)
                {
                    token.ThrowIfCancellationRequested();
                    LocalSubnet local = FindSubnet(address, subnets);
                    string mac = "";
                    bool arp = false;
                    if (local != null)
                    {
                        if (local.SourceIp == address && local.Mac.Length > 0)
                        {
                            mac = IpUtil.FormatMac(local.Mac);
                            arp = true;
                        }
                        else
                        {
                            arp = TryArp(address, local.SourceIp, out mac);
                        }
                    }

                    string name = "";
                    if (resolveNames && !token.IsCancellationRequested)
                    {
                        name = local != null && local.SourceIp == address
                            ? Environment.MachineName
                            : ResolveName(IpUtil.Format(address));
                    }

                    if (arp || name.Length > 0)
                    {
                        ScanHost patch = new ScanHost();
                        patch.Address = address;
                        patch.Ip = IpUtil.Format(address);
                        patch.Mac = mac;
                        patch.Arp = arp;
                        patch.Name = name;
                        patch.Sources = arp ? DiscoverySources.Arp : DiscoverySources.None;
                        patch.LastSeenUtc = DateTime.UtcNow;
                        recordHost(patch);
                    }
                });
            }
            catch (OperationCanceledException)
            {
            }
            catch (AggregateException)
            {
            }
        }

        private static void RunArpBatch(List<uint> targets, List<LocalSubnet> subnets, int concurrency,
            CancellationToken token, Action<ScanHost> onArpFound)
        {
            ParallelOptions options = new ParallelOptions();
            options.MaxDegreeOfParallelism = Math.Max(1, concurrency);
            options.CancellationToken = token;

            try
            {
                Parallel.ForEach(targets, options, delegate(uint address)
                {
                    token.ThrowIfCancellationRequested();
                    LocalSubnet local = FindSubnet(address, subnets);
                    if (local == null)
                    {
                        return;
                    }

                    if (local.SourceIp == address)
                    {
                        ScanHost self = new ScanHost();
                        self.Address = address;
                        self.Ip = IpUtil.Format(address);
                        self.Name = Environment.MachineName;
                        self.Mac = IpUtil.FormatMac(local.Mac);
                        self.System = HostSystem.Windows;
                        self.Arp = true;
                        self.Sources = DiscoverySources.Arp;
                        self.LastSeenUtc = DateTime.UtcNow;
                        onArpFound(self);
                        return;
                    }

                    string mac;
                    if (TryArp(address, local.SourceIp, out mac))
                    {
                        ScanHost host = new ScanHost();
                        host.Address = address;
                        host.Ip = IpUtil.Format(address);
                        host.Mac = mac;
                        host.Arp = true;
                        host.Sources = DiscoverySources.Arp;
                        host.LastSeenUtc = DateTime.UtcNow;
                        onArpFound(host);
                    }
                });
            }
            catch (OperationCanceledException)
            {
            }
            catch (AggregateException)
            {
            }
        }

        private static void RunAsyncPingBatch(List<uint> targets, int timeoutMs, int concurrency,
            CancellationToken token, Action<uint, PingReply> onResult)
        {
            if (targets == null || targets.Count == 0 || token.IsCancellationRequested)
            {
                return;
            }

            ConcurrentQueue<uint> queue = new ConcurrentQueue<uint>(targets);
            int workerCount = Math.Min(Math.Max(1, concurrency), targets.Count);
            int remaining = workerCount;
            using (ManualResetEventSlim finished = new ManualResetEventSlim(false))
            {
                Action startNext = null;
                startNext = delegate()
                {
                    uint ip;
                    if (token.IsCancellationRequested || !queue.TryDequeue(out ip))
                    {
                        if (Interlocked.Decrement(ref remaining) == 0)
                        {
                            finished.Set();
                        }
                        return;
                    }

                    TryPingAsync(ip, timeoutMs, token).ContinueWith(delegate(Task<PingReply> task)
                    {
                        PingReply reply = task.Status == TaskStatus.RanToCompletion ? task.Result : null;
                        try
                        {
                            onResult(ip, reply);
                        }
                        catch
                        {
                        }
                        startNext();
                    }, TaskContinuationOptions.ExecuteSynchronously);
                };

                for (int i = 0; i < workerCount; i++)
                {
                    startNext();
                }

                try
                {
                    finished.Wait(token);
                }
                catch (OperationCanceledException)
                {
                }
            }
        }

        private static Task<PingReply> TryPingAsync(uint address, int timeoutMs, CancellationToken token)
        {
            TaskCompletionSource<PingReply> tcs = new TaskCompletionSource<PingReply>();
            if (token.IsCancellationRequested)
            {
                tcs.TrySetResult(null);
                return tcs.Task;
            }

            Ping ping = new Ping();
            int disposedFlag = 0;
            CancellationTokenRegistration cancelReg = default(CancellationTokenRegistration);
            Timer guardTimer = null;

            Action cleanup = delegate()
            {
                try { cancelReg.Dispose(); } catch { }
                if (guardTimer != null)
                {
                    try { guardTimer.Dispose(); } catch { }
                }
                if (Interlocked.Exchange(ref disposedFlag, 1) == 0)
                {
                    try { ping.Dispose(); } catch { }
                }
            };

            ping.PingCompleted += delegate(object sender, PingCompletedEventArgs e)
            {
                PingReply reply = (!e.Cancelled && e.Error == null) ? e.Reply : null;
                tcs.TrySetResult(reply);
                cleanup();
            };

            cancelReg = token.Register(delegate()
            {
                try { ping.SendAsyncCancel(); } catch { }
                tcs.TrySetResult(null);
            });

            int clampedTimeout = Math.Max(100, timeoutMs);
            guardTimer = new Timer(delegate(object state)
            {
                try { ping.SendAsyncCancel(); } catch { }
                tcs.TrySetResult(null);
            }, null, clampedTimeout + 300, Timeout.Infinite);

            try
            {
                ping.SendAsync(ToAddress(address), clampedTimeout, null);
            }
            catch
            {
                tcs.TrySetResult(null);
                cleanup();
            }

            return tcs.Task;
        }

        private static ScanHost BuildIcmpHost(uint address, PingReply reply, List<LocalSubnet> subnets)
        {
            ScanHost host = new ScanHost();
            host.Address = address;
            host.Ip = IpUtil.Format(address);
            host.Icmp = true;
            host.Sources = DiscoverySources.Icmp;
            host.LastSeenUtc = DateTime.UtcNow;
            host.RttMs = reply.RoundtripTime;
            if (reply.Options != null)
            {
                host.Ttl = reply.Options.Ttl;
            }

            LocalSubnet local = FindSubnet(address, subnets);
            if (local != null && local.SourceIp == address)
            {
                host.Name = Environment.MachineName;
                host.System = HostSystem.Windows;
                if (local.Mac.Length > 0)
                {
                    host.Mac = IpUtil.FormatMac(local.Mac);
                }
            }
            else
            {
                host.System = SystemFromTtl(host.Ttl, true);
            }
            return host;
        }

        internal static List<uint> BuildFullActiveTargets(List<ScanRange> mergedRanges,
            List<LocalSubnet> subnets, long totalCount)
        {
            List<uint> localFirst = new List<uint>();
            List<uint> others = new List<uint>();
            if (mergedRanges == null || mergedRanges.Count == 0)
            {
                return localFirst;
            }

            bool filterPublic = totalCount > ScanRangeParser.PublicFilterThreshold;
            HashSet<uint> seen = new HashSet<uint>();

            for (int i = 0; i < mergedRanges.Count; i++)
            {
                ScanRange range = mergedRanges[i];
                uint value = range.Start;
                while (true)
                {
                    if (!ScanRangeParser.IsMulticastOrReserved(value) && !IsSubnetBoundary(value, subnets))
                    {
                        bool inLocal = FindSubnet(value, subnets) != null;
                        if ((!filterPublic || inLocal || ScanRangeParser.IsPrivateOrLinkLocal(value))
                            && seen.Add(value))
                        {
                            if (inLocal)
                            {
                                localFirst.Add(value);
                            }
                            else
                            {
                                others.Add(value);
                            }
                        }
                    }
                    if (value == range.End)
                    {
                        break;
                    }
                    value++;
                }
            }

            localFirst.AddRange(others);
            return localFirst;
        }

        internal static List<uint> BuildSentinelProbes(List<ScanRange> mergedRanges, List<LocalSubnet> subnets,
            List<uint> gateways, bool hasDefaultGateway)
        {
            List<uint> probes = new List<uint>();
            if (mergedRanges == null || mergedRanges.Count == 0)
            {
                return probes;
            }

            HashSet<uint> seen = new HashSet<uint>();
            if (gateways != null)
            {
                for (int i = 0; i < gateways.Count; i++)
                {
                    uint gw = gateways[i];
                    if (ScanRangeParser.Contains(mergedRanges, gw) && FindSubnet(gw, subnets) == null && seen.Add(gw))
                    {
                        probes.Add(gw);
                    }
                }
            }

            bool hasLargeLocal = false;
            if (subnets != null)
            {
                for (int i = 0; i < subnets.Count; i++)
                {
                    if (subnets[i].Prefix < 24)
                    {
                        hasLargeLocal = true;
                        break;
                    }
                }
            }

            if (!hasDefaultGateway && !hasLargeLocal)
            {
                return probes;
            }

            // 192.168.0..255.{1, 254}
            for (int c = 0; c <= 255; c++)
            {
                uint net = ((uint)192 << 24) | ((uint)168 << 16) | ((uint)c << 8);
                AddSentinelPair(net, mergedRanges, subnets, seen, probes);
            }
            // 10.0.0..31.{1, 254}
            for (int c = 0; c <= 31; c++)
            {
                uint net = ((uint)10 << 24) | ((uint)c << 8);
                AddSentinelPair(net, mergedRanges, subnets, seen, probes);
            }
            // 10.1..20.{0, 1}.{1, 254}
            for (int b = 1; b <= 20; b++)
            {
                AddSentinelPair(((uint)10 << 24) | ((uint)b << 16), mergedRanges, subnets, seen, probes);
                AddSentinelPair(((uint)10 << 24) | ((uint)b << 16) | (1u << 8), mergedRanges, subnets, seen, probes);
            }
            // 172.16..31.{0, 1}.{1, 254}
            for (int b = 16; b <= 31; b++)
            {
                AddSentinelPair(((uint)172 << 24) | ((uint)b << 16), mergedRanges, subnets, seen, probes);
                AddSentinelPair(((uint)172 << 24) | ((uint)b << 16) | (1u << 8), mergedRanges, subnets, seen, probes);
            }

            return probes;
        }

        private static void AddSentinelPair(uint slash24Net, List<ScanRange> mergedRanges,
            List<LocalSubnet> subnets, HashSet<uint> seen, List<uint> probes)
        {
            uint first = slash24Net | 1u;
            uint last = slash24Net | 254u;
            if (ScanRangeParser.Contains(mergedRanges, first) && FindSubnet(first, subnets) == null && seen.Add(first))
            {
                probes.Add(first);
            }
            if (ScanRangeParser.Contains(mergedRanges, last) && FindSubnet(last, subnets) == null && seen.Add(last))
            {
                probes.Add(last);
            }
        }

        internal static List<uint> BuildSmartActiveTargets(List<ScanRange> mergedRanges,
            List<LocalSubnet> subnets, List<uint> discoveredAddresses)
        {
            List<uint> targets = new List<uint>();
            if (mergedRanges == null || mergedRanges.Count == 0)
            {
                return targets;
            }

            HashSet<uint> seen = new HashSet<uint>();

            // 1. Toutes les adresses deja decouvertes dans la plage demandee
            if (discoveredAddresses != null)
            {
                for (int i = 0; i < discoveredAddresses.Count; i++)
                {
                    uint ip = discoveredAddresses[i];
                    if (!ScanRangeParser.IsMulticastOrReserved(ip) && (ip >> 24) != 127u
                        && ScanRangeParser.Contains(mergedRanges, ip) && seen.Add(ip))
                    {
                        targets.Add(ip);
                    }
                }
            }

            // 2. Sous-reseaux locaux intersectant la plage
            if (subnets != null)
            {
                for (int i = 0; i < subnets.Count; i++)
                {
                    LocalSubnet sub = subnets[i];
                    if (sub.Prefix >= 20)
                    {
                        uint start = sub.Prefix >= 31 ? sub.Network : sub.Network + 1u;
                        uint end = sub.Prefix >= 31 ? (sub.Network | ~sub.Mask) : ((sub.Network | ~sub.Mask) - 1u);
                        AddIntersectedRange(start, end, mergedRanges, seen, targets);
                    }
                    else
                    {
                        uint local24 = sub.SourceIp & 0xFFFFFF00u;
                        AddIntersectedRange(local24 + 1u, local24 + 254u, mergedRanges, seen, targets);
                    }
                }
            }

            // 3. /24 prives ou locaux contenant des hotes decouverts (plafonne a 16 /24)
            if (discoveredAddresses != null)
            {
                HashSet<uint> expanded24 = new HashSet<uint>();
                for (int i = 0; i < discoveredAddresses.Count && expanded24.Count < SmartExtraSlash24Limit; i++)
                {
                    uint ip = discoveredAddresses[i];
                    if (ScanRangeParser.IsMulticastOrReserved(ip) || (ip >> 24) == 127u)
                    {
                        continue;
                    }
                    if (!ScanRangeParser.IsPrivateOrLinkLocal(ip) && FindSubnet(ip, subnets) == null)
                    {
                        continue;
                    }

                    uint net24 = ip & 0xFFFFFF00u;
                    if (!expanded24.Add(net24))
                    {
                        continue;
                    }
                    AddIntersectedRange(net24 + 1u, net24 + 254u, mergedRanges, seen, targets);
                }
            }

            return targets;
        }

        private static void AddIntersectedRange(uint start, uint end, List<ScanRange> mergedRanges,
            HashSet<uint> seen, List<uint> targets)
        {
            if (start > end)
            {
                return;
            }
            for (int i = 0; i < mergedRanges.Count; i++)
            {
                ScanRange r = mergedRanges[i];
                uint lo = Math.Max(start, r.Start);
                uint hi = Math.Min(end, r.End);
                if (lo > hi)
                {
                    continue;
                }
                uint v = lo;
                while (true)
                {
                    if (!ScanRangeParser.IsMulticastOrReserved(v) && seen.Add(v))
                    {
                        targets.Add(v);
                    }
                    if (v == hi)
                    {
                        break;
                    }
                    v++;
                }
            }
        }

        private static bool IsSubnetBoundary(uint address, List<LocalSubnet> subnets)
        {
            if (subnets == null)
            {
                return false;
            }
            for (int i = 0; i < subnets.Count; i++)
            {
                LocalSubnet sub = subnets[i];
                if (sub.Prefix <= 30)
                {
                    uint bcast = sub.Network | ~sub.Mask;
                    if (address == sub.Network || address == bcast)
                    {
                        return true;
                    }
                }
            }
            return false;
        }

        private static void EmitProgress(Action<ScanProgress> onProgress, ScanPhase phase,
            int done, int total, int found, bool smartMode)
        {
            if (onProgress == null)
            {
                return;
            }
            try
            {
                ScanProgress p = new ScanProgress();
                p.Phase = phase;
                p.Done = done;
                p.Total = total;
                p.Found = found;
                p.SmartMode = smartMode;
                onProgress(p);
            }
            catch
            {
            }
        }

        private static int VolatileRead(ref int value)
        {
            return Thread.VolatileRead(ref value);
        }

        private static ScanHost ProbeLegacy(uint address, ScanRequest request, CancellationToken token)
        {
            string ip = IpUtil.Format(address);
            LocalSubnet local = FindSubnet(address, request.Subnets);

            string mac = "";
            bool arp = TryArp(address, local == null ? 0u : local.SourceIp, out mac);
            PingReply reply = TryPingSync(address, request.TimeoutMs);
            bool icmp = reply != null && reply.Status == IPStatus.Success;

            if (!arp && !icmp)
            {
                return null;
            }

            ScanHost host = new ScanHost();
            host.Address = address;
            host.Ip = ip;
            host.Mac = mac;
            host.Arp = arp;
            host.Icmp = icmp;
            host.Sources = (arp ? DiscoverySources.Arp : DiscoverySources.None)
                | (icmp ? DiscoverySources.Icmp : DiscoverySources.None);
            host.LastSeenUtc = DateTime.UtcNow;

            if (icmp)
            {
                host.RttMs = reply.RoundtripTime;
                if (reply.Options != null)
                {
                    host.Ttl = reply.Options.Ttl;
                }
            }

            bool isLocal = local != null && local.SourceIp == address;
            if (isLocal)
            {
                host.Name = Environment.MachineName;
                host.System = HostSystem.Windows;
                if (host.Mac.Length == 0 && local.Mac.Length > 0)
                {
                    host.Mac = IpUtil.FormatMac(local.Mac);
                }
            }
            else
            {
                if (request.ResolveNames && !token.IsCancellationRequested)
                {
                    host.Name = ResolveName(ip);
                }
                host.System = SystemFromTtl(host.Ttl, icmp);
            }
            return host;
        }

        private static LocalSubnet FindSubnet(uint address, List<LocalSubnet> subnets)
        {
            if (subnets == null)
            {
                return null;
            }
            for (int i = 0; i < subnets.Count; i++)
            {
                LocalSubnet subnet = subnets[i];
                if ((address & subnet.Mask) == subnet.Network)
                {
                    return subnet;
                }
            }
            return null;
        }

        private static bool TryArp(uint address, uint source, out string mac)
        {
            mac = "";
            byte[] bytes = new byte[6];
            uint length = (uint)bytes.Length;
            try
            {
                int result = SendARP(ToNativeAddress(address), ToNativeAddress(source), bytes, ref length);
                if (result != 0 || length < 6)
                {
                    return false;
                }

                bool empty = true;
                StringBuilder builder = new StringBuilder(17);
                for (int i = 0; i < 6; i++)
                {
                    if (bytes[i] != 0)
                    {
                        empty = false;
                    }
                    if (i > 0)
                    {
                        builder.Append(':');
                    }
                    builder.Append(bytes[i].ToString("X2", CultureInfo.InvariantCulture));
                }
                if (empty)
                {
                    return false;
                }
                mac = builder.ToString();
                return true;
            }
            catch
            {
                return false;
            }
        }

        private static PingReply TryPingSync(uint address, int timeoutMs)
        {
            try
            {
                using (Ping ping = new Ping())
                {
                    return ping.Send(ToAddress(address), Math.Max(100, timeoutMs));
                }
            }
            catch
            {
                return null;
            }
        }

        private static string ResolveName(string ip)
        {
            string name = NetBios.Query(ip, 250);
            if (name.Length > 0)
            {
                return name;
            }
            return ReverseDns(ip);
        }

        private static string ReverseDns(string ip)
        {
            try
            {
                IPAddress address = IPAddress.Parse(ip);
                Task<IPHostEntry> task = Task.Factory.StartNew<IPHostEntry>(delegate
                {
                    return Dns.GetHostEntry(address);
                });
                if (!task.Wait(800))
                {
                    return "";
                }

                string host = task.Result == null ? "" : task.Result.HostName;
                if (string.IsNullOrEmpty(host) || string.Equals(host, ip, StringComparison.OrdinalIgnoreCase))
                {
                    return "";
                }
                int dot = host.IndexOf('.');
                return dot > 0 ? host.Substring(0, dot) : host;
            }
            catch
            {
                return "";
            }
        }

        private static HostSystem SystemFromTtl(int ttl, bool icmp)
        {
            if (!icmp || ttl <= 0)
            {
                return HostSystem.Unknown;
            }
            if (ttl >= 200)
            {
                return HostSystem.NetworkDevice;
            }
            if (ttl >= 100)
            {
                return HostSystem.Windows;
            }
            if (ttl >= 32)
            {
                return HostSystem.MacOrLinux;
            }
            return HostSystem.Unknown;
        }

        private static IPAddress ToAddress(uint value)
        {
            return new IPAddress(new byte[]
            {
                (byte)(value >> 24),
                (byte)(value >> 16),
                (byte)(value >> 8),
                (byte)value
            });
        }

        internal static uint ToNativeAddress(uint value)
        {
            byte[] bytes = new byte[]
            {
                (byte)(value >> 24),
                (byte)(value >> 16),
                (byte)(value >> 8),
                (byte)value
            };
            return BitConverter.ToUInt32(bytes, 0);
        }

        private static int CountBits(uint value)
        {
            int count = 0;
            while (value != 0u)
            {
                count += (int)(value & 1u);
                value >>= 1;
            }
            return count;
        }
    }
}
