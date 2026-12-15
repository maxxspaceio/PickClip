import Social
import UniformTypeIdentifiers
import UIKit

/// iOS Share Extension. Extracts the shared URL (and optional title/text) and
/// writes it to the shared App Group container. The main Runner app reads the
/// payload through the `com.weaveclip/share` method channel; see
/// `Runner/AppDelegate.swift`.
///
/// Add this file as part of a Share Extension target in Xcode (see
/// `../docs/share-extension.md`). The target must share the App Group
/// `group.com.weaveclip.app` with the Runner app.
class ShareViewController: SLComposeServiceViewController {
    private let appGroup = "group.com.weaveclip.app"
    private let payloadKey = "com.weaveclip.sharePayload"

    override func isContentValid() -> Bool {
        true
    }

    override func didSelectPost() {
        extractPayload { [weak self] payload in
            guard let self = self else { return }
            if let payload = payload {
                Self.saveSharedPayload(payload, appGroup: self.appGroup, key: self.payloadKey)
            }
            self.extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
        }
    }

    private func extractPayload(completion: @escaping ([String: String]?) -> Void) {
        guard let item = extensionContext?.inputItems.first as? NSExtensionItem else {
            completion(nil)
            return
        }

        let title = item.title
        let attachments = item.attachments

        if let urlProvider = attachments.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.url.identifier)
        }) {
            urlProvider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                var payload: [String: String]? = nil
                if let url = (item as? URL)?.absoluteString {
                    payload = ["url": url]
                    if let title = title, !title.isEmpty {
                        payload?["title"] = title
                    }
                }
                DispatchQueue.main.async { completion(payload) }
            }
            return
        }

        if let textProvider = attachments.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.text.identifier)
        }) {
            textProvider.loadItem(forTypeIdentifier: UTType.text.identifier, options: nil) { item, _ in
                let text = item as? String
                let payload = Self.payload(from: text, subject: title)
                DispatchQueue.main.async { completion(payload) }
            }
            return
        }

        if let url = item.userActivity?.webpageURL?.absoluteString {
            completion(["url": url, "title": title ?? ""])
            return
        }

        completion(nil)
    }

    static func payload(from text: String?, subject: String?) -> [String: String]? {
        guard let text = text, let url = firstUrl(in: text) else { return nil }
        var payload: [String: String] = ["url": url]
        if let subject = subject, !subject.isEmpty, subject != url {
            payload["title"] = subject
        }
        if text != url {
            payload["text"] = text
        }
        return payload
    }

    private static func firstUrl(in text: String) -> String? {
        guard let range = text.range(of: #"https?://\S+"#, options: .regularExpression) else {
            return nil
        }
        return String(text[range]).trimmingCharacters(
            CharacterSet(charactersIn: ".,;:)]}>")
        )
    }

    static func saveSharedPayload(
        _ payload: [String: String],
        appGroup: String,
        key: String
    ) {
        let defaults = UserDefaults(suiteName: appGroup)
        defaults?.set(payload, forKey: key)
        defaults?.synchronize()
    }
}
