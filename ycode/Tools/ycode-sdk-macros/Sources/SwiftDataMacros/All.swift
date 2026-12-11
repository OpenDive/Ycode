import SwiftSyntaxMacros

/// The SwiftDataMacros types Ycode implements.
public let all: [Macro.Type] = [
    PersistentModelMacro.self, PersistedPropertyMacro.self, TransformablePersistedPropertyMacro.self,
    AttributePropertyMacro.self, RelationshipPropertyMacro.self, TransientPropertyMacro.self,
    QueryMacro.self, PersistentModelActorMacro.self, UniqueConstraintsMacro.self, IndexMacro.self,
]
