//
//  SafariWebExtensionHandler.swift
//  Safari native-messaging entry point (runs inside the sandboxed app extension).
//  Compile together with MemorySampler.swift.
//

import SafariServices
import Foundation

// Stable Objective-C name so Info.plist's NSExtensionPrincipalClass doesn't depend on the module name.
@objc(SafariWebExtensionHandler)
class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {

    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let message: Any?
        if #available(macOS 11.0, *) {
            message = item?.userInfo?[SFExtensionMessageKey]
        } else {
            message = item?.userInfo?["message"]
        }

        let command = (message as? [String: Any])?["command"] as? String
        let payload: [String: Any]
        switch command {
        case "memory", nil:
            payload = MemorySampler.snapshot(for: .safari)
        default:
            payload = ["ok": false, "error": "Unknown command: \(command ?? "")"]
        }

        let response = NSExtensionItem()
        if #available(macOS 11.0, *) {
            response.userInfo = [SFExtensionMessageKey: payload]
        } else {
            response.userInfo = ["message": payload]
        }
        context.completeRequest(returningItems: [response], completionHandler: nil)
    }
}
