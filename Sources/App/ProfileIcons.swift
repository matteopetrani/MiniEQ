import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// User icons for profiles. Imported files are copied into
/// ~/Library/Application Support/MiniEQ/Icons and always drawn as template
/// images: only their shape counts, and the system colours them (white or black
/// in the menu bar, the accent or secondary colour in the panel), whatever fill
/// the file itself uses.
@MainActor
enum ProfileIcons {
  static let allowedTypes: [UTType] = [.svg, .pdf, .png]

  enum IconError: LocalizedError {
    case unreadable
    case tooLarge
    case opaque

    var errorDescription: String? {
      switch self {
      case .unreadable: return "This file can't be read as an image. Use an SVG, PDF or PNG."
      case .tooLarge: return "This icon file is too large (2 MB at most)."
      case .opaque: return "This image has no transparent background. Menu bar icons use only the shape, so it would show as a filled square. Use an SVG or a PNG with transparency."
      }
    }
  }

  /// Settable so tests can use a temporary folder.
  static var folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("MiniEQ/Icons", isDirectory: true)

  private static var cache: [String: NSImage] = [:]

  /// Copies an icon into the library and returns its stored file name. An icon
  /// that is already there (same bytes) is reused instead of copied again.
  static func importIcon(from source: URL) throws -> String {
    let data = try Data(contentsOf: source)
    guard data.count <= 2_000_000 else { throw IconError.tooLarge }
    guard let image = NSImage(contentsOf: source), image.size.width > 0, image.size.height > 0 else {
      throw IconError.unreadable
    }
    guard hasTransparentBackground(image) else { throw IconError.opaque }

    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for existing in all() where (try? Data(contentsOf: url(for: existing))) == data {
      return existing
    }
    let base = source.deletingPathExtension().lastPathComponent
      .replacingOccurrences(of: "/", with: "-")
    let name = "\(UUID().uuidString.prefix(8))-\(base).\(source.pathExtension.lowercased())"
    try data.write(to: url(for: name), options: .atomic)
    return name
  }

  /// Every icon in the library, oldest first.
  static func all() -> [String] {
    let keys: [URLResourceKey] = [.creationDateKey]
    guard let urls = try? FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
    return urls
      .filter { ["svg", "pdf", "png"].contains($0.pathExtension.lowercased()) }
      .sorted {
        let a = (try? $0.resourceValues(forKeys: Set(keys)).creationDate) ?? .distantPast
        let b = (try? $1.resourceValues(forKeys: Set(keys)).creationDate) ?? .distantPast
        return a < b
      }
      .map(\.lastPathComponent)
  }

  /// Removes an icon file from the library. Clearing it from the profiles
  /// that use it is the caller's job.
  static func delete(_ file: String) throws {
    cache[file] = nil
    let target = url(for: file)
    // Only ever delete inside the library.
    guard target.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL else { return }
    if FileManager.default.fileExists(atPath: target.path) {
      try FileManager.default.removeItem(at: target)
    }
  }

  static func url(for file: String) -> URL {
    folder.appendingPathComponent(file)
  }

  /// The icon as a template image at its natural size.
  static func image(_ file: String) -> NSImage? {
    if let cached = cache[file] { return cached }
    guard let image = NSImage(contentsOf: url(for: file)) else { return nil }
    image.isTemplate = true
    cache[file] = image
    return image
  }

  /// The icon sized for the menu bar (18 pt tall, at most 24 pt wide).
  static func menuBarImage(_ file: String?) -> NSImage? {
    guard let file = file, let source = image(file), let copy = source.copy() as? NSImage else { return nil }
    let size = source.size
    let scale = min(18 / max(size.height, 1), 24 / max(size.width, 1))
    copy.size = NSSize(width: size.width * scale, height: size.height * scale)
    copy.isTemplate = true
    return copy
  }

  /// A readable name: without the library prefix, the extension and Material
  /// Symbols' size/weight suffix ("headphones_24dp_274483_FILL0…" → "headphones").
  static func displayName(_ file: String) -> String {
    var name = (file as NSString).deletingPathExtension
    if name.count > 9, name[name.index(name.startIndex, offsetBy: 8)] == "-" {
      name = String(name.dropFirst(9))
    }
    if let range = name.range(of: #"_\d+dp(_.*)?$"#, options: .regularExpression) {
      name.removeSubrange(range)
    }
    return name.replacingOccurrences(of: "_", with: " ")
  }

  /// Rejects images that would turn into a solid block as a template.
  private static func hasTransparentBackground(_ image: NSImage) -> Bool {
    let side = 32
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return false }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
    NSGraphicsContext.restoreGraphicsState()
    var opaque = 0
    for y in 0..<side {
      for x in 0..<side where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
        opaque += 1
      }
    }
    return Double(opaque) / Double(side * side) < 0.9
  }
}

/// A profile icon in SwiftUI, tinted by the surrounding foreground style.
struct ProfileIconView: View {
  let file: String
  var size: CGFloat = 14

  var body: some View {
    if let image = ProfileIcons.image(file) {
      Image(nsImage: image)
        .renderingMode(.template)
        .resizable()
        .interpolation(.high)
        .scaledToFit()
        .frame(width: size, height: size)
    }
  }
}
