import SwiftSyntaxMacros

/// The SwiftUIMacros types Ycode implements.
public let all: [Macro.Type] = [
    StateMacro.self,
    EntryMacro.self, EntryDefaultValueMacro.self, SendableEntryDefaultMacro.self, UnsafeEntryDefaultMacro.self,
    EntryTypeCheckMacro.self, EntryTypeCheckClassMacro.self,
]
