# Plan d'action macOS — AV IP-Switch v1.5

**Date :** 1er janvier 2027
**Machine de validation :** Mac Apple Silicon, macOS 27.3.1 (26C91), Swift 6.4.4, Xcode Command Line Tools 27.3 (auto-sélection `MacOSX26.5.sdk`)
**Objectif :** effectuer les vérifications manuelles réseau/visuelles restantes sur Mac (dont le nouvel onglet **Scan réseaux (Beta)** v1.5 avec préfixes, découverte multi-protocoles et suggestions clair/sombre) et finaliser le déploiement production du site web depuis Windows.

---

## 1. Ce qui est déjà fait sur ce Mac (v1.5)

| Étape | État | Détail |
|---|---|---|
| Synchronisation Git | ✅ | Dépôt `danijay75/av-ip-switch` sur `main` (`e369e2d` avant commit macOS v1.5) |
| Passage en version `1.5` | ✅ | `Info.plist` (`AV IP-Switch`, `1.5`, `com.angelivisions.avipswitch`), `AppInfo.swift`, `build-mac.sh` (auto-sélection `MacOSX26.5.sdk`, Intel `macOS 14.0+`, Apple Silicon `macOS 12.0+`), UI & traductions FR/EN/DE/ES |
| Migration `UserDefaults` | ✅ | `PreferencesMigration.swift` : `EasyIPSwitch.*` (`termsAccepted`, `isDark`, `language`) et ancien domaine → `AVIPSwitch.*` |
| Lien pied de page localisé | ✅ | `AppInfo.websiteURL(for:)` → `https://www.angelivisions.com/[lang]/av-ip-switch` |
| Fonction « Créer un raccourci » | ✅ | `AppShortcutInstaller.swift` : copie `/Applications/AV IP-Switch.app` via `ditto` (+ repli `osascript` admin), alias Finder natif `~/Desktop/AV IP-Switch`, règle TCC sans toucher au Bureau si absent, *fail-open*, masquage automatique |
| Onglet « Scan réseaux (Beta) » v1.5 | ✅ | `ScanRangeParser.swift` (préfixes, wildcards, `0-255`), `LocalDiscovery.swift` (ARP, mDNS, SSDP, WS-Discovery, Art-Net, NetBIOS sans root), `NetworkScanner.swift` (moteur hybride complet/intelligent), `Views/ScanView.swift` (suggestions `192.168.0` clair/sombre + aperçu en direct) |
| Build Intel x86_64 | ✅ | `Mach-O 64-bit executable x86_64` (macOS 14.0+), `av-ip-switch-1.5-macos-intel.dmg` (1 701 508 o) |
| Build Apple Silicon arm64 | ✅ | `Mach-O 64-bit executable arm64` (macOS 12.0+), `av-ip-switch-1.5-macos-apple-silicon.dmg` (1 629 332 o) |
| Build universel | ✅ | `x86_64 + arm64` via `lipo`, `av-ip-switch-1.5-macos-universal.dmg` (2 545 458 o) |
| Signature ad-hoc | ✅ | `codesign --verify --deep --strict` valide sur les 3 `.app` |
| Vérification DMG (`hdiutil verify`) | ✅ | Valide sur les 3 `.dmg` |
| Tests automatisés | ✅ | **74 tests** Swift Testing dans **8 suites**, tous réussis (`bash mac/scripts/test.sh --scratch-path /tmp/av-ip-switch-swiftpm`) |

Les `.dmg`, les `.zip` et `SHA256SUMS.txt` v1.5 sont livrés dans `mac/dist/` (les archives historiques `Easy IP-Switch v1.1.*` et `AV IP-Switch v1.4` sont conservées). Les `.app` et fichiers intermédiaires restent dans `/tmp/av-ip-switch-mac-build/dist/` pour éviter de synchroniser des bundles signés via pCloud :

```text
mac/dist/
├── SHA256SUMS.txt
├── av-ip-switch-1.5-macos-apple-silicon.dmg
├── av-ip-switch-1.5-macos-apple-silicon.zip
├── av-ip-switch-1.5-macos-intel.dmg
├── av-ip-switch-1.5-macos-intel.zip
├── av-ip-switch-1.5-macos-universal.dmg
└── av-ip-switch-1.5-macos-universal.zip

/tmp/av-ip-switch-mac-build/dist/
├── AV IP-Switch v1.5 (Apple Silicon).app
├── AV IP-Switch v1.5 (Intel).app
└── AV IP-Switch v1.5 (Universelle).app
```

Chaque DMG contient `AV IP-Switch.app`, un raccourci vers **Applications** et le
helper **Installer sur le Bureau.app** (copie dans `/Applications/AV IP-Switch.app`
et crée un raccourci sur le Bureau du compte connecté).

> Le projet source reste sur pCloud. La compilation a été faite sur une copie locale
> (`/tmp/av-ip-switch-mac-build`), conformément à la procédure de passation.

---

## 2. Phase A — Validation locale sans modification réseau

**Risque : aucun.** Cette phase ne change pas la configuration réseau.

| ID | Action | Commande / méthode | État |
|---|---|---|---|
| A1 | Livraison des artefacts v1.5 | `.dmg`, `.zip` et `SHA256SUMS.txt` copiés dans `mac/dist/`, `.app` gardés en local (`/tmp/av-ip-switch-mac-build/dist/`) | ✅ |
| A2 | Revalider les bundles | `file`, `lipo -info`, `vtool -show-build`, `codesign --verify --deep --strict`, `plutil -p`, `hdiutil verify` | ✅ |
| A3 | Lancer l'app v1.5 | `open "/tmp/av-ip-switch-mac-build/dist/AV IP-Switch v1.5 (Universelle).app"` | ⏳ visuel |
| A4 | Vérifier l'en-tête et le titre | **AV IP-Switch v1.5**, sous-titre localisé | ⏳ visuel |
| A4b | Tester **Créer un raccourci** | Bouton à gauche de **Réglages Réseau**, copie `/Applications/AV IP-Switch.app`, alias `~/Desktop/AV IP-Switch`, message barre de statut, disparition automatique du bouton | ⏳ visuel |
| A5 | Vérifier les cartes | Wi-Fi/Ethernet, adresse actuelle, « Wi-Fi — en0 » | ⏳ visuel |
| A6 | Tester le ping depuis l'onglet | Adresse de la passerelle, autorisation Réseau local si demandée | ⏳ visuel |
| A6b | Tester **Scan réseaux (Beta)** | Scan `/24` local, progression + bouton **Arrêter**, tri par colonne, double-clic / menu copier IP, panneau Détails | ⏳ visuel |
| A7 | Tester le thème clair/sombre & migration | Bascule + relance ; conservation des préférences `EasyIPSwitch.*` | ⏳ visuel |
| A8 | Tester les liens du pied de page | `https://www.angelivisions.com/[lang]/av-ip-switch` (selon langue active) et don dans le navigateur | ⏳ visuel |
| A9 | Tester **Réglages Réseau** | Ouvre Réglages Système → Réseau | ⏳ visuel |
| A10 | Tester la confirmation de fermeture | Titre « Quitter AV IP-Switch ? », QR code, lien « Soutenir AV IP-Switch » et 3 choix | ⏳ visuel |
| A10a | Premier lancement sans accord | Fenêtre **Conditions d'utilisation et RGPD** (texte AV IP-Switch) | ⏳ visuel |
| A11 | Tests Swift complets | **74 tests**, **8 suites** : `IPv4`, `AdapterCardModel`, `PingRunner`, `ScanRangeParser` (v1.5 + `LocalDiscovery` + planificateurs + suggestions), `AppInfo`, `Localization`, `TermsConsent`, `AppShortcutInstaller` | ✅ |
| A12 | Tester un zip après extraction | Extraction locale, signature valide, lancement OK | ✅ |
| A13 | Documenter les résultats | `ETAT-DU-PROJET-MACOS.md`, `README.md`, ce plan | ✅ |

### Tests automatisés ajoutés

La cible `EasyIPSwitchTests` est dans `Package.swift` et utilise **Swift Testing**.
Elle couvre :

- `IPv4.parse` : adresses valides, octets > 255, format incomplet, espaces ;
- `IPv4.isValidMask` : masques contigus et non contigus ;
- `IPv4.isAPIPA` / `isForbidden` ;
- `AdapterCardModel` : passage DHCP → fixe, valeurs par défaut, `isDirty`,
  validation IP/masque/passerelle, passerelle hors sous-réseau, conservation du
  brouillon, réinitialisation, **suggestion automatique de passerelle** ;
- `PingRunner.parse` : statistiques complètes, perte totale, sortie sans statistiques ;
- `AppInfo` : version, liens, copyright ;
- `Localization` : langue par défaut, persistance, repli français, traductions,
  formatage localisé, drapeaux ;
- `TermsConsent` : absence d'accord, mémorisation, refus non mémorisé, textes
  RGPD dans les quatre langues.

Passerelle suggérée : `192.168.2.101` / `255.255.255.0` → `192.168.2.1`. Une
passerelle héritée du DHCP suit un changement de sous-réseau ; une valeur saisie
manuellement n'est jamais écrasée ; une valeur effacée reste vide.

Commande sur ce Mac (Command Line Tools seuls) :

```bash
bash scripts/test.sh
```

Le script ajoute les chemins de `Testing.framework` nécessaires aux CLT. Avec Xcode
complet, `swift test` fonctionne directement. Le framework Swift Testing est construit
pour macOS 14 : les tests nécessitent donc un Mac récent, mais **l'application reste
ciblée macOS 12**.

---

## 3. Phase B — Tests réseau réels

**Risque : modification de la configuration réseau. Autorisation administrateur requise.**
Ne jamais saisir le mot de passe administrateur dans la conversation OpenCode : macOS
affiche lui-même la boîte de dialogue.

### Prérequis obligatoires

1. Noter la configuration actuelle de l'interface de test.
2. Utiliser une interface **de secours** (USB Ethernet, Thunderbolt Bridge ou adaptateur
   non utilisé), jamais le Wi-Fi qui porte la session si l'accès est distant.
3. Avoir un moyen de revenir en DHCP : câble réseau actif, autre Mac, ou accès physique.
4. Ne pas tester la passerelle vide sur une connexion indispensable.

### Ordre des tests

| ID | Test | Interface conseillée | État |
|---|---|---|---|
| B1 / T07 | DHCP → adresse fixe | Interface de secours | ⏳ |
| B2 / T08 | Adresse fixe → DHCP | La même interface | ⏳ |
| B3 / T09 | Adresse fixe sans passerelle | Interface de secours | ⏳ |
| B4 / T14 | Désactiver puis réactiver un service | Interface non utilisée | ⏳ |
| B5 / T22 | Annuler l'autorisation admin | Interface de secours | ⏳ |
| B6 / T23 | Actualisation auto avec brouillon | Interface de secours | ⏳ |
| B7 / T15 | Bouton **Tester** d'une carte | Interface active | ⏳ |
| B8 / T17 | Ping vers la passerelle | Wi-Fi ou Ethernet | ⏳ |

### Précautions

- Le bouton **Changer** applique immédiatement la configuration ; vérifier deux fois
  l'adresse, le masque et la passerelle avant de valider.
- T14 peut couper l'accès réseau de l'interface choisie.
- T22 doit être testé en cliquant sur **Annuler** dans la boîte macOS, pas en quittant
  l'application.
- En cas d'échec, revenir en DHCP avec `networksetup` ou les Réglages Système avant
  de continuer.

---

## 4. Phase C — Distribution

| ID | Action | Détail | État |
|---|---|---|---|
| C1 | Créer un DMG par architecture | DMG HFS+ compressés avec `AV IP-Switch.app` et raccourci Applications, générés par `build-mac.sh` | ✅ |
| C2 | Tester la quarantaine | Télécharger le DMG, l'ouvrir, vérifier Gatekeeper | ⏳ |
| C3 | Signature Developer ID | Compte Apple Developer + certificat | ⏳ optionnel |
| C4 | Notarisation | `notarytool submit` + `stapler` | ⏳ optionnel |
| C5 | Publier release GitHub & site web | Release `v1.5-macos` publiée ; `danijay75/angelivisions` mis à jour (`macVersion: "1.5"`) ; déploiement prod à lancer depuis Windows (`.\.agent\deploy.ps1`) | ✅ / ⏳ prod |
| C6 | Vérifier les versions | `1.5` et `AV IP-Switch` dans `Info.plist`, `AppInfo.swift` et les tests | ✅ |

Pour un usage local, la signature ad-hoc actuelle suffit. Pour une diffusion publique
sans avertissement Gatekeeper, il faut un certificat **Developer ID Application** et
une notarisation.

---

## 5. Phase D — Industrialisation

| ID | Action | Détail |
|---|---|---|
| D1 | Initialiser Git | `git init`, `.gitignore` pour `mac/build`, `mac/dist`, `.DS_Store` |
| D2 | CI macOS | GitHub Actions `macos-latest` : build universel + tests |
| D3 | Script de release | Version, build, zip, DMG, notes de version |
| D4 | Vérification pCloud | Toujours compiler depuis une copie locale |

---

## 6. Ordre recommandé

1. **Maintenant** : A1 à A4 (livraison des artefacts, lancement, vérification visuelle).
2. **Ensuite** : A5 à A13 (tests sans risque et tests Swift).
3. **Avec accord explicite** : Phase B (modifications réseau).
4. **Quand les tests sont verts** : Phase C (DMG, quarantaine, notarisation).
5. **Enfin** : Phase D (Git, CI, release).

---

## 7. Commandes utiles

```bash
# Se placer dans le dossier macOS
cd mac

# Compiler Intel + Apple Silicon
bash scripts/build-mac.sh

# Compiler aussi l'universel
bash scripts/build-mac.sh --universal

# Vérifier les architectures
file "dist/AV IP-Switch v1.5 (Intel).app/Contents/MacOS/EasyIPSwitch"
file "dist/AV IP-Switch v1.5 (Apple Silicon).app/Contents/MacOS/EasyIPSwitch"
lipo -info "dist/AV IP-Switch v1.5 (Universelle).app/Contents/MacOS/EasyIPSwitch"

# Vérifier la signature
codesign --verify --deep --strict --verbose=2 "dist/AV IP-Switch v1.5 (Universelle).app"

# Vérifier le bundle et les DMG
plutil -p "dist/AV IP-Switch v1.5 (Universelle).app/Contents/Info.plist"
hdiutil verify "dist/av-ip-switch-1.5-macos-universal.dmg"

# Lancer
open "dist/AV IP-Switch v1.5 (Universelle).app"

# Tests Swift
bash scripts/test.sh --scratch-path /tmp/av-ip-switch-swiftpm
```

---

## 8. Décisions à prendre

1. **Artefacts** : livrer les `.zip` dans `mac/dist/` ou tout garder en local ?
2. **Interface de test** : quelle interface peut être modifiée sans risque ?
3. **Distribution** : usage local uniquement, ou signature Developer ID + notarisation ?
4. **Tests Swift** : souhaitez-vous que je les ajoute maintenant ?

Tant que ces points ne sont pas tranchés, les phases A1, A11 et B ne peuvent pas
être finalisées.
