import SwiftDataMacros
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import Testing

let model: [String: Macro.Type] = [
    "Model": PersistentModelMacro.self, "_PersistedProperty": PersistedPropertyMacro.self,
    "Attribute": AttributePropertyMacro.self, "Relationship": RelationshipPropertyMacro.self,
    "Transient": TransientPropertyMacro.self,
]

@Suite struct ModelMacroTests {
    @Test func modelExpansion() {
        expand("""
        @Model final class Trip {
            var name: String
            @Attribute(.unique) var code: String = ""
            @Relationship(deleteRule: .cascade) var stops: [Stop] = []
            @Transient var cache = 0
            var label: String { name }
            init(name: String) { self.name = name }
        }
        """, """
        final class Trip {
            var name: String {
                @storageRestrictions(accesses: _$backingData, initializes: _name)
                init(initialValue) {
                    _$backingData.setValue(forKey: \\.name, to: initialValue)
                    _name = _SwiftDataNoType()
                }
                get {
                    _$observationRegistrar.access(self, keyPath: \\.name)
                    return self.getValue(forKey: \\.name)
                }
                set {
                    _$observationRegistrar.withMutation(of: self, keyPath: \\.name) {
                        self.setValue(forKey: \\.name, to: newValue)
                    }
                }
            }

            @SwiftData.Transient private var _name: _SwiftDataNoType
            var code: String {
                @storageRestrictions(accesses: _$backingData, initializes: _code)
                init(initialValue) {
                    _$backingData.setValue(forKey: \\.code, to: initialValue)
                    _code = _SwiftDataNoType()
                }
                get {
                    _$observationRegistrar.access(self, keyPath: \\.code)
                    return self.getValue(forKey: \\.code)
                }
                set {
                    _$observationRegistrar.withMutation(of: self, keyPath: \\.code) {
                        self.setValue(forKey: \\.code, to: newValue)
                    }
                }
            }

            @SwiftData.Transient private var _code: _SwiftDataNoType
            var stops: [Stop] {
                @storageRestrictions(accesses: _$backingData, initializes: _stops)
                init(initialValue) {
                    _$backingData.setValue(forKey: \\.stops, to: initialValue)
                    _stops = _SwiftDataNoType()
                }
                get {
                    _$observationRegistrar.access(self, keyPath: \\.stops)
                    return self.getValue(forKey: \\.stops)
                }
                set {
                    _$observationRegistrar.withMutation(of: self, keyPath: \\.stops) {
                        self.setValue(forKey: \\.stops, to: newValue)
                    }
                }
            }

            @SwiftData.Transient private var _stops: _SwiftDataNoType
            var cache = 0
            var label: String { name }
            init(name: String) { self.name = name }

            @SwiftData.Transient
            private var _$backingData: any SwiftData.BackingData<Trip> = Trip.createBackingData()

            public var persistentBackingData: any SwiftData.BackingData<Trip> {
                get {
                    _$backingData
                }
                set {
                    _$backingData = newValue
                }
            }

            public static var schemaMetadata: [SwiftData.Schema.PropertyMetadata] {
                [
                SwiftData.Schema.PropertyMetadata(name: "name", keypath: \\Trip.name, defaultValue: nil, metadata: nil),
                SwiftData.Schema.PropertyMetadata(name: "code", keypath: \\Trip.code, defaultValue: "" as String, metadata: SwiftData.Schema.Attribute(.unique)),
                SwiftData.Schema.PropertyMetadata(name: "stops", keypath: \\Trip.stops, defaultValue: [] as [Stop], metadata: SwiftData.Schema.Relationship(deleteRule: .cascade))
                ]
            }

            public required init(backingData: any SwiftData.BackingData<Trip>) {
                _name = _SwiftDataNoType()
                _code = _SwiftDataNoType()
                _stops = _SwiftDataNoType()
                self.persistentBackingData = backingData
            }

            @SwiftData.Transient
            private let _$observationRegistrar = Observation.ObservationRegistrar()

            struct _SwiftDataNoType {
            }
        }

        extension Trip: SwiftData.PersistentModel {
        }

        extension Trip: Observation.Observable {
        }
        """, macros: model, conformances: ["SwiftData.PersistentModel", "Observation.Observable"])
    }

    @Test func onAStructIsAnError() {
        expand("@Model struct S {}", "struct S {}",
               diagnostics: [DiagnosticSpec(message: "'@Model' can only be applied to a class", line: 1, column: 1)],
               macros: model)
    }
}

@Suite struct QueryMacroTests {
    @Test func queryWithArguments() {
        expand("""
        struct V {
            @Query(sort: \\Trip.name, order: .reverse) private var trips: [Trip]
        }
        """, """
        struct V {
            private var trips: [Trip] {
                get {
                    _trips.wrappedValue
                }
            }

            private var _trips: _SwiftData_SwiftUI.Query<Trip, [Trip]> = _SwiftData_SwiftUI.Query(sort: \\Trip.name, order: .reverse)
        }
        """, macros: ["Query": QueryMacro.self])
    }

    @Test func sectionedResultsAndPlainQuery() {
        expand("@Query var trips: SectionedResults<String, Trip>", """
        var trips: SectionedResults<String, Trip> {
            get {
                _trips.wrappedValue
            }
        }

        private var _trips: _SwiftData_SwiftUI.Query<String, SectionedResults<String, Trip>> = _SwiftData_SwiftUI.Query()
        """, macros: ["Query": QueryMacro.self])
    }
}

@Suite struct ModelActorMacroTests {
    @Test func modelActor() {
        expand("@ModelActor actor Importer {}", """
        actor Importer {

            nonisolated let modelExecutor: any SwiftData.ModelExecutor

            nonisolated let modelContainer: SwiftData.ModelContainer

            init(modelContainer: SwiftData.ModelContainer) {
                let modelContext = SwiftData.ModelContext(modelContainer)
                self.modelExecutor = SwiftData.DefaultSerialModelExecutor(modelContext: modelContext)
                self.modelContainer = modelContainer
            }
        }

        extension Importer: SwiftData.ModelActor {
        }
        """, macros: ["ModelActor": PersistentModelActorMacro.self], conformances: ["SwiftData.ModelActor"])
    }
}
