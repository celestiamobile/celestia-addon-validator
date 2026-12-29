import Foundation
import OpenCloudKit
import XCTest
import ZIPFoundation

@testable import CelestiaAddonValidator
@testable import CelestiaWorkshopSyncApp

final class HookValidationTests: XCTestCase {
    func testPreservedPathsMustBeUnpackagedNormalizedRelativePaths() throws {
        let directory = try makeDirectory()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: directory)) }
        _ = try makeAddon(in: directory)
        let root = directory.appendingPathComponent("content")
        for path in ["settings.json", "generated", "generated/cache", "scripts/settings.json"] {
            XCTAssertNoThrow(try Validator.validatePreservedPaths([path], directory: root))
        }
        for path in [
            "", " \n ", ".", "..", "/outside", "../outside", "./settings.json",
            "generated/../settings.json", "generated//cache", "generated/", "generated/.",
            "C:/outside", "C:\\outside", "generated\\cache", "settings\u{0}.json",
            "settings\n.json", "scripts", "SCRIPTS", "scripts/main.lua", "Scripts/Main.lua",
            "scripts/main.lua/settings.json",
            "scripts./main.lua", "scripts /main.lua", "scripts/main.lua.", "scripts/main.lua ",
            "generated./settings.json", "generated /settings.json", "generated...", "generated ",
        ] {
            XCTAssertThrowsError(try Validator.validatePreservedPaths([path], directory: root)) { error in
                guard case let ValidatorError.invalidPreservedPath(rejected) = error else {
                    return XCTFail("Unexpected error for \(path): \(error)")
                }
                XCTAssertEqual(rejected, path)
            }
        }
        XCTAssertNoThrow(try Validator.validatePreservedPaths(nil, directory: root))
        XCTAssertThrowsError(try Validator.validatePreservedPaths([], directory: root))
    }

    func testPreservedPathsInCloudKitAndZIPSubmissions() async throws {
        let directory = try makeDirectory()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: directory)) }
        let addon = try makeAddon(in: directory)
        let cover = directory.appendingPathComponent("cover.jpg")
        try Data().write(to: cover)
        try await withHTTPClient { httpClient in
            let validator = Validator(httpClient: httpClient)
            for type in ["script", "hook", "addon"] {
                for (index, paths) in [
                    ["settings.json", "generated/cache", "scripts/settings.json"],
                    ["scripts/main.lua"], ["scripts"], ["../outside"], [],
                ].enumerated() {
                    let record = makeRecord(
                        addon: addon, cover: cover, type: type, mainScriptName: "scripts/main.lua")
                    record["preserved_paths"] = paths
                    let source = directory.appendingPathComponent("\(type)-\(index)")
                    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
                    for (field, value) in [
                        "title.txt": "Script", "description.txt": "Description", "category.txt": "category",
                        "authors.txt": "Author", "type.txt": type, "main_script_name.txt": "scripts/main.lua",
                        "preserved_paths.txt": paths.joined(separator: "\r\n"),
                    ] {
                        try Data(value.utf8).write(to: source.appendingPathComponent(field))
                    }
                    try Data().write(to: source.appendingPathComponent("cover_image.jpg"))
                    try FileManager.default.copyItem(at: addon, to: source.appendingPathComponent("addon.zip"))
                    let archive = directory.appendingPathComponent("\(type)-\(index).zip")
                    try FileManager.default.zipItem(at: source, to: archive, shouldKeepParent: false)
                    for useZIP in [false, true] {
                        do {
                            let operation: ItemOperation
                            if useZIP {
                                operation = try await validator.validate(zipFilePath: archive.path)
                            } else {
                                operation = try await validator.validate(record: record)
                            }
                            guard type != "addon", index == 0, case let .create(item) = operation else {
                                return XCTFail("Accepted invalid preserved paths for \(type): \(paths)")
                            }
                            XCTAssertEqual(item.preservedPaths, paths)
                            XCTAssertTrue(operation.summary.contains("Preserved Paths:"))
                        } catch ValidatorError.preservedPathsUnsupportedType {
                            XCTAssertEqual(type, "addon")
                        } catch ValidatorError.invalidPreservedPath {
                            XCTAssertNotEqual(type, "addon")
                            XCTAssertTrue((1...3).contains(index))
                        } catch let ValidatorError.invalidText(fieldName) {
                            XCTAssertNotEqual(type, "addon")
                            XCTAssertEqual(index, 4)
                            XCTAssertEqual(fieldName, "preserved_paths")
                        }
                    }
                }
            }
            let invalidFields: [(String, any CKRecordValue)] = [
                ("preserved_paths", "settings.json"), ("preserved_paths", [1]),
                ("remove_preserved_paths", "true"),
            ]
            for (field, value) in invalidFields {
                let record = CKRecord(recordType: "Pending")
                record[field] = value
                do {
                    _ = try await validator.validate(record: record)
                    XCTFail("Accepted an invalid \(field) field type")
                } catch ValidatorError.incorrectRecordFieldType {
                }
            }
        }
    }

    func testPreservedPathsRemovalRejectsCreationAndConflictsInBothFormats() async throws {
        let directory = try makeDirectory()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: directory)) }
        try await withHTTPClient { httpClient in
            let validator = Validator(httpClient: httpClient)
            for updating in [false, true] {
                let record = CKRecord(recordType: "Pending")
                record["remove_preserved_paths"] = true
                let source = directory.appendingPathComponent("submission-\(updating)")
                try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
                try Data("remove".utf8).write(to: source.appendingPathComponent("remove_preserved_paths.txt"))
                if updating {
                    let id = UUID().uuidString
                    record["id_requirement"] = id
                    record["preserved_paths"] = ["settings.json"]
                    try Data(id.utf8).write(to: source.appendingPathComponent("id_requirement.txt"))
                    try Data("settings.json".utf8).write(to: source.appendingPathComponent("preserved_paths.txt"))
                }
                let archive = directory.appendingPathComponent("submission-\(updating).zip")
                try FileManager.default.zipItem(at: source, to: archive, shouldKeepParent: false)
                for useZIP in [false, true] {
                    do {
                        if useZIP {
                            _ = try await validator.validate(zipFilePath: archive.path)
                        } else {
                            _ = try await validator.validate(record: record)
                        }
                        XCTFail("Accepted invalid preserved paths removal")
                    } catch ValidatorError.preservedPathsRemovalOnCreate {
                        XCTAssertFalse(updating)
                    } catch ValidatorError.preservedPathsRemovalConflict {
                        XCTAssertTrue(updating)
                    }
                }
            }
        }
        XCTAssertNoThrow(try Validator.validatePreservedPathsRemoval(
            paths: nil, remove: true, updating: true))
    }

    func testUploadingPreservedPathsPreservesOmittedValuesAndSupportsExplicitRemoval() {
        let record = CKRecord(recordType: "ResourceItem")
        Uploader.applyPreservedPaths(["settings.json", "generated"], to: record)
        XCTAssertEqual(record["preservedPaths"] as? [String], ["settings.json", "generated"])
        XCTAssertEqual(record["preservedPaths"]?.recordFieldDictionary["type"] as? String, "STRING_LIST")
        Uploader.applyPreservedPaths(nil, to: record)
        XCTAssertEqual(record["preservedPaths"] as? [String], ["settings.json", "generated"])
        Uploader.applyPreservedPaths(["scripts/state.json"], to: record)
        XCTAssertEqual(record["preservedPaths"] as? [String], ["scripts/state.json"])
        Uploader.applyPreservedPaths(nil, remove: true, to: record)
        XCTAssertNil(record["preservedPaths"])
        XCTAssertTrue(record.changedKeys().contains("preservedPaths"))
    }

    func testUpdatingContentsRevalidatesRetainedPreservedPaths() throws {
        let directory = try makeDirectory()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: directory)) }
        let record = CKRecord(recordType: "ResourceItem")
        record["type"] = "script"
        record["preservedPaths"] = ["settings.json"]
        let retained = try Validator.resolvePreservedPaths(nil, remove: false, existingRecord: record)
        XCTAssertEqual(retained, ["settings.json"])
        XCTAssertNoThrow(try Validator.validatePreservedPaths(retained, directory: directory))
        try Data().write(to: directory.appendingPathComponent("settings.json"))
        XCTAssertThrowsError(try Validator.validatePreservedPaths(retained, directory: directory))
        let replaced = try Validator.resolvePreservedPaths(
            ["generated"], remove: false, existingRecord: record)
        XCTAssertEqual(replaced, ["generated"])
        XCTAssertNoThrow(try Validator.validatePreservedPaths(replaced, directory: directory))
        XCTAssertNil(try Validator.resolvePreservedPaths(nil, remove: true, existingRecord: record))
        record["preservedPaths"] = "wrong type"
        XCTAssertThrowsError(try Validator.resolvePreservedPaths(nil, remove: false, existingRecord: record))
        record["type"] = "addon"
        record["preservedPaths"] = nil
        XCTAssertNil(try Validator.resolvePreservedPaths(nil, remove: false, existingRecord: record))
        XCTAssertThrowsError(try Validator.resolvePreservedPaths(
            ["generated"], remove: false, existingRecord: record))
    }

    func testVersionRemovalRejectsCreationAndConflictingReplacementValues() async throws {
        let directory = try makeDirectory()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: directory)) }
        try await withHTTPClient { httpClient in
            let validator = Validator(httpClient: httpClient)
            for bound in ["min", "max"] {
                for updating in [false, true] {
                    let record = CKRecord(recordType: "Pending")
                    record["remove_\(bound)_version"] = true
                    if updating {
                        record["id_requirement"] = UUID().uuidString
                        record["\(bound)_version"] = Int64(261200)
                    }
                    func checkError(_ error: Error) {
                        switch error {
                        case let ValidatorError.versionRemovalOnCreate(fieldName) where !updating,
                             let ValidatorError.versionRemovalConflict(fieldName) where updating:
                            XCTAssertEqual(fieldName, "\(bound)_version")
                        default:
                            XCTFail("Unexpected error: \(error)")
                        }
                    }
                    do {
                        _ = try await validator.validate(record: record)
                        XCTFail("Accepted invalid version removal")
                    } catch {
                        checkError(error)
                    }
                    let source = directory.appendingPathComponent("\(bound)-\(updating)")
                    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
                    try Data("remove".utf8).write(to: source.appendingPathComponent("remove_\(bound)_version.txt"))
                    if updating {
                        try Data(UUID().uuidString.utf8).write(to: source.appendingPathComponent("id_requirement.txt"))
                        try Data("261200".utf8).write(to: source.appendingPathComponent("\(bound)_version.txt"))
                    } else {
                        try Data("Title".utf8).write(to: source.appendingPathComponent("title.txt"))
                    }
                    let archive = directory.appendingPathComponent("\(bound)-\(updating).zip")
                    try FileManager.default.zipItem(at: source, to: archive, shouldKeepParent: false)
                    do {
                        _ = try await validator.validate(zipFilePath: archive.path)
                        XCTFail("Accepted invalid version removal")
                    } catch {
                        checkError(error)
                    }
                }
                let record = CKRecord(recordType: "Pending")
                record["remove_\(bound)_version"] = "true"
                do {
                    _ = try await validator.validate(record: record)
                    XCTFail("Accepted a non-boolean removal flag")
                } catch ValidatorError.incorrectRecordFieldType {
                }
            }
        }
    }

    func testVersionRemovalClearsOnlySelectedCloudKitFields() throws {
        for (removeMin, removeMax) in [(true, false), (false, true), (true, true)] {
            try Validator.validateVersionRemoval(
                minVersion: nil, maxVersion: nil,
                removeMinVersion: removeMin, removeMaxVersion: removeMax, updating: true)
            let record = CKRecord(recordType: "ResourceItem")
            record["minVersion"] = Int64(261200)
            record["maxVersion"] = Int64(261200)
            record["name"] = "Unchanged"
            Uploader.applyVersionBounds(
                minVersion: nil, maxVersion: nil,
                removeMinVersion: removeMin, removeMaxVersion: removeMax, to: record)
            XCTAssertEqual(record["minVersion"] as? Int64, removeMin ? nil : 261200)
            XCTAssertEqual(record["maxVersion"] as? Int64, removeMax ? nil : 261200)
            XCTAssertEqual(record["name"] as? String, "Unchanged")
        }
        let record = CKRecord(recordType: "ResourceItem")
        Uploader.applyVersionBounds(
            minVersion: nil, maxVersion: 261200, removeMinVersion: true, to: record)
        XCTAssertNil(record["minVersion"])
        XCTAssertTrue(record.changedKeys().contains("minVersion"))
        XCTAssertEqual(record["maxVersion"] as? Int64, 261200)
    }

    func testVersionBoundsRejectReversedRangesInBothSubmissionFormats() async throws {
        let directory = try makeDirectory()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: directory)) }
        try await withHTTPClient { httpClient in
            let validator = Validator(httpClient: httpClient)
            for updating in [false, true] {
                let record = CKRecord(recordType: "Pending")
                record["min_version"] = Int64.max
                record["max_version"] = Int64.min
                if updating {
                    record["id_requirement"] = UUID().uuidString
                }
                do {
                    _ = try await validator.validate(record: record)
                    XCTFail("Accepted reversed CloudKit version bounds")
                } catch let ValidatorError.invalidVersionRange(minVersion, maxVersion) {
                    XCTAssertEqual(minVersion, Int64.max)
                    XCTAssertEqual(maxVersion, Int64.min)
                }

                let source = directory.appendingPathComponent("submission-\(updating)")
                try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
                try Data(String(Int64.max).utf8).write(to: source.appendingPathComponent("min_version.txt"))
                try Data(String(Int64.min).utf8).write(to: source.appendingPathComponent("max_version.txt"))
                if updating {
                    try Data(UUID().uuidString.utf8).write(to: source.appendingPathComponent("id_requirement.txt"))
                }
                let archive = directory.appendingPathComponent("submission-\(updating).zip")
                try FileManager.default.zipItem(at: source, to: archive, shouldKeepParent: false)
                do {
                    _ = try await validator.validate(zipFilePath: archive.path)
                    XCTFail("Accepted reversed ZIP version bounds")
                } catch let ValidatorError.invalidVersionRange(minVersion, maxVersion) {
                    XCTAssertEqual(minVersion, Int64.max)
                    XCTAssertEqual(maxVersion, Int64.min)
                }
            }
        }
    }

    func testCloudKitVersionBoundsPreserveInt64ValuesAndRejectOtherTypes() async throws {
        let directory = try makeDirectory()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: directory)) }
        let addon = try makeAddon(in: directory)
        let cover = directory.appendingPathComponent("cover.jpg")
        try Data().write(to: cover)

        try await withHTTPClient { httpClient in
            let validator = Validator(httpClient: httpClient)
            for value: any CKRecordValue in [Int64.min, Int64.max, NSNumber(value: Int64.max)] {
                let record = makeRecord(addon: addon, cover: cover, type: "addon", mainScriptName: nil)
                record["min_version"] = value
                record["max_version"] = value
                let operation = try await validator.validate(record: record)
                guard case let .create(item) = operation else {
                    return XCTFail("Expected a create operation")
                }
                let expected = try XCTUnwrap(value as? NSNumber).int64Value
                XCTAssertEqual(item.minVersion, expected)
                XCTAssertEqual(item.maxVersion, expected)
                XCTAssertTrue(operation.summary.contains("Min Version: \(expected)"))
                XCTAssertTrue(operation.summary.contains("Max Version: \(expected)"))
            }
            let invalidValues: [any CKRecordValue] = [
                "123", true, 1.5, NSNumber(value: true), NSNumber(value: 2.5), UInt64.max,
            ]
            for field in ["min_version", "max_version"] {
                for value in invalidValues {
                    let record = makeRecord(addon: addon, cover: cover, type: "addon", mainScriptName: nil)
                    record[field] = value
                    do {
                        _ = try await validator.validate(record: record)
                        XCTFail("Accepted invalid \(field): \(value)")
                    } catch ValidatorError.incorrectRecordFieldType {
                    }
                }
            }
        }
    }

    func testZIPVersionBoundsRequireSigned64BitIntegers() async throws {
        let directory = try makeDirectory()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: directory)) }
        let addon = try makeAddon(in: directory)
        try await withHTTPClient { httpClient in
            let validator = Validator(httpClient: httpClient)
            for field in ["min_version.txt", "max_version.txt"] {
                for (index, text) in [
                    String(Int64.min), String(Int64.max), "9223372036854775808",
                    "-9223372036854775809", "1.5", "", "invalid",
                ].enumerated() {
                    let source = directory.appendingPathComponent("\(field)-\(index)")
                    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
                    for (name, value) in [
                        "title.txt": "Addon", "description.txt": "Description", "category.txt": "category",
                        "authors.txt": "Author", "type.txt": "addon", field: text,
                    ] {
                        try Data(value.utf8).write(to: source.appendingPathComponent(name))
                    }
                    try Data().write(to: source.appendingPathComponent("cover_image.jpg"))
                    try FileManager.default.copyItem(at: addon, to: source.appendingPathComponent("addon.zip"))
                    let archive = directory.appendingPathComponent("\(field)-\(index).zip")
                    try FileManager.default.zipItem(at: source, to: archive, shouldKeepParent: false)
                    do {
                        let operation = try await validator.validate(zipFilePath: archive.path)
                        guard let expected = Int64(text), case let .create(item) = operation else {
                            return XCTFail("Accepted invalid \(field): \(text)")
                        }
                        XCTAssertEqual(item.minVersion, field == "min_version.txt" ? expected : nil)
                        XCTAssertEqual(item.maxVersion, field == "max_version.txt" ? expected : nil)
                    } catch let ValidatorError.invalidInt(rejected, fieldName) {
                        XCTAssertNil(Int64(text))
                        XCTAssertEqual(rejected, text)
                        XCTAssertEqual(fieldName, field)
                    }
                }
            }
        }
    }

    func testUploadingVersionBoundsUsesInt64AndPreservesOmittedValues() {
        let record = CKRecord(recordType: "ResourceItem")
        Uploader.applyVersionBounds(minVersion: nil, maxVersion: nil, to: record)
        XCTAssertNil(record["minVersion"])
        XCTAssertNil(record["maxVersion"])
        Uploader.applyVersionBounds(minVersion: Int64.min, maxVersion: Int64.max, to: record)
        XCTAssertEqual(record["minVersion"] as? Int64, Int64.min)
        XCTAssertEqual(record["maxVersion"] as? Int64, Int64.max)
        XCTAssertEqual(record["minVersion"]?.recordFieldDictionary["type"] as? String, "INT64")
        XCTAssertEqual(record["maxVersion"]?.recordFieldDictionary["type"] as? String, "INT64")
        Uploader.applyVersionBounds(minVersion: 123, maxVersion: nil, to: record)
        XCTAssertEqual(record["minVersion"] as? Int64, 123)
        XCTAssertEqual(record["maxVersion"] as? Int64, Int64.max)
        Uploader.applyVersionBounds(minVersion: nil, maxVersion: 456, to: record)
        XCTAssertEqual(record["minVersion"] as? Int64, 123)
        XCTAssertEqual(record["maxVersion"] as? Int64, 456)
    }

    private static let invalidMainScriptNames: [String?] = [
        nil, "", " \n ", "missing.lua", "scripts", "Scripts/main.lua", "scripts/Main.lua",
        "scripts/main.lua/.", "scripts/main.lua/../main.lua", "scripts/main.lua/",
        "scripts//main.lua", "./scripts/main.lua", "scripts/./main.lua",
        "scripts/../scripts/main.lua",
    ]

    func testCloudKitHookSubmissionsRequireAnExistingMainScript() async throws {
        let directory = try makeDirectory()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: directory)) }
        let addon = try makeAddon(in: directory)
        let cover = directory.appendingPathComponent("cover.jpg")
        try Data().write(to: cover)

        try await withHTTPClient { httpClient in
            let validator = Validator(httpClient: httpClient)
            for name in Self.invalidMainScriptNames {
                let record = makeRecord(addon: addon, cover: cover, type: "hook", mainScriptName: name)
                do {
                    _ = try await validator.validate(record: record)
                    XCTFail("Accepted invalid hook main script: \(name ?? "nil")")
                } catch let ValidatorError.invalidMainScriptName(rejectedName) {
                    XCTAssertEqual(rejectedName, name)
                }
            }

            let record = makeRecord(
                addon: addon, cover: cover, type: "hook", mainScriptName: "scripts/main.lua")
            guard case let .create(item) = try await validator.validate(record: record) else {
                return XCTFail("Expected a create operation")
            }
            XCTAssertEqual(item.type, "hook")
            XCTAssertEqual(item.mainScriptName, "scripts/main.lua")
        }
    }

    func testZIPHookSubmissionsRequireAnExistingMainScript() async throws {
        let directory = try makeDirectory()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: directory)) }
        let addon = try makeAddon(in: directory)

        try await withHTTPClient { httpClient in
            let validator = Validator(httpClient: httpClient)
            for (index, name) in (Self.invalidMainScriptNames + ["scripts/main.lua"]).enumerated() {
                let source = directory.appendingPathComponent("submission-\(index)")
                try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
                for (field, value) in [
                    "title.txt": "Hook", "description.txt": "Hook description",
                    "category.txt": "category", "authors.txt": "Author", "type.txt": "hook",
                ] {
                    try Data(value.utf8).write(to: source.appendingPathComponent(field))
                }
                if let name {
                    try Data(name.utf8).write(to: source.appendingPathComponent("main_script_name.txt"))
                }
                try Data().write(to: source.appendingPathComponent("cover_image.jpg"))
                try FileManager.default.copyItem(at: addon, to: source.appendingPathComponent("addon.zip"))
                let archive = directory.appendingPathComponent("submission-\(index).zip")
                try FileManager.default.zipItem(at: source, to: archive, shouldKeepParent: false)

                do {
                    let operation = try await validator.validate(zipFilePath: archive.path)
                    guard name == "scripts/main.lua", case let .create(item) = operation else {
                        return XCTFail("Accepted invalid hook main script: \(name ?? "nil")")
                    }
                    XCTAssertEqual(item.type, "hook")
                    XCTAssertEqual(item.mainScriptName, name)
                } catch let ValidatorError.invalidMainScriptName(rejectedName) {
                    XCTAssertNotEqual(name, "scripts/main.lua")
                    XCTAssertEqual(rejectedName, name?.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
    }

    func testOtherTypesDoNotRequireMainScripts() async throws {
        let directory = try makeDirectory()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: directory)) }
        let addon = try makeAddon(in: directory)
        let cover = directory.appendingPathComponent("cover.jpg")
        try Data().write(to: cover)

        try await withHTTPClient { httpClient in
            let validator = Validator(httpClient: httpClient)
            for type in ["addon", "script"] {
                let record = makeRecord(addon: addon, cover: cover, type: type, mainScriptName: nil)
                guard case let .create(item) = try await validator.validate(record: record) else {
                    return XCTFail("Expected a create operation")
                }
                XCTAssertEqual(item.type, type)
                XCTAssertNil(item.mainScriptName)
                XCTAssertNil(item.minVersion)
                XCTAssertNil(item.maxVersion)
            }
        }
    }

    func testHookMainScriptCannotEscapeAddonDirectory() throws {
        let directory = try makeDirectory()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: directory)) }
        let root = directory.appendingPathComponent("addon")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let outside = directory.appendingPathComponent("outside.lua")
        try Data("return {}".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("link.lua"), withDestinationURL: outside)

        for name in ["../outside.lua", outside.path, "link.lua"] {
            XCTAssertThrowsError(try Validator.validateHookScript(mainScriptName: name, directory: root)) { error in
                guard case let ValidatorError.invalidMainScriptName(rejectedName) = error else {
                    return XCTFail("Unexpected error: \(error)")
                }
                XCTAssertEqual(rejectedName, name)
            }
        }
    }

    func testWorkshopUploaderRejectsHooksBeforeDownloadingOrRunningSteamcmd() async throws {
        let addon = try JSONDecoder().decode(WorkshopAddonRecord.self, from: Data(
            """
            {
                "cloudKitIdentifier": "hook",
                "item": {"url": "https://example.invalid/hook.zip", "size": 0, "fileChecksum": ""},
                "name": "Hook",
                "description": "Hook description",
                "type": "hook"
            }
            """.utf8))
        try await withHTTPClient { httpClient in
            let uploader = WorkshopUploader(
                appID: "test",
                steamcmd: SteamCmdRunner(steamcmdPath: URL(fileURLWithPath: "/nonexistent/steamcmd"), username: "test"),
                httpClient: httpClient)
            do {
                _ = try await uploader.upload(
                    addon: addon, action: .create, priorState: nil,
                    contentChecksum: "", previewChecksum: nil, fieldHashes: [:])
                XCTFail("Uploaded a hook to Workshop")
            } catch let SyncError.unsupportedAddonType(value) {
                XCTAssertEqual(value, "hook")
            }
        }
    }

    func testAddonArchivesRejectSymbolicLinksForAllTypes() async throws {
        let directory = try makeDirectory()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: directory)) }
        let original = try makeAddon(in: directory)
        try addSymbolicLink("hook.lua", to: "scripts/main.lua", in: original)
        let cover = directory.appendingPathComponent("cover.jpg")
        try Data().write(to: cover)

        try await withHTTPClient { httpClient in
            let validator = Validator(httpClient: httpClient)
            for type in ["addon", "script", "hook"] {
                let record = makeRecord(
                    addon: original, cover: cover, type: type, mainScriptName: "scripts/main.lua")
                do {
                    _ = try await validator.validate(record: record)
                    XCTFail("Accepted a symbolic link in a \(type) archive")
                } catch let ValidatorError.symbolicLink(path) {
                    XCTAssertEqual(path, "hook.lua")
                }
            }
        }
    }

    func testSubmissionArchivesRejectFileDirectoryAndDanglingSymbolicLinks() async throws {
        let directory = try makeDirectory()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: directory)) }

        try await withHTTPClient { httpClient in
            let validator = Validator(httpClient: httpClient)
            for (index, target) in ["main.lua", "scripts", "missing.lua"].enumerated() {
                let source = directory.appendingPathComponent("submission-\(index)")
                try FileManager.default.createDirectory(
                    at: source.appendingPathComponent("scripts"), withIntermediateDirectories: true)
                try Data("return {}".utf8).write(to: source.appendingPathComponent("main.lua"))
                let archive = directory.appendingPathComponent("submission-\(index).zip")
                try FileManager.default.zipItem(at: source, to: archive, shouldKeepParent: false)
                try addSymbolicLink("link", to: target, in: archive)
                do {
                    _ = try await validator.validate(zipFilePath: archive.path)
                    XCTFail("Accepted a symbolic link to \(target)")
                } catch let ValidatorError.symbolicLink(path) {
                    XCTAssertEqual(path, "link")
                }
            }
        }
    }

    private func addSymbolicLink(_ path: String, to target: String, in url: URL) throws {
        // ZIPFoundation's filesystem writer follows dangling links on Linux.
        let archive = try Archive(url: url, accessMode: .update)
        let data = Data(target.utf8)
        try archive.addEntry(with: path, type: .symlink, uncompressedSize: Int64(data.count)) { offset, size in
            data.dropFirst(Int(offset)).prefix(size)
        }
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makeAddon(in directory: URL) throws -> URL {
        let source = directory.appendingPathComponent("content")
        try FileManager.default.createDirectory(
            at: source.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        try Data("return {}".utf8).write(to: source.appendingPathComponent("scripts/main.lua"))
        let archive = directory.appendingPathComponent("addon.zip")
        try FileManager.default.zipItem(at: source, to: archive, shouldKeepParent: false)
        return archive
    }

    private func makeRecord(addon: URL, cover: URL, type: String, mainScriptName: String?) -> CKRecord {
        let record = CKRecord(recordType: "Pending", recordID: CKRecord.ID(recordName: "test"))
        record["title"] = "Hook"
        record["description"] = "Hook description"
        record["category"] = CKRecord.Reference(recordID: CKRecord.ID(recordName: "category"), action: .none)
        record["authors"] = ["Author"]
        record["cover_image"] = CKAsset(fileURL: cover)
        record["addon"] = CKAsset(fileURL: addon)
        record["type"] = type
        record["main_script_name"] = mainScriptName
        return record
    }
}
