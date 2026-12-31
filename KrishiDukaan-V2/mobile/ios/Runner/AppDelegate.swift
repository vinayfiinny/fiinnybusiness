import Flutter
import UIKit
import GoogleMaps
import FirebaseAuth

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GMSServices.provideAPIKey("AIzaSyDh_Y67TDJc2KLLJ8Wcc2JvEeHzmfVL778")
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
    if Auth.auth().canHandle(url) {
      return true
    }
    return super.application(app, open: url, options: options)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // The installed build and phone model, for lib/core/services/install_info.dart.
    FlutterMethodChannel(
      name: "app_install",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    ).setMethodCallHandler { call, result in
      if call.method == "read" {
        result(AppDelegate.readInstall())
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// The id is Apple's per-vendor id. It is not a hardware id, and a backup
  /// restored on a new phone gets a new one.
  private static func readInstall() -> [String: Any]? {
    guard let id = UIDevice.current.identifierForVendor?.uuidString.lowercased(),
      let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
      let text = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
      let build = Int(text)
    else { return nil }
    var system = utsname()
    uname(&system)
    let model = withUnsafeBytes(of: &system.machine) { raw in
      String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
    }
    return [
      "installId": id,
      "version": version,
      "build": build,
      "device": model,
      "os": "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
    ]
  }
}
