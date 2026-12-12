import Foundation

public enum ItemOperation {
    case remove(item: RemoveItem)
    case update(item: UpdateItem)
    case create(item: CreateItem)
}

public extension ItemOperation {
    var summary: String {
        switch self {
        case .remove(let item):
            return "Removing item with ID: \(item.id.recordName)"
        case .update(let item):
            var texts = ["Updating item with ID: \(item.id.recordName)"]
            if let rank = item.rank {
                texts.append("Rank: \(rank)")
            }
            if let minVersion = item.minVersion {
                texts.append("Min Version: \(minVersion)")
            }
            if let maxVersion = item.maxVersion {
                texts.append("Max Version: \(maxVersion)")
            }
            if item.removeMinVersion {
                texts.append("Removes minimum version requirement")
            }
            if item.removeMaxVersion {
                texts.append("Removes maximum version requirement")
            }
            if let title = item.title {
                texts.append("Title: \(title)")
            }
            if let description = item.description {
                texts.append("Descrpition: \(description)")
            }
            if let category = item.category {
                texts.append("Category: \(category.recordID.recordName)")
            }
            if let authors = item.authors {
                texts.append("Authors: \(authors.joined(separator: ", "))")
            }
            if let originalPublishTime = item.originalPublishTime {
                texts.append("Original Publish Time: \(originalPublishTime)")
            }
            if let originalURL = item.originalURL {
                texts.append("Original URL: \(originalURL.absoluteString)")
            }
            if let demoObjectName = item.demoObjectName {
                texts.append("Demo Object Name: \(demoObjectName)")
            }
            if let mainScriptName = item.mainScriptName {
                texts.append("Main Script Name: \(mainScriptName)")
            }
            if item.removePreservedPaths {
                texts.append("Removes preserved paths")
            } else if let preservedPaths = item.preservedPaths {
                texts.append("Preserved Paths: \(preservedPaths)")
            }
            if let relatedObjectPaths = item.relatedObjectPaths {
                texts.append("Related Object Paths: \(relatedObjectPaths)")
            }
            if item.coverImage != nil {
                texts.append("Has new cover image")
            }
            if item.addon != nil {
                texts.append("Has new add-on contents")
            }
            if item.removeRichDescription {
                texts.append("Removes rich description")
            } else if item.richDescription != nil {
                texts.append("Has new rich description")
            }
            if item.removeDependencies {
                texts.append("Removes dependencies")
            } else if let dependencies = item.dependencies, !dependencies.isEmpty {
                texts.append("Dependencies: \(dependencies.map({ $0.recordID.recordName }))")
            }
            return texts.joined(separator: "\n")
        case .create(let item):
            var texts = ["Creating item"]
            if let idRequirement = item.idRequirement {
                texts.append("ID Requirement: \(idRequirement)")
            }
            if let rank = item.rank {
                texts.append("Rank: \(rank)")
            }
            if let minVersion = item.minVersion {
                texts.append("Min Version: \(minVersion)")
            }
            if let maxVersion = item.maxVersion {
                texts.append("Max Version: \(maxVersion)")
            }
            texts.append("Title: \(item.title)")
            texts.append("Descrpition: \(item.description)")
            texts.append("Category: \(item.category.recordID.recordName)")
            texts.append("Authors: \(item.authors.joined(separator: ", "))")
            if let originalPublishTime = item.originalPublishTime {
                texts.append("Original Publish Time: \(originalPublishTime)")
            }
            if let originalURL = item.originalURL {
                texts.append("Original URL: \(originalURL.absoluteString)")
            }
            if let demoObjectName = item.demoObjectName {
                texts.append("Demo Object Name: \(demoObjectName)")
            }
            if let mainScriptName = item.mainScriptName {
                texts.append("Main Script Name: \(mainScriptName)")
            }
            if let preservedPaths = item.preservedPaths {
                texts.append("Preserved Paths: \(preservedPaths)")
            }
            if let relatedObjectPaths = item.relatedObjectPaths {
                texts.append("Related Object Paths: \(relatedObjectPaths)")
            }
            if item.richDescription != nil {
                texts.append("Has new rich description")
            }
            if let dependencies = item.dependencies, !dependencies.isEmpty {
                texts.append("Dependencies: \(dependencies.map({ $0.recordID.recordName }))")
            }
            return texts.joined(separator: "\n")
        }
    }
}
