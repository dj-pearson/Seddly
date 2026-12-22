import SwiftData
import Testing
@testable import Seddly

@Suite("Store schema")
struct MigrationPlanTests {
    /// Nothing has shipped, so there is one version. A second one needs its own
    /// copies of the models and a stage, or existing stores will not open.
    @Test("One version, and a stage for every later one")
    func versions() {
        #expect(SeddlyMigrationPlan.schemas.count == 1)
        #expect(SeddlyMigrationPlan.stages.count == SeddlyMigrationPlan.schemas.count - 1)
    }

    @Test("A store opens with every model")
    func opens() throws {
        let container = try SharedModelContainer.inMemory()
        #expect(Set(container.schema.entities.map(\.name)) == [
            "LocalCommitment", "LocalEntity", "ProcessingQueue", "PrivacyAuditEntry", "CustomWorkflow", "SyncTombstone",
        ])
    }
}
