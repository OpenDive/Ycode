// Stable references (docs/beta7/b7-simagent.md, "Contract" §2.4). The host
// keeps one table per app process and gives every element of a new snapshot
// the reference it had in the previous one when it is still the same
// element:
//
// 1. the same guest object (`guestID`) with the same fingerprint (role,
//    label, identifier, class), or else
// 2. the same fingerprint in the same place: the same parent reference and
//    the same position among the parent's children with that fingerprint
//    (elements that containers make afresh for every query, as SwiftUI's and
//    table views' do, keep their references this way).
//
// Anything else gets the next number. A reference that matches nothing in a
// snapshot is dropped: an element that leaves and comes back is new.

import Foundation

public final class AXReferenceTable: @unchecked Sendable {
    private struct Entry {
        var ref: AXRef
        var guestID: String?
        var fingerprint: String
    }

    private let lock = NSLock()
    private var next = 1
    private var byGuestID: [String: Entry] = [:]
    private var byPlace: [String: AXRef] = [:]
    /// The pid the table belongs to; a new process starts a new numbering
    /// (references of a process that ended never come back).
    public private(set) var pid: Int?

    public init() {}

    /// The fingerprint: what may not change for a reference to survive.
    public static func fingerprint(_ e: AXElement) -> String {
        [e.role.rawValue, e.label ?? "", e.identifier ?? "", e.className ?? ""].joined(separator: "\u{1F}")
    }

    /// Gives every element of `snapshot` its reference, and the snapshot
    /// its `focused` reference.
    public func assign(_ snapshot: inout AXSnapshot) {
        lock.lock()
        defer { lock.unlock() }
        if pid != snapshot.app.pid {
            // Numbers keep growing across processes so an old @e never names a new element.
            pid = snapshot.app.pid
            byGuestID = [:]
            byPlace = [:]
        }
        var used = Set<AXRef>()
        var newByGuestID: [String: Entry] = [:]
        var newByPlace: [String: AXRef] = [:]
        var focused: AXRef?

        func visit(_ e: inout AXElement, parent: AXRef?, ordinal: Int) {
            let fp = Self.fingerprint(e)
            let place = (parent.map { String($0.number) } ?? "root") + "\u{1E}" + fp + "\u{1E}" + String(ordinal)
            var ref: AXRef?
            if let id = e.guestID, let old = byGuestID[id], old.fingerprint == fp, !used.contains(old.ref) { ref = old.ref }
            if ref == nil, let old = byPlace[place], !used.contains(old) { ref = old }
            let r = ref ?? { defer { next += 1 }; return AXRef(next) }()
            used.insert(r)
            e.ref = r
            if let id = e.guestID { newByGuestID[id] = Entry(ref: r, guestID: id, fingerprint: fp) }
            newByPlace[place] = r
            if e.focused, focused == nil { focused = r }
            var seen: [String: Int] = [:]
            for i in e.children.indices {
                let cfp = Self.fingerprint(e.children[i])
                let n = seen[cfp, default: 0]
                seen[cfp] = n + 1
                visit(&e.children[i], parent: r, ordinal: n)
            }
        }

        var seen: [String: Int] = [:]
        for i in snapshot.elements.indices {
            let fp = Self.fingerprint(snapshot.elements[i])
            let n = seen[fp, default: 0]
            seen[fp] = n + 1
            visit(&snapshot.elements[i], parent: nil, ordinal: n)
        }
        byGuestID = newByGuestID
        byPlace = newByPlace
        snapshot.focused = focused
    }

    /// Forgets everything (numbering continues).
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        byGuestID = [:]
        byPlace = [:]
        pid = nil
    }
}
