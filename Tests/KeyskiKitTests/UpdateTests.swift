import Foundation
import Testing

@Suite("Software update configuration")
struct UpdateTests {
    @Test func signedDailyChecksWithOptionalInstalls() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist.in"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["SUFeedURL"] as? String == "https://updates.chrisziko.net/keyski/appcast.xml")
        let key = try #require(plist["SUPublicEDKey"] as? String)
        #expect(Data(base64Encoded: key)?.count == 32)
        #expect(plist["SUScheduledCheckInterval"] as? Int == 86400)
        for flag in ["SUEnableAutomaticChecks", "SUAllowsAutomaticUpdates", "SUVerifyUpdateBeforeExtraction"] {
            #expect(plist[flag] as? Bool == true)
        }
        for flag in ["SUAutomaticallyUpdate", "SUEnableSystemProfiling", "SUAllowsPackageUpdates", "SUAllowsKeyRotationBeforeExtraction"] {
            #expect(plist[flag] as? Bool == false)
        }
    }
}
