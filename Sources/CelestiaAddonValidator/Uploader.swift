import AppKit
import AsyncRequest
import Foundation
import OpenCloudKit

public enum UploaderError {
    case unknown
    case cloudKit
    case emptyResult
    case download
    case unsupportedImage
    case resizeImage
    case saveResizedImage
}

extension UploaderError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unknown:
            return "Unknown error"
        case .cloudKit:
            return "CloudKit error"
        case .emptyResult:
            return "Empty result returned"
        case .download:
            return "Error in downloading asset"
        case .unsupportedImage:
            return "Unsupported image file"
        case .resizeImage:
            return "Failed to resize an image"
        case .saveResizedImage:
            return "Failed to save a resized image"
        }
    }
}

public final class Uploader {
    private let httpClient: any RequestClient

    public init(httpClient: any RequestClient) {
        self.httpClient = httpClient
    }

    @discardableResult private func submitRecord(_ record: CKRecord, savePolicy: CKModifyRecordsOperation.RecordSavePolicy, to database: CKDatabase) async throws -> CKRecord {
        let modifyResults = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: savePolicy).saveResults
        guard let modifyResult = modifyResults[record.recordID] else {
            throw UploaderError.emptyResult
        }
        switch modifyResult {
        case .success(let record):
            return record
        case .failure(let error):
            throw error
        }
    }

    private func getRecord(_ recordID: CKRecord.ID, from database: CKDatabase) async throws -> CKRecord {
        let recordFetchResult = try await database.records(for: [recordID])[recordID]
        guard let recordFetchResult else {
            throw UploaderError.emptyResult
        }
        switch recordFetchResult {
        case .success(let record):
            return record
        case .failure(let error):
            throw error
        }
    }

    private func removeItem(_ item: RemoveItem, from database: CKDatabase) async throws {
        print("Attempt to remove an item")
        print("Fetching original item: \(item.id.recordName)")
        let record = try await getRecord(item.id, from: database)
        // Only modify authors and category fields
        record["authors"] = nil
        record["category"] = nil
        print("Uploading modified item: \(item.id.recordName)")
        try await submitRecord(record, savePolicy: .changedKeys, to: database)
    }

    private func createItem(_ item: CreateItem, in database: CKDatabase) async throws {
        print("Attempt to create an item")
        let id: String
        if let idRequirement = item.idRequirement {
            let expectedID = UUID().uuidString
            id = expectedID.replacingCharacters(in: expectedID.startIndex..<(expectedID.index(expectedID.startIndex, offsetBy: idRequirement.count)), with: idRequirement)
        } else {
            id = UUID().uuidString
        }
        let record = CKRecord(recordType: "ResourceItem", recordID: CKRecord.ID(recordName: id))
        print("Downloading cover image")
        guard let localCoverImageURL = try await Downloader.download(item.coverImage, httpClient: httpClient) else {
            throw UploaderError.download
        }
        guard let coverImage = NSImage(contentsOf: localCoverImageURL) else {
            throw UploaderError.unsupportedImage
        }
        guard let resizedImage = coverImage.resized(to: NSSize(width: 600, height: 200)) else {
            throw UploaderError.resizeImage
        }
        let localThumbnailURL = URL(fileURLWithPath: (NSTemporaryDirectory() as NSString).appendingPathComponent(UUID().uuidString))
        guard resizedImage.save(to: localThumbnailURL) else {
            throw UploaderError.saveResizedImage
        }
        print("Downloading addon")
        guard let localAddonURL = try await Downloader.download(item.addon, httpClient: httpClient) else {
            throw UploaderError.download
        }

        let richDescriptionID: CKRecord.ID?
        if let richDescription = item.richDescription {
            richDescriptionID = try await uploadRichDescription(richDescription, to: database)
        } else {
            richDescriptionID = nil
        }

        record["name"] = item.title
        record["description"] = item.description
        record["authors"] = item.authors
        record["category"] = item.category
        record["publishTime"] = Date()
        record["originalPublishTime"] = item.originalPublishTime
        record["originalURL"] = item.originalURL?.absoluteString
        record["objectName"] = item.demoObjectName
        record["type"] = item.type
        record["mainScriptName"] = item.mainScriptName
        Self.applyPreservedPaths(item.preservedPaths, to: record)
        record["relatedObjectPaths"] = item.relatedObjectPaths
        record["image"] = CKAsset(fileURL: localCoverImageURL)
        record["thumbnail"] = CKAsset(fileURL: localThumbnailURL)
        record["item"] = CKAsset(fileURL: localAddonURL)
        record["dependencies"] = item.dependencies?.isEmpty == false ? item.dependencies : nil
        record["rank"] = item.rank
        Self.applyVersionBounds(minVersion: item.minVersion, maxVersion: item.maxVersion, to: record)
        if let richDescriptionID {
            record["localizedHTMLReferences"] = "{ \"en\": \"\(richDescriptionID.recordName)\" }"
        } else {
            record["localizedHTMLReferences"] = nil
        }
        let createdRecord = try await submitRecord(record, savePolicy: .allKeys, to: database)
        print("Created record: \(createdRecord.recordID.recordName)")
    }

    private func updateItem(_ item: UpdateItem, in database: CKDatabase) async throws {
        print("Attempt to update an item")
        print("Fetching original item: \(item.id.recordName)")
        let record = try await getRecord(item.id, from: database)
        let urls: (localCoverImageURL: URL, localThumbnailImageURL: URL)?
        if let coverImage = item.coverImage {
            print("Downloading cover image")
            guard let localCoverImageURL = try await Downloader.download(coverImage, httpClient: httpClient) else {
                throw UploaderError.download
            }
            guard let coverImage = NSImage(contentsOf: localCoverImageURL) else {
                throw UploaderError.unsupportedImage
            }
            guard let resizedImage = coverImage.resized(to: NSSize(width: 600, height: 200)) else {
                throw UploaderError.resizeImage
            }
            let localThumbnailURL = URL(fileURLWithPath: (NSTemporaryDirectory() as NSString).appendingPathComponent(UUID().uuidString))
            guard resizedImage.save(to: localThumbnailURL) else {
                throw UploaderError.saveResizedImage
            }
            urls = (localCoverImageURL, localThumbnailURL)
        } else {
            urls = nil
        }

        let localAddonURL: URL?
        if let addon = item.addon {
            print("Downloading addon")
            guard let url = try await Downloader.download(addon, httpClient: httpClient) else {
                throw UploaderError.download
            }
            localAddonURL = url
        } else {
            localAddonURL = nil
        }

        if item.removeRichDescription {
            record["localizedHTMLReferences"] = nil
        } else if let richDescription = item.richDescription {
            let richDescriptionID = try await uploadRichDescription(richDescription, to: database)
            record["localizedHTMLReferences"] = "{ \"en\": \"\(richDescriptionID.recordName)\" }"
        }

        if let title = item.title {
            record["name"] = title
        }
        if let description = item.description {
            record["description"] = description
        }
        if let originalPublishTime = item.originalPublishTime {
            record["originalPublishTime"] = originalPublishTime
        }
        if let originalURL = item.originalURL {
            record["originalURL"] = originalURL.absoluteString
        }
        if let authors = item.authors {
            record["authors"] = authors
        }
        if let category = item.category {
            record["category"] = category
        }
        if let demoObjectName = item.demoObjectName {
            record["objectName"] = demoObjectName
        }
        if let (localCoverImageURL, localThumbnailURL) = urls {
            record["image"] = CKAsset(fileURL: localCoverImageURL)
            record["thumbnail"] = CKAsset(fileURL: localThumbnailURL)
        }
        if let localAddonURL {
            record["lastUpdateTime"] = Date()
            record["item"] = CKAsset(fileURL: localAddonURL)
        }
        if let mainScriptName = item.mainScriptName {
            record["mainScriptName"] = mainScriptName
        }
        Self.applyPreservedPaths(item.preservedPaths, remove: item.removePreservedPaths, to: record)
        if let relatedObjectPaths = item.relatedObjectPaths {
            record["relatedObjectPaths"] = relatedObjectPaths
        }
        if let rank = item.rank {
            record["rank"] = rank
        }
        Self.applyVersionBounds(
            minVersion: item.minVersion, maxVersion: item.maxVersion,
            removeMinVersion: item.removeMinVersion, removeMaxVersion: item.removeMaxVersion,
            to: record)

        if item.removeDependencies {
            record["dependencies"] = nil
        } else if let dependencies = item.dependencies, !dependencies.isEmpty {
            record["dependencies"] = dependencies
        }

        try await submitRecord(record, savePolicy: .changedKeys, to: database)
    }

    static func applyPreservedPaths(_ paths: [String]?, remove: Bool = false, to record: CKRecord) {
        if remove {
            record["preservedPaths"] = nil
        } else if let paths {
            record["preservedPaths"] = paths
        }
    }

    static func applyVersionBounds(
        minVersion: Int64?, maxVersion: Int64?, removeMinVersion: Bool = false,
        removeMaxVersion: Bool = false, to record: CKRecord
    ) {
        if removeMinVersion {
            record["minVersion"] = nil
        } else if let minVersion {
            record["minVersion"] = minVersion
        }
        if removeMaxVersion {
            record["maxVersion"] = nil
        } else if let maxVersion {
            record["maxVersion"] = maxVersion
        }
    }

    private func uploadRichDescription(_ richDescription: RichDescription, to database: CKDatabase) async throws -> CKRecord.ID {
        print("Downloading rich description assets")
        guard let localCoverImageURL = try await Downloader.download(richDescription.coverImage.imageURL, httpClient: httpClient) else {
            throw UploaderError.download
        }
        if NSImage(contentsOf: localCoverImageURL) == nil {
            throw UploaderError.unsupportedImage
        }
        var imageAssets = [CKAsset(fileURL: localCoverImageURL)]
        if let otherImages = richDescription.detailImages {
            for otherImage in otherImages {
                guard let localOtherImageURL = try await Downloader.download(otherImage.imageURL, httpClient: httpClient) else {
                    throw UploaderError.download
                }
                if NSImage(contentsOf: localOtherImageURL) == nil {
                    throw UploaderError.unsupportedImage
                }
                imageAssets.append(CKAsset(fileURL: localOtherImageURL))
            }
        }
        let recordID = CKRecord.ID(recordName: UUID().uuidString)
        print("Uploading rich description: \(recordID.recordName)")
        let record = CKRecord(recordType: "HTMLResource", recordID: recordID)
        record["data"] = richDescription.html.data(using: .utf8)!
        record["assets"] = imageAssets
        return try await submitRecord(record, savePolicy: .allKeys, to: database).recordID
    }

    private func uploadInternal(_ change: ItemOperation) async throws {
        let db = CKContainer.default().publicCloudDatabase
        switch change {
        case .remove(let item):
            try await removeItem(item, from: db)
        case .update(let item):
            try await updateItem(item, in: db)
        case .create(let item):
            try await createItem(item, in: db)
        }
    }

    public func upload(_ change: ItemOperation) async throws {
        do {
            try await uploadInternal(change)
        } catch {
            if error is CKError {
                throw UploaderError.cloudKit
            }
            if error is UploaderError {
                throw error
            }
            throw UploaderError.unknown
        }
    }
}
