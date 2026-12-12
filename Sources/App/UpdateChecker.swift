import AppKit

/// Asks GitHub for the latest release at launch and once a day, and publishes
/// it if it is newer than this build. It only tells: the user downloads it.
@MainActor
final class UpdateChecker: ObservableObject {
  static let shared = UpdateChecker()

  struct Release: Equatable {
    let version: String
    let page: URL
  }

  @Published private(set) var available: Release?

  private static let latestURL = URL(string: "https://api.github.com/repos/matteopetrani/MiniEQ/releases/latest")!
  private var timer: Timer?

  var currentVersion: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
  }

  func start() {
    check()
    timer = Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.check() }
    }
  }

  func check() {
    var request = URLRequest(url: Self.latestURL)
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    URLSession.shared.dataTask(with: request) { data, _, _ in
      // Offline, rate-limited or no release yet: stay quiet, try tomorrow.
      guard let data,
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let tag = json["tag_name"] as? String,
            let page = (json["html_url"] as? String).flatMap(URL.init(string:)) else { return }
      DispatchQueue.main.async {
        MainActor.assumeIsolated { self.adopt(tag: tag, page: page) }
      }
    }.resume()
  }

  private func adopt(tag: String, page: URL) {
    let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
    available = Self.isNewer(version, than: currentVersion) ? Release(version: version, page: page) : nil
  }

  /// "1.10.0" > "1.9.2": numeric comparison of each component.
  nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
    a.compare(b, options: .numeric) == .orderedDescending
  }
}
