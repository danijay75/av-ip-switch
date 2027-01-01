import AppKit
import Combine
import SwiftUI

struct ScanView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var theme: ThemeState
    @EnvironmentObject private var language: LanguageStore

    @State private var choices: [AdapterChoice] = []
    @State private var selectedChoiceKey = ""
    @State private var rangeText = ""
    @State private var rangeAuto = true
    @State private var rangeInvalid = false
    @State private var showSuggestions = false
    @State private var chevronHover = false

    @State private var hosts: [ScanHost] = []
    @State private var selectedHostIP: String?
    @State private var sortColumn = 1
    @State private var sortAscending = true

    @State private var busy = false
    @State private var stopping = false
    @State private var scanTask: Task<Void, Never>?
    @State private var scanGeneration = 0
    @State private var progressDone = 0
    @State private var progressTotal = 0
    @State private var lastProgressUpdate = Date.distantPast
    @State private var scanSummary = ""

    @State private var statusText = L.t("Prêt. Choisissez une plage puis lancez le scan.")
    @State private var statusKind: MessageKind = .info
    @State private var clockNow = Date()

    private let clockTimer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()
    private let dash = "—"
    private let adapterColumnWidth: CGFloat = 230

    // MARK: - Helpers statiques testables

    static func buildSuggestions(selectedRanges: [String]) -> [String] {
        var items: [String] = []
        var seen = Set<String>()

        func appendUnique(_ value: String) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                items.append(trimmed)
            }
        }

        appendUnique("192.168.0")
        if !selectedRanges.isEmpty {
            let joined = selectedRanges.joined(separator: ", ")
            appendUnique(joined)
        }
        for preset in ["192.168", "192", "10", "172.16-172.31", "169.254", "2", "0-255"] {
            appendUnique(preset)
        }
        return items
    }

    static func rangePreviewText(for text: String, language: AppLanguage) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return L.t("Saisissez un préfixe (192), un intervalle (0-255) ou un CIDR.", language: language)
        }

        let parsed = ScanRangeParser.parse(trimmed)
        if !parsed.ok {
            return L.f("Plage incomplète ou invalide : {0}", language: language, [parsed.token])
        }

        let merged = ScanRangeParser.merge(parsed.ranges)
        let total = ScanRangeParser.totalCount(merged)
        let smart = total > ScanRangeParser.fullActiveThreshold

        let bounds: String
        if merged.count == 1 && merged[0].start == merged[0].end {
            bounds = IPv4.format(merged[0].start)
        } else if merged.count == 1 {
            bounds = "\(IPv4.format(merged[0].start)) \u{2013} \(IPv4.format(merged[0].end))"
        } else {
            bounds = "\(IPv4.format(merged[0].start)) \u{2013} \(IPv4.format(merged[0].end)) (+\(merged.count - 1))"
        }

        let countFormatted = L.groupedNumber(total, language: language)
        let countText = total == 1
            ? L.f("{0} adresse", language: language, [countFormatted])
            : L.f("{0} adresses", language: language, [countFormatted])
        let modeText = L.t(smart ? "Scan intelligent" : "Scan complet", language: language)

        return L.f("{0} — {1} ({2})", language: language, [bounds, countText, modeText])
    }

    static func sourceLabel(_ host: ScanHost, language: AppLanguage) -> String {
        var labels: [String] = []
        if host.arp || host.sources.contains(.arp) {
            labels.append("ARP")
        }
        if host.icmp || host.sources.contains(.icmp) {
            labels.append("ICMP")
        }
        if host.sources.contains(.arpCache) {
            labels.append(L.t("Cache ARP", language: language))
        }
        if host.sources.contains(.mdns) {
            labels.append("mDNS")
        }
        if host.sources.contains(.ssdp) {
            labels.append("SSDP")
        }
        if host.sources.contains(.wsDiscovery) {
            labels.append("WS-Discovery")
        }
        if host.sources.contains(.artNet) {
            labels.append("Art-Net")
        }
        if host.sources.contains(.netBios) {
            labels.append("NetBIOS")
        }
        if host.sources.contains(.passive) {
            labels.append(L.t("Passif", language: language))
        }
        if labels.isEmpty {
            return "ICMP"
        }
        return labels.joined(separator: " + ")
    }

    // MARK: - Corps de vue

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(language.t("Scanner le réseau local"))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(theme.palette.text)

                Text(language.t("Découvrez les machines connectées, leur adresse et leur système. Les agents ajoutent le DHCP, le pare-feu et les actions à distance."))
                    .font(.system(size: 12.5))
                    .foregroundColor(theme.palette.textMuted)
                    .padding(.top, 4)

                controlsRow
                    .padding(.top, 16)

                rangePreviewRow
                    .padding(.top, 5)

                agentsAndStatusRow
                    .padding(.top, 8)

                progressBar
                    .padding(.top, 6)

                hostTable
                    .padding(.top, 10)

                detailsPanel
                    .padding(.top, 10)
            }
            .padding(22)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(theme.palette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(theme.palette.border, lineWidth: 1)
            )
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 20)
        .frame(maxWidth: 1120, maxHeight: .infinity)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            syncAdapters()
        }
        .onReceive(model.$cards) { _ in
            syncAdapters()
        }
        .onReceive(clockTimer) { now in
            clockNow = now
        }
        .onChange(of: language.current) { _ in
            syncAdapters()
            if !busy {
                setStatus(language.t("Prêt. Choisissez une plage puis lancez le scan."), .info)
            }
            sortHosts()
        }
        .onDisappear {
            stopScan()
        }
    }

    private var controlsRow: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(language.t("Carte réseau / sous-réseau"))
                    .font(.system(size: 12))
                    .foregroundColor(theme.palette.textMuted)

                adapterMenu
            }
            .frame(width: adapterColumnWidth)

            VStack(alignment: .leading, spacing: 6) {
                Text(language.t("Plage à scanner"))
                    .font(.system(size: 12))
                    .foregroundColor(theme.palette.textMuted)

                rangeField
            }
            .frame(maxWidth: .infinity)

            FlatButton(language.t("Scanner"), kind: .primary, enabled: !busy) {
                startScan()
            }

            FlatButton(language.t("Arrêter"), kind: .secondary, enabled: busy && !stopping) {
                stopScan()
            }
        }
    }

    private var rangeField: some View {
        HStack(spacing: 0) {
            TextField(
                language.t("ex. 192, 192.168, 0-255, 192.168.1.0/24"),
                text: rangeBinding
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13, design: .monospaced))
            .foregroundColor(theme.palette.text)
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .onSubmit {
                if !busy {
                    startScan()
                }
            }

            Button {
                guard !busy else { return }
                showSuggestions.toggle()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(chevronHover && !busy ? theme.palette.accent : theme.palette.textFaint)
                    .frame(width: 28, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .onHover { chevronHover = $0 }
            .popover(isPresented: $showSuggestions, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                suggestionsPopover
            }
        }
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.palette.surfaceSunken)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(
                    rangeInvalid ? theme.palette.danger : theme.palette.border,
                    lineWidth: rangeInvalid ? 1.6 : 1
                )
        )
        .shadow(color: rangeInvalid ? theme.palette.danger.opacity(0.18) : .clear, radius: 4)
        .disabled(busy)
        .opacity(busy ? 0.6 : 1)
    }

    private var suggestionsPopover: some View {
        let items = Self.buildSuggestions(selectedRanges: selectedChoice?.cidrs ?? [])
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(items, id: \.self) { value in
                SuggestionRow(value: value, isDark: theme.isDark, palette: theme.palette) {
                    rangeText = value
                    rangeAuto = false
                    rangeInvalid = false
                    showSuggestions = false
                    if statusKind == .error {
                        setStatus(language.t("Prêt. Choisissez une plage puis lancez le scan."), .info)
                    }
                }
            }
        }
        .padding(6)
        .frame(minWidth: 190, alignment: .leading)
        .background(theme.palette.surface)
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(theme.palette.border, lineWidth: 1)
        )
        .preferredColorScheme(theme.isDark ? .dark : .light)
    }

    private var rangePreviewRow: some View {
        HStack(spacing: 12) {
            Color.clear
                .frame(width: adapterColumnWidth, height: 1)

            Text(Self.rangePreviewText(for: rangeText, language: language.current))
                .font(.system(size: 11.5))
                .foregroundColor(theme.palette.textMuted)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 16)
    }

    private var rangeBinding: Binding<String> {
        Binding(
            get: { rangeText },
            set: { newValue in
                guard newValue != rangeText else { return }
                rangeText = newValue
                rangeAuto = false
                rangeInvalid = false
                if statusKind == .error {
                    setStatus(language.t("Prêt. Choisissez une plage puis lancez le scan."), .info)
                }
            }
        )
    }

    private var adapterMenu: some View {
        Menu {
            ForEach(choices) { choice in
                Button {
                    selectedChoiceKey = choice.key
                    rangeAuto = true
                    updateRangeFromSelection()
                } label: {
                    Text(choice.display)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(selectedChoice?.display ?? language.t("Toutes les cartes"))
                    .font(.system(size: 13))
                    .foregroundColor(theme.palette.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(theme.palette.textMuted)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(theme.palette.surfaceSunken)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(theme.palette.border, lineWidth: 1)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .disabled(busy)
        .opacity(busy ? 0.6 : 1)
    }

    private var agentsAndStatusRow: some View {
        HStack(spacing: 16) {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.square.fill")
                    .font(.system(size: 13))
                    .foregroundColor(theme.palette.textFaint)
                Text(language.t("Inclure les agents distants"))
                    .font(.system(size: 12))
                    .foregroundColor(theme.palette.textMuted)
                    .lineLimit(1)
            }
            .opacity(0.65)
            .contentShape(Rectangle())
            .help(language.t("Disponible avec l'agent AV IP-Switch."))

            Text(statusText)
                .font(.system(size: 12))
                .foregroundColor(color(for: statusKind, in: theme.palette))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var progressBar: some View {
        GeometryReader { proxy in
            let width = max(0, proxy.size.width)
            let fraction: CGFloat = progressTotal > 0
                ? min(1, max(0, CGFloat(progressDone) / CGFloat(progressTotal)))
                : 0
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(theme.palette.surfaceSunken)
                    .frame(width: width, height: 4)
                if fraction > 0 {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(theme.palette.accent)
                        .frame(width: max(2, width * fraction), height: 4)
                }
            }
        }
        .frame(height: 4)
    }

    private var hostTable: some View {
        GeometryReader { proxy in
            let totalWidth = max(640, proxy.size.width)
            let widths = columnWidths(for: totalWidth)

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    headerCell(language.t("Nom"), column: 0, width: widths[0])
                    headerCell(language.t("Adresse IP"), column: 1, width: widths[1])
                    headerCell("DHCP", column: 2, width: widths[2])
                    headerCell(language.t("Serveur DHCP"), column: 3, width: widths[3])
                    headerCell(language.t("Pare-feu"), column: 4, width: widths[4])
                    headerCell("Agent", column: 5, width: widths[5])
                    headerCell(language.t("Système"), column: 6, width: widths[6])
                    headerCell(language.t("Dernière réponse"), column: 7, width: widths[7])
                }
                .frame(height: 30)
                .background(theme.palette.surfaceSunken)

                Hairline(color: theme.palette.border)

                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(hosts) { host in
                            let selected = selectedHostIP == host.ip
                            hostRow(host, widths: widths, selected: selected)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.palette.surface)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(theme.palette.border, lineWidth: 1)
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onCopyCommand {
            guard let host = selectedHost else { return [] }
            copyIP(host.ip)
            return [NSItemProvider(object: host.ip as NSString)]
        }
    }

    private func headerCell(_ title: String, column: Int, width: CGFloat) -> some View {
        Button {
            sortBy(column)
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(sortColumn == column ? theme.palette.text : theme.palette.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if sortColumn == column {
                    Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(theme.palette.accent)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(width: width, height: 30, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func hostRow(_ host: ScanHost, widths: [CGFloat], selected: Bool) -> some View {
        HStack(spacing: 0) {
            rowCell(displayName(host), width: widths[0], monospaced: false, selected: selected)
            rowCell(host.ip, width: widths[1], monospaced: true, selected: selected)
            rowCell(dash, width: widths[2], monospaced: false, selected: selected, muted: true)
            rowCell(dash, width: widths[3], monospaced: false, selected: selected, muted: true)
            rowCell(dash, width: widths[4], monospaced: false, selected: selected, muted: true)
            rowCell(dash, width: widths[5], monospaced: false, selected: selected, muted: true)
            rowCell(formatSystem(host.system), width: widths[6], monospaced: false, selected: selected)
            rowCell(formatLastSeen(host, now: clockNow), width: widths[7], monospaced: false, selected: selected, muted: true)
        }
        .frame(height: 28)
        .background(selected ? theme.palette.accentSoft : Color.clear)
        .contentShape(Rectangle())
        .help(buildTooltip(host))
        .onTapGesture(count: 2) {
            selectedHostIP = host.ip
            copyIP(host.ip)
        }
        .onTapGesture(count: 1) {
            selectedHostIP = host.ip
        }
        .contextMenu {
            Button(language.t("Copier l'adresse IP")) {
                selectedHostIP = host.ip
                copyIP(host.ip)
            }
        }
        .overlay(
            Hairline(color: theme.palette.border.opacity(0.6)),
            alignment: .bottom
        )
    }

    private func rowCell(
        _ text: String,
        width: CGFloat,
        monospaced: Bool,
        selected: Bool,
        muted: Bool = false
    ) -> some View {
        Text(text)
            .font(monospaced ? .system(size: 12, design: .monospaced) : .system(size: 12))
            .foregroundColor(selected ? theme.palette.text : (muted ? theme.palette.textMuted : theme.palette.text))
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 10)
            .frame(width: width, alignment: .leading)
    }

    private func columnWidths(for totalWidth: CGFloat) -> [CGFloat] {
        let weights: [CGFloat] = [22, 13, 8, 13, 9, 10, 12, 13]
        var widths: [CGFloat] = []
        var used: CGFloat = 0
        for i in 0..<(weights.count - 1) {
            let w = max(50, floor(totalWidth * weights[i] / 100.0))
            widths.append(w)
            used += w
        }
        widths.append(max(60, totalWidth - used))
        return widths
    }

    private var detailsPanel: some View {
        VStack(alignment: .leading, spacing: 4) {
            Hairline(color: theme.palette.border)
                .padding(.bottom, 6)

            Text(language.t("Détails"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(theme.palette.textMuted)

            if let host = selectedHost {
                let name = host.name.isEmpty ? dash : host.name
                let mac = host.mac.isEmpty ? dash : host.mac
                Text(language.f("Nom : {0}   ·   MAC : {1}   ·   Système : {2}", name, mac, formatSystem(host.system)))
                    .font(.system(size: 12))
                    .foregroundColor(theme.palette.text)
                    .lineLimit(1)
                    .truncationMode(.tail)

                let response = host.rttMs >= 0 ? language.f("{0} ms", host.rttMs) : dash
                let ttl = host.ttl > 0 ? String(host.ttl) : dash
                Text(language.f("Réponse : {0}   ·   TTL : {1}   ·   Source : {2}", response, ttl, Self.sourceLabel(host, language: language.current)))
                    .font(.system(size: 12))
                    .foregroundColor(theme.palette.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                Text(language.t("Sélectionnez une machine pour voir ses détails."))
                    .font(.system(size: 12))
                    .foregroundColor(theme.palette.textMuted)
                    .lineLimit(1)

                Text(" ")
                    .font(.system(size: 12))
            }
        }
    }

    private var selectedChoice: AdapterChoice? {
        choices.first(where: { $0.key == selectedChoiceKey }) ?? choices.first
    }

    private var selectedHost: ScanHost? {
        guard let ip = selectedHostIP else { return nil }
        return hosts.first(where: { $0.ip == ip })
    }

    private func selectedAdapters() -> [AdapterInfo] {
        let all = model.cards.map(\.info)
        let key = selectedChoiceKey
        if key.isEmpty {
            return all
        }
        return all.filter { $0.serviceName.caseInsensitiveCompare(key) == .orderedSame }
    }

    private func syncAdapters() {
        guard !busy else { return }

        let infos = model.cards.map(\.info)
        var next: [AdapterChoice] = []
        var allRanges: [String] = []
        var seenRanges = Set<String>()

        for info in infos {
            guard info.enabled, !info.ip.isEmpty else { continue }
            let defaultRange = ScanRangeParser.formatDefaultRange(ip: info.ip, mask: info.mask, includeApipa: true)
            guard !defaultRange.isEmpty else { continue }
            if seenRanges.insert(defaultRange.lowercased()).inserted {
                allRanges.append(defaultRange)
            }
            next.append(AdapterChoice(
                key: info.serviceName,
                display: "\(info.serviceName)  —  \(info.ip)",
                cidrs: [defaultRange]
            ))
        }

        let allTitle = allRanges.isEmpty
            ? language.t("Toutes les cartes")
            : "\(language.t("Toutes les cartes")) (\(allRanges.count))"
        next.insert(AdapterChoice(key: "", display: allTitle, cidrs: allRanges), at: 0)

        choices = next
        if !choices.contains(where: { $0.key == selectedChoiceKey }) {
            selectedChoiceKey = ""
        }
        if rangeAuto {
            updateRangeFromSelection()
        }
    }

    private func updateRangeFromSelection() {
        rangeText = selectedChoice?.cidrs.joined(separator: ", ") ?? ""
        rangeInvalid = false
    }

    private func startScan() {
        guard !busy else { return }

        let parsed = ScanRangeParser.parse(rangeText)
        guard parsed.ok else {
            showRangeError(parsed.error, token: parsed.token)
            return
        }

        let merged = ScanRangeParser.merge(parsed.ranges)
        guard !merged.isEmpty else {
            setStatus(language.t("Aucune adresse à scanner dans cette plage."), .error)
            return
        }

        let totalAddresses = ScanRangeParser.totalCount(merged)
        let smartMode = totalAddresses > ScanRangeParser.fullActiveThreshold

        rangeInvalid = false
        showSuggestions = false
        scanSummary = shorten(rangeText.trimmingCharacters(in: .whitespacesAndNewlines), maxLength: 38)
        hosts.removeAll()
        selectedHostIP = nil
        progressDone = 0
        progressTotal = smartMode ? 1 : Int(min(Int64(Int.max), totalAddresses))
        lastProgressUpdate = .distantPast
        busy = true
        stopping = false
        setStatus(
            smartMode
                ? language.f("Découverte locale de {0}… {1} machine(s)", scanSummary, 0)
                : language.f("Scan de {0}… {1}/{2} · {3} machine(s)", scanSummary, 0, progressTotal, 0),
            .info
        )

        let subnets = NetworkScanner.localSubnets(from: selectedAdapters(), includeApipa: true)
        let request = ScanRequest(
            addresses: [],
            ranges: merged,
            subnets: subnets,
            resolveNames: true,
            timeoutMs: 300,
            concurrency: 64
        )

        scanGeneration &+= 1
        let generation = scanGeneration

        scanTask = Task {
            await NetworkScanner.scan(
                request,
                onHost: { host in
                    Task { @MainActor in
                        guard generation == scanGeneration else { return }
                        upsertHost(host)
                    }
                },
                onProgress: { progress in
                    Task { @MainActor in
                        guard generation == scanGeneration else { return }
                        updateProgress(progress)
                    }
                }
            )

            await MainActor.run {
                guard generation == scanGeneration else { return }
                finishScan(cancelled: Task.isCancelled)
            }
        }
    }

    private func stopScan() {
        guard busy, !stopping else { return }
        stopping = true
        showSuggestions = false
        scanTask?.cancel()
        setStatus(language.t("Arrêt du scan…"), .info)
    }

    private func upsertHost(_ host: ScanHost) {
        if let idx = hosts.firstIndex(where: { $0.ip == host.ip }) {
            hosts[idx].merge(from: host)
        } else {
            hosts.append(host)
        }
    }

    private func updateProgress(_ progress: ScanProgress) {
        guard busy else { return }
        progressDone = progress.done
        progressTotal = max(1, progress.total)

        let now = Date()
        if now.timeIntervalSince(lastProgressUpdate) >= 0.15 || progress.done >= progress.total {
            lastProgressUpdate = now
            if !stopping {
                let found = max(hosts.count, progress.found)
                let message: String
                switch progress.phase {
                case .discovering:
                    message = language.f("Découverte locale de {0}… {1} machine(s)", scanSummary, found)
                case .probingSubnets:
                    message = language.f("Recherche des sous-réseaux dans {0}… {1}/{2} · {3} machine(s)", scanSummary, progress.done, progress.total, found)
                case .scanning:
                    message = language.f("Scan de {0}… {1}/{2} · {3} machine(s)", scanSummary, progress.done, progress.total, found)
                }
                setStatus(message, .info)
            }
        }
    }

    private func finishScan(cancelled: Bool) {
        busy = false
        stopping = false
        scanTask = nil
        progressDone = progressTotal

        if cancelled {
            setStatus(language.f("Scan arrêté : {0} machine(s) trouvée(s).", hosts.count), .warning)
        } else if hosts.isEmpty {
            setStatus(language.t("Aucune machine trouvée. Vérifiez la plage et le pare-feu."), .warning)
        } else {
            setStatus(language.f("Scan terminé : {0} machine(s) trouvée(s).", hosts.count), .success)
        }

        sortHosts()
    }

    private func showRangeError(_ error: ScanRangeParseError, token: String) {
        let message: String
        switch error {
        case .empty:
            message = language.t("Saisissez une plage à scanner.")
        case .invalidPrefix:
            message = language.f("Préfixe invalide : {0} (0 à 32 attendu).", token)
        case .startAfterEnd:
            message = language.f("La fin de la plage précède son début : {0}.", token)
        case .rangeTooLarge:
            message = language.f("Plage trop grande : {0} (maximum 65 536 adresses).", token)
        case .totalTooLarge:
            message = language.t("Trop d'adresses au total (maximum 65 536).")
        case .invalidToken, .none:
            message = language.f("Plage invalide : {0}", token)
        }
        rangeInvalid = true
        setStatus(message, .error)
    }

    private func sortBy(_ column: Int) {
        if sortColumn == column {
            sortAscending.toggle()
        } else {
            sortColumn = column
            sortAscending = true
        }
        sortHosts()
    }

    private func sortHosts() {
        let col = sortColumn
        let asc = sortAscending
        hosts.sort { a, b in
            let order = compareHosts(a, b, column: col)
            if order == .orderedSame {
                return asc ? (a.address < b.address) : (a.address > b.address)
            }
            return asc ? (order == .orderedAscending) : (order == .orderedDescending)
        }
    }

    private func compareHosts(_ a: ScanHost, _ b: ScanHost, column: Int) -> ComparisonResult {
        switch column {
        case 1:
            if a.address == b.address { return .orderedSame }
            return a.address < b.address ? .orderedAscending : .orderedDescending
        case 2, 3, 4, 5:
            return .orderedSame
        case 6:
            return formatSystem(a.system).localizedCaseInsensitiveCompare(formatSystem(b.system))
        case 7:
            if a.lastSeen == b.lastSeen { return .orderedSame }
            return a.lastSeen < b.lastSeen ? .orderedAscending : .orderedDescending
        default:
            return displayName(a).localizedCaseInsensitiveCompare(displayName(b))
        }
    }

    private func displayName(_ host: ScanHost) -> String {
        host.name.isEmpty ? dash : host.name
    }

    private func formatSystem(_ system: HostSystem) -> String {
        switch system {
        case .windows:
            return "Windows"
        case .macOrLinux:
            return "macOS / Linux"
        case .networkDevice:
            return language.t("Équipement réseau")
        case .unknown:
            return language.t("Inconnu")
        }
    }

    private func formatLastSeen(_ host: ScanHost, now: Date) -> String {
        let elapsed = max(0, now.timeIntervalSince(host.lastSeen))
        if elapsed < 5 {
            return language.t("à l'instant")
        }
        if elapsed < 60 {
            return language.f("il y a {0} s", Int(elapsed))
        }
        if elapsed < 3600 {
            return language.f("il y a {0} min", Int(elapsed / 60))
        }
        return language.f("il y a {0} h", Int(elapsed / 3600))
    }

    private func buildTooltip(_ host: ScanHost) -> String {
        let response = host.rttMs >= 0 ? language.f("{0} ms", host.rttMs) : language.t("Aucune réponse")
        let ttl = host.ttl > 0 ? String(host.ttl) : dash
        return language.f("Réponse : {0}   ·   TTL : {1}   ·   Source : {2}", response, ttl, Self.sourceLabel(host, language: language.current))
    }

    private func copyIP(_ ip: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if pasteboard.setString(ip, forType: .string) {
            let msg = language.t("Adresse IP copiée.")
            setStatus(msg, .success)
            model.setStatus(msg, .success)
        } else {
            let msg = language.f("Impossible de copier l'adresse IP : {0}", language.t("Erreur inconnue."))
            setStatus(msg, .error)
            model.setStatus(msg, .error)
        }
    }

    private func setStatus(_ text: String, _ kind: MessageKind) {
        statusText = text
        statusKind = kind
    }

    private func shorten(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        let idx = text.index(text.startIndex, offsetBy: max(0, maxLength - 1))
        return String(text[..<idx]) + "…"
    }
}

private struct SuggestionRow: View {
    let value: String
    let isDark: Bool
    let palette: Palette
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(value)
                .font(.system(size: 13, design: .monospaced))
                .foregroundColor(isDark ? Color.white : palette.text)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovering ? palette.accentSoft : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct AdapterChoice: Identifiable {
    var id: String { key }
    let key: String
    let display: String
    let cidrs: [String]
}
