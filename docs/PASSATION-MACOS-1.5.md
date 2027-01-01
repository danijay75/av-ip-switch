# Passation macOS — AV IP-Switch v1.5

Document de passation entre l'instance Antigravity Windows et l'instance Antigravity sur **le Mac dédié** (le dossier `mac/` n'est jamais modifié depuis Windows, conformément à `AGENTS.md`).

> [!NOTE]
> **Statut au 1er janvier 2027 — Passation active pour macOS v1.5.**
> La version Windows **v1.5** (refonte complète de l'onglet **Scan réseaux (Beta)** : préfixes numériques, plages libres sans limite bloquante, découverte locale multi-protocoles, moteur hybride asynchrone, suggestions rapides démarrant par `192.168.0` et aperçu en direct) est compilée, testée (`1228 assertions`) et publiée.
> Il reste à porter ces évolutions dans **macOS v1.5** sur le Mac dédié. Le document historique `docs/PASSATION-MACOS-1.4.md` est conservé tel quel.

> [!IMPORTANT]
> **Règle de périmètre** : depuis Windows, ne jamais intervenir sur `mac/` (`AGENTS.md`). Sur le Mac dédié, après `git pull --rebase origin main`, suivre les sections ci-dessous.

---

## Prompt prêt à coller dans Antigravity sur le Mac

```text
Mets d'abord le dépôt Git à jour (`git pull --rebase origin main` dans `AV IP-Switch`), puis lis intégralement `docs/PASSATION-MACOS-1.5.md` et les fichiers Windows de référence (`src/ScanRangeParser.cs`, `src/LocalDiscovery.cs`, `src/NetworkScanner.cs`, `src/ScanView.cs`, `src/Controls/InputBox.cs`, `src/Localization.cs`, `tests/ScanRangeTests.cs`). Implémente ensuite AV IP-Switch v1.5 sur macOS (version 1.5, parseur par préfixes et plages libres, découverte locale multi-protocoles sans root, moteur hybride asynchrone, menu de suggestions démarrant par `192.168.0` lisible en mode sombre et clair, aperçu en direct et traductions FR/EN/DE/ES), enrichis les tests Swift, exécute `bash mac/scripts/test.sh --scratch-path /tmp/av-ip-switch-swiftpm` et le build universel hors pCloud (`/tmp/av-ip-switch-mac-build/scripts/build-mac.sh --universal`), mets à jour `mac/README.md`, `mac/PLAN-ACTION-MACOS.md` et `mac/ETAT-DU-PROJET-MACOS.md`, publie la release GitHub `v1.5-macos` (`av-ip-switch-1.5-macos-{intel,apple-silicon,universal}.{dmg,zip}` + `SHA256SUMS.txt`), mets à jour `macVersion: "1.5"` et les DMG sur `danijay75/angelivisions`, puis ajoute le compte rendu de retour à la fin de `docs/PASSATION-MACOS-1.5.md`.
```

---

## 1. État Windows v1.5 publié

- **Dépôt GitHub** : `https://github.com/danijay75/av-ip-switch.git` (`main`).
- **Release GitHub Windows** : [`v1.5`](https://github.com/danijay75/av-ip-switch/releases/tag/v1.5) (non signée commercialement).
- **Artefacts Windows v1.5** :
  - `av-ip-switch-1.5-windows.exe` — `372 224` octets (`364 Ko`) — SHA-256 : `CE80354451F44CC1DEF3C1643822342CEFA2A9CF67EC88B0B0E2B9EEFAEC4722`
  - `av-ip-switch-1.5-windows.zip` — `154 402` octets (`151 Ko`) — SHA-256 : `E34572BCD51817B0B859B19BE36C2CDA312A3D5314772ED9B5FF721604D7B601`
  - `SHA256SUMS.txt`
- **Tests Windows vérifiés** : `powershell -ExecutionPolicy Bypass -File .\tests\run.ps1` → `AV IP-Switch tests passed (1228 assertions).`
- **Landing page (`danijay75/angelivisions`)** :
  - `windowsVersion`: `"1.5"` (`windowsSha256`: `CE80354451F44CC1DEF3C1643822342CEFA2A9CF67EC88B0B0E2B9EEFAEC4722`)
  - `macVersion`: `"1.4"` (en attente de la publication macOS `1.5` depuis le Mac dédié)
- **Dossier `mac/`** : intact depuis Windows (encore en v1.4, commit `4cd500a` / `d609547`).

---

## 2. Synchronisation Git à exécuter sur le Mac

```bash
git pull --rebase origin main
```

Vérifier les fichiers Windows de référence avant de coder :
- `src/ScanRangeParser.cs`
- `src/LocalDiscovery.cs`
- `src/NetworkScanner.cs`
- `src/ScanView.cs`
- `src/Controls/InputBox.cs`
- `src/NetBios.cs` (`BuildRequest`)
- `src/Localization.cs` (section `// Scan réseaux`)
- `tests/ScanRangeTests.cs`

---

## 3. Spécification technique complète pour macOS v1.5

### 3.1 Passage en version `1.5`

Mettre à jour côté `mac/` :
- `mac/Info.plist` : `CFBundleShortVersionString` et `CFBundleVersion` → `"1.5"`.
- `mac/Sources/EasyIPSwitch/AppInfo.swift` : `version = "1.5"`.
- `mac/scripts/build-mac.sh` : version de secours / fallback → `"1.5"`, sortie normalisée `av-ip-switch-1.5-macos-{intel,apple-silicon,universal}.{dmg,zip}` + `SHA256SUMS.txt`.
- `mac/Sources/EasyIPSwitch/AppShortcutInstaller.swift` : vérifier que `isInstalled()` compare dynamiquement à `AppInfo.version` (`"1.5"`) pour `/Applications/AV IP-Switch.app` (remplacer toute valeur `"1.4"` codée en dur).
- Mettre à jour les tests Swift de version (`AppInfoTests.swift`, `AppShortcutInstallerTests.swift`, etc.) et la documentation `mac/README.md`, `mac/PLAN-ACTION-MACOS.md`, `mac/ETAT-DU-PROJET-MACOS.md`.

### 3.2 `ScanRangeParser.swift` (préfixes, plages libres, sans limite bloquante)

Aligner exactement sur `src/ScanRangeParser.cs` :

1. **Constantes et suppression des blocages de taille** :
   - `fullActiveThreshold: Int64 = 65_536` (jusqu'à `/16` inclus → mode `Scan complet`).
   - `publicFilterThreshold: Int64 = 4_096` (au-dessus de 4 096 adresses, le scan actif ICMP se limite aux adresses privées/link-local ou aux sous-réseaux locaux).
   - Ne plus rejeter les grandes plages (`RangeTooLarge` / `TotalTooLarge`) dans `parse` : toute plage jusqu'à `0-255` (`4_294_967_296` adresses) doit être acceptée.

2. **Formats supportés (séparés par `,` ou `;`)** :
   - **Préfixes courts (1 à 3 octets)** : `192` → `192.0.0.0..192.255.255.255`, `192.168` → `192.168.0.0..192.168.255.255`, `192.168.1` → `192.168.1.0..192.168.1.255`.
   - **Point final optionnel et wildcards en suffixe** : `10.`, `192.*`, `192.168.*.*`, et `*` seul (`0.0.0.0..255.255.255.255`). Rejeter les wildcards au milieu (ex. `192.*.1`).
   - **Intervalles** avec séparateurs `..`, `-`, `–`, ` à `, ` to `, ` bis `, ` a ` :
     - Si `rightCount == 1 && !rightHasWildcardOrDot && leftCount > 1` : raccourci sur le `leftCount`-ième octet (ex. `192.168.1.10-50` → `.10..50`, `192.168.0-10` → `192.168.0.0..192.168.10.255`, `192.168-170` → `192.168.0.0..192.170.255.255`).
     - Sinon : borne absolue `rightMax` (ex. `0-255` → `0.0.0.0..255.255.255.255`, `10-192` → `10.0.0.0..192.255.255.255`, `172.16-172.31` → `172.16.0.0..172.31.255.255`, `192.168.0-192.168.10` → `192.168.0.0..192.168.10.255`).
     - Rejeter `start > end` (`startAfterEnd`).
   - **CIDR complets et partiels** : `192.168.1.0/24`, `192/8`, `192.168/16`, `10.0.0.0/8`, `0.0.0.0/0`. Pour `prefix <= 1` ou `prefix >= 31`, conserver `network...broadcast` ; sinon `network + 1 ... broadcast - 1`.
   - **Adresse IPv4 unique** : rejeter `0.0.0.0` et `255.255.255.255`.

3. **Utilitaires requis (arithmétique 64 bits sans débordement `UInt32`)** :
   - `merge(_ ranges: [ScanRange]) -> [ScanRange]` (trie par `start` et fusionne si `Int64(next.start) <= Int64(current.end) + 1`).
   - `totalCount(_ ranges: [ScanRange]) -> Int64` (vérifier `0-127, 128-255` → `4_294_967_296`).
   - `isSmartMode(_ ranges: [ScanRange]) -> Bool` (`totalCount > 65_536`).
   - `contains(_ ranges: [ScanRange], address: UInt32) -> Bool` (toujours `false` pour `0.0.0.0` et `255.255.255.255`).
   - `isPrivateOrLinkLocal(_ address: UInt32) -> Bool` (`10/8`, `127/8`, `172.16/12`, `192.168/16`, `169.254/16`, `100.64/10`).
   - `isMulticastOrReserved(_ address: UInt32) -> Bool` (`0`, `0xFFFFFFFF`, `>= 0xE0000000`).
   - `formatDefaultRange(ip:mask:includeApipa:) -> String` (`/24` → `a.b.c`, `/16` → `a.b`, `/8` → `a`, sinon `network/prefix`).
   - Plafonner tout `expand(_:)` éventuel à `65_536` adresses pour prévenir toute saturation mémoire.

### 3.3 `LocalDiscovery.swift` (découverte locale multi-protocoles sans `root`)

Créer `LocalDiscovery.swift` aligné sur `src/LocalDiscovery.cs` :

1. **`DiscoverySources: OptionSet`** :
   - `arp`, `icmp`, `arpCache`, `mdns`, `ssdp`, `wsDiscovery`, `netBios`, `artNet`, `passive`.
2. **Cache ARP et passerelles** :
   - Lire `/usr/sbin/arp -an` (filtré par interface BSD si une carte précise est sélectionnée ; ignorer MAC nulles/`FF:FF:FF:FF:FF:FF`, `0.0.0.0`, `127/8`, multicast/réservé).
   - Lire les passerelles IPv4 et la présence d'une route par défaut (`SCDynamicStore` / `/usr/sbin/netstat -rn -f inet`).
3. **Sondes UDP broadcast / multicast non privilégiées en parallèle** (~1,8 s en mode complet, ~2,5 s en mode intelligent, fermeture propre sur annulation) :
   - **mDNS** (`224.0.0.251:5353`) : requête PTR `_services._dns-sd._udp.local` avec bit QU `0x8001` + listener multicast best-effort (`SO_REUSEADDR`/`SO_REUSEPORT`), extraction du nom sans `.local` et heuristique système (`_ipp`/`_printer` → équipement réseau, `_airplay`/`_companion-link` → macOS/Linux).
   - **SSDP** (`239.255.255.250:1900`) : `M-SEARCH * HTTP/1.1` `ST: ssdp:all` `MX: 2`, heuristique système depuis l'en-tête `SERVER`.
   - **WS-Discovery** (`239.255.255.250:3702`) : SOAP `Probe` standard (`urn:schemas-xmlsoap-org:ws:2005:04:discovery`).
   - **Art-Net** (`6454`) : paquet `ArtPoll` (14 octets `Art-Net\0` + `0x00, 0x20, 0x00, 0x0E, 0x02, 0x00`) vers broadcast sous-réseau et `255.255.255.255`, parser `ArtPollReply` (opCode `0x2100` LE, ≥ 207 octets, IP offset 10, ShortName offset 26/18, LongName offset 44/64, MAC offset 201/6).
   - **NetBIOS broadcast** (`UDP 137`) : requête `NBSTAT` générique `*` vers broadcast sous-réseau et `255.255.255.255`.
4. **Spécificité macOS (sans privilèges)** :
   - Sur Windows (exécuté élevé), une écoute passive raw socket (`SIO_RCVALL`) est ajoutée en complément. Sur macOS sans `root`, les 5 sondes UDP + `/usr/sbin/arp -an` fonctionnent immédiatement sans demande de mot de passe administrateur (ne pas bloquer si aucun raw socket n'est disponible ; garder le flag `passive` dans `DiscoverySources` pour compatibilité de modèle).

### 3.4 `NetworkScanner.swift` (moteur hybride asynchrone)

Aligner sur `src/NetworkScanner.cs` :

1. **`ScanHost.merge(from:)`** :
   - Fusionne `name`, `mac`, `system`, `rttMs`, `ttl`, `arp`, `icmp`, `sources`, `lastSeen` sans écraser une information connue par une valeur vide ou `.unknown`.
2. **Phases de progression (`ScanProgress`)** :
   - `.discovering` (« Découverte locale de {0}… {1} machine(s) »)
   - `.probingSubnets` (« Recherche des sous-réseaux dans {0}… {1}/{2} · {3} machine(s) »)
   - `.scanning` (« Scan de {0}… {1}/{2} · {3} machine(s) »)
3. **Mode `Scan complet` (`total <= 65_536`)** :
   - Lancer `LocalDiscovery.discover` (~1,8 s) **en parallèle** du scan actif.
   - Construire les cibles en mettant les sous-réseaux locaux en premier ; exclure multicast/réservé et les adresses réseau/broadcast des sous-réseaux locaux `<= /30`.
   - Au-delà de `4_096` adresses, filtrer les cibles actives ICMP pour ne garder que `isPrivateOrLinkLocal(ip)` ou appartenant à un `LocalSubnet`.
   - Ping asynchrone non bloquant (concurrence élevée, timeout court 150–300 ms, annulation immédiate), puis rafraîchissement du cache ARP macOS et résolution de noms sur les hôtes vivants.
4. **Mode `Scan intelligent` (`total > 65_536`, ex. `192`, `10`, `0-255`)** :
   - **Phase 1 — Découverte locale** (~2,5 s) sur les interfaces sélectionnées, filtrée par `ScanRangeParser.contains(ranges, address)` (remonte aussi les équipements hors sous-réseau comme `2.x` Art-Net ou `169.254.x`).
   - **Phase 2 — Sondes sentinelles** (`.1` et `.254`) sur les `/24` RFC 1918 courants intersectant `ranges` (`192.168.0..255`, `10.0.0..31`, `10.1..20.{0,1}`, `172.16..31.{0,1}`) uniquement si une passerelle par défaut ou un sous-réseau local `< /24` est présent.
   - **Phase 3 — Scan actif ciblé** : inclut toutes les IP découvertes en phases 1 et 2, les sous-réseaux locaux intersectant `ranges` (en entier si `>= /20`, sinon le `/24` local), et les `/24` privés/locaux contenant des hôtes découverts (plafonnés à 16 `/24`). Ne jamais scanner Internet en actif.
5. **Interfaces APIPA** :
   - Ajouter une variante `localSubnets(from:includeApipa:)` et appeler avec `includeApipa: true` depuis `ScanView` (en gardant `includeApipa: false` par défaut pour les tests existants si nécessaire).

### 3.5 `ScanView.swift` (ergonomie, menu déroulant et aperçu en direct)

Aligner sur `src/ScanView.cs` et `src/Controls/InputBox.cs` :

1. **Pré-remplissage et sélecteur de carte** :
   - Inclure les interfaces actives APIPA (`169.254.x.x`).
   - Pré-remplir le champ plage avec `formatDefaultRange(..., includeApipa: true)` (ex. `192.168.1`, `192.168`, `10`).
   - Respecter la carte choisie dans le sélecteur (`Toutes les cartes` ou une carte précise) lors du scan.
2. **Menu déroulant de suggestions du champ plage** :
   - Doit **commencer impérativement par `"192.168.0"`**, suivi de la plage de la carte sélectionnée (ex. `"192.168.1"`, dédupliquée), puis `"192.168"`, `"192"`, `"10"`, `"172.16-172.31"`, `"169.254"`, `"2"`, `"0-255"`.
   - **Lisibilité mode sombre / mode clair** : vérifier explicitement que le texte des éléments du menu déroulant est **blanc** (contraste élevé) en mode sombre et sombre en mode clair, avec fond `surface`, bordure `border` et survol `accentSoft`.
3. **Aperçu en direct sous le champ plage** :
   - Vide : « Saisissez un préfixe (192), un intervalle (0-255) ou un CIDR. »
   - Invalide en cours de frappe : « Plage incomplète ou invalide : {0} » (style discret ; erreur rouge uniquement au clic sur **Scanner**).
   - Valide : `« {bornes} — {N} adresse(s) ({Scan complet | Scan intelligent}) »` (avec `(+k)` s'il y a plusieurs plages fusionnées, nombres formatés selon la locale active).
4. **Suppression de la boîte modale bloquante > 4 096 adresses** : le mode et le volume sont affichés en direct et le bouton **Arrêter** interrompt instantanément.
5. **Fusion des résultats en direct** : si une IP est déjà présente dans le tableau, fusionner via `merge(from:)` et rafraîchir le panneau Détails si la ligne est sélectionnée.
6. **Libellé des sources** dans les Détails : conserver `ARP + ICMP`, `ARP`, `ICMP` pour les cas simples, et concaténer avec ` + ` les autres sources (`Cache ARP`, `mDNS`, `SSDP`, `WS-Discovery`, `Art-Net`, `NetBIOS`, `Passif`).

### 3.6 Nouvelles traductions FR / EN / DE / ES (`src/Localization.cs`)

| Français | Anglais | Allemand | Espagnol |
|---|---|---|---|
| `ex. 192, 192.168, 0-255, 192.168.1.0/24` | `e.g. 192, 192.168, 0-255, 192.168.1.0/24` | `z. B. 192, 192.168, 0-255, 192.168.1.0/24` | `p. ej. 192, 192.168, 0-255, 192.168.1.0/24` |
| `Saisissez un préfixe (192), un intervalle (0-255) ou un CIDR.` | `Enter a prefix (192), a range (0-255) or a CIDR.` | `Geben Sie ein Präfix (192), einen Bereich (0-255) oder ein CIDR ein.` | `Introduzca un prefijo (192), un rango (0-255) o un CIDR.` |
| `Plage incomplète ou invalide : {0}` | `Incomplete or invalid range: {0}` | `Unvollständiger oder ungültiger Bereich: {0}` | `Rango incompleto o no válido: {0}` |
| `{0} adresse` | `{0} address` | `{0} Adresse` | `{0} dirección` |
| `{0} adresses` | `{0} addresses` | `{0} Adressen` | `{0} direcciones` |
| `Scan complet` | `Full scan` | `Vollständiger Scan` | `Escaneo completo` |
| `Scan intelligent` | `Smart scan` | `Intelligenter Scan` | `Escaneo inteligente` |
| `{0} — {1} ({2})` | `{0} — {1} ({2})` | `{0} — {1} ({2})` | `{0} — {1} ({2})` |
| `Découverte locale de {0}… {1} machine(s)` | `Local discovery of {0}… {1} machine(s)` | `Lokale Erkennung von {0}… {1} Gerät(e)` | `Descubrimiento local de {0}… {1} máquina(s)` |
| `Recherche des sous-réseaux dans {0}… {1}/{2} · {3} machine(s)` | `Probing subnets in {0}… {1}/{2} · {3} machine(s)` | `Subnetze suchen in {0}… {1}/{2} · {3} Gerät(e)` | `Buscando subredes en {0}… {1}/{2} · {3} máquina(s)` |
| `Scan de {0}… {1}/{2} · {3} machine(s)` | `Scanning {0}… {1}/{2} · {3} machine(s)` | `Scan von {0}… {1}/{2} · {3} Gerät(e)` | `Escaneando {0}… {1}/{2} · {3} máquina(s)` |
| `Cache ARP` | `ARP cache` | `ARP-Cache` | `Caché ARP` |
| `Passif` | `Passive` | `Passiv` | `Pasivo` |

---

## 4. Tests, build, publication macOS et retour

1. **Tests Swift à ajouter / mettre à jour** (alignés sur `tests/ScanRangeTests.cs`) :
   - Préfixes (`192`, `192.168`, `192.168.1`, `10.`, `192.*`, `192.168.*.*`).
   - Intervalles (`0-255`, `0 à 255`, `*`, `10-192`, `172.16-172.31`, `192.168.0-10`, `192.168.0-192.168.10`, `192.168-170`).
   - CIDR partiels et larges (`10.0.0.0/8`, `192/8`, `192.168/16`, `0.0.0.0/0`).
   - `merge` et `totalCount` sur l'espace IPv4 complet (`0-127, 128-255` → `4_294_967_296`).
   - `formatDefaultRange` (y compris APIPA `169.254`).
   - Parsers `LocalDiscovery` (`ArtPollReply`, `mDNS`, `SSDP`).
   - Planificateurs `buildFullActiveTargets` / `buildSmartActiveTargets` / `buildSentinelProbes` (aucun scan actif d'adresses publiques Internet).
   - `ScanHost.merge(from:)`.
   - Suggestions commençant par `"192.168.0"` et aperçu en direct.
   - Tests de version `1.5` (`AppInfoTests`, `AppShortcutInstallerTests`).
   - Commande : `bash mac/scripts/test.sh --scratch-path /tmp/av-ip-switch-swiftpm`.

2. **Build universel hors pCloud** :
   - Copier `mac/` vers `/tmp/av-ip-switch-mac-build`, lancer `bash /tmp/av-ip-switch-mac-build/scripts/build-mac.sh --universal`.
   - Vérifier `file`, `lipo -info`, `codesign --verify --deep --strict`, `plutil -p Info.plist` (`1.5`), `hdiutil verify` sur les 3 `.dmg`, et relever les tailles et SHA-256 des 6 artefacts (`intel`, `apple-silicon`, `universal`, `.dmg` + `.zip`).

3. **Release GitHub `v1.5-macos` et site web (`danijay75/angelivisions`)** :
   - Publier la release GitHub `v1.5-macos` sur `danijay75/av-ip-switch` avec les 3 DMG, 3 ZIP et `SHA256SUMS.txt`.
   - Dans `danijay75/angelivisions`, copier les 3 DMG `1.5` dans `public/downloads/av-ip-switch/`, mettre à jour `SHA256SUMS.txt` (conserver les 2 lignes Windows `1.5`), passer `macVersion` à `"1.5"` dans `app/av-ip-switch-page/release.json` et mettre à jour `content.ts` (`Windows 1.5 · macOS 1.5` et `sizeMac`).
   - Vérifier `npx tsc --noEmit`, `npm run perf:check` et `npm run build`, puis commiter et pousser `origin/main` (le déploiement VPS final `.\.agent\deploy.ps1` se fait depuis Windows).

4. **Compte rendu de retour** :
   - Ajouter une section `## 5. Compte rendu macOS v1.5` ci-dessous avec le commit `mac/`, les résultats des tests Swift, les empreintes SHA-256 et le lien vers `v1.5-macos`, puis commiter et pousser sur `danijay75/av-ip-switch`.

---

## 5. Compte rendu macOS v1.5

**Date :** 1er janvier 2027  
**Environnement :** Mac Apple Silicon, macOS 27.3.1 (`26C91`), Swift `6.4.4`, Command Line Tools 27.3 (`MacOSX26.5.sdk` sélectionné automatiquement par `test.sh` et `build-mac.sh`).

### 5.1 Commits et publications

- **Dépôt `danijay75/av-ip-switch` (`main`)** : commit macOS v1.5 **`b42fe2c`** (`18 files changed, 3000 insertions(+), 280 deletions(-)`).
- **Release GitHub macOS** : [`v1.5-macos`](https://github.com/danijay75/av-ip-switch/releases/tag/v1.5-macos) (7 actifs : 3 DMG, 3 ZIP, `SHA256SUMS.txt`).
- **Dépôt site web `danijay75/angelivisions` (`main`)** : commit **`236ade7`** :
  - 3 DMG macOS `1.5` copiés dans `public/downloads/av-ip-switch/` ;
  - `public/downloads/av-ip-switch/SHA256SUMS.txt` mis à jour (2 lignes Windows `1.5` conservées intactes + 3 lignes macOS `1.5`) ;
  - `app/av-ip-switch-page/release.json` : `macVersion: "1.5"` (`windowsVersion: "1.5"` et `windowsSha256` inchangés) ;
  - `app/av-ip-switch-page/content.ts` (FR/EN/DE/ES) : `Windows 1.5 · macOS 1.5`, `sizeMac` passé à `1,6 Mo` / `1.6 MB`, compatibilité Intel ajustée à `macOS 14 (Sonoma)` / `macOS 14` (Apple Silicon reste `macOS 12+`).
  - Validation : `npm ci --legacy-peer-deps`, `npx tsc --noEmit` et `npm run build` réussis (`0` erreur ; script `perf:check` absent de `package.json`).

### 5.2 Implémentation réalisée dans `mac/`

- Version `1.5` dans `mac/Info.plist`, `AppInfo.swift`, `mac/scripts/build-mac.sh` et les tests (`AppShortcutInstaller` compare déjà dynamiquement à `AppInfo.version`).
- `Localization.swift` : `L.groupedNumber(_:language:)` et prise en charge de `Int64`.
- `LocalizationCatalog.swift` : 13 nouvelles clés FR/EN/DE/ES de la section `// Scan réseaux`.
- `ScanRangeParser.swift` : préfixes (`192`, `192.168`, `192.168.1`), point final et wildcards (`10.`, `192.*`, `192.168.*.*`, `*`), intervalles libres et raccourcis (`0-255`, `0 à 255`, `10-192`, `172.16-172.31`, `192.168.0-10`, `192.168-170`), CIDR partiels/larges (`10.0.0.0/8`, `192/8`, `192.168/16`, `0.0.0.0/0`), aucune limite bloquante, utilitaires 64 bits (`merge`, `totalCount`, `isSmartMode`, `contains`, `isPrivateOrLinkLocal`, `isMulticastOrReserved`, `formatDefaultRange`), `expand` plafonné à `65 536`.
- `LocalDiscovery.swift` *(nouveau)* : découverte locale sans `root` (`/usr/sbin/arp -an` filtré par interface BSD, `/usr/sbin/netstat -rn -f inet` + repli `SCDynamicStore`, 5 sondes UDP en parallèle : mDNS, SSDP, WS-Discovery, Art-Net, NetBIOS broadcast ; drapeau `.passive` conservé pour compatibilité de modèle).
- `NetworkScanner.swift` : `ScanPhase` / `ScanProgress`, `ScanHost.merge(from:)`, `localSubnets(from:includeApipa:)`, planificateurs `buildFullActiveTargets`, `buildSentinelProbes` et `buildSmartActiveTargets` (aucun scan actif de l'espace public Internet), moteur hybride asynchrone (*Scan complet* / *Scan intelligent*, concurrence socket plafonnée à `64`).
- `Views/ScanView.swift` : interfaces APIPA incluses, menu déroulant de suggestions (popover explicite **blanc en mode sombre / sombre en mode clair**) démarrant impérativement par `192.168.0`, aperçu en direct sous le champ plage, suppression de la modale `> 4 096`, fusion des résultats en direct et libellé combiné des sources dans Détails.
- Documentation mise à jour : `README.md`, `mac/README.md`, `mac/PLAN-ACTION-MACOS.md`, `mac/ETAT-DU-PROJET-MACOS.md` (section 26).

### 5.3 Tests Swift et vérifications binaires

- **Tests Swift** (`bash mac/scripts/test.sh --scratch-path /tmp/av-ip-switch-swiftpm`) :
  - `✔ Test run with 74 tests in 8 suites passed after 0.110 seconds.`
- **Build universel hors pCloud** (`bash /tmp/av-ip-switch-mac-build/scripts/build-mac.sh --universal`) :
  - **Note d'outillage CLT 27.3** : `MacOSX27.3.sdk` omet `libSwiftUIMacros.dylib` (auto-bascule vers `MacOSX26.5.sdk`), et `libswiftCompatibility*.a` n'a plus de tranche `x86_64` : `build-mac.sh` cible donc **`x86_64-apple-macosx14.0`** (`LSMinimumSystemVersion = 14.0` pour Intel) et conserve **`arm64-apple-macosx12.0`** (`LSMinimumSystemVersion = 12.0` pour Apple Silicon / Universel).
  - `file` : Intel `Mach-O 64-bit executable x86_64`, Apple Silicon `Mach-O 64-bit executable arm64`.
  - `lipo -info` : Universel `x86_64 arm64`.
  - `vtool -show-build` : `x86_64 minos 14.0`, `arm64 minos 12.0`.
  - `codesign --verify --deep --strict --verbose=2` : `valid on disk` et `satisfies its Designated Requirement` sur les 3 `.app`.
  - `plutil -p` : `AV IP-Switch`, `com.angelivisions.avipswitch`, `1.5`, `LSMinimumSystemVersion` `12.0` (Apple Silicon / Universel) et `14.0` (Intel).
  - `hdiutil verify` : `VALID` sur les 3 `.dmg`.

### 5.4 Artefacts macOS v1.5 et empreintes SHA-256

| Fichier | Taille (octets) | SHA-256 |
|---|---|---|
| `av-ip-switch-1.5-macos-apple-silicon.dmg` | 1 629 332 | `586339924bc9b80f07fe549fadae514cc077066a8544c2c3d852739730a2e1fd` |
| `av-ip-switch-1.5-macos-intel.dmg` | 1 701 508 | `b9aee2fb16eb4890b385821272df8c5e291113f58e9ef4fcd9bfa9c804d95ec3` |
| `av-ip-switch-1.5-macos-universal.dmg` | 2 545 458 | `ec07ed297c70ab087e25be31eb08626681cdf301a17de83d7f76e3f310c6e441` |
| `av-ip-switch-1.5-macos-apple-silicon.zip` | 1 080 747 | `b6ca41cb051abcf014f85c1cd66155bd2e7508074fa364b333395a72f0a4219f` |
| `av-ip-switch-1.5-macos-intel.zip` | 1 140 646 | `90365909afbff247a97402999891ab85555020b99e4b76ac98f00cb32adb679b` |
| `av-ip-switch-1.5-macos-universal.zip` | 1 859 843 | `7f53f64089f51a705f55b5243199c053ac9047cd619a1d7718bcd0db44f04c29` |

### 5.5 Déploiement final en production (côté Windows)

Depuis le poste Windows dans `angeli-visions-website` :

```powershell
git fetch origin
git reset --hard origin/main
.\.agent\deploy.ps1
```

Vérifier ensuite <https://angelivisions.com/fr/av-ip-switch> (ainsi que `/en`, `/de`, `/es`) : affichage **Windows 1.5 · macOS 1.5**, liens de téléchargement `1.5` fonctionnels et `https://angelivisions.com/downloads/av-ip-switch/SHA256SUMS.txt` à jour.
