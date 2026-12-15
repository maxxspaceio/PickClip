import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    private let channelName = "com.weaveclip/share"
    private let appGroup = "group.com.weaveclip.app"
    private let payloadKey = "com.weaveclip.sharePayload"

    private var channel: FlutterMethodChannel?
    private var shareObserver: NSObjectProtocol?

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }

    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

        if let controller = window?.rootViewController as? FlutterViewController {
            channel = FlutterMethodChannel(
                name: channelName,
                binaryMessenger: controller.binaryMessenger
            )
            channel?.setMethodCallHandler { [weak self] call, result in
                guard let self = self else { return }
                if call.method == "getInitialPayload" {
                    let payload = Self.readSharedPayload(
                        appGroup: self.appGroup,
                        key: self.payloadKey
                    )
                    // Consume the cold-start payload so it cannot be read again
                    // on the next launch.
                    if payload != nil {
                        Self.clearSharedPayload(appGroup: self.appGroup, key: self.payloadKey)
                    }
                    result.success(payload)
                } else {
                    result(FlutterMethodNotImplemented)
                }
            }
        }

        // The extension writes to the shared App Group; observe defaults
        // changes so warm-start shares reach a running app.
        shareObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self,
                  let payload = Self.readSharedPayload(
                      appGroup: self.appGroup,
                      key: self.payloadKey
                  ) else { return }
            Self.clearSharedPayload(appGroup: self.appGroup, key: self.payloadKey)
            self.channel?.invokeMethod("receiveShare", arguments: payload)
        }
    }

    private static func readSharedPayload(
        appGroup: String,
        key: String
    ) -> [String: String]? {
        guard let defaults = UserDefaults(suiteName: appGroup),
              let raw = defaults.dictionary(forKey: key) as? [String: Any],
              let url = raw["url"] as? String, !url.isEmpty else { return nil }
        var payload: [String: String] = ["url": url]
        if let title = raw["title"] as? String, !title.isEmpty {
            payload["title"] = title
        }
        if let text = raw["text"] as? String, !text.isEmpty {
            payload["text"] = text
        }
        return payload
    }

    private static func clearSharedPayload(appGroup: String, key: String) {
        UserDefaults(suiteName: appGroup)?.removeObject(forKey: key)
    }
}
