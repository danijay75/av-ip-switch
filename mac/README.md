# AV IP-Switch pour macOS

Portage natif SwiftUI de l'application Windows **AV IP-Switch v1.5** (anciennement *Easy IP-Switch*).
Version macOS : **v1.5**. Même interface, mêmes règles de validation,
adaptées aux services réseau de macOS.

> **État vérifié le 1er janvier 2027** (macOS 27.3.1, Apple Silicon, Swift 6.4.4,
> Command Line Tools 27.3 avec auto-sélection de `MacOSX26.5.sdk`) :
> **AV IP-Switch v1.5** avec refonte complète de **Scan réseaux (Beta)** (préfixes
> courts `192`/`192.168`, plages libres jusqu'à `0-255`, CIDR partiels/larges,
> découverte locale multi-protocoles sans root via `LocalDiscovery.swift` : cache ARP,
> mDNS, SSDP, WS-Discovery, Art-Net, NetBIOS broadcast, moteur hybride asynchrone
> *Scan complet* / *Scan intelligent*, menu de suggestions démarrant par `192.168.0`
> lisible clair/sombre et aperçu en direct), **74 tests** Swift Testing dans **8 suites**
> réussis, compilation Intel (`macOS 14.0+` sous CLT 27.3), Apple Silicon (`macOS 12.0+`)
> et universelle réussie, signature ad-hoc et DMG vérifiés (`hdiutil verify`).
> Les vérifications visuelles et les écritures réseau réelles restent à valider
> manuellement. Voir `PLAN-ACTION-MACOS.md`.

> **Reprise et historique** : pour l'état complet, l'historique des passes, les
> empreintes SHA-256 et la checklist de tests, lire
> [`ETAT-DU-PROJET-MACOS.md`](ETAT-DU-PROJET-MACOS.md).

## Téléchargement

Dépôt GitHub : <https://github.com/danijay75/av-ip-switch>  
Page produit : <https://www.angelivisions.com/fr/av-ip-switch>

Trois DMG (et trois archives ZIP + `SHA256SUMS.txt`) sont générés pour la version **1.5** :
Intel (`macOS 14.0+` sous CLT 27.3), Apple Silicon (`macOS 12.0+`) et universel.

## Prérequis

- macOS 12 (Monterey) ou plus récent sur Apple Silicon ; macOS 14 (Sonoma) ou plus récent sur Intel pour le build produit avec Command Line Tools 27.3.
- Xcode 14.2 ou plus récent (Xcode 15 recommandé), ou au minimum les
  **Xcode Command Line Tools** :
  ```bash
  xcode-select --install
  ```
- Aucune dépendance externe : SwiftUI, AppKit et SystemConfiguration sont fournis par macOS.

## Compiler les deux versions (Intel et Apple Silicon)

Depuis le dossier `mac` :

```bash
bash scripts/build-mac.sh
```

> **Volume synchronisé** : si le projet se trouve sur pCloud, Dropbox ou un
> autre volume virtuel, copiez d'abord le dossier `mac` sur le disque local du
> Mac, puis compilez depuis cette copie. Cela évite les variantes de casse et
> les attributs étendus qui peuvent perturber `swiftc` ou `codesign`. Le script
> retire déjà les attributs étendus du bundle avant de le signer.

Le script produit :

```
mac/dist/AV IP-Switch v1.5 (Intel).app
mac/dist/AV IP-Switch v1.5 (Apple Silicon).app
mac/dist/av-ip-switch-1.5-macos-intel.dmg
mac/dist/av-ip-switch-1.5-macos-apple-silicon.dmg
mac/dist/av-ip-switch-1.5-macos-intel.zip
mac/dist/av-ip-switch-1.5-macos-apple-silicon.zip
mac/dist/SHA256SUMS.txt
```

Chaque application est signée en ad-hoc (`codesign --sign -`), ce qui est
obligatoire pour lancer un binaire arm64. Aucun certificat Apple n'est requis
pour un usage local.

Chaque DMG est un installateur par glisser-déposer : il contient `AV IP-Switch.app`
et un raccourci vers **Applications**.

Version universelle facultative (un seul binaire Intel + Apple Silicon) :

```bash
bash scripts/build-mac.sh --universal
```

Cela ajoute `AV IP-Switch v1.5 (Universelle).app`, `av-ip-switch-1.5-macos-universal.zip`,
`av-ip-switch-1.5-macos-universal.dmg` et met à jour `SHA256SUMS.txt`.

## Installer depuis un DMG

1. Double-cliquer sur le `.dmg` correspondant au Mac :
   - **Apple Silicon** : Mac avec puce M1, M2, M3, M4…
   - **Intel** : Mac avec processeur Intel ;
   - **Universelle** : fonctionne sur les deux.
2. Dans la fenêtre qui s'ouvre, glisser **AV IP-Switch.app** dans le dossier
   **Applications**. Le fichier `Lisez-moi.txt` rappelle la procédure.
3. Éjecter le volume, puis lancer l'application depuis **Applications**.

### Raccourci sur le Bureau

Deux méthodes sont disponibles :

1. **Depuis l'application (recommandé)** : cliquer sur **Créer un raccourci**
   (à gauche de **Réglages Réseau**). L'application se copie vers
   `/Applications/AV IP-Switch.app` via `ditto` (avec demande d'autorisation
   administrateur si `/Applications` n'est pas accessible en écriture) et crée
   un **alias Finder natif** `~/Desktop/AV IP-Switch`. Le bouton disparaît
   automatiquement dès que la copie `1.5` et un raccourci valide existent (avec
   repli *fail-open* si l'accès au Bureau est refusé ou indisponible, et sans
   solliciter `~/Desktop` au démarrage si `/Applications/AV IP-Switch.app` n'est
   pas encore en version `1.5`).
2. **Depuis le DMG** : double-cliquer sur **Installer sur le Bureau** : l'application
   est copiée dans `/Applications/AV IP-Switch.app` et un lien est créé sur le
   Bureau du compte connecté.


> Un raccourci Bureau ne peut pas être livré tel quel dans le DMG : chaque
> compte macOS possède son propre dossier personnel. Le helper le crée donc au
> moment de l'installation, pour l'utilisateur courant.

> Le DMG universel est recommandé si le même fichier doit être distribué à
> des Mac Intel et Apple Silicon.

## Lancer l'application

1. Ouvrir **Applications** (ou le dossier `mac/dist` pour la version compilée).
2. Double-cliquer sur l'application correspondant au Mac :
   - **Apple Silicon** : Mac avec puce M1, M2, M3, M4…
   - **Intel** : Mac avec processeur Intel.
3. macOS demande l'autorisation administrateur uniquement lors d'une
   modification réseau (adresse, DHCP, activation/désactivation).

> **macOS 15 et plus récent** : au premier test de ping, macOS peut demander
> l'accès au **réseau local**. Acceptez pour permettre le test des adresses du
> réseau. Cette autorisation se règle ensuite dans
> **Réglages Système → Confidentialité et sécurité → Réseau local**.

> **Mac Apple Silicon et version Intel** : le binaire Intel ne peut s'exécuter
> sur un Mac Apple Silicon que si **Rosetta 2** est installé. macOS le propose
> automatiquement au premier lancement ; sinon :
> `softwareupdate --install-rosetta --agree-to-license`.
> Sur un Mac Apple Silicon, préférez la version **Apple Silicon** ou
> **Universelle**.

Si l'application a été téléchargée (DMG ou zip), Gatekeeper peut afficher un
message, car la signature ad-hoc ne remplace pas une signature Developer ID.
Utiliser **clic droit → Ouvrir**, ou retirer l'attribut de quarantaine :

```bash
xattr -dr com.apple.quarantine "AV IP-Switch v1.5 (Apple Silicon).app"
```

## Langues

L'interface est disponible en **français, anglais, allemand et espagnol**.

- Français par défaut au premier lancement.
- Sélecteur de drapeaux dans l'en-tête, à côté du thème.
- Changement immédiat, sans redémarrage.
- Choix mémorisé dans `UserDefaults` (`AVIPSwitch.language`, migré automatiquement
  depuis `EasyIPSwitch.language` et l'ancien bundle `com.angelivisions.easyipswitch`).
- Le lien du pied de page pointe vers la page localisée correspondante
  (`https://www.angelivisions.com/[lang]/av-ip-switch`).
- Drapeaux dans `assets/flags/`, copiés dans `Contents/Resources/flags` par le
  script de build.
- Toutes les chaînes visibles utilisent le catalogue `LocalizationCatalog`
  (traductions Windows) et les compléments macOS de `LocalizationExtras`.

## Conditions d'utilisation et RGPD

Au premier lancement, une fenêtre présente les conditions d'utilisation et la
notice RGPD dans la langue en cours :

- titre **Conditions d'utilisation et RGPD** avec sélecteur de drapeaux ;
- texte défilant : licence MIT, responsabilité d'utilisation, absence de
  collecte, stockage local, liens externes ;
- boutons **Je refuse** et **J'accepte**, avec Échap et Entrée comme raccourcis ;
- fermer la fenêtre équivaut à refuser.

L'acceptation est mémorisée dans `UserDefaults`
(`AVIPSwitch.termsAccepted`, migré automatiquement depuis
`EasyIPSwitch.termsAccepted`). Un refus n'est pas mémorisé : l'application
se ferme et la question revient au lancement suivant. Une fois acceptée, la
fenêtre ne réapparaît plus, y compris après une mise à jour.

## Fermeture et don

À la fermeture, une fenêtre rappelle les modifications en attente et propose de
soutenir le projet :

- QR code PayPal, chargé depuis `assets/donation-qr.png` et copié dans les
  ressources du bundle ;
- lien **Ouvrir la page de don** ;
- un clic sur le QR code ouvre la même page.

La fenêtre propose **Rester**, et selon le cas **Quitter** ou
**Appliquer et quitter** / **Quitter sans appliquer**. Un arrêt, une
déconnexion ou un redémarrage de macOS ne sont jamais bloqués par ce rappel.

## Développement dans Xcode

Le projet est un **Swift Package** :

1. Ouvrir `mac/Package.swift` dans Xcode (ou `Fichier → Ouvrir` puis choisir le dossier `mac`).
2. Sélectionner le schéma `EasyIPSwitch`.
3. `Run` (⌘R).

En ligne de commande :

```bash
cd mac
swift run
```

La version lancée par Xcode ou `swift run` n'a pas de bundle `.app`, mais elle
fonctionne pour développer l'interface et tester les appels réseau.

## Tests automatisés

Le projet contient une cible `EasyIPSwitchTests` (Swift Testing) qui couvre la
validation IPv4, le modèle de carte réseau, l'analyse des résultats de ping,
l'analyse des plages et le moteur **Scan réseaux (Beta)**, la localisation, le
consentement aux conditions d'utilisation, la migration des préférences et
l'installation du raccourci Applications/Bureau. **74 tests**, **8 suites**.

Depuis le dossier `mac` (utiliser `--scratch-path` hors volume pCloud si le dépôt
est synchronisé) :

```bash
bash scripts/test.sh --scratch-path /tmp/av-ip-switch-swiftpm
```

Le script est nécessaire avec les **Command Line Tools seuls** : il ajoute les
chemins de `Testing.framework`. Avec Xcode complet, `swift test` fonctionne
directement. Swift Testing est construit pour macOS 14 : les tests demandent donc
un Mac récent, tandis que l'application reste ciblée macOS 12.

## Signature et notarisation (distribution publique)

Pour distribuer sans avertissement Gatekeeper, il faut un compte Apple
Developer et un certificat **Developer ID Application** :

```bash
codesign --force --deep --options runtime \
  --sign "Developer ID Application: VOTRE NOM (TEAMID)" \
  "AV IP-Switch v1.5 (Universelle).app"

ditto -c -k --keepParent "AV IP-Switch v1.5 (Universelle).app" archive.zip

xcrun notarytool submit archive.zip \
  --apple-id "votre@compte" \
  --team-id "TEAMID" \
  --password "mot-de-passe-application" \
  --wait

xcrun stapler staple "AV IP-Switch v1.5 (Universelle).app"
```

Répéter pour la version Intel, ou notariser une version universelle.

## Fonctionnement réseau

| Action | Mécanisme macOS |
|---|---|
| Lire les cartes et leur adressage | `SystemConfiguration` (`SCNetworkService`, `SCDynamicStore`) |
| Passer en DHCP | `networksetup -setdhcp` |
| Passer en adresse fixe | `networksetup -setmanual` |
| Activer / désactiver un service | `networksetup -setnetworkserviceenabled` |
| Tester une adresse | `/sbin/ping` |
| Ouvrir les Réglages Réseau | `x-apple.systempreferences` (macOS 13+) / panneau Network (macOS 12) |
| Autorisation | `osascript … with administrator privileges` |

Les commandes d'écriture sont exécutées avec l'autorisation macOS ; les
lectures et le ping restent sans privilège.

Si la passerelle est laissée vide, l'application tente de l'appliquer sans
routeur ; si `networksetup` refuse l'argument vide, elle réessaie avec
`0.0.0.0`, que macOS interprète comme « aucune passerelle ».

### Différences assumées avec la version Windows

- **Mise en page adaptative** : les noms de cartes s'affichent en entier et
  passent à la ligne si nécessaire. Quand la fenêtre devient étroite, la carte
  bascule en disposition verticale et les champs Adresse IP / Masque / Passerelle
  se réorganisent sur deux ou trois colonnes.
- **Passerelle proposée automatiquement** : au passage en adresse fixe,
  l'application propose la première adresse hôte du sous-réseau (par exemple
  `192.168.2.101` / `255.255.255.0` → `192.168.2.1`). La passerelle héritée du
  DHCP suit l'adresse lorsque le sous-réseau change, et la proposition suit
  ensuite l'adresse et le masque tant qu'elle n'a pas été modifiée à la main.
  Une passerelle saisie ou effacée par l'utilisateur n'est jamais écrasée.
- **Pas de relance élevée de toute l'application** : macOS demande
  l'autorisation au moment de chaque changement. La fenêtre reste utilisable
  sans être administrateur.
- **Pas de « DHCP actif + adresse fixe enregistrée »** : macOS ne conserve pas
  d'adresse fixe parallèle au DHCP comme le registre Windows. L'état affiché
  correspond à la configuration réellement active.
- **Activation/désactivation** : macOS désactive le *service* réseau
  (et non le pilote de la carte, qui n'est pas exposé de la même manière).
- Les services VPN/tunnels (`utun*`, PPP, modem) sont filtrés : ils n'ont pas
  d'adressage IPv4 modifiable par cette application.
- Les noms de cartes proviennent des services macOS (« Wi-Fi », « Ethernet »,
  « Thunderbolt Bridge »…), pas des noms de pilotes Windows.

## Validation reprise de la version Windows

- IPv4 sur quatre octets, chaque octet entre 0 et 255.
- `0.0.0.0` et `255.255.255.255` interdites.
- `169.254.x.x` (APIPA) refusée.
- Masque de sous-réseau contigu obligatoire.
- Passerelle différente de l'adresse IP et appartenant au même sous-réseau.
- Champ passerelle facultatif.
- Passerelle suggérée automatiquement depuis l'adresse et le masque ; elle
  reste modifiable ou effaçable.

## Structure du projet

```
mac/
├── Package.swift                 # projet Swift Package (Xcode / swift run)
├── Info.plist                    # bundle des .app générées
├── assets/AppIcon-1024.png       # icône haute résolution
├── scripts/
│   ├── build-mac.sh              # Intel + Apple Silicon (+ universelle)
│   └── make-icns.sh              # PNG → .icns via sips/iconutil
└── Sources/EasyIPSwitch/
    ├── EasyIPSwitchApp.swift      # point d'entrée, fenêtre, conditions, fermeture
    ├── AppInfo.swift              # nom AV IP-Switch, version v1.5, liens localisés
    ├── PreferencesMigration.swift # migration UserDefaults EasyIPSwitch → AVIPSwitch
    ├── AppShortcutInstaller.swift # copie /Applications + alias Finder natif Bureau
    ├── TermsConsent.swift         # consentement mémorisé dans UserDefaults
    ├── TermsContent.swift         # textes des conditions dans les 4 langues
    ├── TermsView.swift            # fenêtre des conditions et RGPD
    ├── AppTheme.swift             # palettes clair/sombre
    ├── Models.swift               # modèles et messages
    ├── IPv4.swift                 # validation IPv4
    ├── Shell.swift                # exécution de commandes
    ├── NetworkReader.swift        # lecture SystemConfiguration
    ├── NetworkWriter.swift        # écriture networksetup + autorisation
    ├── PingRunner.swift           # ping et analyse des résultats
    ├── ScanRangeParser.swift      # analyse par préfixes, plages libres et CIDR
    ├── LocalDiscovery.swift       # découverte locale multi-protocoles sans root
    ├── NetworkScanner.swift       # moteur hybride asynchrone (complet / intelligent)
    ├── SystemSettings.swift       # ouverture des Réglages Réseau macOS
    ├── AdapterCardModel.swift     # état et validation d'une carte
    ├── AppModel.swift             # logique applicative + état raccourci
    └── Views/
        ├── Components.swift       # boutons, champs, segments, interrupteur
        ├── ContentView.swift      # en-tête, onglets, raccourci, pied de page
        ├── AdapterCardView.swift  # carte réseau
        ├── PingView.swift         # test de ping
        └── ScanView.swift         # onglet Scan réseaux (Beta)
```

## Liste de vérification sur Mac

À faire lors du lancement sur le Mac (vérifications visuelles et réseau) :

- [ ] Au premier lancement sans accord préalable, la fenêtre **Conditions d'utilisation et RGPD** s'affiche.
- [ ] Pour une migration depuis `Easy IP-Switch`, les préférences (accord RGPD, langue, thème) sont conservées automatiquement.
- [ ] **J'accepte** ouvre l'application et l'accord est mémorisé.
- [ ] **Je refuse**, Échap ou la fermeture de la fenêtre quittent l'application.
- [ ] Après acceptation, la fenêtre ne réapparaît plus au lancement suivant.
- [ ] L'en-tête et le titre de fenêtre affichent **AV IP-Switch v1.5**.
- [ ] Le bouton **Créer un raccourci** apparaît à gauche de **Réglages Réseau**, installe `/Applications/AV IP-Switch.app` et crée l'alias Finder `~/Desktop/AV IP-Switch`, affiche le message de confirmation dans la barre de statut, puis disparaît.
- [ ] Les cartes Wi-Fi/Ethernet apparaissent avec leur adresse actuelle.
- [ ] Chaque carte affiche aussi le nom matériel et le périphérique (ex. « Wi-Fi — en0 »).
- [ ] Le passage DHCP → adresse fixe demande l'autorisation admin et s'applique.
- [ ] Une adresse fixe sans passerelle s'applique (champ passerelle vide).
- [ ] Les erreurs de validation affichent un message rouge et le champ concerné.
- [ ] L'activation/désactivation d'un service fonctionne.
- [ ] Le bouton **Tester** d'une carte joint son adresse IPv4 actuelle.
- [ ] L'onglet ping affiche bien « Tester une adresse IP sur le réseau ».
- [ ] Le test de ping vers la passerelle répond (autoriser le réseau local si demandé).
- [ ] L'onglet **Scan réseaux (Beta)** scanne le sous-réseau local, trie les colonnes, affiche les détails (MAC, réponse, TTL, source) et copie l'IP au double-clic / menu contextuel.
- [ ] Le bouton **Réglages Réseau** ouvre les réglages réseau de macOS.
- [ ] Le thème clair/sombre est mémorisé.
- [ ] La fermeture avec modifications en attente propose les trois choix.
- [ ] Les liens du pied de page (page localisée `www.angelivisions.com/[lang]/av-ip-switch` et don) s'ouvrent dans le navigateur.
- [ ] L'application correspondant à l'architecture du Mac se lance (Intel, Apple Silicon ou Universelle).
