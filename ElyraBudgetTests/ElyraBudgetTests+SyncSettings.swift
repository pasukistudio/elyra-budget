import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

#if ACCOUNT
@MainActor
extension ElyraBudgetTests {
    private func settings(_ device: FakeDevice) throws -> UserSettings {
        try #require(device.all(UserSettings.self).first)
    }

    @Test func nameAndLookFollowToASecondDevice() async throws {
        let server = FakeSyncServer()
        let first = try FakeDevice(server: server)
        let second = try FakeDevice(server: server)
        first.context.insert(UserSettings(
            name: "Alex", appearanceRawValue: "dark",
            accentColorRawValue: "custom", customAccentHex: "#112233"
        ))
        // A new device that has not been set up yet.
        second.context.insert(UserSettings(dailyDigestNotificationsEnabled: true))

        try await first.sync()
        try await second.sync()
        let copy = try settings(second)
        #expect(copy.name == "Alex" && copy.appearanceRawValue == "dark")
        #expect(copy.accentColorRawValue == "custom" && copy.customAccentHex == "#112233")
        // What belongs to the device stays.
        #expect(copy.dailyDigestNotificationsEnabled)

        // A later change travels back, and nothing is sent twice.
        copy.name = "Kim"
        try await second.sync()
        try await first.sync()
        #expect(try settings(first).name == "Kim")
        let uploads = server.accountUploads
        try await first.sync()
        try await second.sync()
        #expect(server.accountUploads == uploads)
    }

    @Test func defaultsDoNotReplaceAChoiceMadeElsewhere() async throws {
        let server = FakeSyncServer()
        let plain = try FakeDevice(server: server)
        let chosen = try FakeDevice(server: server)
        plain.context.insert(UserSettings())
        chosen.context.insert(UserSettings(name: "Alex", appearanceRawValue: "dark"))

        try await plain.sync()
        #expect(server.accountRows.isEmpty)
        try await chosen.sync()
        try await plain.sync()
        #expect(try settings(plain).appearanceRawValue == "dark")
        #expect(try settings(chosen).name == "Alex")
    }

    @Test func anAccountWithoutANameTakesTheOneFromThisDevice() async throws {
        let server = FakeSyncServer()
        server.accountRows[.profiles] = ["display_name": .string("")]
        let device = try FakeDevice(server: server)
        device.context.insert(UserSettings(name: "Alex"))

        try await device.sync()
        #expect(server.accountRows[.profiles]?.string("display_name") == "Alex")
        #expect(try settings(device).name == "Alex")
    }

    @Test func aDeviceWithoutSettingsGetsThemFromTheAccount() async throws {
        let server = FakeSyncServer()
        server.accountRows[.profiles] = ["display_name": .string("Alex")]
        let device = try FakeDevice(server: server)

        try await device.sync()
        #expect(try device.all(UserSettings.self).map(\.name) == ["Alex"])
    }
}
#endif
