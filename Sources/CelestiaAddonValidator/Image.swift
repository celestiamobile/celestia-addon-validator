import CGdkPixbuf
import Foundation

struct Image {
    let imageURL: URL
    let caption: String?

    static func dimensions(of url: URL) -> (Int, Int)? {
        var width: Int32 = 0
        var height: Int32 = 0
        guard gdk_pixbuf_get_file_info(url.path, &width, &height) != nil, width > 0, height > 0 else { return nil }
        return (Int(width), Int(height))
    }

    static func createThumbnail(from url: URL) throws -> URL {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard let (width, height) = dimensions(of: url) else {
            throw UploaderError.unsupportedImage
        }
        // Scale to cover 600x200 without cropping.
        let wide = width > 3 * height
        guard let image = gdk_pixbuf_new_from_file_at_scale(url.path, wide ? -1 : 600, wide ? 200 : -1, 1, nil) else {
            throw UploaderError.resizeImage
        }
        defer { g_object_unref(UnsafeMutableRawPointer(image)) }
        guard gdk_pixbuf_savev(image, output.path, "jpeg", nil, nil, nil) != 0 else {
            throw UploaderError.saveResizedImage
        }
        return output
    }
}
