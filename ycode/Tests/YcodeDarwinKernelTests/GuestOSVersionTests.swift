import Testing
@testable import YcodeDarwinKernel

/// B7-RT272: `kern.osproductversion` and `kern.osversion` answer the
/// runtime's own version (ycode-simd installs it from the runtime's
/// `SystemVersion.plist` before the first table is built).
@Suite(.serialized) struct GuestOSVersionTests {
    @Test func tableAnswersTheInstalledVersion() {
        let saved = SysctlTable.guestOSVersion
        defer { SysctlTable.guestOSVersion = saved }
        #expect(SysctlTable.standard.lookup(name: "kern.osproductversion")?.value == .string("27.1"))
        #expect(SysctlTable.standard.lookup(name: "kern.osversion")?.value == .string("24A94401"))
        SysctlTable.guestOSVersion = ("27.2", "24B8117")
        let table = SysctlTable.standard
        #expect(table.lookup(name: "kern.osproductversion")?.value == .string("27.2"))
        #expect(table.lookup(name: "kern.osversion")?.value == .string("24B8117"))
        #expect(table.lookup(mib: [1, 65])?.value == .string("24B8117"))
    }
}
