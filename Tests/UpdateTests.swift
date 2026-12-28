import Foundation
import Testing

@MainActor
struct UpdateTests {
    @Test func preferencesSurviveRestartAndUnpackagedBuildsDoNothing() throws {
        let suite = "io.github.js-banana.neko.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let updater = MacUpdates(defaults: defaults, executable: missing)
        #expect(!updater.available)
        #expect(updater.automatic)
        #expect(!updater.install)
        updater.receive(UInt8(ascii: "I"))
        #expect(updater.install)
        #expect(defaults.object(forKey: "SUAutomaticallyUpdate") == nil)
        updater.receive(UInt8(ascii: "M"))
        #expect(!updater.install)
        updater.install = true
        updater.automatic = false
        let restored = MacUpdates(defaults: defaults, executable: missing)
        restored.startIfEnabled()
        restored.check()
        #expect(!restored.automatic)
        #expect(restored.install)
        #expect(restored.error == nil)
        #expect(restored.lastCheck == nil)
    }

    @Test func updateRemindersAndBackgroundChecksAreIndependent() throws {
        let suite = "io.github.js-banana.neko.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        L10n.$testLocale.withValue(Locale(identifier: "zh-Hans")) {
            let updates = MacUpdates(defaults: defaults)
            updates.receive(UInt8(ascii: "B"))
            #expect(!updates.canCheck)
            #expect(updates.checkTitle == "正在检查…")
            updates.receive(UInt8(ascii: "F"))
            updates.receive(UInt8(ascii: "R"))
            #expect(updates.error != nil)
            #expect(updates.canCheck)
            #expect(updates.lastCheck == nil)
            updates.receive(UInt8(ascii: "L"))
            updates.receive(UInt8(ascii: "A"))
            #expect(updates.updateAvailable)
            #expect(updates.error == nil)
            #expect(updates.lastCheck != nil)
            #expect(updates.checkTitle == "查看新版本…")
            let checked = updates.lastCheck
            updates.receive(UInt8(ascii: "X"))
            #expect(updates.error?.contains("下载或安装") == true)
            #expect(updates.lastCheck == checked && updates.updateAvailable)
            updates.receive(UInt8(ascii: "L"))
            #expect(updates.error == nil)
            updates.receive(UInt8(ascii: "D"))
            #expect(!updates.updateAvailable)
            #expect(updates.checkTitle == "检查更新…")
            #expect(MacUpdates(defaults: defaults).lastCheck == updates.lastCheck)
        }
        L10n.$testLocale.withValue(Locale(identifier: "en")) {
            let updates = MacUpdates(defaults: defaults)
            #expect(updates.checkTitle == "Check for Updates…")
            updates.receive(UInt8(ascii: "B"))
            #expect(updates.checkTitle == "Checking…")
            updates.receive(UInt8(ascii: "R"))
            updates.receive(UInt8(ascii: "A"))
            #expect(updates.checkTitle == "View Update…")
            updates.receive(UInt8(ascii: "X"))
            #expect(updates.error?.contains("download or install") == true)
        }
    }
}
