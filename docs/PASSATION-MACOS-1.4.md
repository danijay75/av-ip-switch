# Passation macOS — AV IP-Switch v1.4

Document de passation entre l'instance Antigravity Windows et l'instance Antigravity sur **le Mac dédié** (le dossier `mac/` n'est jamais modifié depuis Windows, conformément à `AGENTS.md`).

> [!NOTE]
> **Statut au 1er décembre 2026 — Nouvelle passation active pour macOS v1.4 : ajout de l'onglet « Scan réseaux (Beta) ».**
> Le renommage `AV IP-Switch`, le bouton `Créer un raccourci` et le pied de page localisé ont déjà été implémentés et publiés sur macOS (`v1.4-macos`, commit `44e8402`). Sur Windows (`v1.4`), l'onglet **Scan réseaux** a été renommé **`Scan réseaux (Beta)`** et recomposé. Il reste maintenant à porter **Scan réseaux (Beta)** (Lot 1, sans agent) dans **macOS v1.4** selon la **[section 8](#8-passation-macos-v14--ajout-de-longlet-scan-réseaux-beta)**.

> [!IMPORTANT]
> **Règle de périmètre** : depuis Windows, ne jamais intervenir sur `mac/` (`AGENTS.md`). Sur le Mac dédié, après `git pull`, suivre la **section 8** ci-dessous.

---

## Prompt prêt à coller dans Antigravity sur le Mac

```text
Mets d'abord le dépôt Git à jour (`git pull --rebase origin main` dans `AV IP-Switch`), puis lis intégralement la section 8 de `docs/PASSATION-MACOS-1.4.md` ainsi que `docs/SCAN-RESEAUX-2.0.1.md` et les fichiers Windows de référence (`src/ScanRangeParser.cs`, `src/NetworkScanner.cs`, `src/ScanView.cs`, `src/Localization.cs` lignes 954-1051). Implémente ensuite l'onglet « Scan réseaux (Beta) » (Lot 1) sur macOS dans AV IP-Switch v1.4, ajoute les tests Swift, exécute `bash mac/scripts/test.sh --scratch-path /tmp/av-ip-switch-swiftpm` et `bash mac/scripts/build-mac.sh --universal`, mets à jour `mac/README.md`, `mac/PLAN-ACTION-MACOS.md`, `mac/ETAT-DU-PROJET-MACOS.md` et la release GitHub `v1.4-macos`, puis mets à jour `danijay75/angelivisions` et `docs/PASSATION-MACOS-1.4.md`.
```

---

## 1. État actuel du projet (v1.4 Windows + macOS)

### Schéma de versionnage simplifié (`1.x`)
- Les numéros de version à trois chiffres (`1.2.1`, `1.2.2`, etc.) ont été abandonnés au profit d'un format simple **`1.x`** (`1.4`, `1.5`, etc.).
- La version commune Windows et macOS est désormais **`1.4`** (`v1.4`).

### Dépôt GitHub et artefacts Windows & macOS
- **Dépôt GitHub** : `https://github.com/danijay75/av-ip-switch.git` (anciennement `danijay75/easy-ip-switch`).
- **Branche `main`** :
  - Windows **v1.4** compilé, testé et poussé (`ed81257`).
  - macOS **v1.4** compilé, testé et poussé (`44e8402`).
- **Release GitHub Windows publiée** : [`v1.4`](https://github.com/danijay75/av-ip-switch/releases/tag/v1.4) (actifs Windows uniquement, recompilée avec l'onglet `Scan réseaux (Beta)`) :
  - `av-ip-switch-1.4-windows.exe` (335 360 octets, SHA-256 `735D0F8D769AC3548E0DC48879CCF58C91A3309E4B8D7B1AC75F56F1506F47F2`)
  - `av-ip-switch-1.4-windows.zip` (138 255 octets, SHA-256 `F7986439D0C5EAAAF9A6B8DEAF5E552D9C06D6B1560E0DD05ECAE60C8E8B4DB9`)
  - `SHA256SUMS.txt`
- **Release GitHub macOS publiée** : [`v1.4-macos`](https://github.com/danijay75/av-ip-switch/releases/tag/v1.4-macos) (7 actifs : 3 DMG + 3 ZIP + `SHA256SUMS.txt`, voir section 7.3).
- **Tests vérifiés** :
  - Windows : `powershell -ExecutionPolicy Bypass -File .\tests\run.ps1` -> `AV IP-Switch tests passed (461 assertions).`
  - macOS : `bash mac/scripts/test.sh --scratch-path /tmp/av-ip-switch-swiftpm` -> `Test run with 56 tests in 7 suites passed.`

### Site web (`danijay75/angelivisions`)
- **Pages localisées en ligne (HTTP 200)** :
  - `https://angelivisions.com/fr/av-ip-switch`
  - `https://angelivisions.com/en/av-ip-switch`
  - `https://angelivisions.com/de/av-ip-switch`
  - `https://angelivisions.com/es/av-ip-switch`
  - Redirections 301/308 configurées depuis `/easy-ip-switch*` et `/av-ip-switch*`, sitemap soumis à Google Search Console (`sc-domain:angelivisions.com`) et IndexNow.
- **Dépôt GitHub `danijay75/angelivisions` (`main`, commit `65dbda3`)** :
  - `windowsVersion`: `"1.4"` (téléchargements dans `public/downloads/av-ip-switch/`)
  - `macVersion`: `"1.4"` (DMG macOS `1.4` ajoutés dans `public/downloads/av-ip-switch/`, `SHA256SUMS.txt`, `av-ip-switch-landing.tsx`, `seo.ts` et `content.ts` mis à jour ; les anciens DMG 1.1.3 restent conservés dans `public/downloads/easy-ip-switch/`).
  - **Déploiement production** : **en ligne et vérifié le 1er décembre 2026** (déploiement incluant `65dbda3`).

### Dossier `mac/`
- Porté en **`AV IP-Switch` v1.4** sur le Mac dédié (commit `44e8402`). Ne pas modifier `mac/` depuis Windows.

---

## 2. Synchronisation Git à exécuter sur le Mac

Avant toute lecture ou édition sur le Mac, mettre à jour l'URL du remote (si ce n'est pas déjà fait suite au renommage du dépôt) et récupérer `main` :

```bash
git remote set-url origin https://github.com/danijay75/av-ip-switch.git
git fetch origin
git pull --rebase origin main
```

---

## 3. Périmètre complet du travail macOS (v1.4)

### A. Renommage complet `Easy IP-Switch` -> `AV IP-Switch` et passage en `1.4`

Inspecter chaque fichier ci-dessous avant modification afin de mettre à jour toutes les références utilisateur, identifiants et métadonnées :

1. **`mac/Info.plist`** :
   - `CFBundleDisplayName` -> `AV IP-Switch`
   - `CFBundleName` -> `AV IP-Switch`
   - `CFBundleShortVersionString` -> `1.4`
   - `CFBundleVersion` -> `1.4`
   - `CFBundleIdentifier` -> évaluer le passage vers `com.angelivisions.avipswitch` (en tenant compte de la migration éventuelle des préférences utilisateur, voir point B)
   - `CFBundleExecutable` -> conserver `EasyIPSwitch` si `Package.swift` garde ce nom de cible, ou aligner sur `AVIPSwitch` si la cible SwiftPM est renommée.
   - `NSLocalNetworkUsageDescription` -> remplacer `Easy IP-Switch` par `AV IP-Switch`.
   - **Ajouter** `NSDesktopFolderUsageDescription` (requis pour TCC lors de l'accès à `~/Desktop` pour la création/vérification de l'alias sur le Bureau).

2. **`mac/Package.swift`** (optionnel si renommage technique du binaire/module) :
   - Actuellement package/exécutable/cible `EasyIPSwitch`, test `EasyIPSwitchTests`, `.macOS(.v12)`. Si la cible est renommée en `AVIPSwitch`, mettre à jour `Info.plist`, `scripts/build-mac.sh` et les imports dans `Tests/`. Sinon, conserver les noms de cible internes et mettre à jour uniquement le nom d'affichage/bundle `AV IP-Switch` (plus simple et sans risque de casser les imports).

3. **`mac/Sources/EasyIPSwitch/AppInfo.swift`** :
   - `productName = "AV IP-Switch"`
   - `version = "1.4"`
   - Ajouter un helper `websiteURL(for language: AppLanguage)` retournant :
     - `fr` -> `https://www.angelivisions.com/fr/av-ip-switch`
     - `en` -> `https://www.angelivisions.com/en/av-ip-switch`
     - `de` -> `https://www.angelivisions.com/de/av-ip-switch`
     - `es` -> `https://www.angelivisions.com/es/av-ip-switch`
   - Conserver `websiteURL` par défaut cohérent (ex. `https://www.angelivisions.com/fr/av-ip-switch` ou fallback selon usage) et `donationURL`.
   - S'inspirer de l'implémentation Windows dans `src/AppInfo.cs`.

4. **`mac/Sources/EasyIPSwitch/Views/ContentView.swift`** :
   - Dans `FooterView` (ligne ~283) : remplacer `Link("angelivisions.com", destination: AppInfo.websiteURL)` par `AppInfo.websiteURL(for: language)` afin que le lien du pied de page pointe vers `www.angelivisions.com/[lang]/av-ip-switch`.
   - Dans `TabBarView` (lignes ~120-167) : ajouter le bouton `Créer un raccourci` à gauche du bouton `Réglages Réseau` (détails en section 4).

5. **Chaînes UI et mentions `Easy IP-Switch` à passer en `AV IP-Switch`** :
   - `mac/Sources/EasyIPSwitch/EasyIPSwitchApp.swift` (lignes ~152, ~168)
   - `mac/Sources/EasyIPSwitch/QuitDialog.swift` (ligne ~101 : `"Soutenir AV IP-Switch"`)
   - `mac/Sources/EasyIPSwitch/TermsView.swift` (ligne ~16 : `"Veuillez lire et accepter les présentes conditions pour utiliser AV IP-Switch."`)
   - `mac/Sources/EasyIPSwitch/TermsContent.swift` (4 langues : `french`, `english`, `german`, `spanish`)
   - `mac/Sources/EasyIPSwitch/LocalizationCatalog.swift` (lignes ~15, 23, 32-34, 43, 100 + nouvelles clés pour le raccourci)
   - `mac/Sources/EasyIPSwitch/LocalizationExtras.swift` (ligne ~55 + nouvelles clés pour le raccourci)
   - `mac/Sources/EasyIPSwitch/NetworkReader.swift` (lines ~12-13 : `"AV IP-Switch" as CFString`)

6. **`mac/scripts/build-mac.sh`** :
   - `APP_BASENAME="AV IP-Switch"`
   - Version par défaut -> aligner (ne plus laisser `'1.1.1'` en fallback)
   - Nommage DMG / AppleScript -> `/Applications/AV IP-Switch.app` et lien Desktop `"AV IP-Switch"`
   - Vérifier la cohérence des noms d'artefacts produits (`av-ip-switch-1.4-macos-...dmg`).

### B. Migration des préférences `UserDefaults` (sans perte pour les utilisateurs existants)
Clés actuellement présentes :
- `TermsConsent.swift` (`line 11`): `"EasyIPSwitch.termsAccepted"` -> `"AVIPSwitch.termsAccepted"`
- `AppTheme.swift` (`line 81`): `"EasyIPSwitch.isDark"` -> `"AVIPSwitch.isDark"`
- `Localization.swift` (`line 139`): `"EasyIPSwitch.language"` -> `"AVIPSwitch.language"`

Si ces clés sont migrées vers `AVIPSwitch.*`, implémenter une migration one-shot au démarrage (si la nouvelle clé `AVIPSwitch.*` n'existe pas encore, recopier l'ancienne valeur `EasyIPSwitch.*` puis écrire dans la nouvelle clé) pour que l'utilisateur n'ait pas à réaccepter les conditions ou reconfigurer sa langue/thème.

---

## 4. Spécification complète de la fonction « Créer un raccourci » (v1.4)

S'appuyer sur le comportement de référence Windows implémenté dans `src/AppShortcut.cs`, `src/MainForm.cs`, `src/Localization.cs` et `tests/AppShortcutTests.cs`, avec les adaptations validées pour macOS.

### Décisions produit validées avec l'utilisateur
1. **Emplacement UI** : bouton `Créer un raccourci` placé **à gauche** du bouton `Réglages Réseau` dans `TabBarView` (`ContentView.swift`, `.secondary`).
2. **Dossier de copie sur macOS** : **`/Applications/AV IP-Switch.app`** (nom fixe, sans numéro de version dans le nom du `.app`).
3. **Comportement en cas de copie/raccourci existant** :
   - Si `/Applications/AV IP-Switch.app` existe avec une version différente (ou si l'app courante est plus récente / différente), mettre à jour la copie dans `/Applications` sans écraser de fichiers tiers non liés.
   - Créer ou mettre à jour l'alias sur le Bureau sans créer de doublons (`AV IP-Switch 2`, etc.).
4. **Type de raccourci sur le Bureau** : **Alias Finder natif** (`~/Desktop/AV IP-Switch`) créé via `URL.bookmarkData(options: .suitableForBookmarkFile, ...)` puis `URL.writeBookmarkData(_:to:options:)`.
5. **Comportement après clic** : rester dans l'application ouverte et afficher un message de confirmation avec le(s) chemin(s) créé(s)/mis à jour dans la barre de statut (`StatusBarView`).
6. **Disparition automatique du bouton + règle fail-open** :
   - Le bouton `Créer un raccourci` doit **disparaître automatiquement** si `/Applications/AV IP-Switch.app` existe déjà à la version courante (`1.4`) **ET** qu'un alias/raccourci valide vers `/Applications/AV IP-Switch.app` existe déjà sur `~/Desktop`.
   - **Règle de repli (*fail-open*)** : si l'application n'a pas accès au Bureau/Applications ou ne peut pas vérifier (ex. erreur TCC/EPERM), **laisser le bouton affiché par défaut**.

### Contraintes techniques macOS et solutions recommandées

Lire d'abord `mac/Sources/EasyIPSwitch/AppModel.swift` en entier avant de concevoir l'état (`@Published var showShortcutButton: Bool`, action, messages de statut). Créer un module dédié `mac/Sources/EasyIPSwitch/AppShortcutInstaller.swift` avec protocoles/dépendances injectables pour les tests unitaires :

1. **Résolution du bundle source & App Translocation** :
   - Si l'app est lancée depuis un DMG ou un téléchargement non déplacé, macOS peut monter l'app en lecture seule via App Translocation (`/private/var/folders/.../AppTranslocation/...`).
   - Utiliser `Bundle.main.bundleURL` (en vérifiant si le bundle source correspond déjà à `/Applications/AV IP-Switch.app` via `standardizedFileURL.resolvingSymlinksInPath()`).
   - Copier le `.app` complet avec `/usr/bin/ditto` (préserve les permissions exécutables, symlinks internes, ressources et signature de code), contrairement à un simple `FileManager.copyItem` parfois capricieux sur les bundles signés.
   - Si `Bundle.main.bundleURL` pointe déjà sur `/Applications/AV IP-Switch.app` (même chemin standardisé), sauter la copie et créer/mettre à jour uniquement l'alias Bureau.

2. **Droits d'écriture dans `/Applications`** :
   - Si l'utilisateur courant est administrateur et que `/Applications` est accessible en écriture (cas standard), copier directement (via `ditto` dans un répertoire temporaire puis remplacement atomique ou `ditto` après suppression de l'ancienne copie `AV IP-Switch.app` uniquement).
   - Si l'utilisateur n'a pas la permission d'écrire dans `/Applications` (compte standard ou bundle appartenant à `root`), proposer un fallback `NSAppleScript` / `osascript -e 'do shell script "..." with administrator privileges'` pour exécuter le `ditto` avec élévation macOS standard. En cas d'annulation utilisateur, afficher un message d'état explicite sans planter.

3. **Protection TCC de `~/Desktop` (précaution critique au démarrage)** :
   - Sur macOS, lire le contenu de `~/Desktop` ou appeler `FileManager.default.fileExists(atPath:)` / `URL.resourceValues` sur `~/Desktop/AV IP-Switch` peut déclencher la boîte de dialogue système TCC *« AV IP-Switch souhaite accéder aux fichiers du dossier Bureau »*.
   - **Ne pas déclencher cette popup TCC de manière intempestive au premier lancement** si la copie `/Applications/AV IP-Switch.app` n'existe même pas encore ou n'est pas à la version courante (`1.4`) !
   - Ordre de vérification recommandé au démarrage (et au retour au premier plan) :
     1. Vérifier d'abord `/Applications/AV IP-Switch.app/Contents/Info.plist` (`CFBundleShortVersionString == AppInfo.version`). S'il est absent ou à une autre version -> retourner `false` (bouton **visible**) **sans toucher à `~/Desktop`**.
     2. Optionnellement, mémoriser un drapeau/cache léger ou vérifier `~/Desktop/AV IP-Switch` : si un accès à `~/Desktop` échoue pour permission (`NSFileReadNoPermissionError` / `EPERM` / TCC refusé) -> **fail-open** (`showShortcutButton = true`), ne jamais bloquer le démarrage.
     3. Vérifier que l'élément sur `~/Desktop/AV IP-Switch` (ou un alias valide détecté) est bien un alias/bookmark (ou symlink) qui résout vers `/Applications/AV IP-Switch.app` via `URL(resolvingAliasFileAt:)` / `URL(resolvingBookmarkData:...)`.
   - Déclarer `NSDesktopFolderUsageDescription` dans `mac/Info.plist` pour que la demande d'autorisation macOS soit claire si elle apparaît lors du clic ou de la vérification.
   - Remarque sécurité sur l'écrasement : ne jamais écraser un fichier/dossier utilisateur arbitraire sur le Bureau s'il ne s'agit pas d'un alias/symlink (ou demander/préserver et signaler clairement dans la barre de statut si un fichier non-raccourci portant exactement ce nom existe déjà).

4. **Localisation (FR / EN / DE / ES)** :
   Ajouter dans `LocalizationCatalog.swift` et `LocalizationExtras.swift` les traductions cohérentes avec `src/Localization.cs` (Windows), adaptées à macOS (`/Applications` au lieu de `Documents`) :
   - Bouton :
     - FR : `"Créer un raccourci"`
     - EN : `"Create shortcut"`
     - DE : `"Verknüpfung erstellen"`
     - ES : `"Crear acceso directo"`
   - Confirmation barre de statut (succès) :
     - FR : `"Copie installée dans /Applications et raccourci créé sur le Bureau."` (adapter si déjà dans `/Applications` -> raccourci créé/mis à jour)
     - EN : `"Copy installed in /Applications and shortcut created on the Desktop."`
     - DE : `"Kopie in /Applications installiert und Verknüpfung auf dem Schreibtisch erstellt."`
     - ES : `"Copia instalada en /Applications y acceso directo creado en el Escritorio."`
   - Erreurs explicites (annulation admin, erreur TCC Bureau, erreur copie).

---

## 5. Point d'attention optionnel : parité « Scan réseaux »

Avant de publier `1.4` sur macOS, vérifier si l'onglet **Scan réseaux** (Lot 1 : découverte locale sans agent) doit également être porté ou non sur macOS. Pour référence côté Windows :
- Spécification : `docs/SCAN-RESEAUX-2.0.1.md`
- Implémentation Windows : `src/ScanView.cs`, `src/NetworkScanner.cs`, `src/ScanRangeParser.cs`.

*(Dans l'immédiat, l'objectif prioritaire de cette passation est le renommage `AV IP-Switch`, le lien pied de page, et la fonction `Créer un raccourci` en `v1.4`.)*

---

## 6. Documentation, tests, build et publication après implémentation sur Mac

### 1. Documentation macOS à mettre à jour sur le Mac
- `mac/PLAN-ACTION-MACOS.md`
- `mac/ETAT-DU-PROJET-MACOS.md`
- `mac/README.md`

### 2. Tests Swift (`mac/Tests/EasyIPSwitchTests/`)
- Mettre à jour `AppInfoTests.swift` (`"AV IP-Switch"`, `"1.4"`, URLs localisées `www.angelivisions.com/[lang]/av-ip-switch`).
- Mettre à jour `TermsConsentTests.swift` (mention `"AV IP-Switch"` et clé migrée).
- Créer `AppShortcutInstallerTests.swift` couvrant :
  - copie/mise à jour dans un dossier Applications simulé (`TempDirectory`),
  - création et mise à jour d'alias sans doublon,
  - détection « déjà installé » -> bouton masqué quand copie `1.4` + alias valide sont présents,
  - cas version différente -> bouton affiché,
  - cas erreur permission / échec vérification -> **fail-open** (bouton affiché par défaut),
  - refus d'écraser un fichier utilisateur non-alias déjà présent.

### 3. Build et vérifications sur Mac
```bash
bash mac/scripts/test.sh
bash mac/scripts/build-mac.sh --universal
```
- Vérifier visuellement dans l'app lancée :
  - le titre/nom `AV IP-Switch` et la version `1.4`,
  - le bouton `Créer un raccourci` à gauche de `Réglages Réseau`,
  - le comportement après clic (copie `/Applications/AV IP-Switch.app` + alias `~/Desktop/AV IP-Switch` + message barre de statut + disparition du bouton),
  - le lien pied de page ouvrant `https://www.angelivisions.com/[lang]/av-ip-switch`.

### 4. Publication GitHub & Site web
1. Commiter et pousser les changements `mac/` sur `danijay75/av-ip-switch` (`main`).
2. Publier la release GitHub **`v1.4-macos`** (ou compléter `v1.4` selon la convention choisie) avec le `.dmg` Universal et `SHA256SUMS.txt`.
3. Mettre à jour le site `danijay75/angelivisions` :
   - copier les nouveaux `.dmg` dans `public/downloads/av-ip-switch/` et mettre à jour `SHA256SUMS.txt`,
   - passer `macVersion` à `"1.4"` dans `app/av-ip-switch-page/release.json` (et vérifier `av-ip-switch-landing.tsx`, `seo.ts`, `content.ts`),
   - redéployer le site en production (depuis Windows avec `.\.agent\deploy.ps1`).

---

## 7. Compte rendu de retour vers Windows (29 novembre 2026)

Travail exécuté sur le Mac dédié (Apple Silicon `arm64`, macOS `26.6.2` `25G83`, Swift `6.3.3`) et publié sur GitHub :

### 7.1 Ce qui a été créé et modifié sur le Mac

1. **Renommage complet `Easy IP-Switch` → `AV IP-Switch` et version `1.4`** :
   - `mac/Info.plist` : `CFBundleDisplayName` / `CFBundleName` → `AV IP-Switch`, `CFBundleIdentifier` → `com.angelivisions.avipswitch`, `CFBundleShortVersionString` / `CFBundleVersion` → `1.4`, `CFBundleExecutable` conservé (`EasyIPSwitch`), `NSLocalNetworkUsageDescription` mise à jour et ajout de `NSDesktopFolderUsageDescription`.
   - `mac/Sources/EasyIPSwitch/AppInfo.swift` : `productName = "AV IP-Switch"`, `version = "1.4"`, `websiteURL` et helper `websiteURL(for language: AppLanguage)` retournant `https://www.angelivisions.com/[fr|en|de|es]/av-ip-switch`.
   - Mentions UI, dialogues et chaînes localisées renommées : `EasyIPSwitchApp.swift`, `QuitDialog.swift`, `TermsView.swift`, `TermsContent.swift` (4 langues), `NetworkReader.swift`, `LocalizationCatalog.swift`, `LocalizationExtras.swift`.

2. **Migration sans perte des préférences `UserDefaults`** :
   - **Nouveau fichier** `mac/Sources/EasyIPSwitch/PreferencesMigration.swift` : migration one-shot au démarrage (`EasyIPSwitchApp.init()`) et à l'initialisation de chaque store, depuis `UserDefaults.standard` et l'ancien domaine `com.angelivisions.easyipswitch` :
     - `EasyIPSwitch.termsAccepted` → `AVIPSwitch.termsAccepted` (`TermsConsent.swift`)
     - `EasyIPSwitch.isDark` → `AVIPSwitch.isDark` (`AppTheme.swift`)
     - `EasyIPSwitch.language` → `AVIPSwitch.language` (`Localization.swift`)

3. **Fonction « Créer un raccourci » et lien pied de page localisé** :
   - **Nouveau fichier** `mac/Sources/EasyIPSwitch/AppShortcutInstaller.swift` (`AppShortcutBackend`, `AppBundleCopier`, `DittoAppBundleCopier`, `AppShortcutInstaller`, `AppShortcutResult`) :
     - Copie atomique du bundle vers `/Applications/AV IP-Switch.app` via `/usr/bin/ditto` (avec repli `/usr/bin/osascript ... with administrator privileges` si `/Applications` n'est pas inscriptible, et gestion explicite de l'annulation utilisateur).
     - Création / mise à jour atomique sans doublon d'un **alias Finder natif** `~/Desktop/AV IP-Switch` (`URL.bookmarkData(options: .suitableForBookmarkFile, ...)` + `URL.writeBookmarkData(_:to:)`).
     - Refus d'écraser tout fichier, dossier ou alias tiers portant le nom `AV IP-Switch` sur le Bureau (ou un fichier non-dossier dans `/Applications`).
     - **Protection TCC & règle *fail-open*** : `isInstalled()` vérifie d'abord `/Applications/AV IP-Switch.app/Contents/Info.plist` (`CFBundleShortVersionString == "1.4"`) sans toucher `~/Desktop` si absent ou obsolète ; toute erreur d'accès Bureau/TCC retourne `false` pour laisser le bouton visible.
   - `mac/Sources/EasyIPSwitch/AppModel.swift` : ajout de `@Published var showShortcutButton`, `@Published var shortcutBusy`, `refreshShortcutStatus()` et `createShortcut()` avec injection `AppShortcutBackend`.
   - `mac/Sources/EasyIPSwitch/Views/ContentView.swift` : bouton **Créer un raccourci** placé à gauche de **Réglages Réseau** dans `TabBarView`, rafraîchissement sur `NSApplication.didBecomeActiveNotification`, et lien du pied de page `AppInfo.websiteURL(for: language.current)`.
   - `mac/Sources/EasyIPSwitch/LocalizationExtras.swift` : traductions FR / EN / DE / ES de tous les libellés et messages d'état/erreur du raccourci.

4. **Build, tests et documentation macOS** :
   - `mac/scripts/build-mac.sh` : `APP_BASENAME="AV IP-Switch"`, fallback `1.4`, staging DMG avec `AV IP-Switch.app`, AppleScript `Installer sur le Bureau.app` et `Lisez-moi.txt` mis à jour, sortie normalisée `av-ip-switch-1.4-macos-{intel,apple-silicon,universal}.{dmg,zip}` + `SHA256SUMS.txt`.
   - Tests Swift : mise à jour de `AppInfoTests.swift`, `TermsConsentTests.swift`, `LocalizationTests.swift` et **nouveau fichier** `mac/Tests/EasyIPSwitchTests/AppShortcutInstallerTests.swift`.
   - Documentation mise à jour : `mac/README.md`, `mac/PLAN-ACTION-MACOS.md`, `mac/ETAT-DU-PROJET-MACOS.md`.

### 7.2 Vérifications exécutées sur le Mac

- **Tests Swift** : `bash mac/scripts/test.sh --scratch-path /tmp/av-ip-switch-swiftpm` → **`Test run with 56 tests in 7 suites passed after 0.102 seconds.`**
- **Build universel** : compilé hors pCloud via `/tmp/av-ip-switch-mac-build/scripts/build-mac.sh --universal` :
  - `file` : `x86_64` (Intel) et `arm64` (Apple Silicon).
  - `lipo -info` : `Architectures in the fat file ... are: x86_64 arm64`.
  - `codesign --verify --deep --strict --verbose=2` : `valid on disk` et `satisfies its Designated Requirement` sur les 3 bundles `.app`.
  - `plutil -p` sur `Info.plist` : `AV IP-Switch`, `1.4`, `com.angelivisions.avipswitch`, `NSDesktopFolderUsageDescription` confirmés.
  - `hdiutil verify` : `VALID` sur les 3 `.dmg`, et contrôle par montage en lecture seule de `av-ip-switch-1.4-macos-universal.dmg` (`AV IP-Switch.app`, `Applications`, `Installer sur le Bureau.app`, `Lisez-moi.txt`).
- **Lancement local** : `/tmp/av-ip-switch-mac-build/dist/AV IP-Switch v1.4 (Universelle).app` lancé avec succès (`PID 4073`). *(Note : les tests visuels manuels complets et les écritures réseau réelles restent à valider à la main sur le Mac selon `mac/PLAN-ACTION-MACOS.md`.)*

### 7.3 Commits, release GitHub et mise à jour du site web

1. **`danijay75/av-ip-switch` (`main`)** :
   - Commit `44e8402` (`feat(mac): passer AV IP-Switch en v1.4 avec raccourci Bureau et migration des preferences`, 24 fichiers dans `mac/`), poussé sur `origin/main` depuis un clone local APFS (pour éviter un problème d'écriture `.git/COMMIT_EDITMSG` sous FUSE pCloud Drive).
   - Release GitHub publiée : [`v1.4-macos`](https://github.com/danijay75/av-ip-switch/releases/tag/v1.4-macos) (les anciens `.dmg`/`.zip` `Easy IP-Switch v1.1.*` restent conservés localement dans `mac/dist/`).

   | Fichier (`mac/dist/` & release `v1.4-macos`) | Taille (octets) | SHA-256 |
   |---|---|---|
   | `av-ip-switch-1.4-macos-apple-silicon.dmg` | 1 307 003 | `da1b78c3fc30cca4af03142388329fad5046ce903538267d548efe1b627fc589` |
   | `av-ip-switch-1.4-macos-intel.dmg` | 1 343 508 | `580826797ae25b222885d73e00e1343923995714dec92ec2f115edf041716278` |
   | `av-ip-switch-1.4-macos-universal.dmg` | 1 902 179 | `272b5acc6f25a4ac5cbf4127ebe3279513766334fa53e05c06cd7b3fa3edf804` |
   | `av-ip-switch-1.4-macos-apple-silicon.zip` | 838 567 | `7daec5c0bc44dbec4b3d2cfb425497330d1733c82294380bc15bed203d066315` |
   | `av-ip-switch-1.4-macos-intel.zip` | 866 609 | `d77ea4894513475509806999d695792966e8ea96067f38b72a2001a9cec35aa6` |
   | `av-ip-switch-1.4-macos-universal.zip` | 1 342 934 | `c1bc454726547bb3f60a0b875c417d4422aa9c2a8a0e2e871c18943017fda975` |
   | `SHA256SUMS.txt` | 618 | `08a51c6251fcbcf559d28ce5764d2cc70fa7f96f8960fc25dabd486fd2179743` |

2. **`danijay75/angelivisions` (`main`)** :
   - Commit `65dbda3` (`feat(av-ip-switch): publier macOS v1.4 et mettre a jour les liens DMG`), poussé sur `origin/main` :
     - `public/downloads/av-ip-switch/` : ajout des 3 DMG macOS `1.4` (`apple-silicon`, `intel`, `universal`) et mise à jour de `SHA256SUMS.txt` (en conservant les 2 lignes Windows `1.4`).
     - `app/av-ip-switch-page/release.json` : `"macVersion": "1.4"`.
     - `app/av-ip-switch-page/av-ip-switch-landing.tsx` & `seo.ts` : liens DMG basculés de `/downloads/easy-ip-switch/easy-ip-switch-...` vers `/downloads/av-ip-switch/av-ip-switch-${...}-macos-{intel,apple-silicon}.dmg`.
     - `app/av-ip-switch-page/content.ts` : `macOS 1.4` et `1,3 Mo` / `1.3 MB` / `1,3 MB` dans les 4 langues (`fr`, `en`, `de`, `es`).
   - Validation exécutée avant push : `npx tsc --noEmit` et `NODE_ENV=production npm run build` réussis (`88/88` pages statiques générées, incluant `/av-ip-switch-page/{fr,en,de,es}`).

### 7.4 Reste à faire côté Windows (et chantiers ultérieurs)

#### Clôture des vérifications côté Windows (effectué le 1er décembre 2026)
- [x] **Synchronisation des dépôts locaux** : `AV IP-Switch` (`f44ac4b`) et `angelivisions` (`446af7c`, incluant `65dbda3`) alignés sur `origin/main`.
- [x] **Mise en production de `angelivisions`** : v1.4 (Windows + macOS) déjà déployée sur le VPS (`deploy.ps1` non relancé afin de préserver les modifications locales en cours pour `av-x-scaler`).
- [x] **Vérifications en ligne effectuées (`curl.exe`)** :
  - `https://angelivisions.com/{fr,en,de,es}/av-ip-switch` : **HTTP 200** sur les 4 langues avec mention `Windows 1.4` et `macOS 1.4` (aucune mention `macOS 1.1.3`).
  - `https://angelivisions.com/downloads/av-ip-switch/av-ip-switch-1.4-macos-intel.dmg` : **HTTP 200** (`1 343 508` octets).
  - `https://angelivisions.com/downloads/av-ip-switch/av-ip-switch-1.4-macos-apple-silicon.dmg` : **HTTP 200** (`1 307 003` octets).
  - `https://angelivisions.com/downloads/av-ip-switch/av-ip-switch-1.4-macos-universal.dmg` : **HTTP 200** (`1 902 179` octets).
  - `https://angelivisions.com/downloads/av-ip-switch/av-ip-switch-1.4-windows.exe` : **HTTP 200** (`335 360` octets).
  - `https://angelivisions.com/downloads/av-ip-switch/SHA256SUMS.txt` : **HTTP 200** (`504` octets, empreintes Windows `1.4` + 3 DMG macOS `1.4` exactes).
  - Release GitHub [`v1.4-macos`](https://github.com/danijay75/av-ip-switch/releases/tag/v1.4-macos) vérifiée (`AV IP-Switch v1.4 (macOS)`).

#### Chantiers ultérieurs non inclus dans la passation initiale (29 nov.)
- **Validation manuelle finale sur Mac** (`mac/PLAN-ACTION-MACOS.md`) : contrôle visuel complet des 4 langues, clic réel sur **Créer un raccourci** vers `/Applications`, tests d'écriture réseau réels (`networksetup`) et test sur Mac Intel physique.
- **Parité « Scan réseaux (Beta) » (Lot 1)** : **activée en v1.4 — voir la section 8 ci-dessous** pour l'implémentation sur macOS.
- **Signature commerciale / Notarisation** : signature Windows Authenticode (`docs/SIGNATURE-WINDOWS.md`) et certificat Apple Developer ID + notarisation macOS (`mac/README.md`).

---

## 8. Passation macOS v1.4 : ajout de l'onglet « Scan réseaux (Beta) »

Suite à la décision produit du 1er décembre 2026, l'onglet **Scan réseaux** est intégré dès la **v1.4** sur **toutes les plateformes** (Windows + macOS), avec la mention **`(Beta)`** visible dans le titre de l'onglet.

Côté Windows, le libellé d'onglet a déjà été passé en `(Beta)` dans cette même version `1.4`.

### 8.1 Libellés exacts de l'onglet (4 langues)

Respecter exactement ces libellés dans `TabBarView` (`ContentView.swift`), `LocalizationCatalog.swift` / `LocalizationExtras.swift` et les tests :

| Langue | Libellé exact |
|---|---|
| Français (`fr`) | `Scan réseaux (Beta)` |
| Anglais (`en`) | `Network scan (Beta)` |
| Allemand (`de`) | `Netzwerk-Scan (Beta)` |
| Espagnol (`es`) | `Escaneo de red (Beta)` |

### 8.2 Fichiers de référence Windows à lire sur le Mac

Avant d'écrire le code Swift, lire intégralement :
1. `docs/SCAN-RESEAUX-2.0.1.md` (spécification fonctionnelle et architecture du Lot 1 sans agent).
2. `src/ScanRangeParser.cs` (règles d'analyse des plages, limites `65 536` adresses, seuil d'avertissement `4 096`).
3. `src/NetworkScanner.cs` (construction des sous-réseaux locaux, sonde ICMP + ARP, résolution des noms, classification OS).
4. `src/ScanView.cs` (disposition UI, tableau triable, zone Détails, menu contextuel / copier IP, case agents distants désactivée, horloge relative).
5. `src/Localization.cs` lignes **954 à 1051** (toutes les chaînes exactes en FR / EN / DE / ES).

### 8.3 Fichiers `mac/` à créer et modifier sur le Mac

1. **`mac/Sources/EasyIPSwitch/Models.swift`** :
   - Ajouter `.scan` à l'enum `MainTab` (`cards`, `ping`, `scan`).

2. **`mac/Sources/EasyIPSwitch/ScanRangeParser.swift`** *(nouveau)* :
   - Port exact de `src/ScanRangeParser.cs` :
     - Formats supportés séparés par `,` ou `;` : CIDR (`192.168.1.0/24`), intervalle (`192.168.1.10-50` ou fin complète `192.168.1.10-192.168.1.50`), IP unique (`192.168.1.1`).
     - Pour un CIDR `/0..30`, exclure réseau et broadcast (comme Windows `ScanView.cs` / `NetworkScanner.cs`, en `/31` et `/32` inclure toutes les adresses de la plage).
     - Limites identiques : max **65 536** adresses par plage et au total (`RangeTooLarge`, `TotalTooLarge`), seuil d'avertissement à **> 4 096** adresses (`NSAlert` de confirmation avant lancement).

3. **`mac/Sources/EasyIPSwitch/NetworkScanner.swift`** *(nouveau)* :
   - **Fonctionnement Lot 1 sans privilèges `root`** sur macOS :
     - **Sous-réseaux locaux** : calculés depuis les interfaces actives chargées dans `model.cards` (ignorer interfaces désactivées, sans IP/masque valide ou APIPA `169.254.x.x`), plus l'entrée `Toutes les cartes` / CIDR individuels.
     - **Découverte d'hôtes sans root** :
       - Sonde ICMP non privilégiée (`socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)` ou exécution bornée de `/sbin/ping -c 1 -W ...` par lots avec concurrence maîtrisée, ex. 32 à 64 tâches via `TaskGroup`), avec mesure RTT et extraction du TTL lorsque disponible.
       - Note : comme le ping ou une sonde UDP port 33434 / 80 peuplent le cache ARP du noyau macOS même pour les machines bloquant ICMP en pare-feu, lire ensuite `/usr/sbin/arp -an` pour récupérer les **adresses MAC** et détecter les machines présentes en ARP même si l'ICMP n'a pas répondu (cocher `ARP` / `ICMP`, RTT si ICMP a répondu).
     - **Résolution de noms** : reverse DNS (`getnameinfo` / `CFHost`) + mDNS/Bonjour sur `.local` ou NetBIOS si accessible, de façon asynchrone avec annulation propre.
     - **Heuristique OS (`HostSystem`)** : reprise de la logique Windows (TTL ~128 -> Windows, ~64 -> Mac/Linux, ~255 -> Équipement réseau, ou Inconnu).
     - **Annulation** : prise en charge immédiate du bouton **Arrêter** (`Task` / `CancellationToken`), et progression en direct (`Scan de {0}… {1}/{2}`).

4. **`mac/Sources/EasyIPSwitch/Views/ScanView.swift`** *(nouveau)* :
   - Interface SwiftUI cohérente avec `CardsView`, `PingView` et `ThemeState` :
     - En-tête : titre `"Scanner le réseau local"` + sous-titre `"Découvrez les machines connectées, leur adresse et leur système. Les agents ajoutent le DHCP, le pare-feu et les actions à distance."`
     - Sélecteur `Carte réseau / sous-réseau` (toutes les cartes + chaque sous-réseau local), champ `Plage à scanner` (pré-rempli automatiquement tant que l'utilisateur n'édite pas manuellement), boutons **Scanner** (primaire) et **Arrêter** (secondaire), case **Inclure les agents distants** désactivée/grisée avec info-bulle `"Disponible avec l'agent AV IP-Switch."`.
     - Tableau triable par colonne (Nom, IP, MAC, DHCP, Pare-feu, Système, Ping, Dernière réponse ; les colonnes `Serveur DHCP` et `Pare-feu` affichent `—` en Lot 1 sans agent).
     - Double-clic et menu contextuel **Copier l'adresse IP** (mettant à jour le statut avec `"Adresse IP copiée."`).
     - Panneau **Détails** en bas affichant les informations de la machine sélectionnée + rafraîchissement de l'horloge relative (`à l'instant`, `il y a X s/min/h`).

5. **`mac/Sources/EasyIPSwitch/Views/ContentView.swift`** :
   - Dans `TabBarView` : ajouter `tab(language.t("Scan réseaux (Beta)"), tab: .scan)` à droite de `Test de ping`.
   - Dans le `ZStack` principal : ajouter `ScanView()` lié à `model.tab == .scan` (même pattern `.opacity` / `.allowsHitTesting` / `.disabled` / `.accessibilityHidden` que `CardsView` et `PingView`).
   - Dans `HeaderView` / raccourcis clavier / `ContentView` : vérifier que l'ajout du 3e onglet ne comprime pas `TabBarView` avec les boutons `Créer un raccourci` et `Réglages Réseau` sur la largeur minimale de fenêtre (`920 pt`).

6. **Localisation** :
   - `mac/Sources/EasyIPSwitch/LocalizationCatalog.swift` et `mac/Sources/EasyIPSwitch/LocalizationExtras.swift` : importer toutes les traductions FR / EN / DE / ES issues de `src/Localization.cs` (lignes 954-1051) ainsi que la clé d'onglet **`Scan réseaux (Beta)`**.

7. **Tests Swift (`mac/Tests/EasyIPSwitchTests/`)** :
   - Créer `ScanRangeParserTests.swift` : CIDR (`/24`, `/32`, préfixe invalide), intervalles (`192.168.1.10-50`, fin < début), listes multiples, dépassement `65 536` adresses, déduplication.
   - Mettre à jour `LocalizationTests.swift` : vérifier la traduction dans les 4 langues de `"Scan réseaux (Beta)"` (`Network scan (Beta)`, `Netzwerk-Scan (Beta)`, `Escaneo de red (Beta)`) et l'exhaustivité des clés Scan réseaux.

8. **Documentation macOS** :
   - Mettre à jour `mac/README.md`, `mac/PLAN-ACTION-MACOS.md`, `mac/ETAT-DU-PROJET-MACOS.md`.

### 8.4 Vérifications, build et publication après implémentation sur le Mac

1. **Tests et compilation sur le Mac** :
   ```bash
   bash mac/scripts/test.sh --scratch-path /tmp/av-ip-switch-swiftpm
   bash mac/scripts/build-mac.sh --universal
   ```
   - Vérifier également `codesign --verify --deep --strict --verbose=2` et `hdiutil verify` sur les 3 `.dmg`, et tester manuellement l'onglet **Scan réseaux (Beta)** sur un réseau local réel macOS (autorisation Réseau local sous macOS 15+, scan `/24`, tri, double-clic copier IP, arrêt en cours de scan).

2. **GitHub (`danijay75/av-ip-switch`)** :
   - Commiter et pousser les modifications `mac/` sur `origin/main`.
   - Mettre à jour les actifs de la release **`v1.4-macos`** :
     ```bash
     gh release upload v1.4-macos <les 3 DMG + 3 ZIP + SHA256SUMS.txt> --repo danijay75/av-ip-switch --clobber
     ```

3. **Site web (`danijay75/angelivisions`)** :
   - Copier les 3 nouveaux `.dmg` macOS `1.4` dans `public/downloads/av-ip-switch/`.
   - Mettre à jour **uniquement les 3 lignes macOS** dans `public/downloads/av-ip-switch/SHA256SUMS.txt` (**en conservant intactes les 2 lignes Windows `1.4`**).
   - Dans `app/av-ip-switch-page/content.ts`, mettre à jour la ligne de fonctionnalité **Scan réseaux (Beta)** dans les 4 langues (`fr`, `en`, `de`, `es`) si elle mentionne désormais la parité Windows + macOS.
   - Vérifier `npx tsc --noEmit` et `npm run build`, puis commiter et pousser sur `origin/main` (le déploiement VPS final `.\.agent\deploy.ps1` se fait ensuite depuis Windows).

4. **Compte rendu de retour** :
   - Ajouter une section 8.5 (ou mettre à jour la section 7) dans `docs/PASSATION-MACOS-1.4.md` avec les nouveaux SHA-256 macOS, le commit et les résultats des tests Swift, puis commiter et pousser sur `danijay75/av-ip-switch`.

                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          