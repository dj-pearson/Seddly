import Foundation
import Testing
@testable import Seddly

/// A typo in one entitlements file would silently cut that target off from the
/// shared store and settings.
@Suite("App Group Consistency Tests")
struct AppGroupConsistencyTests {

    private static let expectedGroupID = "group.com.pearsonmedia.Seddly"

    /// Absolute paths to every entitlement file that declares an App Group.
    /// Update this list if a new extension is added.
    private static let entitlementsFiles: [String] = [
        "Seddly/Resources/Seddly.entitlements",
        "SeddlyShareExtension/SeddlyShareExtension.entitlements",
        "SeddlyWidget/SeddlyWidget.entitlements",
        "SeddlyWatch/SeddlyWatch.entitlements",
        "SeddlyWatchComplication/SeddlyWatchComplication.entitlements",
    ]

    @Test("AppConstants.appGroupIdentifier matches the canonical value")
    func swiftConstantMatches() {
        #expect(AppConstants.appGroupIdentifier == Self.expectedGroupID)
    }

    @Test("Every entitlements file declares the canonical App Group")
    func entitlementsFilesAgree() throws {
        let repoRoot = Self.repoRoot()
        for relativePath in Self.entitlementsFiles {
            let url = repoRoot.appendingPathComponent(relativePath)
            let data = try Data(contentsOf: url)
            let plist = try PropertyListSerialization.propertyList(
                from: data,
                format: nil
            ) as? [String: Any]

            let groups = plist?["com.apple.security.application-groups"] as? [String]
            #expect(groups != nil,
                    "\(relativePath) is missing com.apple.security.application-groups")
            #expect(groups?.contains(Self.expectedGroupID) == true,
                    "\(relativePath) does not declare \(Self.expectedGroupID)")
        }
    }

    /// Walk up from the compiled test bundle's source file to the repo root.
    /// Swift Testing runs with the project working dir, but depending on how
    /// xcodebuild is invoked (`test`, `test-without-building`, CI) the cwd
    /// can differ. `#filePath` is the stable anchor (in Swift 6 `#file` is only
    /// "Module/File.swift").
    private static func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // SharedTests
            .deletingLastPathComponent()   // SeddlyTests
            .deletingLastPathComponent()   // repo root
    }
}
