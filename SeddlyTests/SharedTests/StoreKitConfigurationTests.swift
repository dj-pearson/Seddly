import Foundation
import Testing
@testable import Seddly

/// Marker used only to locate the test bundle that carries Seddly.storekit.
private final class TestBundleMarker {}

/// `Seddly.storekit` and `AppConstants.SubscriptionProductID` list the same four
/// products. A rename in only one of them would make purchases fail at runtime.
@Suite("StoreKit configuration")
struct StoreKitConfigurationTests {

    private func loadConfiguration() throws -> [String: Any] {
        let bundle = Bundle(for: TestBundleMarker.self)
        let url = try #require(
            bundle.url(forResource: "Seddly", withExtension: "storekit"),
            "Seddly.storekit is not in the test bundle — check the SeddlyTests resources in project.yml"
        )
        let data = try Data(contentsOf: url)
        let object = try JSONSerialization.jsonObject(with: data)
        return try #require(object as? [String: Any], "Seddly.storekit is not a JSON object")
    }

    /// Every subscription's productID, flattened across all groups.
    private func configuredProductIDs() throws -> Set<String> {
        let config = try loadConfiguration()
        let groups = config["subscriptionGroups"] as? [[String: Any]] ?? []
        let ids = groups
            .flatMap { $0["subscriptions"] as? [[String: Any]] ?? [] }
            .compactMap { $0["productID"] as? String }
        return Set(ids)
    }

    private var codeProductIDs: Set<String> {
        [
            AppConstants.SubscriptionProductID.proMonthly,
            AppConstants.SubscriptionProductID.proYearly,
            AppConstants.SubscriptionProductID.proPlusMonthly,
            AppConstants.SubscriptionProductID.proPlusYearly,
        ]
    }

    @Test("Every product ID the app resolves exists in the StoreKit configuration")
    func codeProductsExistInConfiguration() throws {
        let configured = try configuredProductIDs()
        for id in codeProductIDs {
            #expect(
                configured.contains(id),
                "\(id) is resolved by SubscriptionService but missing from Seddly.storekit"
            )
        }
    }

    @Test("The StoreKit configuration defines no product the app cannot resolve")
    func configurationHasNoOrphanProducts() throws {
        let configured = try configuredProductIDs()
        for id in configured {
            #expect(
                codeProductIDs.contains(id),
                "\(id) is defined in Seddly.storekit but no AppConstants.SubscriptionProductID resolves it"
            )
        }
    }

    @Test("Every product maps to its tier")
    func tiers() {
        #expect(EntitlementRules.tier(forProductID: AppConstants.SubscriptionProductID.proMonthly) == .pro)
        #expect(EntitlementRules.tier(forProductID: AppConstants.SubscriptionProductID.proYearly) == .pro)
        #expect(EntitlementRules.tier(forProductID: AppConstants.SubscriptionProductID.proPlusMonthly) == .proPlus)
        #expect(EntitlementRules.tier(forProductID: AppConstants.SubscriptionProductID.proPlusYearly) == .proPlus)
    }

    @Test("Yearly plans start with a free week, monthly plans don't")
    func freeTrial() throws {
        let groups = try loadConfiguration()["subscriptionGroups"] as? [[String: Any]] ?? []
        for plan in groups.flatMap({ $0["subscriptions"] as? [[String: Any]] ?? [] }) {
            let offer = plan["introductoryOffer"] as? [String: Any]
            if plan["recurringSubscriptionPeriod"] as? String == "P1Y" {
                #expect(offer?["paymentMode"] as? String == "free")
                #expect(offer?["subscriptionPeriod"] as? String == "P1W")
            } else {
                #expect(offer == nil)
            }
        }
    }

    @Test("Identity fields are either real values or explicit placeholders")
    func identityFieldsAreNotSilentlyBlank() throws {
        let config = try loadConfiguration()
        let settings = try #require(config["settings"] as? [String: Any])

        for key in ["_applicationInternalID", "_developerTeamID"] {
            let value = settings[key] as? String ?? ""
            #expect(
                !value.isEmpty,
                "\(key) is blank. Set the value from App Store Connect or keep the REPLACE_WITH_ placeholder."
            )
        }
    }
}
