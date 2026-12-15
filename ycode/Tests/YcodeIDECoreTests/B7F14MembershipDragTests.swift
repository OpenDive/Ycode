import Foundation
import Testing
@testable import YcodeIDECore
import YcodeProject

/// B7-F14-TESTS, bug 4: a file dragged in the Project navigator keeps its
/// target memberships and build-phase entries, and the project file keeps
/// it in the same build phases (the build graph sees it in the same
/// targets' sources). The project is a macOS App with unit tests made by
/// the New Project generator (synchronized folders), plus a classic group
/// with a file reference.
@Suite(.serialized) struct B7F14MembershipDragTests {
    struct Sample {
        let dir: URL
        let xcodeproj: URL
        var root: URL { xcodeproj.deletingLastPathComponent() }

        init() throws {
            dir = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
                .appendingPathComponent("ycode-b7f14-drag-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let d = try #require(ProjectTemplates.find("macos.app"))
            let form = d.makeForm([TemplateOptionID.productName: "Drag", TemplateOptionID.organizationIdentifier: "org.ycode.tests",
                                   TemplateOptionID.testingSystem: "XCTest"])
            xcodeproj = try ProjectGenerator.create(d, form, in: dir)
            try "struct Model {}\n".write(to: root.appendingPathComponent("Drag/Model.swift"), atomically: true, encoding: .utf8)
            try FileManager.default.createDirectory(at: root.appendingPathComponent("Drag/Views"), withIntermediateDirectories: true)
        }

        func remove() { try? FileManager.default.removeItem(at: dir) }

        func operations() throws -> ProjectFileOperations {
            ProjectFileOperations(project: try PBXProj(contentsOf: xcodeproj), xcodeprojURL: xcodeproj,
                                  bin: .folder(dir.appendingPathComponent("trash")))
        }

        func target(_ p: PBXProj, _ name: String) throws -> String {
            try #require(p.targets.first { $0.string("name") == name }?.id)
        }

        /// The targets whose Compile Sources take the file, by name, read
        /// from the saved project as a build reads it: build files of the
        /// Sources phases, and synchronized folders' members.
        func builtBy(_ p: PBXProj, _ path: String) throws -> [String] {
            try p.serialized(projectName: "Drag").write(to: xcodeproj.appendingPathComponent("project.pbxproj"), atomically: true, encoding: .utf8)
            let saved = try PBXProj(contentsOf: xcodeproj)
            let full = URL(fileURLWithPath: path).standardizedFileURL.path
            let parents = saved.parentMap()
            return saved.targets.filter { t in
                let refs = saved.buildPhases(ofTarget: t.id).filter { $0.isa == "PBXSourcesBuildPhase" }.flatMap { $0.references("files") }
                    .compactMap { saved[$0]?.string("fileRef") }
                if refs.contains(where: { saved.resolvedPath(of: $0, projectDirectory: root, parents: parents).map { URL(fileURLWithPath: $0).standardizedFileURL.path } == full }) {
                    return true
                }
                return saved.synchronizedMembers(ofTarget: t.id, projectDirectory: root, parents: parents).contains { folder, members in
                    members.contains { $0.phase == .sources && URL(fileURLWithPath: folder.directory + "/" + $0.entry.path).standardizedFileURL.path == full }
                }
            }.compactMap { $0.string("name") }.sorted()
        }

        func members(_ p: PBXProj, _ path: String) -> [String] {
            p.targetMemberships(ofFile: path, projectDirectory: root).filter(\.isMember).map(\.name).sorted()
        }
    }

    /// From the app's folder into the unit tests' folder: still the app's
    /// (only), not the tests'.
    @Test func dragIntoAnotherTargetsFolderKeepsTheTarget() throws {
        let s = try Sample()
        defer { s.remove() }
        var ops = try s.operations()
        let file = s.root.appendingPathComponent("Drag/Model.swift").path
        #expect(s.members(ops.proj, file) == ["Drag"])
        let tests = try #require(ops.proj.objects.values.first {
            $0.isa == "PBXFileSystemSynchronizedRootGroup" && $0.string("path") == "DragTests"
        }?.id)
        _ = try ops.move([.disk(file)], to: .object(tests))
        let moved = s.root.appendingPathComponent("DragTests/Model.swift").path
        #expect(FileManager.default.fileExists(atPath: moved))
        #expect(s.members(ops.proj, moved) == ["Drag"])
        #expect(try s.builtBy(ops.proj, moved) == ["Drag"])
    }

    /// Into a sub-folder of the same folder, and back: unchanged.
    @Test func dragWithinTheFolderKeepsTheTarget() throws {
        let s = try Sample()
        defer { s.remove() }
        var ops = try s.operations()
        let file = s.root.appendingPathComponent("Drag/Model.swift").path
        _ = try ops.move([.disk(file)], to: .disk(s.root.appendingPathComponent("Drag/Views").path))
        let moved = s.root.appendingPathComponent("Drag/Views/Model.swift").path
        #expect(s.members(ops.proj, moved) == ["Drag"])
        #expect(try s.builtBy(ops.proj, moved) == ["Drag"])
    }

    /// Out of the folder into the project's group, then from that group
    /// into the tests' folder: the app keeps it each time.
    @Test func dragOutOfAndIntoFoldersKeepsTheTarget() throws {
        let s = try Sample()
        defer { s.remove() }
        var ops = try s.operations()
        let main = ops.proj.groupID(ops.proj.rootObject)
        _ = try ops.move([.disk(s.root.appendingPathComponent("Drag/Model.swift").path)], to: .object(main), at: 0)
        let atRoot = s.root.appendingPathComponent("Model.swift").path
        #expect(s.members(ops.proj, atRoot) == ["Drag"])
        #expect(try s.builtBy(ops.proj, atRoot) == ["Drag"])
        let ref = try #require(ops.proj[main]?.references("children").first)
        let sources = try #require(ops.proj.buildPhases(ofTarget: try s.target(ops.proj, "Drag")).first { $0.isa == "PBXSourcesBuildPhase" })
        #expect(sources.references("files").contains { ops.proj[$0]?.string("fileRef") == ref })

        let tests = try #require(ops.proj.objects.values.first {
            $0.isa == "PBXFileSystemSynchronizedRootGroup" && $0.string("path") == "DragTests"
        }?.id)
        _ = try ops.move([.object(ref)], to: .object(tests))
        let moved = s.root.appendingPathComponent("DragTests/Model.swift").path
        #expect(s.members(ops.proj, moved) == ["Drag"])
        #expect(try s.builtBy(ops.proj, moved) == ["Drag"])
    }

    /// A file reference in a classic group dragged to another group (and
    /// reordered): the same build files, in the same phases.
    @Test func dragBetweenGroupsKeepsBuildFiles() throws {
        let s = try Sample()
        defer { s.remove() }
        var ops = try s.operations()
        let main = ops.proj.groupID(ops.proj.rootObject)
        _ = try ops.move([.disk(s.root.appendingPathComponent("Drag/Model.swift").path)], to: .object(main), at: 0)
        let ref = try #require(ops.proj[main]?.references("children").first)
        let phasesBefore = ops.proj.targets.map { t in ops.proj.buildPhases(ofTarget: t.id).map { $0.references("files").count } }
        let group = ops.proj.addGroup(named: "Support", withFolder: true, to: main, at: nil)
        try FileManager.default.createDirectory(at: s.root.appendingPathComponent("Support"), withIntermediateDirectories: true)
        _ = try ops.move([.object(ref)], to: .object(group))
        let moved = s.root.appendingPathComponent("Support/Model.swift").path
        #expect(FileManager.default.fileExists(atPath: moved))
        #expect(ops.proj.targets.map { t in ops.proj.buildPhases(ofTarget: t.id).map { $0.references("files").count } } == phasesBefore)
        #expect(try s.builtBy(ops.proj, moved) == ["Drag"])
        _ = try ops.move([.object(ref)], to: .object(main), at: 0)
        #expect(try s.builtBy(ops.proj, s.root.appendingPathComponent("Model.swift").path) == ["Drag"])
    }
}
