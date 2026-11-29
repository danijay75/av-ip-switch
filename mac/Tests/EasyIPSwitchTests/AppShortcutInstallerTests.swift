import Foundation
import Testing
@testable import EasyIPSwitch

@Suite("Raccourci Applications et Bureau")
struct AppShortcutInstallerTests {
    private final class StubShortcutBackend: AppShortcutBackend, @unchecked Sendable {
        var installed = false
        var installResult = AppShortcutResult()
        var isInstalledCalls = 0
        var installCalls = 0

        func isInstalled() -> Bool {
            isInstalledCalls += 1
            return installed
        }

        func install() -> AppShortcutResult {
            installCalls += 1
            return installResult
        }
    }

    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func removeTempDir(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    private func createFakeBundle(in parent: URL, name: String, version: String, marker: String = "v1") throws -> URL {
        let appURL = parent.appendingPathComponent(name, isDirectory: true)
        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        let macOSURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSURL, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "CFBundleName": "AV IP-Switch",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": version,
            "CFBundleExecutable": "EasyIPSwitch"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contentsURL.appendingPathComponent("Info.plist", isDirectory: false))

        let exeURL = macOSURL.appendingPathComponent("EasyIPSwitch", isDirectory: false)
        try Data("#!/bin/sh\necho \(marker)\n".utf8).write(to: exeURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exeURL.path)

        return appURL
    }

    private func desktopItemCount(in desktopURL: URL) throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: desktopURL.path).count
    }

    private func resolvedAliasTarget(at aliasURL: URL) throws -> URL {
        let values = try aliasURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isAliasFileKey])
        #expect(values.isSymbolicLink == false)
        #expect(values.isAliasFile == true)
        let data = try URL.bookmarkData(withContentsOf: aliasURL)
        var isStale = false
        return try URL(
            resolvingBookmarkData: data,
            options: [.withoutUI, .withoutMounting],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
    }

    private func canonical(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()
    }

    @Test("Copie le bundle dans Applications et crée un alias Finder natif sur le Bureau")
    func copiesBundleAndCreatesFinderAlias() throws {
        let root = try makeTempDir("AvIpSwitch-Shortcut")
        defer { removeTempDir(root) }

        let sourceParent = root.appendingPathComponent("source", isDirectory: true)
        let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
        let desktopDir = root.appendingPathComponent("Desktop", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceParent, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: desktopDir, withIntermediateDirectories: true)

        let sourceApp = try createFakeBundle(in: sourceParent, name: "AV IP-Switch v1.4.app", version: "1.4", marker: "1.4")

        let installer = AppShortcutInstaller(
            sourceBundleURL: { sourceApp },
            applicationsDirectory: appsDir,
            desktopDirectory: { desktopDir },
            expectedVersion: "1.4"
        )

        let result = installer.install()
        let expectedApp = appsDir.appendingPathComponent("AV IP-Switch.app", isDirectory: true)
        let expectedAlias = desktopDir.appendingPathComponent("AV IP-Switch", isDirectory: false)

        #expect(result.success)
        #expect(result.copied)
        #expect(!result.alreadyAtDestination)
        #expect(result.shortcutCreated)
        #expect(!result.shortcutUpdated)
        #expect(canonical(URL(fileURLWithPath: result.copyPath)) == canonical(expectedApp))
        #expect(canonical(URL(fileURLWithPath: result.shortcutPath)) == canonical(expectedAlias))
        #expect(FileManager.default.fileExists(atPath: expectedApp.path))

        let resolvedTarget = try resolvedAliasTarget(at: expectedAlias)
        #expect(canonical(resolvedTarget) == canonical(expectedApp))
        #expect(try desktopItemCount(in: desktopDir) == 1)
    }

    @Test("Met à jour une ancienne version dans Applications et remplace un ancien alias sans doublon")
    func updatesExistingCopyAndLegacyAliasWithoutDuplicates() throws {
        let root = try makeTempDir("AvIpSwitch-Update")
        defer { removeTempDir(root) }

        let sourceParent = root.appendingPathComponent("source", isDirectory: true)
        let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
        let desktopDir = root.appendingPathComponent("Desktop", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceParent, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: desktopDir, withIntermediateDirectories: true)

        _ = try createFakeBundle(in: appsDir, name: "AV IP-Switch.app", version: "1.1.3", marker: "old")
        let legacyTarget = try createFakeBundle(in: appsDir, name: "Easy IP-Switch.app", version: "1.1.3", marker: "legacy")
        let legacyAlias = desktopDir.appendingPathComponent("AV IP-Switch", isDirectory: false)
        let legacyBookmark = try legacyTarget.bookmarkData(
            options: .suitableForBookmarkFile,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        try URL.writeBookmarkData(legacyBookmark, to: legacyAlias)

        let newSource = try createFakeBundle(in: sourceParent, name: "AV IP-Switch.app", version: "1.4", marker: "new-1.4")

        let installer = AppShortcutInstaller(
            sourceBundleURL: { newSource },
            applicationsDirectory: appsDir,
            desktopDirectory: { desktopDir },
            expectedVersion: "1.4"
        )

        #expect(installer.isInstalled() == false)

        let result = installer.install()
        let expectedApp = appsDir.appendingPathComponent("AV IP-Switch.app", isDirectory: true)

        #expect(result.success)
        #expect(result.copied)
        #expect(result.shortcutUpdated)
        #expect(!result.shortcutCreated)
        #expect(try desktopItemCount(in: desktopDir) == 1)

        let resolvedTarget = try resolvedAliasTarget(at: legacyAlias)
        #expect(canonical(resolvedTarget) == canonical(expectedApp))
        #expect(installer.isInstalled() == true)
    }

    @Test("Exécution depuis /Applications déjà en place réutilise l'alias sans erreur")
    func runningFromApplicationsReusesShortcut() throws {
        let root = try makeTempDir("AvIpSwitch-InPlace")
        defer { removeTempDir(root) }

        let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
        let desktopDir = root.appendingPathComponent("Desktop", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: desktopDir, withIntermediateDirectories: true)

        let installedApp = try createFakeBundle(in: appsDir, name: "AV IP-Switch.app", version: "1.4")

        let installer = AppShortcutInstaller(
            sourceBundleURL: { installedApp },
            applicationsDirectory: appsDir,
            desktopDirectory: { desktopDir },
            expectedVersion: "1.4"
        )

        let first = installer.install()
        #expect(first.success)
        #expect(first.alreadyAtDestination)
        #expect(!first.copied)
        #expect(first.shortcutCreated)
        #expect(try desktopItemCount(in: desktopDir) == 1)

        let second = installer.install()
        #expect(second.success)
        #expect(second.alreadyAtDestination)
        #expect(!second.shortcutCreated)
        #expect(!second.shortcutUpdated)
        #expect(try desktopItemCount(in: desktopDir) == 1)
    }

    private final class Counter: @unchecked Sendable {
        var value = 0
    }

    @Test("isInstalled évite de toucher au Bureau si la copie manque ou a une autre version")
    func isInstalledSkipsDesktopWhenCopyMissingOrOutdatedAndFailsOpenOnError() throws {
        let root = try makeTempDir("AvIpSwitch-TCC")
        defer { removeTempDir(root) }

        let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
        let desktopDir = root.appendingPathComponent("Desktop", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: desktopDir, withIntermediateDirectories: true)

        let desktopLookups = Counter()
        let missingInstaller = AppShortcutInstaller(
            sourceBundleURL: { root.appendingPathComponent("Unused.app") },
            applicationsDirectory: appsDir,
            desktopDirectory: {
                desktopLookups.value += 1
                return desktopDir
            },
            expectedVersion: "1.4",
            desktopAccessibilityCheck: {
                desktopLookups.value += 1
            }
        )

        #expect(missingInstaller.isInstalled() == false)
        #expect(desktopLookups.value == 0)

        let outdatedApp = try createFakeBundle(in: appsDir, name: "AV IP-Switch.app", version: "1.1.3")
        #expect(missingInstaller.isInstalled() == false)
        #expect(desktopLookups.value == 0)

        // Replace with matching 1.4 bundle, still missing Desktop alias -> checks Desktop and returns false.
        try FileManager.default.removeItem(at: outdatedApp)
        let currentApp = try createFakeBundle(in: appsDir, name: "AV IP-Switch.app", version: "1.4")
        #expect(missingInstaller.isInstalled() == false)
        #expect(desktopLookups.value > 0)

        // With valid symlink on Desktop -> returns true.
        let desktopShortcut = desktopDir.appendingPathComponent("AV IP-Switch", isDirectory: false)
        try FileManager.default.createSymbolicLink(at: desktopShortcut, withDestinationURL: currentApp)
        #expect(missingInstaller.isInstalled() == true)

        // When Desktop access throws EPERM (TCC denied) -> fail-open (returns false).
        let tccDeniedInstaller = AppShortcutInstaller(
            sourceBundleURL: { currentApp },
            applicationsDirectory: appsDir,
            desktopDirectory: { desktopDir },
            expectedVersion: "1.4",
            desktopAccessibilityCheck: {
                throw POSIXError(.EPERM)
            }
        )
        #expect(tccDeniedInstaller.isInstalled() == false)
    }

    @Test("Refuse d'écraser un fichier ou dossier utilisateur non-alias sur le Bureau")
    func preservesUnrelatedUserItemsOnDesktop() throws {
        let root = try makeTempDir("AvIpSwitch-Conflict")
        defer { removeTempDir(root) }

        let sourceParent = root.appendingPathComponent("source", isDirectory: true)
        let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
        let desktopDir = root.appendingPathComponent("Desktop", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceParent, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: desktopDir, withIntermediateDirectories: true)

        let sourceApp = try createFakeBundle(in: sourceParent, name: "AV IP-Switch.app", version: "1.4")
        let userFile = desktopDir.appendingPathComponent("AV IP-Switch", isDirectory: false)
        let sentinel = "Fichier personnel à ne jamais écraser"
        try sentinel.write(to: userFile, atomically: true, encoding: .utf8)

        let installer = AppShortcutInstaller(
            sourceBundleURL: { sourceApp },
            applicationsDirectory: appsDir,
            desktopDirectory: { desktopDir },
            expectedVersion: "1.4"
        )

        let result = installer.install()
        #expect(!result.success)
        #expect(result.copied)
        #expect(!result.shortcutError.isEmpty)
        #expect(try String(contentsOf: userFile, encoding: .utf8) == sentinel)
        #expect(installer.isInstalled() == false)

        // Also ensure a third-party alias on Desktop is never overwritten.
        try FileManager.default.removeItem(at: userFile)
        let thirdPartyApp = try createFakeBundle(in: appsDir, name: "Autre App.app", version: "1.0")
        let thirdPartyBookmark = try thirdPartyApp.bookmarkData(
            options: .suitableForBookmarkFile,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        try URL.writeBookmarkData(thirdPartyBookmark, to: userFile)

        let aliasConflict = installer.install()
        #expect(!aliasConflict.success)
        #expect(!aliasConflict.shortcutError.isEmpty)
        let resolvedThirdParty = try resolvedAliasTarget(at: userFile)
        #expect(canonical(resolvedThirdParty) == canonical(thirdPartyApp))

        // Also ensure an unrelated user directory on Desktop is never overwritten.
        try FileManager.default.removeItem(at: userFile)
        try FileManager.default.createDirectory(at: userFile, withIntermediateDirectories: true)
        let innerFile = userFile.appendingPathComponent("important.txt", isDirectory: false)
        try sentinel.write(to: innerFile, atomically: true, encoding: .utf8)

        let directoryConflict = installer.install()
        #expect(!directoryConflict.success)
        #expect(!directoryConflict.shortcutError.isEmpty)
        #expect(try String(contentsOf: innerFile, encoding: .utf8) == sentinel)
    }

    @MainActor
    @Test("AppModel masque le bouton quand installé et reste visible en fail-open ou échec")
    func appModelShortcutButtonState() async {
        let installedBackend = StubShortcutBackend()
        installedBackend.installed = true
        let installedModel = AppModel(shortcutBackend: installedBackend)
        #expect(installedModel.showShortcutButton == true)
        await installedModel.refreshShortcutStatus()
        #expect(installedModel.showShortcutButton == false)
        #expect(installedBackend.isInstalledCalls == 1)

        let actionBackend = StubShortcutBackend()
        actionBackend.installed = false
        var successResult = AppShortcutResult()
        successResult.copyPath = "/Applications/AV IP-Switch.app"
        successResult.copied = true
        successResult.shortcutPath = "/Users/Demo/Desktop/AV IP-Switch"
        successResult.shortcutCreated = true
        actionBackend.installResult = successResult

        let model = AppModel(shortcutBackend: actionBackend)
        await model.refreshShortcutStatus()
        #expect(model.showShortcutButton == true)

        await model.createShortcut()
        #expect(actionBackend.installCalls == 1)
        #expect(model.shortcutBusy == false)
        #expect(model.showShortcutButton == false)
        #expect(model.statusKind == .success)

        let failingBackend = StubShortcutBackend()
        failingBackend.installed = false
        var failResult = AppShortcutResult()
        failResult.copyError = L.t("Opération annulée : aucune copie n'a été effectuée.")
        failingBackend.installResult = failResult

        let failingModel = AppModel(shortcutBackend: failingBackend)
        await failingModel.createShortcut()
        #expect(failingModel.shortcutBusy == false)
        #expect(failingModel.showShortcutButton == true)
        #expect(failingModel.statusKind == .error)
        #expect(failingModel.statusText.contains("annulée"))
    }
}
