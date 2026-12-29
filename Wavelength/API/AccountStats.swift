import Darwin
import Foundation

@MainActor
enum AccountStats {
  private static let endpoint = URL(string: "https://micro.blog/account/stats")!
  private static let installIDKey = "StatsInstallID"
  private static let lastSubmissionKey = "StatsLastSubmissionDate"
  private static let submissionInterval: TimeInterval = 60 * 60

  static func reportIfNeeded(
    token: String?,
    defaults: UserDefaults = .standard,
    now: Date = Date(),
    send: (URLRequest) -> Void = { HTTP.session.dataTask(with: $0).resume() }
  ) {
    guard let token = token.nonEmpty else { return }
    if let last = defaults.object(forKey: lastSubmissionKey) as? Date,
       now.timeIntervalSince(last) < submissionInterval { return }

    let installID: String
    if let saved = defaults.string(forKey: installIDKey).nonEmpty {
      installID = saved
    } else {
      installID = UUID().uuidString
      defaults.set(installID, forKey: installIDKey)
    }

    let process = ProcessInfo.processInfo
    let version = process.operatingSystemVersion
    var osVersion = "\(version.majorVersion).\(version.minorVersion)"
    if version.patchVersion > 0 { osVersion += ".\(version.patchVersion)" }

    let stats: JSONObject = [
      "app_name": "Wavelength",
      "platform": "macos",
      "app_version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
      "app_build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
      "os_version": osVersion,
      "macos_version": osVersion,
      "cpu_architecture": cpuArchitecture,
      "memory_bytes": process.physicalMemory,
      "install_id": installID,
    ]
    guard var request = try? HTTP.request(endpoint, method: "POST", token: token, json: stats) else { return }
    request.timeoutInterval = 5

    // Count attempts so a failed request won't repeat on every activation.
    defaults.set(now, forKey: lastSubmissionKey)
    send(request)
  }

  private static var cpuArchitecture: String {
    var system = utsname()
    guard uname(&system) == 0 else { return "unknown" }
    return withUnsafeBytes(of: system.machine) { bytes in
      String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
  }
}
