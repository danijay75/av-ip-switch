import Foundation

enum AppInfo {
    static let productName = "AV IP-Switch"
    static let version = "1.4"
    static let versionLabel = "v\(version)"
    static let websiteURL = URL(string: "https://www.angelivisions.com/fr/av-ip-switch")!
    static let donationURL = URL(string: "https://www.paypal.com/donate/?hosted_button_id=WZBCQXPEHHDDC")!

    static func websiteURL(for language: AppLanguage) -> URL {
        URL(string: "https://www.angelivisions.com/\(language.rawValue)/av-ip-switch")!
    }

    static var copyrightLine: String {
        let year = Calendar.current.component(.year, from: Date())
        return L.f("© {0} Angeli Visions. Tous droits réservés.", year)
    }
}
