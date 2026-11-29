import Testing
@testable import EasyIPSwitch

@Suite("Informations application")
struct AppInfoTests {
    @Test("Version affichée")
    func version() {
        #expect(AppInfo.productName == "AV IP-Switch")
        #expect(AppInfo.version == "1.4")
        #expect(AppInfo.versionLabel == "v1.4")
    }

    @Test("Liens du pied de page")
    func links() {
        #expect(AppInfo.websiteURL.scheme == "https")
        #expect(AppInfo.donationURL.scheme == "https")
        #expect(AppInfo.websiteURL.host == "www.angelivisions.com")
        #expect(AppInfo.websiteURL.path == "/fr/av-ip-switch")
        #expect(AppInfo.websiteURL(for: .french).absoluteString == "https://www.angelivisions.com/fr/av-ip-switch")
        #expect(AppInfo.websiteURL(for: .english).absoluteString == "https://www.angelivisions.com/en/av-ip-switch")
        #expect(AppInfo.websiteURL(for: .german).absoluteString == "https://www.angelivisions.com/de/av-ip-switch")
        #expect(AppInfo.websiteURL(for: .spanish).absoluteString == "https://www.angelivisions.com/es/av-ip-switch")
        #expect(AppInfo.donationURL.host == "www.paypal.com")
        #expect(AppInfo.donationURL.absoluteString.contains("hosted_button_id=WZBCQXPEHHDDC"))
    }

    @Test("Ligne de copyright")
    func copyright() {
        #expect(AppInfo.copyrightLine.contains("Angeli Visions"))
        #expect(AppInfo.copyrightLine.contains("Tous droits réservés"))
    }
}
