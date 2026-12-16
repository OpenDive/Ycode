import Foundation
import YcodeProject

/// Which targets of a project get an automatic scheme, and what that scheme
/// holds (`specs/ide/schemes.md` §Autocreated schemes,
/// `specs/xcodebuild/info-commands.md` §2.1). Shared by the IDE and
/// `ycodebuild`.
///
/// Every buildable target that no scheme of its project covers gets one,
/// named like the target, whether or not the project has scheme files. A
/// test bundle is part of its app's scheme, not a scheme of its own, when it
/// has a host target (`TargetAttributes.<id>.TestTargetID`) or a scheme
/// already tests it.
public enum SchemeAutocreation {
    public static func isTestBundle(_ t: PBXObject) -> Bool {
        ["com.apple.product-type.bundle.unit-test", "com.apple.product-type.bundle.ui-testing"].contains(t.string("productType") ?? "")
    }

    /// The target a test bundle runs in (`TestTargetID`), if any.
    public static func host(of t: PBXObject, in proj: PBXProj) -> String? {
        proj.project?["attributes"]?.dictionary?["TargetAttributes"]?.dictionary?[t.id]?.dictionary?["TestTargetID"]?.string
    }

    /// The targets that get an automatic scheme, in the project's target
    /// order. A target has a scheme when a scheme in `existing` (the scheme
    /// files) has its name, or is made for it (builds it first, or runs
    /// it); a test bundle also when a scheme tests it. Adding a target to
    /// another scheme's Build list doesn't take its own scheme away.
    public static func targets(in proj: PBXProj, existing: [Scheme]) -> [PBXObject] {
        let names = Set(existing.map(\.name))
        let primary = Set(existing.flatMap { s in [s.buildEntries.first?.reference.blueprintIdentifier, s.launchTarget?.blueprintIdentifier].compactMap { $0 } })
        let tested = Set(existing.flatMap { $0.testables.map(\.reference.blueprintIdentifier) })
        return proj.targets.filter { t in
            guard let name = t.string("name"), !name.isEmpty, !names.contains(name), !primary.contains(t.id) else { return false }
            guard isTestBundle(t) else { return true }
            if tested.contains(t.id) { return false }
            if let h = host(of: t, in: proj), proj.objects[h] != nil { return false }
            return true
        }
    }

    /// A target's buildable reference, as a scheme file names it.
    public static func reference(_ t: PBXObject, in proj: PBXProj, containerName: String) -> Scheme.BuildableReference {
        let name = t.string("name") ?? ""
        let product = t.string("productReference").flatMap { proj[$0]?.string("path") } ?? name
        return Scheme.BuildableReference(blueprintIdentifier: t.id, buildableName: product, blueprintName: name,
                                         referencedContainer: "container:\(containerName)")
    }

    /// The scheme autocreated for a target: it builds the target, tests
    /// itself (a test bundle) or the test bundles it hosts, runs an
    /// application or tool, and asks for an automatic test plan. It has no
    /// file (`url` is nil) and is shared.
    public static func scheme(for t: PBXObject, in proj: PBXProj, containerName: String) -> Scheme? {
        guard let name = t.string("name"), !name.isEmpty else { return nil }
        let type = t.string("productType") ?? ""
        let hosted = proj.targets.filter { isTestBundle($0) && host(of: $0, in: proj) == t.id }
        var s = Scheme.autocreated(for: reference(t, in: proj, containerName: containerName), isTestBundle: isTestBundle(t),
                                   isRunnable: type.hasSuffix(".application") || type.hasSuffix(".tool"),
                                   hostedTests: hosted.map { reference($0, in: proj, containerName: containerName) }, autocreateTestPlan: true)
        s.name = name
        s.isShared = true
        return s
    }

    /// The automatic schemes of a project bundle (`.xcodeproj`), each with
    /// the shared scheme URL it is written to once it is changed.
    public static func schemes(container: URL, proj: PBXProj, existing: [Scheme]) -> [Scheme] {
        targets(in: proj, existing: existing).compactMap { t in
            guard var s = scheme(for: t, in: proj, containerName: container.lastPathComponent) else { return nil }
            s.url = Scheme.fileURL(container: container, name: s.name, shared: true)
            return s
        }
    }
}
