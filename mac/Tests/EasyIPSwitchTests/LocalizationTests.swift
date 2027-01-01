import Foundation
import Testing
@testable import EasyIPSwitch

@MainActor
@Suite("Localisation")
struct LocalizationTests {
    private func makeDefaults() throws -> (UserDefaults, String) {
        let name = "EasyIPSwitchTests.language.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    @Test("Français par défaut")
    func frenchByDefault() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        let store = LanguageStore(defaults: defaults, applyGlobally: false)
        #expect(store.current == .french)
    }

    @Test("Langue enregistrée rechargée")
    func savedLanguageIsRestored() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        defaults.set("de", forKey: LanguageStore.defaultsKey)
        let store = LanguageStore(defaults: defaults, applyGlobally: false)
        #expect(store.current == .german)
    }

    @Test("Persistance du changement de langue")
    func languageChangePersists() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        let first = LanguageStore(defaults: defaults, applyGlobally: false)
        first.set(.spanish)
        let second = LanguageStore(defaults: defaults, applyGlobally: false)
        #expect(second.current == .spanish)
        #expect(defaults.string(forKey: LanguageStore.defaultsKey) == "es")
    }

    @Test("Repli français pour une clé inconnue")
    func unknownKeyFallsBackToFrench() {
        #expect(L.t("Cette clé n'existe pas.", language: .english) == "Cette clé n'existe pas.")
        #expect(L.t("Cette clé n'existe pas.", language: .german) == "Cette clé n'existe pas.")
        #expect(L.t("Cette clé n'existe pas.", language: .spanish) == "Cette clé n'existe pas.")
    }

    @Test("Textes principaux traduits dans les quatre langues")
    func mainTextsAreTranslated() {
        let keys = [
            "Actualiser",
            "Cartes réseau",
            "Test de ping",
            "Adresse IP",
            "Masque",
            "Passerelle",
            "Carte active",
            "Tester une adresse IP sur le réseau",
            "Quitter AV IP-Switch ?",
            "Soutenir AV IP-Switch",
            "Faire un don",
            "Réglages Réseau",
            "Créer un raccourci",
            "Copie AV IP-Switch dans /Applications et crée un raccourci sur le Bureau."
        ]

        for language in [AppLanguage.english, .german, .spanish] {
            for key in keys {
                #expect(L.t(key, language: language) != key, "Missing \(language.rawValue) translation for \(key)")
            }
        }
    }

    @Test("Migration de la langue et du thème depuis EasyIPSwitch")
    func migratesLegacyLanguageAndThemePreferences() throws {
        let (defaults, name) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        defaults.set("es", forKey: LanguageStore.legacyDefaultsKey)
        defaults.set(true, forKey: ThemeState.legacyDefaultsKey)

        let languageStore = LanguageStore(defaults: defaults, applyGlobally: false)
        let themeState = ThemeState(defaults: defaults)

        #expect(languageStore.current == .spanish)
        #expect(defaults.string(forKey: LanguageStore.defaultsKey) == "es")
        #expect(themeState.isDark == true)
        #expect(defaults.object(forKey: ThemeState.defaultsKey) as? Bool == true)

        // An existing new key must not be overwritten by the legacy value.
        defaults.set("de", forKey: LanguageStore.legacyDefaultsKey)
        let secondStore = LanguageStore(defaults: defaults, applyGlobally: false)
        #expect(secondStore.current == .spanish)
    }

    @Test("Formatage avec arguments et locale")
    func formattingUsesArgumentsAndLocale() {
        #expect(
            L.f(
                "La passerelle n'est pas dans le sous-réseau {0}.",
                language: .english,
                ["192.168.2.0"]
            ) == "The gateway is not in subnet 192.168.2.0."
        )
        #expect(
            L.f(
                "La passerelle n'est pas dans le sous-réseau {0}.",
                language: .french,
                ["192.168.2.0"]
            ) == "La passerelle n'est pas dans le sous-réseau 192.168.2.0."
        )
        #expect(L.number(3.5, digits: 1, language: .english) == "3.5")
        #expect(L.number(3.5, digits: 1, language: .french).contains(","))
    }

    @Test("Drapeaux disponibles")
    func flagImagesExist() {
        for language in AppLanguage.allCases {
            #expect(FlagImage.image(for: language) != nil, "Missing flag for \(language.rawValue)")
        }
    }

    @Test("Copyright localisé")
    func copyrightIsLocalized() {
        let english = L.f("© {0} Angeli Visions. Tous droits réservés.", language: .english, [2026])
        #expect(english.contains("All rights reserved"))
        #expect(english.contains("2026"))
    }

    @Test("Onglet et chaînes Scan réseaux (Beta) traduits dans les quatre langues")
    func scanTabAndTextsAreTranslated() {
        #expect(L.t("Scan réseaux (Beta)", language: .french) == "Scan réseaux (Beta)")
        #expect(L.t("Scan réseaux (Beta)", language: .english) == "Network scan (Beta)")
        #expect(L.t("Scan réseaux (Beta)", language: .german) == "Netzwerk-Scan (Beta)")
        #expect(L.t("Scan réseaux (Beta)", language: .spanish) == "Escaneo de red (Beta)")

        let scanKeys = [
            "Scanner le réseau local",
            "Découvrez les machines connectées, leur adresse et leur système. Les agents ajoutent le DHCP, le pare-feu et les actions à distance.",
            "Carte réseau / sous-réseau",
            "Plage à scanner",
            "ex. 192.168.1.0/24, 192.168.1.50-60",
            "Scanner",
            "Arrêter",
            "Inclure les agents distants",
            "Disponible avec l'agent AV IP-Switch.",
            "Toutes les cartes",
            "Nom",
            "Serveur DHCP",
            "Pare-feu",
            "Système",
            "Dernière réponse",
            "Équipement réseau",
            "Inconnu",
            "Prêt. Choisissez une plage puis lancez le scan.",
            "Scan de {0}… {1}/{2}",
            "Scan terminé : {0} machine(s) trouvée(s).",
            "Aucune machine trouvée. Vérifiez la plage et le pare-feu.",
            "Scan arrêté : {0} machine(s) trouvée(s).",
            "Adresse IP copiée.",
            "Copier l'adresse IP",
            "Détails",
            "Sélectionnez une machine pour voir ses détails.",
            "Nom : {0}   ·   MAC : {1}   ·   Système : {2}",
            "Réponse : {0}   ·   TTL : {1}   ·   Source : {2}",
            "à l'instant",
            "il y a {0} s",
            "il y a {0} min",
            "il y a {0} h",
            "Saisissez une plage à scanner.",
            "Préfixe invalide : {0} (0 à 32 attendu).",
            "La fin de la plage précède son début : {0}.",
            "Plage trop grande : {0} (maximum 65 536 adresses).",
            "Trop d'adresses au total (maximum 65 536).",
            "Plage invalide : {0}",
            "Cette plage contient {0} adresses. Le scan peut prendre plusieurs minutes. Continuer ?",
            "Aucune adresse à scanner dans cette plage.",
            "Le scan a échoué : {0}",
            "Arrêt du scan…",
            "Double-cliquez pour copier l'adresse IP.",
            "Impossible de copier l'adresse IP : {0}",
            "ex. 192, 192.168, 0-255, 192.168.1.0/24",
            "Saisissez un préfixe (192), un intervalle (0-255) ou un CIDR.",
            "Plage incomplète ou invalide : {0}",
            "{0} adresse",
            "{0} adresses",
            "Scan complet",
            "Scan intelligent",
            "Découverte locale de {0}… {1} machine(s)",
            "Recherche des sous-réseaux dans {0}… {1}/{2} · {3} machine(s)",
            "Scan de {0}… {1}/{2} · {3} machine(s)",
            "Cache ARP",
            "Passif"
        ]

        for language in [AppLanguage.english, .german, .spanish] {
            for key in scanKeys {
                #expect(L.t(key, language: language) != key, "Missing \(language.rawValue) translation for \(key)")
            }
        }

        // Identical pattern across locales, verified via formatting.
        #expect(L.f("{0} — {1} ({2})", language: .english, ["A", "B", "C"]) == "A — B (C)")
        #expect(L.groupedNumber(65_536, language: .english) == "65,536")
        #expect(L.groupedNumber(65_536, language: .french).contains("65"))
        #expect(L.groupedNumber(65_536, language: .french).contains("536"))
    }
}
