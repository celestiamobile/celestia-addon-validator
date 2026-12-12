import AsyncRequest
import CoreFoundation
import Foundation
import ImageIO
import OpenCloudKit
import ZIPFoundation
import CelestiaCatalogParser

public enum ValidatorError: Error {
    case noIDOrIncorrectIDProvidedForRemoval
    case incorrectIDRequirementFormat
    case missingFields(fieldName: String)
    case richDescriptionRemovalConflict
    case richDescriptionRemovalOnCreate
    case emptyResult
    case fileManager
    case unzipping
    case symbolicLink(path: String)
    case cloudKit(error: Error)
    case incorrectRecordFieldType
    case network
    case badDemoObject(supportedPaths: [String])
    case badType(type: String)
    case invalidMainScriptName(name: String?)
    case invalidPreservedPath(path: String)
    case preservedPathsUnsupportedType
    case preservedPathsRemovalOnCreate
    case preservedPathsRemovalConflict
    case changeTypeOfExisting
    case badRecordType(type: String)
    case nonPowerOfTwoTexture(path: String, width: Int, height: Int)
    case nonASCIIFileName(path: String)
    case invalidTexture(path: String)
    case invalidText(fieldName: String)
    case invalidDate(text: String, fieldName: String)
    case invalidURL(text: String, fieldName: String)
    case invalidInt(text: String, fieldName: String)
    case invalidVersionRange(minVersion: Int64, maxVersion: Int64)
    case versionRemovalOnCreate(fieldName: String)
    case versionRemovalConflict(fieldName: String)
    case coverImageTooLarge(byteCount: Int, maxByteCount: Int)
    case invalidDownloadURL(url: String)
    case directResourceURL(text: String, fieldName: String, replacement: String)
}

extension ValidatorError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .noIDOrIncorrectIDProvidedForRemoval:
            return "No ID or incorrect ID provided for add-on removal"
        case .incorrectIDRequirementFormat:
            return "Incorrect ID requirement format"
        case let .missingFields(fieldName):
            return "Missing fields, field name: \(fieldName)"
        case .emptyResult:
            return "Empty result returned"
        case .fileManager:
            return "File manager error"
        case .unzipping:
            return "Error unzipping item"
        case let .symbolicLink(path):
            return "ZIP contains a symbolic link, which is not supported on Windows: \(path)"
        case .richDescriptionRemovalConflict:
            return "Rich description should be empty when remove_rich_description is on"
        case .richDescriptionRemovalOnCreate:
            return "remove_rich_description should not be on when creating an item"
        case let .cloudKit(error):
            return "CloudKit error: \(error)"
        case .incorrectRecordFieldType:
            return "Incorrect record field type found"
        case .network:
            return "Network error"
        case let .badDemoObject(supportedPaths):
            return "Bad demo object name, should be one of \(supportedPaths) or their ancestors"
        case let .badType(type):
            return "Type should be addon, script, or hook, got \(type)"
        case let .invalidMainScriptName(name):
            return "Hook mainScriptName must be a nonempty, normalized relative path to a file with matching case inside the add-on, got \(name ?? "none")"
        case let .invalidPreservedPath(path):
            return "Preserved path must be a normalized relative path for a generated file or directory absent from addon.zip, with no packaged file as an ancestor: \(path)"
        case .preservedPathsUnsupportedType:
            return "Preserved paths are only supported for script and hook items"
        case .preservedPathsRemovalOnCreate:
            return "remove_preserved_paths can only be used when updating an existing item"
        case .preservedPathsRemovalConflict:
            return "preserved_paths cannot be set and removed in the same submission"
        case .changeTypeOfExisting:
            return "Cannot change type of an existing item"
        case let .badRecordType(type):
            return "Bad record type, got \(type)"
        case let .nonPowerOfTwoTexture(path, width, height):
            return "Texture \(path) has non-power-of-two dimensions: \(width)x\(height)"
        case let .nonASCIIFileName(path):
            return "File has non-ASCII characters in name: \(path)"
        case let .invalidTexture(path):
            return "Invalid texture file: \(path)"
        case let .invalidText(fieldName):
            return "Invalid text in \(fieldName)"
        case let .invalidDate(text, fieldName):
            return "Invalid date in \(fieldName): \(text)"
        case let .invalidURL(text, fieldName):
            return "Invalid HTTP or HTTPS URL in \(fieldName): \(text)"
        case let .invalidInt(text, fieldName):
            return "Invalid integer value in \(fieldName): \(text)"
        case let .invalidVersionRange(minVersion, maxVersion):
            return "max_version (\(maxVersion)) must be greater than or equal to min_version (\(minVersion))"
        case let .versionRemovalOnCreate(fieldName):
            return "\(fieldName) can only be removed when updating an existing add-on"
        case let .versionRemovalConflict(fieldName):
            return "\(fieldName) cannot be set and removed in the same submission"
        case let .coverImageTooLarge(byteCount, maxByteCount):
            return "Cover image is \(byteCount) bytes, exceeding the Steam Workshop preview image limit of \(maxByteCount) bytes"
        case let .invalidDownloadURL(url):
            return "Invalid download URL: \(url)"
        case let .directResourceURL(text, fieldName, replacement):
            return "Direct celestia.mobi resource links are not allowed in \(fieldName): \(text). Use \(replacement) in description content instead."
        }
    }
}

public final class Validator {
    /// Steam Workshop rejects preview images larger than 1 MiB with a
    /// `k_EResultLimitExceeded` ("Limit exceeded") error during upload, so we
    /// reject oversized cover images up front instead of letting the daily
    /// sync fail repeatedly.
    public static let maxCoverImageByteCount = 1024 * 1024

    private static let webURLRegex = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9+.-])https?://[^\s"'<>]+"#,
        options: .caseInsensitive
    )

    static func validateResourceLinks(in text: String, fieldName: String) throws {
        for match in webURLRegex.matches(
            in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)
        ) {
            let urlText = (text as NSString).substring(with: match.range)
            guard let components = URLComponents(string: urlText),
                  components.host?.lowercased() == "celestia.mobi" else { continue }
            let path = components.path.split(separator: "/").map { $0.lowercased() }
            guard path.count >= 2, path[0] == "resources" else { continue }
            let replacement: String
            switch path[1] {
            case "item":
                replacement = "celaddon://item?item=<ID>"
            case "guide":
                replacement = "celguide://guide?guide=<ID>"
            default:
                continue
            }
            throw ValidatorError.directResourceURL(
                text: urlText, fieldName: fieldName, replacement: replacement)
        }
    }

    private let httpClient: any RequestClient

    public init(httpClient: any RequestClient) {
        self.httpClient = httpClient
    }

    private func validateCoverImageSize(_ url: URL) async throws {
        guard let localURL = try await Downloader.download(url, httpClient: httpClient) else {
            throw ValidatorError.network
        }
        let byteCount = (try? localURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if byteCount > Self.maxCoverImageByteCount {
            throw ValidatorError.coverImageTooLarge(byteCount: byteCount, maxByteCount: Self.maxCoverImageByteCount)
        }
    }

    public static func configure(_ config: CKContainerConfig) {
        CloudKit.shared.configure(with: CKConfig(containers: [config]))
    }

    public func validate(recordID: CKRecord.ID) async throws -> ItemOperation {
        let db = CKContainer.default().publicCloudDatabase
        let recordFetchResult = try await db.records(for: [recordID])[recordID]
        guard let recordFetchResult else {
            throw UploaderError.emptyResult
        }
        switch recordFetchResult {
        case .success(let record):
            return try await validate(record: record)
        case .failure(let error):
            throw error
        }
    }

    /// The add-on submission zip is downloaded through this celestia.mobi endpoint,
    /// which redirects to a short-lived read SAS minted server-side. Downloads are
    /// restricted to this host so a pull request cannot point the validator at an
    /// arbitrary URL.
    public static let allowedZipDownloadHost = "celestia.mobi"

    public func validate(zipFileURL: URL) async throws -> ItemOperation {
        guard zipFileURL.scheme == "https", zipFileURL.host == Self.allowedZipDownloadHost else {
            throw ValidatorError.invalidDownloadURL(url: zipFileURL.absoluteString)
        }
        guard let localURL = try await Downloader.download(zipFileURL, httpClient: httpClient) else {
            throw ValidatorError.network
        }
        return try await validate(zipFilePath: localURL.path)
    }

    public func validate(zipFilePath: String) async throws -> ItemOperation {
        let temporaryDirectoryPath = (NSTemporaryDirectory() as NSString).appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: temporaryDirectoryPath, withIntermediateDirectories: true)
        } catch {
            throw ValidatorError.fileManager
        }
        let zipURL = URL(fileURLWithPath: zipFilePath)
        try Self.validateArchiveEntries(at: zipURL)
        do {
            try fm.unzipItem(at: zipURL, to: URL(fileURLWithPath: temporaryDirectoryPath))
        } catch {
            throw ValidatorError.unzipping
        }
        var basePath = temporaryDirectoryPath
        var contents = [String]()
        while true {
            do {
                contents = try fm.contentsOfDirectory(atPath: basePath)
            } catch {
                throw ValidatorError.fileManager
            }
            if contents.count == 1 {
                var isDir: ObjCBool = false
                // Real content might be one level inside the zip
                let potentialPath = (basePath as NSString).appendingPathComponent(contents[0])
                if fm.fileExists(atPath: potentialPath, isDirectory: &isDir), isDir.boolValue, contents[0] != "rich_description" {
                    basePath = potentialPath
                } else {
                    break
                }
            } else {
                break
            }
        }
        return try await validateDirectory(basePath)
    }

    private func validateDirectory(_ path: String) async throws -> ItemOperation {
        let category = try readString(directoryPath: path, filename: "category.txt")
        let idRequirement = try readString(directoryPath: path, filename: "id_requirement.txt") ?? readString(directoryPath: path, filename: "id.txt")
        if let category, (category.isEmpty || category == "remove") {
            // This is a remove operation, should only check id_requirement
            guard let idRequirement, idRequirement.count == UUID().uuidString.count else {
                throw ValidatorError.noIDOrIncorrectIDProvidedForRemoval
            }
            // TODO: we could check the ID is valid or not by fetch the add-on
            return .remove(item: RemoveItem(id: CKRecord.ID(recordName: idRequirement)))
        }
        let authors = try readStringList(directoryPath: path, filename: "authors.txt")
        let demoObjectName = try readString(directoryPath: path, filename: "demo_object_name.txt")
        let type = try readString(directoryPath: path, filename: "type.txt")
        let mainScriptName = try readString(directoryPath: path, filename: "main_script_name.txt")
        let preservedPaths = try readStringList(directoryPath: path, filename: "preserved_paths.txt")
        let title = try readString(directoryPath: path, filename: "title.txt")
        let description = try readString(directoryPath: path, filename: "description.txt")
        let originalPublishTime = try readDate(directoryPath: path, filename: "original_publish_time.txt")
        let originalURL = try parseOriginalURL(readString(directoryPath: path, filename: "original_url.txt"), fieldName: "original_url.txt")
        let rank = try readInt(directoryPath: path, filename: "rank.txt")
        let minVersion = try readInt64(directoryPath: path, filename: "min_version.txt")
        let maxVersion = try readInt64(directoryPath: path, filename: "max_version.txt")
        try Self.validateVersionRange(minVersion: minVersion, maxVersion: maxVersion)
        let potentialAddonPath = (path as NSString).appendingPathComponent("addon.zip")
        let fm = FileManager.default
        let addonURL = fm.fileExists(atPath: potentialAddonPath) ? URL(fileURLWithPath: potentialAddonPath) : nil

        let potentialCoverImagePath = (path as NSString).appendingPathComponent("cover_image.jpg")
        let coverImageURL = fm.fileExists(atPath: potentialCoverImagePath) ? URL(fileURLWithPath: potentialCoverImagePath) : nil
        if let coverImageURL {
            try await validateCoverImageSize(coverImageURL)
        }

        let modifyingExistingAddon: Bool
        if let idRequirement {
            if idRequirement.count == UUID().uuidString.count {
                modifyingExistingAddon = true
            } else {
                guard idRequirement.allSatisfy({ character in "0123456789ABCDEF".contains(where: { $0 == character }) }) else {
                    throw ValidatorError.incorrectIDRequirementFormat
                }
                guard idRequirement.count <= UUID().uuidString.split(separator: "-")[0].count else {
                    throw ValidatorError.incorrectIDRequirementFormat
                }
                modifyingExistingAddon = false
            }
        } else {
            modifyingExistingAddon = false
        }

        let removeMinVersion = try readString(directoryPath: path, filename: "remove_min_version.txt") == "remove"
        let removeMaxVersion = try readString(directoryPath: path, filename: "remove_max_version.txt") == "remove"
        let removePreservedPaths = try readString(directoryPath: path, filename: "remove_preserved_paths.txt") == "remove"
        try Self.validatePreservedPathsRemoval(
            paths: preservedPaths, remove: removePreservedPaths, updating: modifyingExistingAddon)
        try Self.validateVersionRemoval(
            minVersion: minVersion, maxVersion: maxVersion,
            removeMinVersion: removeMinVersion, removeMaxVersion: removeMaxVersion,
            updating: modifyingExistingAddon)

        let richDescriptionDirectory = (path as NSString).appendingPathComponent("rich_description")
        var isDirectory: ObjCBool = false
        let richDescription: RichDescription?
        let removeRichDescription = try readString(directoryPath: path, filename: "remove_rich_description.txt") == "remove"
        if fm.fileExists(atPath: richDescriptionDirectory, isDirectory: &isDirectory), isDirectory.boolValue {
            if removeRichDescription {
                throw ValidatorError.richDescriptionRemovalConflict
            }
            guard let baseContent = try readString(directoryPath: richDescriptionDirectory, filename: "base.txt") else {
                throw ValidatorError.missingFields(fieldName: "rich_description/base.txt")
            }
            let noteType = try readString(directoryPath: richDescriptionDirectory, filename: "note_type.txt")
            let notes = try readStringList(directoryPath: richDescriptionDirectory, filename: "notes.txt")
            let richCoverImagePath = (richDescriptionDirectory as NSString).appendingPathComponent("cover_image.jpg")
            let richCoverText = try readString(directoryPath: richDescriptionDirectory, filename: "cover_image.txt")
            guard fm.fileExists(atPath: richCoverImagePath) else {
                throw ValidatorError.missingFields(fieldName: "rich_description/cover_image.jpg")
            }
            let youtubeIDs = try readStringList(directoryPath: richDescriptionDirectory, filename: "youtube_ids.txt")
            var images = [Image]()
            while true {
                let imagePath = (richDescriptionDirectory as NSString).appendingPathComponent("detail_image_\(images.count).jpg")
                if !fm.fileExists(atPath: imagePath) {
                    break
                }
                let caption = try readString(directoryPath: richDescriptionDirectory, filename: "detail_image_\(images.count).txt")
                images.append(Image(imageURL: URL(fileURLWithPath: imagePath), caption: caption))
            }
            let additionalLeadingHTML = try readString(directoryPath: richDescriptionDirectory, filename: "additional_leading.html")
            let additionalTrailingHTML = try readString(directoryPath: richDescriptionDirectory, filename: "additional_trailing.html")

            richDescription = RichDescription(base: baseContent, notes: notes, noteType: noteType, coverImage: Image(imageURL: URL(fileURLWithPath: richCoverImagePath), caption: richCoverText), detailImages: images.isEmpty ? nil : images, youtubeIDs: youtubeIDs, additionalLeadingHTML: additionalLeadingHTML, additionalTrailingHTML: additionalTrailingHTML)
        } else {
            richDescription = nil
        }

        let dependencies = try readStringList(directoryPath: path, filename: "dependencies.txt")
        if let dependencies {
            try await validateDependencies(dependencies)
        }

        if !modifyingExistingAddon {
            guard !removeRichDescription else {
                throw ValidatorError.richDescriptionRemovalOnCreate
            }
            guard let title else {
                throw ValidatorError.missingFields(fieldName: "title.txt")
            }
            guard let description else {
                throw ValidatorError.missingFields(fieldName: "description.txt")
            }
            guard let category else {
                throw ValidatorError.missingFields(fieldName: "category.txt")
            }
            guard let authors else {
                throw ValidatorError.missingFields(fieldName: "authors.txt")
            }
            guard let coverImageURL else {
                throw ValidatorError.missingFields(fieldName: "cover_image.jpg")
            }
            guard let addonURL else {
                throw ValidatorError.missingFields(fieldName: "addon.zip")
            }
            guard let type, ["addon", "script", "hook"].contains(type) else {
                throw ValidatorError.badType(type: type ?? "none")
            }
            let (relatedObjectPaths, filteredObjectPaths) = try await validateAddonContents(
                location: .local(url: addonURL, targetId: nil), type: type, mainScriptName: mainScriptName,
                preservedPaths: preservedPaths)
            if let demoObjectName, !relatedObjectPaths.contains(where: { demoObjectName == $0 || $0.hasPrefix("\(demoObjectName)/") }) {
                throw ValidatorError.badDemoObject(supportedPaths: relatedObjectPaths)
            }
            return .create(
                item: CreateItem(
                    title: title,
                    category: CKRecord.Reference(recordID: CKRecord.ID(recordName: category), action: .none),
                    idRequirement: idRequirement,
                    authors: authors,
                    description: description,
                    originalPublishTime: originalPublishTime,
                    originalURL: originalURL,
                    demoObjectName: demoObjectName,
                    coverImage: coverImageURL,
                    addon: addonURL,
                    richDescription: richDescription,
                    type: type,
                    mainScriptName: mainScriptName,
                    preservedPaths: preservedPaths,
                    relatedObjectPaths: filteredObjectPaths,
                    dependencies: dependencies?.map { CKRecord.Reference(recordID: CKRecord.ID(recordName: $0), action: .none) },
                    rank: rank,
                    minVersion: minVersion,
                    maxVersion: maxVersion
                )
            )
        }

        let removeDependencies = try readString(directoryPath: path, filename: "remove_dependencies.txt") == "remove"
        guard let idRequirement else {
            throw ValidatorError.missingFields(fieldName: "id_requirement.txt")
        }
        let categoryReference: CKRecord.Reference?
        if let category, !category.isEmpty {
            categoryReference = CKRecord.Reference(recordID: CKRecord.ID(recordName: category), action: .none)
        } else {
            categoryReference = nil
        }

        guard type == nil || type == "none" else {
            throw ValidatorError.changeTypeOfExisting
        }

        let relatedObjectPaths: [String]
        let filteredObjectPaths: [String]?
        if let addonURL {
            (relatedObjectPaths, filteredObjectPaths) = try await validateAddonContents(
                location: .local(url: addonURL, targetId: idRequirement), mainScriptName: mainScriptName,
                preservedPaths: preservedPaths, removePreservedPaths: removePreservedPaths)
        } else {
            (relatedObjectPaths, filteredObjectPaths) = try await validateAddonContents(
                location: .remote(id: idRequirement), mainScriptName: mainScriptName,
                preservedPaths: preservedPaths, removePreservedPaths: removePreservedPaths)
        }
        if let demoObjectName, !relatedObjectPaths.contains(where: { demoObjectName == $0 || $0.hasPrefix("\(demoObjectName)/") }) {
            throw ValidatorError.badDemoObject(supportedPaths: relatedObjectPaths)
        }
        return .update(
            item: UpdateItem(
                title: title,
                category: categoryReference,
                id: CKRecord.ID(recordName: idRequirement),
                authors: authors,
                description: description,
                originalPublishTime: originalPublishTime,
                originalURL: originalURL,
                demoObjectName: demoObjectName,
                coverImage: coverImageURL,
                addon: addonURL,
                richDescription: richDescription,
                mainScriptName: mainScriptName,
                preservedPaths: preservedPaths,
                removePreservedPaths: removePreservedPaths,
                removeRichDescription: removeRichDescription,
                relatedObjectPaths: filteredObjectPaths,
                dependencies: dependencies?.map { CKRecord.Reference(recordID: CKRecord.ID(recordName: $0), action: .none) },
                removeDependencies: removeDependencies,
                rank: rank,
                minVersion: minVersion,
                maxVersion: maxVersion,
                removeMinVersion: removeMinVersion,
                removeMaxVersion: removeMaxVersion
            )
        )
    }

    private enum AddonLocation {
        case local(url: URL, targetId: String?)
        case remote(id: String)
    }

    private func validateDependencies(_ dependencies: [String]) async throws {
        let db = CKContainer.default().publicCloudDatabase
        let recordIds = dependencies.map({ CKRecord.ID(recordName: $0) })
        var recordResults: [CKRecord.ID : Result<CKRecord, Error>]
        do {
            recordResults = try await db.records(for: recordIds, desiredKeys: [])
        } catch {
            throw ValidatorError.cloudKit(error: error)
        }
        for (_, result) in recordResults {
            switch result {
            case let .success(record):
                guard record.recordType == "ResourceItem" else {
                    throw ValidatorError.badRecordType(type: record.recordType)
                }
            case let .failure(error):
                throw ValidatorError.cloudKit(error: error)
            }
        }
    }

    private static func validateArchiveEntries(at url: URL) throws {
        let archive: Archive
        do {
            archive = try Archive(url: url, accessMode: .read)
        } catch {
            throw ValidatorError.unzipping
        }
        for entry in archive where entry.type == .symlink {
            throw ValidatorError.symbolicLink(path: entry.path)
        }
    }

    static func validateHookScript(mainScriptName: String?, directory: URL) throws {
        guard let mainScriptName,
              !mainScriptName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !(mainScriptName as NSString).isAbsolutePath else {
            throw ValidatorError.invalidMainScriptName(name: mainScriptName)
        }
        let components = mainScriptName.components(separatedBy: "/")
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw ValidatorError.invalidMainScriptName(name: mainScriptName)
        }
        let root = directory.resolvingSymlinksInPath().standardizedFileURL
        let fm = FileManager.default
        var script = root
        for component in components {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: script.path, isDirectory: &isDirectory), isDirectory.boolValue,
                  try fm.contentsOfDirectory(atPath: script.path).contains(component) else {
                throw ValidatorError.invalidMainScriptName(name: mainScriptName)
            }
            script = script.appendingPathComponent(component).resolvingSymlinksInPath().standardizedFileURL
            guard script == root || script.path.hasPrefix(root.path + "/") else {
                throw ValidatorError.invalidMainScriptName(name: mainScriptName)
            }
        }
        guard script.path.hasPrefix(root.path + "/"),
              fm.fileExists(atPath: script.path),
              try script.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw ValidatorError.invalidMainScriptName(name: mainScriptName)
        }
    }

    private func validateAddonContents(
        location: AddonLocation, type: String? = nil, mainScriptName: String? = nil,
        preservedPaths: [String]? = nil, removePreservedPaths: Bool = false
    ) async throws -> (relatedObjectPaths: [String], filteredObjectPaths: [String]?) {
        let addonURL: URL
        var effectiveType = type
        var effectiveMainScriptName = mainScriptName
        var effectivePreservedPaths = removePreservedPaths ? nil : preservedPaths

        var existingRelatedObjectPaths: [String]?
        switch location {
        case let .local(url, targetId):
            if let targetId {
                let db = CKContainer.default().publicCloudDatabase
                let recordId = CKRecord.ID(recordName: targetId)
                let recordResult: Result<CKRecord, Error>?
                do {
                    recordResult = try await db.records(
                        for: [recordId], desiredKeys: ["relatedObjectPaths", "type", "mainScriptName", "preservedPaths"])[recordId]
                } catch {
                    throw ValidatorError.cloudKit(error: error)
                }
                guard let recordResult else {
                    throw ValidatorError.emptyResult
                }
                switch recordResult {
                case let .success(record):
                    existingRelatedObjectPaths = record["relatedObjectPaths"] as? [String] ?? []
                    effectiveType = record["type"] as? String
                    effectiveMainScriptName = mainScriptName ?? record["mainScriptName"] as? String
                    effectivePreservedPaths = try Self.resolvePreservedPaths(
                        preservedPaths, remove: removePreservedPaths, existingRecord: record)
                case let .failure(error):
                    throw ValidatorError.cloudKit(error: error)
                }
            }

            if url.isFileURL {
                addonURL = url
            } else {
                guard let downloadedURL = try await Downloader.download(url, httpClient: httpClient) else {
                    throw ValidatorError.network
                }
                addonURL = downloadedURL
            }
        case let .remote(id):
            let db = CKContainer.default().publicCloudDatabase
            let recordId = CKRecord.ID(recordName: id)
            let recordResult: Result<CKRecord, Error>?
            do {
                recordResult = try await db.records(
                    for: [recordId], desiredKeys: ["item", "relatedObjectPaths", "type", "mainScriptName", "preservedPaths"])[recordId]
            } catch {
                throw ValidatorError.cloudKit(error: error)
            }
            guard let recordResult else {
                throw ValidatorError.emptyResult
            }
            switch recordResult {
            case let .success(record):
                effectiveType = record["type"] as? String
                effectiveMainScriptName = mainScriptName ?? record["mainScriptName"] as? String
                effectivePreservedPaths = try Self.resolvePreservedPaths(
                    preservedPaths, remove: removePreservedPaths, existingRecord: record)
                if effectiveType != "hook", effectivePreservedPaths == nil,
                   let relatedObjectPaths = record["relatedObjectPaths"] as? [String] {
                    return (relatedObjectPaths, nil)
                }
                existingRelatedObjectPaths = record["relatedObjectPaths"] as? [String]

                guard let addon = record["item"] as? CKAsset else {
                    throw ValidatorError.incorrectRecordFieldType
                }
                guard let url = try await Downloader.download(addon.fileURL, httpClient: httpClient) else {
                    throw ValidatorError.network
                }
                addonURL = url
            case let .failure(error):
                throw ValidatorError.cloudKit(error: error)
            }
        }

        if (effectivePreservedPaths != nil || removePreservedPaths),
           effectiveType != "script" && effectiveType != "hook" {
            throw ValidatorError.preservedPathsUnsupportedType
        }

        let fm = FileManager.default
        let temporaryDirectoryPath = (NSTemporaryDirectory() as NSString).appendingPathComponent(UUID().uuidString)
        try Self.validateArchiveEntries(at: addonURL)
        do {
            try fm.unzipItem(at: addonURL, to: URL(fileURLWithPath: temporaryDirectoryPath))
        } catch {
            throw ValidatorError.unzipping
        }
        defer {
            do {
                try fm.removeItem(atPath: temporaryDirectoryPath)
            } catch {
                NSLog("Unable to remove temporary add-on directory %@: %@", temporaryDirectoryPath, String(describing: error))
            }
        }

        if effectiveType == "hook" {
            try Self.validateHookScript(
                mainScriptName: effectiveMainScriptName, directory: URL(fileURLWithPath: temporaryDirectoryPath))
        }
        try Self.validatePreservedPaths(
            effectivePreservedPaths, directory: URL(fileURLWithPath: temporaryDirectoryPath))

        let targetExtensions: Set<String> = ["dsc", "stc", "ssc"]
        let textureImageExtensions: Set<String> = ["jpg", "jpeg", "png"]
        guard let enumerator = fm.enumerator(atPath: temporaryDirectoryPath) else {
            throw ValidatorError.fileManager
        }
        var catalogFiles = [String]()
        while let relativePath = enumerator.nextObject() as? String {
            let ext = (relativePath as NSString).pathExtension.lowercased()
            if targetExtensions.contains(ext) {
                catalogFiles.append((temporaryDirectoryPath as NSString).appendingPathComponent(relativePath))
            }

            let pathComponents = relativePath.components(separatedBy: "/")
            let directoryComponents = pathComponents.dropLast()
            let fileName = pathComponents.last ?? ""
            let isUnderTextures = directoryComponents.contains("textures")
            let isUnderModels = directoryComponents.contains("models")
            let isUnderData = directoryComponents.contains("data")
            let isCatalogFile = targetExtensions.contains(ext)

            // Validate ASCII filenames for catalog files and files under models/textures/data
            if (isCatalogFile || isUnderTextures || isUnderModels || isUnderData) && !fileName.isEmpty {
                if !fileName.allSatisfy({ $0.isASCII }) {
                    throw ValidatorError.nonASCIIFileName(path: relativePath)
                }
            }

            // Validate texture image dimensions are power of two
            if isUnderTextures && textureImageExtensions.contains(ext) {
                let fullPath = (temporaryDirectoryPath as NSString).appendingPathComponent(relativePath)
                let url = URL(fileURLWithPath: fullPath)
                guard let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as NSDictionary?,
                      let width = properties[kCGImagePropertyPixelWidth] as? Int,
                      let height = properties[kCGImagePropertyPixelHeight] as? Int else {
                    throw ValidatorError.invalidTexture(path: relativePath)
                }
                if !width.isPowerOfTwo || !height.isPowerOfTwo {
                    throw ValidatorError.nonPowerOfTwoTexture(path: relativePath, width: width, height: height)
                }
            }
        }

        var objectPaths = [String]()
        for catalogFile in catalogFiles {
            guard let data = fm.contents(atPath: catalogFile),
                  let content = String(data: data, encoding: .utf8) else {
                continue
            }
            objectPaths.append(contentsOf: CatalogObjectPathExtractor.extractObjectPaths(from: content).objectPaths)
        }
        let relatedObjectPaths = Array(Set(objectPaths)).sorted()
        var filteredObjectPaths = relatedObjectPaths.count < 50 ? relatedObjectPaths : nil
        if let existingRelatedObjectPaths {
            let objectPathsToCompare = filteredObjectPaths ?? []
            if objectPathsToCompare != existingRelatedObjectPaths {
                filteredObjectPaths = objectPathsToCompare
            }
        }
        return (relatedObjectPaths, filteredObjectPaths)
    }

    public func validate(record: CKRecord) async throws -> ItemOperation {
        let remove = record["remove"] as? Bool
        let idRequirement = record["id_requirement"] as? String
        if let remove, remove {
            // This is a remove operation, should only check id_requirement
            print("Parsing remove item...")
            guard let idRequirement, idRequirement.count == UUID().uuidString.count else {
                throw ValidatorError.noIDOrIncorrectIDProvidedForRemoval
            }
            // TODO: we could check the ID is valid or not by fetch the add-on
            return .remove(item: RemoveItem(id: CKRecord.ID(recordName: idRequirement)))
        }
        let modifyingExistingAddon: Bool
        if let idRequirement {
            if idRequirement.count == UUID().uuidString.count {
                modifyingExistingAddon = true
            } else {
                guard idRequirement.allSatisfy({ character in "0123456789ABCDEF".contains(where: { $0 == character }) }) else {
                    throw ValidatorError.incorrectIDRequirementFormat
                }
                guard idRequirement.count <= UUID().uuidString.split(separator: "-")[0].count else {
                    throw ValidatorError.incorrectIDRequirementFormat
                }
                modifyingExistingAddon = false
            }
        } else {
            modifyingExistingAddon = false
        }

        for key in record.allKeys().sorted() {
            if let text = record[key] as? String {
                try Self.validateResourceLinks(in: text, fieldName: key)
            } else if let texts = record[key] as? [String] {
                for text in texts {
                    try Self.validateResourceLinks(in: text, fieldName: key)
                }
            }
        }

        let removeRichDescription = record["remove_rich_description"] as? Bool ?? false
        let richDescription: RichDescription?
        if let baseContent = record["rich_description_base"] as? String {
            if removeRichDescription {
                throw ValidatorError.richDescriptionRemovalConflict
            }

            // Parse rich description...
            print("Parsing rich description...")

            guard let coverImageURL = (record["rich_description_cover_image"] as? CKAsset)?.fileURL else {
                throw ValidatorError.missingFields(fieldName: "rich_description_cover_image")
            }
            let notes = record["rich_description_notes"] as? [String]
            let noteType = record["rich_description_note_type"] as? String
            let coverImageCaption = record["rich_description_cover_image_caption"] as? String
            let youtubeIDs = record["rich_description_youtube_ids"] as? [String]
            let additionalLeadingHTML = record["rich_description_additional_leading"] as? String
            let additionalTrailingHTML = record["rich_description_additional_trailing"] as? String
            let detailCoverImageCaptions = record["rich_description_detail_image_captions"] as? [String]
            let detailCoverImages = record["rich_description_detail_images"] as? [CKAsset]

            var detailImages: [Image] = []
            if let detailCoverImages {
                for (index, detailCoverImage) in detailCoverImages.enumerated() {
                    if let detailCoverImageCaptions, detailCoverImageCaptions.count > index {
                        detailImages.append(Image(imageURL: detailCoverImage.fileURL, caption: detailCoverImageCaptions[index]))
                    } else {
                        detailImages.append(Image(imageURL: detailCoverImage.fileURL, caption: nil))
                    }
                }
            }

            richDescription = RichDescription(base: baseContent, notes: notes, noteType: noteType, coverImage: Image(imageURL: coverImageURL, caption: coverImageCaption), detailImages: detailImages.isEmpty ? nil : detailImages, youtubeIDs: youtubeIDs, additionalLeadingHTML: additionalLeadingHTML, additionalTrailingHTML: additionalTrailingHTML)
        } else {
            richDescription = nil
        }

        // Parse main contents...
        print("Parsing main contents...")
        let title = record["title"] as? String
        let description = record["description"] as? String
        let originalPublishTime = record["original_publish_time"] as? Date
        let originalURLText = record["original_url"] as? String
        guard record["original_publish_time"] == nil || originalPublishTime != nil,
              record["original_url"] == nil || originalURLText != nil else {
            throw ValidatorError.incorrectRecordFieldType
        }
        let originalURL = try parseOriginalURL(originalURLText, fieldName: "original_url")
        let category = record["category"] as? CKRecord.Reference
        let authors = record["authors"] as? [String]
        let addonURL = (record["addon"] as? CKAsset)?.fileURL
        let demoObjectName = record["demo_object_name"] as? String
        let type = record["type"] as? String
        let mainScriptName = record["main_script_name"] as? String
        let preservedPaths = try Self.readStringList(record: record, fieldName: "preserved_paths")
        let removePreservedPaths = try readBool(record: record, fieldName: "remove_preserved_paths")
        try Self.validatePreservedPathsRemoval(
            paths: preservedPaths, remove: removePreservedPaths, updating: modifyingExistingAddon)
        let coverImageURL = (record["cover_image"] as? CKAsset)?.fileURL
        if let coverImageURL {
            try await validateCoverImageSize(coverImageURL)
        }
        let rank = record["rank"] as? Int
        let minVersion = try readInt64(record: record, fieldName: "min_version")
        let maxVersion = try readInt64(record: record, fieldName: "max_version")
        try Self.validateVersionRange(minVersion: minVersion, maxVersion: maxVersion)
        let removeMinVersion = try readBool(record: record, fieldName: "remove_min_version")
        let removeMaxVersion = try readBool(record: record, fieldName: "remove_max_version")
        try Self.validateVersionRemoval(
            minVersion: minVersion, maxVersion: maxVersion,
            removeMinVersion: removeMinVersion, removeMaxVersion: removeMaxVersion,
            updating: modifyingExistingAddon)

        let dependencies = record["dependencies"] as? [String]
        if let dependencies {
            try await validateDependencies(dependencies)
        }

        if !modifyingExistingAddon {
            guard !removeRichDescription else {
                throw ValidatorError.richDescriptionRemovalOnCreate
            }
            guard let title else {
                throw ValidatorError.missingFields(fieldName: "title")
            }
            guard let description else {
                throw ValidatorError.missingFields(fieldName: "description")
            }
            guard let category else {
                throw ValidatorError.missingFields(fieldName: "category")
            }
            guard let authors else {
                throw ValidatorError.missingFields(fieldName: "authors")
            }
            guard let coverImageURL else {
                throw ValidatorError.missingFields(fieldName: "cover_image")
            }
            guard let addonURL else {
                throw ValidatorError.missingFields(fieldName: "addon")
            }
            guard let type, ["addon", "script", "hook"].contains(type) else {
                throw ValidatorError.badType(type: type ?? "none")
            }
            let (relatedObjectPaths, filteredObjectPaths) = try await validateAddonContents(
                location: .local(url: addonURL, targetId: nil), type: type, mainScriptName: mainScriptName,
                preservedPaths: preservedPaths)
            if let demoObjectName, !relatedObjectPaths.contains(where: { demoObjectName == $0 || $0.hasPrefix("\(demoObjectName)/") }) {
                throw ValidatorError.badDemoObject(supportedPaths: relatedObjectPaths)
            }
            return .create(
                item: CreateItem(
                    title: title,
                    category: category,
                    idRequirement: idRequirement,
                    authors: authors,
                    description: description,
                    originalPublishTime: originalPublishTime,
                    originalURL: originalURL,
                    demoObjectName: demoObjectName,
                    coverImage: coverImageURL,
                    addon: addonURL,
                    richDescription: richDescription,
                    type: type,
                    mainScriptName: mainScriptName,
                    preservedPaths: preservedPaths,
                    relatedObjectPaths: filteredObjectPaths,
                    dependencies:  dependencies?.map { CKRecord.Reference(recordID: CKRecord.ID(recordName: $0), action: .none) },
                    rank: rank,
                    minVersion: minVersion,
                    maxVersion: maxVersion
                )
            )
        }
        guard let idRequirement else {
            throw ValidatorError.missingFields(fieldName: "id_requirement")
        }

        guard type == nil || type == "none" else {
            throw ValidatorError.changeTypeOfExisting
        }

        let relatedObjectPaths: [String]
        let filteredObjectPaths: [String]?
        if let addonURL {
            (relatedObjectPaths, filteredObjectPaths) = try await validateAddonContents(
                location: .local(url: addonURL, targetId: idRequirement), mainScriptName: mainScriptName,
                preservedPaths: preservedPaths, removePreservedPaths: removePreservedPaths)
        } else {
            (relatedObjectPaths, filteredObjectPaths) = try await validateAddonContents(
                location: .remote(id: idRequirement), mainScriptName: mainScriptName,
                preservedPaths: preservedPaths, removePreservedPaths: removePreservedPaths)
        }

        if let demoObjectName, !relatedObjectPaths.contains(where: { demoObjectName == $0 || $0.hasPrefix("\(demoObjectName)/") }) {
            throw ValidatorError.badDemoObject(supportedPaths: relatedObjectPaths)
        }

        let removeDependencies = record["remove_dependencies"] as? Bool ?? false
        return .update(
            item: UpdateItem(
                title: title,
                category: category,
                id: CKRecord.ID(recordName: idRequirement),
                authors: authors,
                description: description,
                originalPublishTime: originalPublishTime,
                originalURL: originalURL,
                demoObjectName: demoObjectName,
                coverImage: coverImageURL,
                addon: addonURL,
                richDescription: richDescription,
                mainScriptName: mainScriptName,
                preservedPaths: preservedPaths,
                removePreservedPaths: removePreservedPaths,
                removeRichDescription: removeRichDescription,
                relatedObjectPaths: filteredObjectPaths,
                dependencies: dependencies?.map { CKRecord.Reference(recordID: CKRecord.ID(recordName: $0), action: .none) },
                removeDependencies: removeDependencies,
                rank: rank,
                minVersion: minVersion,
                maxVersion: maxVersion,
                removeMinVersion: removeMinVersion,
                removeMaxVersion: removeMaxVersion
            )
        )
    }
}

extension Validator {
    static func resolvePreservedPaths(
        _ paths: [String]?, remove: Bool, existingRecord: CKRecord
    ) throws -> [String]? {
        let effectivePaths: [String]?
        if remove {
            effectivePaths = nil
        } else {
            effectivePaths = try paths ?? readStringList(record: existingRecord, fieldName: "preservedPaths")
        }
        if effectivePaths != nil || remove {
            guard let type = existingRecord["type"] as? String, ["script", "hook"].contains(type) else {
                throw ValidatorError.preservedPathsUnsupportedType
            }
        }
        return effectivePaths
    }

    static func validatePreservedPathsRemoval(paths: [String]?, remove: Bool, updating: Bool) throws {
        guard remove else { return }
        guard updating else {
            throw ValidatorError.preservedPathsRemovalOnCreate
        }
        guard paths == nil else {
            throw ValidatorError.preservedPathsRemovalConflict
        }
    }

    static func validatePreservedPaths(_ paths: [String]?, directory: URL) throws {
        guard let paths else { return }
        guard !paths.isEmpty else {
            throw ValidatorError.invalidText(fieldName: "preserved_paths")
        }
        let fm = FileManager.default
        for path in paths {
            let components = path.components(separatedBy: "/")
            guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !(path as NSString).isAbsolutePath,
                  !path.contains("\\"),
                  !path.contains(":"),
                  path.rangeOfCharacter(from: .controlCharacters) == nil,
                  components.allSatisfy({
                      !$0.isEmpty && !$0.hasSuffix(".") && !$0.hasSuffix(" ")
                  }) else {
                throw ValidatorError.invalidPreservedPath(path: path)
            }
            var parent = directory
            for (index, component) in components.enumerated() {
                // Match case-insensitively so packaged paths cannot collide on Windows or macOS.
                let matches = try fm.contentsOfDirectory(atPath: parent.path).filter {
                    $0.caseInsensitiveCompare(component) == .orderedSame
                }
                guard !matches.isEmpty else { break }
                guard index < components.count - 1 else {
                    throw ValidatorError.invalidPreservedPath(path: path)
                }
                // Ambiguous case variants cannot name a portable parent directory.
                guard matches.count == 1, let match = matches.first else {
                    throw ValidatorError.invalidPreservedPath(path: path)
                }
                parent.appendPathComponent(match)
                let values = try parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values.isDirectory == true, values.isSymbolicLink != true else {
                    throw ValidatorError.invalidPreservedPath(path: path)
                }
            }
        }
    }

    static func validateVersionRemoval(
        minVersion: Int64?, maxVersion: Int64?, removeMinVersion: Bool, removeMaxVersion: Bool,
        updating: Bool
    ) throws {
        for (field, value, remove) in [
            ("min_version", minVersion, removeMinVersion),
            ("max_version", maxVersion, removeMaxVersion),
        ] where remove {
            guard updating else {
                throw ValidatorError.versionRemovalOnCreate(fieldName: field)
            }
            guard value == nil else {
                throw ValidatorError.versionRemovalConflict(fieldName: field)
            }
        }
    }

    static func validateVersionRange(minVersion: Int64?, maxVersion: Int64?) throws {
        if let minVersion, let maxVersion, maxVersion < minVersion {
            throw ValidatorError.invalidVersionRange(minVersion: minVersion, maxVersion: maxVersion)
        }
    }

    private func readString(directoryPath: String, filename: String) throws -> String? {
        let file = (directoryPath as NSString).appendingPathComponent(filename)
        if !FileManager.default.fileExists(atPath: file) {
            return nil
        }

        let contents: Data
        do {
            contents = try Data(contentsOf: URL(fileURLWithPath: file))
        } catch {
            throw ValidatorError.invalidText(fieldName: filename)
        }

        guard let string = String(data: contents, encoding: .utf8) else {
            throw ValidatorError.invalidText(fieldName: filename)
        }
        try Self.validateResourceLinks(in: string, fieldName: filename)
        return string.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func readStringList(directoryPath: String, filename: String) throws -> [String]? {
        guard let string = try readString(directoryPath: directoryPath, filename: filename) else {
            return nil
        }
        return string.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n").map({ String($0) }).filter { !$0.isEmpty }
    }

    private static func readStringList(record: CKRecord, fieldName: String) throws -> [String]? {
        guard let value = record[fieldName] else {
            return nil
        }
        guard let strings = value as? [String] else {
            throw ValidatorError.incorrectRecordFieldType
        }
        return strings
    }

    private func readDate(directoryPath: String, filename: String) throws -> Date? {
        guard let string = try readString(directoryPath: directoryPath, filename: filename) else {
            return nil
        }
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.calendar = Calendar(identifier: .gregorian)
        dateFormatter.dateFormat = "yyyy/MM/dd HH:mm:ss"
        dateFormatter.timeZone = TimeZone(identifier: "GMT")
        dateFormatter.isLenient = false
        guard let date = dateFormatter.date(from: string),
              dateFormatter.string(from: date) == string else {
            throw ValidatorError.invalidDate(text: string, fieldName: filename)
        }
        return date
    }

    private func parseOriginalURL(_ text: String?, fieldName: String) throws -> URL? {
        guard let text else {
            return nil
        }
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else {
            throw ValidatorError.invalidURL(text: text, fieldName: fieldName)
        }
        return url
    }

    private func readInt(directoryPath: String, filename: String) throws -> Int? {
        guard let string = try readString(directoryPath: directoryPath, filename: filename) else {
            return nil
        }
        guard let int = Int(string) else {
            throw ValidatorError.invalidInt(text: string, fieldName: filename)
        }
        return int
    }

    private func readInt64(directoryPath: String, filename: String) throws -> Int64? {
        guard let string = try readString(directoryPath: directoryPath, filename: filename) else {
            return nil
        }
        guard let value = Int64(string) else {
            throw ValidatorError.invalidInt(text: string, fieldName: filename)
        }
        return value
    }

    private func readInt64(record: CKRecord, fieldName: String) throws -> Int64? {
        guard let value = record[fieldName] else {
            return nil
        }
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              ["c", "C", "s", "S", "i", "I", "l", "L", "q", "Q"].contains(String(cString: number.objCType)),
              let integer = Int64(number.stringValue) else {
            throw ValidatorError.incorrectRecordFieldType
        }
        return integer
    }

    private func readBool(record: CKRecord, fieldName: String) throws -> Bool {
        guard let value = record[fieldName] else {
            return false
        }
        guard let flag = value as? Bool else {
            throw ValidatorError.incorrectRecordFieldType
        }
        return flag
    }
}

private extension Int {
    var isPowerOfTwo: Bool {
        self > 0 && (self & (self - 1)) == 0
    }
}
