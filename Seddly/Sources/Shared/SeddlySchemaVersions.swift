import Foundation
import SwiftData

/// The only schema so far: nothing has shipped, so changes go straight in here.
///
/// After the first release, freeze this version's models before changing one,
/// add the next version, and give the plan a stage. Two versions that list the
/// same model classes have the same checksum, and Core Data aborts the process
/// when it opens the store.
enum SeddlySchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [
            LocalCommitment.self,
            LocalEntity.self,
            ProcessingQueue.self,
            PrivacyAuditEntry.self,
            CustomWorkflow.self,
            SyncTombstone.self,
        ]
    }
}

enum SeddlyMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SeddlySchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
