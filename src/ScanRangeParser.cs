using System;
using System.Collections.Generic;
using System.Globalization;

namespace EasyIpSwitch
{
    internal enum ScanRangeParseError
    {
        None,
        Empty,
        InvalidToken,
        InvalidPrefix,
        StartAfterEnd,
        RangeTooLarge,
        TotalTooLarge
    }

    internal sealed class ScanRange
    {
        public uint Start;
        public uint End;

        public long Count
        {
            get { return (long)End - (long)Start + 1L; }
        }

        public bool Contains(uint address)
        {
            return address >= Start && address <= End;
        }
    }

    /// <summary>
    /// Analyse les plages de scan : préfixes numériques (192, 192.168, 192.168.1),
    /// intervalles de préfixes ou d'adresses (0-255, 10-192, 192.168.0-10, 192.168.1.10-50),
    /// CIDR (192.168.1.0/24, 192/8), wildcards (192.168.*.*) et listes séparées par des virgules.
    /// </summary>
    internal static class ScanRangeParser
    {
        public const long FullActiveThreshold = 65536L;
        public const long PublicFilterThreshold = 4096L;
        public const int MaxAddressesPerRange = 65536;
        public const int MaxAddressesTotal = 65536;
        public const int WarningThreshold = 4096;

        public static bool TryParse(string text, out List<ScanRange> ranges,
            out ScanRangeParseError error, out string token)
        {
            ranges = new List<ScanRange>();
            error = ScanRangeParseError.None;
            token = "";

            if (text == null || text.Trim().Length == 0)
            {
                error = ScanRangeParseError.Empty;
                return false;
            }

            string[] parts = text.Split(new char[] { ',', ';' }, StringSplitOptions.RemoveEmptyEntries);
            if (parts.Length == 0)
            {
                error = ScanRangeParseError.Empty;
                return false;
            }

            for (int i = 0; i < parts.Length; i++)
            {
                string part = parts[i].Trim();
                if (part.Length == 0)
                {
                    continue;
                }

                ScanRange range;
                if (!TryParsePart(part, out range, out error))
                {
                    token = part;
                    ranges.Clear();
                    return false;
                }

                ranges.Add(range);
            }

            if (ranges.Count == 0)
            {
                error = ScanRangeParseError.Empty;
                return false;
            }
            return true;
        }

        private static bool TryParsePart(string part, out ScanRange range, out ScanRangeParseError error)
        {
            range = new ScanRange();
            error = ScanRangeParseError.None;

            int slash = part.IndexOf('/');
            if (slash >= 0)
            {
                if (slash != part.LastIndexOf('/'))
                {
                    error = ScanRangeParseError.InvalidToken;
                    return false;
                }

                string addressText = part.Substring(0, slash).Trim();
                string prefixText = part.Substring(slash + 1).Trim();
                uint address;
                if (!IpUtil.TryParse(addressText, out address))
                {
                    byte[] octets;
                    int count;
                    bool hasWildcardOrDot;
                    if (!TryParsePrefix(addressText, out octets, out count, out hasWildcardOrDot) || count == 0)
                    {
                        error = ScanRangeParseError.InvalidToken;
                        return false;
                    }
                    address = PackMin(octets, count);
                }

                int prefix;
                if (!int.TryParse(prefixText, NumberStyles.None, CultureInfo.InvariantCulture, out prefix)
                    || prefix < 0 || prefix > 32)
                {
                    error = ScanRangeParseError.InvalidPrefix;
                    return false;
                }

                uint mask = prefix == 0 ? 0u : 0xFFFFFFFFu << (32 - prefix);
                uint network = address & mask;
                uint broadcast = network | ~mask;
                if (prefix >= 31 || prefix <= 1)
                {
                    range.Start = network;
                    range.End = broadcast;
                }
                else
                {
                    range.Start = network + 1u;
                    range.End = broadcast - 1u;
                }
                return range.Start <= range.End;
            }

            string leftText;
            string rightText;
            if (TrySplitRange(part, out leftText, out rightText))
            {
                byte[] leftOctets;
                int leftCount;
                bool leftWild;
                if (!TryParsePrefix(leftText, out leftOctets, out leftCount, out leftWild) || leftCount == 0)
                {
                    error = ScanRangeParseError.InvalidToken;
                    return false;
                }

                byte[] rightOctets;
                int rightCount;
                bool rightWild;
                if (!TryParsePrefix(rightText, out rightOctets, out rightCount, out rightWild) || rightCount == 0)
                {
                    error = ScanRangeParseError.InvalidToken;
                    return false;
                }

                uint start = PackMin(leftOctets, leftCount);
                uint end;
                if (rightCount == 1 && !rightWild && leftCount > 1)
                {
                    byte[] combined = new byte[4];
                    for (int i = 0; i < leftCount - 1; i++)
                    {
                        combined[i] = leftOctets[i];
                    }
                    combined[leftCount - 1] = rightOctets[0];
                    for (int i = leftCount; i < 4; i++)
                    {
                        combined[i] = 255;
                    }
                    end = PackBytes(combined);
                }
                else
                {
                    end = PackMax(rightOctets, rightCount);
                }

                if (start > end)
                {
                    error = ScanRangeParseError.StartAfterEnd;
                    return false;
                }

                range.Start = start;
                range.End = end;
                return true;
            }

            if (part == "*")
            {
                range.Start = 0u;
                range.End = 0xFFFFFFFFu;
                return true;
            }

            byte[] singleOctets;
            int singleCount;
            bool singleWild;
            if (!TryParsePrefix(part, out singleOctets, out singleCount, out singleWild) || singleCount == 0)
            {
                error = ScanRangeParseError.InvalidToken;
                return false;
            }

            if (singleCount == 4 && !singleWild)
            {
                uint single = PackBytes(singleOctets);
                if (single == 0u || single == 0xFFFFFFFFu)
                {
                    error = ScanRangeParseError.InvalidToken;
                    return false;
                }
                range.Start = single;
                range.End = single;
                return true;
            }

            range.Start = PackMin(singleOctets, singleCount);
            range.End = PackMax(singleOctets, singleCount);
            return true;
        }

        private static bool TrySplitRange(string part, out string left, out string right)
        {
            left = "";
            right = "";

            string[] separators = new string[] { "..", "-", "\u2013", " \u00e0 ", " to ", " bis ", " a " };
            for (int i = 0; i < separators.Length; i++)
            {
                string sep = separators[i];
                int index = part.IndexOf(sep, StringComparison.OrdinalIgnoreCase);
                if (index >= 0)
                {
                    if (part.IndexOf(sep, index + sep.Length, StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        return false;
                    }
                    left = part.Substring(0, index).Trim();
                    right = part.Substring(index + sep.Length).Trim();
                    return left.Length > 0 && right.Length > 0;
                }
            }
            return false;
        }

        internal static bool TryParsePrefix(string text, out byte[] octets, out int count, out bool hasWildcardOrDot)
        {
            octets = new byte[4];
            count = 0;
            hasWildcardOrDot = false;

            if (string.IsNullOrEmpty(text))
            {
                return false;
            }

            string trimmed = text.Trim();
            if (trimmed.Length == 0)
            {
                return false;
            }

            if (trimmed.EndsWith(".", StringComparison.Ordinal))
            {
                hasWildcardOrDot = true;
                trimmed = trimmed.Substring(0, trimmed.Length - 1);
                if (trimmed.Length == 0)
                {
                    return false;
                }
            }

            string[] segments = trimmed.Split('.');
            if (segments.Length == 0 || segments.Length > 4)
            {
                return false;
            }

            bool seenWildcard = false;
            for (int i = 0; i < segments.Length; i++)
            {
                string segment = segments[i].Trim();
                if (segment.Length == 0)
                {
                    return false;
                }
                if (segment == "*")
                {
                    seenWildcard = true;
                    hasWildcardOrDot = true;
                    continue;
                }
                if (seenWildcard)
                {
                    return false;
                }

                if (segment.Length > 3)
                {
                    return false;
                }
                int value = 0;
                for (int j = 0; j < segment.Length; j++)
                {
                    char c = segment[j];
                    if (c < '0' || c > '9')
                    {
                        return false;
                    }
                    value = value * 10 + (c - '0');
                }
                if (value > 255)
                {
                    return false;
                }
                octets[count] = (byte)value;
                count++;
            }

            return count > 0;
        }

        private static uint PackMin(byte[] octets, int count)
        {
            byte[] full = new byte[4];
            for (int i = 0; i < count; i++)
            {
                full[i] = octets[i];
            }
            return PackBytes(full);
        }

        private static uint PackMax(byte[] octets, int count)
        {
            byte[] full = new byte[4];
            for (int i = 0; i < 4; i++)
            {
                full[i] = i < count ? octets[i] : (byte)255;
            }
            return PackBytes(full);
        }

        private static uint PackBytes(byte[] bytes)
        {
            return ((uint)bytes[0] << 24)
                | ((uint)bytes[1] << 16)
                | ((uint)bytes[2] << 8)
                | bytes[3];
        }

        public static List<ScanRange> Merge(List<ScanRange> ranges)
        {
            List<ScanRange> merged = new List<ScanRange>();
            if (ranges == null || ranges.Count == 0)
            {
                return merged;
            }

            List<ScanRange> sorted = new List<ScanRange>(ranges.Count);
            for (int i = 0; i < ranges.Count; i++)
            {
                ScanRange item = ranges[i];
                if (item != null && item.Start <= item.End)
                {
                    ScanRange copy = new ScanRange();
                    copy.Start = item.Start;
                    copy.End = item.End;
                    sorted.Add(copy);
                }
            }
            if (sorted.Count == 0)
            {
                return merged;
            }

            sorted.Sort(delegate(ScanRange a, ScanRange b)
            {
                int cmp = a.Start.CompareTo(b.Start);
                return cmp != 0 ? cmp : a.End.CompareTo(b.End);
            });

            ScanRange current = sorted[0];
            for (int i = 1; i < sorted.Count; i++)
            {
                ScanRange next = sorted[i];
                if ((long)next.Start <= (long)current.End + 1L)
                {
                    if (next.End > current.End)
                    {
                        current.End = next.End;
                    }
                }
                else
                {
                    merged.Add(current);
                    current = next;
                }
            }
            merged.Add(current);
            return merged;
        }

        public static long TotalCount(List<ScanRange> ranges)
        {
            List<ScanRange> merged = Merge(ranges);
            long total = 0;
            for (int i = 0; i < merged.Count; i++)
            {
                total += merged[i].Count;
            }
            return total;
        }

        public static bool IsSmartMode(List<ScanRange> ranges)
        {
            return TotalCount(ranges) > FullActiveThreshold;
        }

        public static bool Contains(List<ScanRange> ranges, uint address)
        {
            if (address == 0u || address == 0xFFFFFFFFu || ranges == null)
            {
                return false;
            }
            for (int i = 0; i < ranges.Count; i++)
            {
                if (ranges[i].Contains(address))
                {
                    return true;
                }
            }
            return false;
        }

        public static bool IsPrivateOrLinkLocal(uint address)
        {
            byte first = (byte)(address >> 24);
            byte second = (byte)(address >> 16);
            if (first == 10 || first == 127)
            {
                return true;
            }
            if (first == 192 && second == 168)
            {
                return true;
            }
            if (first == 172 && second >= 16 && second <= 31)
            {
                return true;
            }
            if (first == 169 && second == 254)
            {
                return true;
            }
            if (first == 100 && second >= 64 && second <= 127)
            {
                return true;
            }
            return false;
        }

        public static bool IsMulticastOrReserved(uint address)
        {
            return address == 0u || address == 0xFFFFFFFFu || address >= 0xE0000000u;
        }

        public static string FormatDefaultRange(string ipText, string maskText, bool includeApipa)
        {
            uint ip;
            uint mask;
            if (!IpUtil.TryParse(ipText, out ip) || !IpUtil.TryParse(maskText, out mask))
            {
                return "";
            }
            if (ip == 0u || ip == 0xFFFFFFFFu || !IpUtil.IsValidMask(mask))
            {
                return "";
            }
            if (!includeApipa && IpUtil.IsApipa(ip))
            {
                return "";
            }

            uint network = ip & mask;
            int prefix = 0;
            uint m = mask;
            while (m != 0u)
            {
                prefix += (int)(m & 1u);
                m >>= 1;
            }

            if (prefix == 24)
            {
                return string.Format(CultureInfo.InvariantCulture, "{0}.{1}.{2}",
                    (network >> 24) & 255, (network >> 16) & 255, (network >> 8) & 255);
            }
            if (prefix == 16)
            {
                return string.Format(CultureInfo.InvariantCulture, "{0}.{1}",
                    (network >> 24) & 255, (network >> 16) & 255);
            }
            if (prefix == 8)
            {
                return ((network >> 24) & 255).ToString(CultureInfo.InvariantCulture);
            }
            return IpUtil.Format(network) + "/" + prefix.ToString(CultureInfo.InvariantCulture);
        }

        /// <summary>
        /// Développe les plages en adresses uniques, dans l'ordre, en ignorant
        /// 0.0.0.0 et 255.255.255.255 (plafonné au seuil de scan complet).
        /// </summary>
        public static List<uint> Expand(List<ScanRange> ranges)
        {
            List<uint> addresses = new List<uint>();
            if (ranges == null || ranges.Count == 0)
            {
                return addresses;
            }

            HashSet<uint> seen = new HashSet<uint>();
            for (int i = 0; i < ranges.Count; i++)
            {
                ScanRange range = ranges[i];
                uint value = range.Start;
                while (true)
                {
                    if (value != 0u && value != 0xFFFFFFFFu && seen.Add(value))
                    {
                        addresses.Add(value);
                        if (addresses.Count >= FullActiveThreshold)
                        {
                            return addresses;
                        }
                    }
                    if (value == range.End)
                    {
                        break;
                    }
                    value++;
                }
            }
            return addresses;
        }
    }
}
