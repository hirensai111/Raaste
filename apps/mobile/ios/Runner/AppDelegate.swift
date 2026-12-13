import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let controller = window?.rootViewController as? FlutterViewController {
      let maps = FlutterMethodChannel(name: "raaste/maps", binaryMessenger: controller.binaryMessenger)
      maps.setMethodCallHandler { call, result in
        guard call.method == "openGoogleMapsDirections" || call.method == "openGoogleMapsSearch" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard let arguments = call.arguments as? [String: Any],
              let query = (arguments["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !query.isEmpty else {
          result(false)
          return
        }
        let directions = call.method == "openGoogleMapsDirections"
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.google.com"
        components.path = directions ? "/maps/dir/" : "/maps/search/"
        var items = [URLQueryItem(name: "api", value: "1"),
                     URLQueryItem(name: directions ? "destination" : "query", value: query)]
        if directions, let lat = arguments["originLat"] as? Double,
           let lon = arguments["originLon"] as? Double {
          items.append(URLQueryItem(name: "origin", value: "\(lat),\(lon)"))
        }
        components.queryItems = items
        guard let url = components.url else {
          result(false)
          return
        }
        UIApplication.shared.open(url, options: [:]) { opened in result(opened) }
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
