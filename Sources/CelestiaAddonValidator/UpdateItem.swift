import Foundation
import OpenCloudKit

public struct UpdateItem {
    let title: String?
    let category: CKRecord.Reference?
    let id: CKRecord.ID
    let authors: [String]?
    let description: String?
    let originalPublishTime: Date?
    let originalURL: URL?
    let demoObjectName: String?
    let coverImage: URL?
    let addon: URL?
    let richDescription: RichDescription?
    let mainScriptName: String?
    let preservedPaths: [String]?
    let removePreservedPaths: Bool
    let removeRichDescription: Bool
    let relatedObjectPaths: [String]?
    let dependencies: [CKRecord.Reference]?
    let removeDependencies: Bool
    let rank: Int?
    let minVersion: Int64?
    let maxVersion: Int64?
    let removeMinVersion: Bool
    let removeMaxVersion: Bool
}
