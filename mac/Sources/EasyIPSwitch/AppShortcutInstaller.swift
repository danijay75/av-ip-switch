import Darwin
import Foundation

struct AppShortcutResult: Equatable {
    var copyPath = ""
    var copied = false
    var alreadyAtDestination = false
    var shortcutPath = ""
    var shortcutCreated = false
    var shortcutUpdated = false
    var copyError = ""
    var shortcutError = ""

    var success: Bool {
        !copyPath.isEmpty
            && !shortcutPath.isEmpty
            && copyError.isEmpty
            && shortcutError.isEmpty
    }

    var message: String {
        if !copyError.isEmpty {
            return copyError
        }

        let copyName = (copyPath as NSString).lastPathComponent
        let shortcutName = (shortcutPath as NSString).lastPathComponent

        if !shortcutError.isEmpty {
            return alreadyAtDestination
                ? L.f("L'application est déjà dans /Applications (« {0} »), mais le raccourci n'a pas pu être créé : {1}", copyName, shortcutError)
                : L.f("Copie installée dans /Applications (« {0} »), mais le raccourci n'a pas pu être créé : {1}", copyName, shortcutError)
        }

        if alreadyAtDestination {
            if shortcutCreated {
                return L.f("Application déjà dans /Applications (« {0} ») ; raccourci « {1} » créé sur le Bureau.", copyName, shortcutName)
            }
            if shortcutUpdated {
                return L.f("Application déjà dans /Applications (« {0} ») ; raccourci « {1} » mis à jour sur le Bureau.", copyName, shortcutName)
            }
            return L.f("Application déjà dans /Applications (« {0} ») ; raccourci « {1} » déjà à jour sur le Bureau.", copyName, shortcutName)
        }

        if shortcutCreated {
            return L.f("Copie installée dans /Applications (« {0} ») et raccourci « {1} » créé sur le Bureau.", copyName, shortcutName)
        }
        if shortcutUpdated {
            return L.f("Copie installée dans /Applications (« {0} ») et raccourci « {1} » mis à jour sur le Bureau.", copyName, shortcutName)
        }
        return L.f("Copie installée dans /Applications (« {0} ») et raccourci « {1} » déjà à jour sur le Bureau.", copyName, shortcutName)
    }
}

enum AppShortcutCopyError: Error, Equatable {
    case userCancelled
    case permissionDenied
    case failed(String)

    var localizedDescriptionMessage: String {
        switch self {
        case .userCancelled:
            return L.t("Opération annulée : aucune copie n'a été effectuée.")
        case .permissionDenied:
            return L.t("Autorisation refusée : impossible de copier dans /Applications.")
        case .failed(let detail):
            return L.f("Impossible de copier l'application dans /Applications : {0}", detail)
        }
    }
}

protocol AppShortcutBackend: Sendable {
    func isInstalled() -> Bool
    func install() -> AppShortcutResult
}

protocol AppBundleCopier: Sendable {
    func copyBundle(from sourceURL: URL, to destinationURL: URL, applicationsDirectory: URL) -> Result<Void, AppShortcutCopyError>
}

/// Copies a signed macOS `.app` bundle via `/usr/bin/ditto` (preserving symlinks,
/// permissions, and code signature) with atomic replacement and `osascript`
/// administrator privilege fallback when `/Applications` is not writable.
struct DittoAppBundleCopier: AppBundleCopier {
    func copyBundle(from sourceURL: URL, to destinationURL: URL, applicationsDirectory: URL) -> Result<Void, AppShortcutCopyError> {
        let fileManager = FileManager.default
        let canWriteDirectly = fileManager.isWritableFile(atPath: applicationsDirectory.path)
            && (!pathExists(destinationURL.path) || fileManager.isWritableFile(atPath: destinationURL.path))

        if canWriteDirectly {
            let direct = copyDirectly(from: sourceURL, to: destinationURL, applicationsDirectory: applicationsDirectory)
            switch direct {
            case .success:
                return .success(())
            case .failure(.permissionDenied):
                return copyWithAdministratorPrivileges(from: sourceURL, to: destinationURL, applicationsDirectory: applicationsDirectory)
            case .failure(let error):
                return .failure(error)
            }
        }

        return copyWithAdministratorPrivileges(from: sourceURL, to: destinationURL, applicationsDirectory: applicationsDirectory)
    }

    private func copyDirectly(from sourceURL: URL, to destinationURL: URL, applicationsDirectory: URL) -> Result<Void, AppShortcutCopyError> {
        let fileManager = FileManager.default
        let tempURL = applicationsDirectory.appendingPathComponent(".AVIPSwitch-copy-\(UUID().uuidString).app", isDirectory: true)
        defer {
            try? fileManager.removeItem(at: tempURL)
        }

        let dittoResult = Shell.run("/usr/bin/ditto", [sourceURL.path, tempURL.path])
        if dittoResult.status != 0 {
            let detail = dittoResult.combined
            if isPermissionText(detail) {
                return .failure(.permissionDenied)
            }
            return .failure(.failed(compactMessage(detail)))
        }

        do {
            if pathExists(destinationURL.path) {
                _ = try fileManager.replaceItemAt(
                    destinationURL,
                    withItemAt: tempURL,
                    backupItemName: nil,
                    options: []
                )
            } else {
                try fileManager.moveItem(at: tempURL, to: destinationURL)
            }
            return .success(())
        } catch {
            if isPermissionError(error) {
                return .failure(.permissionDenied)
            }
            return .failure(.failed(compactMessage(error.localizedDescription)))
        }
    }

    private func copyWithAdministratorPrivileges(from sourceURL: URL, to destinationURL: URL, applicationsDirectory: URL) -> Result<Void, AppShortcutCopyError> {
        let tempURL = applicationsDirectory.appendingPathComponent(".AVIPSwitch-copy-\(UUID().uuidString).app", isDirectory: true)
        let src = Shell.quote(sourceURL.path)
        let tmp = Shell.quote(tempURL.path)
        let dst = Shell.quote(destinationURL.path)

        let shellCommand = "if /usr/bin/ditto \(src) \(tmp); then /bin/rm -rf \(dst) && /bin/mv \(tmp) \(dst); else rc=$?; /bin/rm -rf \(tmp); exit $rc; fi"
        let escaped = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"

        let result = Shell.run("/usr/bin/osascript", ["-e", script])
        if result.status == 0 {
            return .success(())
        }

        let text = result.combined
        let lower = text.lowercased()
        if lower.contains("cancel") || lower.contains("annul") || lower.contains("-128") {
            return .failure(.userCancelled)
        }
        if isPermissionText(text) || lower.contains("not authorized") || lower.contains("authorization") || lower.contains("administrator privileges") {
            return .failure(.permissionDenied)
        }
        return .failure(.failed(compactMessage(text)))
    }

    private func pathExists(_ path: String) -> Bool {
        var statBuf = stat()
        return Darwin.lstat(path, &statBuf) == 0
    }

    private func isPermissionText(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("operation not permitted")
            || lower.contains("permission denied")
            || lower.contains("read-only file system")
    }
}

/// Copies the application to `/Applications/AV IP-Switch.app` and manages a
/// native Finder alias on the user's Desktop (`~/Desktop/AV IP-Switch`).
struct AppShortcutInstaller: AppShortcutBackend {
    static let bundleFileName = "\(AppInfo.productName).app"
    static let shortcutFileName = AppInfo.productName

    private let sourceBundleURLProvider: @Sendable () -> URL
    private let applicationsDirectory: URL
    private let desktopDirectoryProvider: @Sendable () -> URL?
    private let expectedVersion: String
    private let copier: AppBundleCopier
    private let desktopAccessibilityCheck: (@Sendable () throws -> Void)?

    init(
        sourceBundleURL: @escaping @Sendable () -> URL = { Bundle.main.bundleURL },
        applicationsDirectory: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
        desktopDirectory: @escaping @Sendable () -> URL? = {
            FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        },
        expectedVersion: String = AppInfo.version,
        copier: AppBundleCopier = DittoAppBundleCopier(),
        desktopAccessibilityCheck: (@Sendable () throws -> Void)? = nil
    ) {
        self.sourceBundleURLProvider = sourceBundleURL
        self.applicationsDirectory = applicationsDirectory
        self.desktopDirectoryProvider = desktopDirectory
        self.expectedVersion = expectedVersion
        self.copier = copier
        self.desktopAccessibilityCheck = desktopAccessibilityCheck
    }

    var targetAppURL: URL {
        applicationsDirectory.appendingPathComponent(Self.bundleFileName, isDirectory: true)
    }

    /// Checks whether `/Applications/AV IP-Switch.app` matches the current
    /// version AND a valid Desktop shortcut pointing to it already exists.
    ///
    /// Crucial TCC safeguard: checks `/Applications` first so `~/Desktop` is
    /// never touched at launch when the app is not yet installed. Any
    /// Desktop/TCC error fails open (`false`) so the button stays visible.
    func isInstalled() -> Bool {
        guard bundleMatchesExpectedVersion(at: targetAppURL) else {
            return false
        }

        do {
            if let desktopAccessibilityCheck {
                try desktopAccessibilityCheck()
            }
            guard let desktopURL = desktopDirectoryProvider() else {
                return false
            }

            var isDesktopDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: desktopURL.path, isDirectory: &isDesktopDir),
                  isDesktopDir.boolValue else {
                return false
            }

            let aliasURL = desktopURL.appendingPathComponent(Self.shortcutFileName, isDirectory: false)
            return try shortcutPointsToTarget(aliasURL: aliasURL, targetAppURL: targetAppURL)
        } catch {
            return false
        }
    }

    func install() -> AppShortcutResult {
        var result = AppShortcutResult()
        let sourceURL = sourceBundleURLProvider()

        guard isValidAppBundle(at: sourceURL) else {
            result.copyError = L.t("Bundle d'application source (.app) introuvable.")
            return result
        }

        var isAppsDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: applicationsDirectory.path, isDirectory: &isAppsDir),
              isAppsDir.boolValue else {
            result.copyError = L.t("Le dossier /Applications est introuvable.")
            return result
        }

        let destinationURL = targetAppURL
        if canonicalPath(sourceURL) == canonicalPath(destinationURL) {
            result.copyPath = destinationURL.path
            result.alreadyAtDestination = true
        } else {
            if let existingKind = itemKind(at: destinationURL), existingKind != .directory {
                result.copyError = L.f(
                    "Un fichier non-application « {0} » existe déjà dans /Applications ; il n'a pas été remplacé.",
                    destinationURL.lastPathComponent
                )
                return result
            }

            switch copier.copyBundle(from: sourceURL, to: destinationURL, applicationsDirectory: applicationsDirectory) {
            case .success:
                result.copyPath = destinationURL.path
                result.copied = true
            case .failure(let error):
                result.copyError = error.localizedDescriptionMessage
                return result
            }
        }

        do {
            try ensureDesktopShortcut(targetAppURL: destinationURL, result: &result)
        } catch {
            result.shortcutError = describeDesktopError(error)
        }

        return result
    }

    // MARK: - Bundle inspection

    private func isValidAppBundle(at url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "app" else { return false }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private func bundleMatchesExpectedVersion(at appURL: URL) -> Bool {
        guard isValidAppBundle(at: appURL) else { return false }
        let plistURL = appURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Info.plist", isDirectory: false)
        guard let plist = NSDictionary(contentsOf: plistURL),
              let shortVersion = plist["CFBundleShortVersionString"] as? String else {
            return false
        }
        return shortVersion == expectedVersion
    }

    // MARK: - Desktop shortcut detection & creation

    private func shortcutPointsToTarget(aliasURL: URL, targetAppURL: URL) throws -> Bool {
        guard let kind = itemKind(at: aliasURL) else {
            return false
        }

        let expectedCanonical = canonicalPath(targetAppURL)

        switch kind {
        case .symbolicLink:
            let resolved = try resolveSymlinkDestination(at: aliasURL)
            return canonicalPath(resolved) == expectedCanonical

        case .finderAlias:
            let data = try URL.bookmarkData(withContentsOf: aliasURL)
            var isStale = false
            let resolved = try URL(
                resolvingBookmarkData: data,
                options: [.withoutUI, .withoutMounting],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            return canonicalPath(resolved) == expectedCanonical

        case .regularFile, .directory:
            return false
        }
    }

    private func ensureDesktopShortcut(targetAppURL: URL, result: inout AppShortcutResult) throws {
        if let desktopAccessibilityCheck {
            try desktopAccessibilityCheck()
        }

        guard let desktopURL = desktopDirectoryProvider() else {
            throw ShortcutError.desktopNotFound
        }

        var isDesktopDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: desktopURL.path, isDirectory: &isDesktopDir),
              isDesktopDir.boolValue else {
            throw ShortcutError.desktopNotFound
        }

        // Probe read access explicitly so a TCC denial surfaces clearly.
        _ = try FileManager.default.contentsOfDirectory(atPath: desktopURL.path)

        let aliasURL = desktopURL.appendingPathComponent(Self.shortcutFileName, isDirectory: false)
        let expectedCanonical = canonicalPath(targetAppURL)

        if let kind = itemKind(at: aliasURL) {
            switch kind {
            case .symbolicLink:
                let resolved = try? resolveSymlinkDestination(at: aliasURL)
                let pointsToOwnApp = resolved.map {
                    canonicalPath($0) == expectedCanonical || Self.isOwnAppBundlePath($0.path)
                } ?? false

                guard pointsToOwnApp else {
                    throw ShortcutError.thirdPartyConflict(aliasURL.lastPathComponent)
                }
                try writeAliasAtomically(pointingTo: targetAppURL, at: aliasURL, in: desktopURL, replacingExisting: true)
                result.shortcutPath = aliasURL.path
                result.shortcutUpdated = true
                return

            case .finderAlias:
                let data = try URL.bookmarkData(withContentsOf: aliasURL)
                var isStale = false
                if let resolved = try? URL(
                    resolvingBookmarkData: data,
                    options: [.withoutUI, .withoutMounting],
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                ) {
                    if canonicalPath(resolved) == expectedCanonical {
                        if isStale {
                            try writeAliasAtomically(pointingTo: targetAppURL, at: aliasURL, in: desktopURL, replacingExisting: true)
                            result.shortcutUpdated = true
                        }
                        result.shortcutPath = aliasURL.path
                        return
                    }

                    guard Self.isOwnAppBundlePath(resolved.path) else {
                        throw ShortcutError.thirdPartyAliasConflict(aliasURL.lastPathComponent)
                    }
                    try writeAliasAtomically(pointingTo: targetAppURL, at: aliasURL, in: desktopURL, replacingExisting: true)
                    result.shortcutPath = aliasURL.path
                    result.shortcutUpdated = true
                    return
                }

                // Broken Finder alias: replace only if its stored target metadata identifies our app.
                let values = URL.resourceValues(forKeys: [.nameKey, .pathKey], fromBookmarkData: data)
                let storedPath = values?.path ?? ""
                let storedName = values?.name ?? ""
                guard Self.isOwnAppBundlePath(storedPath) || Self.isOwnAppBundleName(storedName) else {
                    throw ShortcutError.thirdPartyAliasConflict(aliasURL.lastPathComponent)
                }
                try writeAliasAtomically(pointingTo: targetAppURL, at: aliasURL, in: desktopURL, replacingExisting: true)
                result.shortcutPath = aliasURL.path
                result.shortcutUpdated = true
                return

            case .regularFile, .directory:
                throw ShortcutError.thirdPartyConflict(aliasURL.lastPathComponent)
            }
        }

        try writeAliasAtomically(pointingTo: targetAppURL, at: aliasURL, in: desktopURL, replacingExisting: false)
        result.shortcutPath = aliasURL.path
        result.shortcutCreated = true
    }

    private func writeAliasAtomically(
        pointingTo targetAppURL: URL,
        at aliasURL: URL,
        in desktopURL: URL,
        replacingExisting: Bool
    ) throws {
        let bookmarkData = try targetAppURL.bookmarkData(
            options: .suitableForBookmarkFile,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let tempURL = desktopURL.appendingPathComponent(".AVIPSwitch-alias-\(UUID().uuidString)", isDirectory: false)
        defer {
            try? FileManager.default.removeItem(at: tempURL)
        }

        try URL.writeBookmarkData(bookmarkData, to: tempURL)

        if replacingExisting {
            if Darwin.rename(tempURL.path, aliasURL.path) != 0 {
                let err = POSIXErrorCode(rawValue: errno) ?? .EIO
                throw POSIXError(err)
            }
        } else {
            try FileManager.default.moveItem(at: tempURL, to: aliasURL)
        }
    }

    // MARK: - Helpers

    private enum ItemKind {
        case symbolicLink
        case finderAlias
        case directory
        case regularFile
    }

    private func itemKind(at url: URL) -> ItemKind? {
        var statBuf = stat()
        guard Darwin.lstat(url.path, &statBuf) == 0 else {
            return nil
        }

        if (statBuf.st_mode & S_IFMT) == S_IFLNK {
            return .symbolicLink
        }

        // Check symbolic link first because URLResourceValues.isAliasFile can
        // also evaluate true for symlinks on macOS.
        let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isAliasFileKey, .isDirectoryKey])
        if values?.isSymbolicLink == true {
            return .symbolicLink
        }
        if values?.isAliasFile == true {
            return .finderAlias
        }
        if (statBuf.st_mode & S_IFMT) == S_IFDIR || values?.isDirectory == true {
            return .directory
        }
        return .regularFile
    }

    private func resolveSymlinkDestination(at symlinkURL: URL) throws -> URL {
        let rawDestination = try FileManager.default.destinationOfSymbolicLink(atPath: symlinkURL.path)
        if rawDestination.hasPrefix("/") {
            return URL(fileURLWithPath: rawDestination)
        }
        return symlinkURL.deletingLastPathComponent().appendingPathComponent(rawDestination)
    }

    private func canonicalPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()
    }

    static func isOwnAppBundlePath(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let fileName = (trimmed as NSString).lastPathComponent
        return isOwnAppBundleName(fileName)
    }

    static func isOwnAppBundleName(_ fileName: String) -> Bool {
        let lower = fileName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard lower.hasSuffix(".app") else { return false }
        return lower.hasPrefix("av ip-switch")
            || lower.hasPrefix("easy ip-switch")
            || lower.hasPrefix("av-ip-switch")
            || lower.hasPrefix("easy-ip-switch")
    }

    private enum ShortcutError: Error {
        case desktopNotFound
        case thirdPartyConflict(String)
        case thirdPartyAliasConflict(String)
    }

    private func describeDesktopError(_ error: Error) -> String {
        if let shortcutError = error as? ShortcutError {
            switch shortcutError {
            case .desktopNotFound:
                return L.t("Le dossier Bureau est introuvable.")
            case .thirdPartyConflict(let name):
                return L.f("Un fichier ou dossier « {0} » existe déjà sur le Bureau ; il n'a pas été remplacé.", name)
            case .thirdPartyAliasConflict(let name):
                return L.f("Un alias tiers « {0} » existe déjà sur le Bureau ; il n'a pas été remplacé.", name)
            }
        }
        if isPermissionError(error) {
            return L.t("Accès au Bureau refusé par macOS (autorisez l'accès au Bureau dans Réglages Système → Confidentialité et sécurité → Fichiers et dossiers).")
        }
        return compactMessage(error.localizedDescription)
    }
}

private func isPermissionError(_ error: Error) -> Bool {
    let nsError = error as NSError
    if nsError.domain == NSCocoaErrorDomain {
        if nsError.code == NSFileReadNoPermissionError || nsError.code == NSFileWriteNoPermissionError {
            return true
        }
    }
    if nsError.domain == NSPOSIXErrorDomain {
        if nsError.code == Int(EPERM) || nsError.code == Int(EACCES) {
            return true
        }
    }
    if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
        return isPermissionError(underlying)
    }
    return false
}

private func compactMessage(_ message: String) -> String {
    let clean = message
        .replacingOccurrences(of: "\r", with: " ")
        .replacingOccurrences(of: "\n", with: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    if clean.isEmpty {
        return L.t("Erreur macOS inconnue.")
    }
    if clean.count > 180 {
        return String(clean.prefix(180)) + "…"
    }
    return clean
}
