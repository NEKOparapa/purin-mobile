import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let mobileSignals = MobileSignals()
  private let screenshots = Screenshots()
  private let connectors = IOSConnectorHost()
  let notices = IOSNotices()
  let island = IslandActivityHost()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // A location wake can occur before any Flutter scene is created.
    mobileSignals.restore()
    UNUserNotificationCenter.current().delegate = notices
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    FlutterMethodChannel(name: "dev.purin/updates", binaryMessenger: engineBridge.applicationRegistrar.messenger())
      .setMethodCallHandler { call, result in
        switch call.method {
        case "installedVersion":
          let bundle = Bundle.main
          guard let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                let number = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
                let build = Int(number), let id = bundle.bundleIdentifier else {
            result(FlutterError(code: "version", message: "Missing bundle version", details: nil))
            return
          }
          result(["version": version, "build": build, "bundleId": id, "country": Locale.current.regionCode ?? "US"])
        case "openStore":
          guard let args = call.arguments as? [String: Any],
                let id = args["id"] as? Int, id > 0,
                let url = URL(string: "https://apps.apple.com/app/id\(id)") else {
            result(FlutterError(code: "store", message: "Invalid App Store ID", details: nil))
            return
          }
          UIApplication.shared.open(url, options: [:]) { opened in result(opened) }
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    mobileSignals.register(with: engineBridge.applicationRegistrar.messenger())
    screenshots.register(with: engineBridge.applicationRegistrar.messenger())
    connectors.register(with: engineBridge.applicationRegistrar.messenger())
    notices.register(with: engineBridge.applicationRegistrar.messenger())
    island.register(engineBridge.applicationRegistrar.messenger())
  }
}

// Read the same device preference as Flutter when presenting a native dialog.
enum PurinLanguage {
  static var isEnglish: Bool {
    guard let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return false }
    return (try? String(contentsOf: directory.appendingPathComponent("language"), encoding: .utf8)) == "en"
  }
}
