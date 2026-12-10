//
//  NativeHost.swift
//  Native-messaging host for Orion, Chrome and Firefox (Chrome/Firefox-style stdio protocol).
//  Compile together with MemorySampler.swift.
//
//  The browser launches this executable when the extension calls
//  runtime.sendNativeMessage("local.browsermemory.host", …). The host reports on
//  whichever browser launched it (found by walking up its parent processes).
//  Each message is a
//  32-bit length in native byte order followed by that many bytes of UTF-8 JSON,
//  on stdin; replies use the same framing on stdout.
//
//  Run it yourself to test:  browser-memory-host --print [safari|orion|chrome|firefox]
//

import Foundation

@main
enum NativeHost {
    /// The browser that launched us: the nearest ancestor that is a known browser's main executable.
    static let launchingBrowser: BrowserTarget? = {
        var pid = getppid()
        for _ in 0..<10 where pid > 1 {
            if let path = MemorySampler.path(of: pid),
               let target = BrowserTarget.hostTargets.first(where: { $0.isMainExecutable(path) }) {
                return target
            }
            guard let parent = MemorySampler.parent(of: pid) else { break }
            pid = parent
        }
        return nil
    }()

    /// An explicit name (from --print or the request) wins, then the launching browser.
    /// Run by hand from a terminal there is no browser ancestor, so default to the first one running.
    static func target(named name: String?) -> BrowserTarget {
        if let explicit = BrowserTarget.named(name) { return explicit }
        if let launchingBrowser { return launchingBrowser }
        return BrowserTarget.hostTargets.first { MemorySampler.processes(of: $0).running } ?? .orion
    }

    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--print") {
            let name = args.indices.contains(i + 1) ? args[i + 1] : nil
            let data = try! JSONSerialization.data(withJSONObject: MemorySampler.snapshot(for: target(named: name)),
                                                   options: [.prettyPrinted, .sortedKeys])
            FileHandle.standardOutput.write(data)
            print()
            return
        }

        let stdin = FileHandle.standardInput
        while let message = readMessage(from: stdin) {
            let request = (try? JSONSerialization.jsonObject(with: message)) as? [String: Any]
            let reply: [String: Any]
            switch request?["command"] as? String {
            case "memory", nil:
                reply = MemorySampler.snapshot(for: target(named: request?["browser"] as? String))
            case let other?:
                reply = ["ok": false, "error": "Unknown command: \(other)"]
            }
            writeMessage(reply)
        }
    }

    static func readExactly(_ count: Int, from handle: FileHandle) -> Data? {
        var data = Data()
        while data.count < count {
            guard let chunk = try? handle.read(upToCount: count - data.count), !chunk.isEmpty else { return nil }
            data.append(chunk)
        }
        return data
    }

    static func readMessage(from handle: FileHandle) -> Data? {
        guard let header = readExactly(4, from: handle) else { return nil }
        let length = header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        guard length > 0, length < 1 << 20 else { return nil }
        return readExactly(Int(length), from: handle)
    }

    static func writeMessage(_ object: [String: Any]) {
        guard let body = try? JSONSerialization.data(withJSONObject: object) else { return }
        var length = UInt32(body.count)
        let out = FileHandle.standardOutput
        out.write(Data(bytes: &length, count: 4))
        out.write(body)
    }
}
