import Foundation
import OpenCloudKit
import XCTest
import ZIPFoundation

@testable import CelestiaAddonValidator
@testable import CelestiaWorkshopSyncApp

final class HookValidationTests: XCTestCase {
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
        try FileManager.default.removeItem(at: original)
        let source = directory.appendingPathComponent("content")
        try FileManager.default.createSymbolicLink(
            atPath: source.appendingPathComponent("hook.lua").path,
            withDestinationPath: "scripts/Main.lua")
        try FileManager.default.zipItem(at: source, to: original, shouldKeepParent: false)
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
                try FileManager.default.createSymbolicLink(
                    atPath: source.appendingPathComponent("link").path, withDestinationPath: target)
                let archive = directory.appendingPathComponent("submission-\(index).zip")
                try FileManager.default.zipItem(at: source, to: archive, shouldKeepParent: false)
                do {
                    _ = try await validator.validate(zipFilePath: archive.path)
                    XCTFail("Accepted a symbolic link to \(target)")
                } catch let ValidatorError.symbolicLink(path) {
                    XCTAssertEqual(path, "link")
                }
            }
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
