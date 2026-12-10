//
//  MemorySampler.swift
//  Shared by the Safari app extension and the native-messaging host used by
//  Orion, Chrome and Firefox.
//
//  Finds a browser's main process plus every process macOS considers it
//  "responsible" for (its WebKit Web Content, GPU and Networking processes,
//  helpers), and reports each one's physical footprint, the same number
//  Activity Monitor shows in its Memory column.
//

import Foundation
import Darwin

struct BrowserTarget {
    let name: String
    let isMainExecutable: (String) -> Bool

    static let safari = BrowserTarget(name: "Safari") { path in
        path.hasSuffix("/Safari.app/Contents/MacOS/Safari")
            || path.hasSuffix("/Safari Technology Preview.app/Contents/MacOS/Safari Technology Preview")
    }

    /// Orion and Orion RC (Kagi).
    static let orion = BrowserTarget(name: "Orion", isMainExecutable: bundleMatcher("Orion"))

    /// Google Chrome, plus Beta, Dev and Canary.
    static let chrome = BrowserTarget(name: "Chrome", isMainExecutable: bundleMatcher("Google Chrome"))

    /// Firefox, plus Developer Edition and Nightly (the executable is lowercase "firefox").
    static let firefox = BrowserTarget(name: "Firefox", isMainExecutable: bundleMatcher("Firefox"))

    /// Targets the native host can serve, used to recognize the browser that launched it.
    static let hostTargets: [BrowserTarget] = [.orion, .chrome, .firefox]

    static func named(_ name: String?) -> BrowserTarget? {
        switch name?.lowercased() {
        case "safari": return .safari
        case "orion": return .orion
        case "chrome": return .chrome
        case "firefox": return .firefox
        default: return nil
        }
    }

    /// Matches ".../<prefix>*.app/Contents/MacOS/<prefix>*" ignoring case, e.g.
    /// "Google Chrome Canary.app/…/Google Chrome Canary" or "Firefox Nightly.app/…/firefox".
    /// Chrome's helpers are .app bundles too ("Google Chrome Helper (Renderer).app"), but nested inside
    /// the main bundle, so only paths containing a single ".app" component count.
    static func bundleMatcher(_ prefix: String) -> (String) -> Bool {
        return { path in
            let parts = path.components(separatedBy: "/")
            guard parts.count >= 4, parts.filter({ $0.hasSuffix(".app") }).count == 1 else { return false }
            let app = parts[parts.count - 4].lowercased(), exe = parts[parts.count - 1].lowercased()
            let p = prefix.lowercased()
            return app.hasPrefix(p) && app.hasSuffix(".app")
                && parts[parts.count - 3] == "Contents" && parts[parts.count - 2] == "MacOS"
                && exe.hasPrefix(p)
        }
    }
}

struct ProcessMemory {
    let pid: pid_t
    let name: String
    let kind: String
    let bytes: UInt64
}

enum MemorySampler {

    /// Private but long-stable libsystem symbol (Activity Monitor relies on it):
    /// returns the app "responsible" for a pid, so WebKit's XPC processes can be
    /// attributed to the right browser (not Mail, or another WebKit app).
    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private static let responsibleFor: ResponsibleFn? = {
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        guard let sym = dlsym(rtldDefault, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(sym, to: ResponsibleFn.self)
    }()

    static func allPids() -> [pid_t] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 128)
        let n = pids.withUnsafeMutableBytes { buf in
            proc_listallpids(buf.baseAddress, Int32(buf.count))
        }
        guard n > 0 else { return [] }
        return pids.prefix(Int(n)).filter { $0 > 0 }
    }

    static func path(of pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        guard len > 0 else { return nil }
        return String(cString: buf)
    }

    /// Physical footprint in bytes (Activity Monitor's "Memory").
    static func footprint(of pid: pid_t) -> UInt64? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return result == 0 ? info.ri_phys_footprint : nil
    }

    static func parent(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return pid_t(info.pbi_ppid)
    }

    /// Command-line arguments of another process (KERN_PROCARGS2). Empty if not permitted.
    static func arguments(of pid: pid_t) -> [String] {
        var argmax: Int32 = 0
        var argmaxSize = MemoryLayout<Int32>.size
        var argmaxMib: [Int32] = [CTL_KERN, KERN_ARGMAX]
        guard sysctl(&argmaxMib, 2, &argmax, &argmaxSize, nil, 0) == 0, argmax > 0 else { return [] }

        var buf = [UInt8](repeating: 0, count: Int(argmax))
        var size = buf.count
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return [] }

        // Layout: argc (Int32), executable path, NUL padding, argv[0..argc-1], env…
        let argc = buf.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var i = 4
        while i < size && buf[i] != 0 { i += 1 }
        while i < size && buf[i] == 0 { i += 1 }
        var args: [String] = []
        while args.count < Int(argc) && i < size {
            let start = i
            while i < size && buf[i] != 0 { i += 1 }
            args.append(String(decoding: buf[start..<i], as: UTF8.self))
            i += 1
        }
        return args
    }

    static func kind(for name: String, path: String, pid: pid_t, isMain: Bool, browser: String) -> String {
        if isMain { return browser }
        // WebKit (Safari, and Orion's bundled copy: "com.apple.WebKit.WebContent.Orion", …).
        if name.hasPrefix("com.apple.WebKit.WebContent") { return "Web Content" }
        if name.hasPrefix("com.apple.WebKit.Networking") { return "Networking" }
        if name.hasPrefix("com.apple.WebKit.GPU") { return "Graphics" }
        // Firefox: plugin-container / gpu-helper ("Firefox GPU Helper") / media-plugin-helper, with the
        // process type as the last argument. Checked before Chromium because of the " Helper" in the name.
        if path.contains("/plugin-container.app/") || path.contains("/gpu-helper.app/")
            || path.contains("/media-plugin-helper.app/") {
            return firefoxKind(args: arguments(of: pid))
        }
        // Chromium: every helper is "<Browser> Helper (…)", so use the --type flags it was launched with.
        if name.contains(" Helper") { return chromiumKind(name: name, args: arguments(of: pid)) }
        return "Helper"
    }

    static func firefoxKind(args: [String]) -> String {
        switch args.last {
        case "tab": return "Web Content"
        case "gpu": return "Graphics"
        case "socket": return "Networking"
        case "rdd": return "Media"            // remote data decoder
        case "gmplugin": return "Media Plugin"
        case "utility": return "Utility"
        case let other? where !other.isEmpty && !other.contains("/"): return other.capitalized
        default: return "Helper"
        }
    }

    static func chromiumKind(name: String, args: [String]) -> String {
        func has(_ flag: String) -> Bool { args.contains { $0 == flag || $0.hasPrefix(flag + "=") } }
        func value(_ flag: String) -> String? {
            args.first { $0.hasPrefix(flag + "=") }.map { String($0.dropFirst(flag.count + 1)) }
        }
        switch value("--type") {
        case "renderer":
            return has("--extension-process") ? "Extension" : "Web Content"
        case "gpu-process":
            return "Graphics"
        case "utility":
            let sub = value("--utility-sub-type") ?? ""
            if sub.hasPrefix("network.") { return "Networking" }
            if sub.hasPrefix("storage.") { return "Storage" }
            if sub.hasPrefix("audio.") { return "Audio" }
            return "Utility"
        case nil:
            break
        case let other?:
            return other.capitalized
        }
        // Arguments unavailable: fall back to the helper's name.
        if name.contains("(Renderer)") { return "Web Content" }
        if name.contains("(GPU)") { return "Graphics" }
        return "Helper"
    }

    static func processes(of target: BrowserTarget)
        -> (processes: [ProcessMemory], running: Bool, attributed: Bool, readable: Bool)
    {
        let me = getpid()
        var paths: [pid_t: String] = [:]
        for pid in allPids() where pid != me {
            if let p = path(of: pid) { paths[pid] = p }
        }

        let mainPids = Set(paths.filter { target.isMainExecutable($0.value) }.map(\.key))

        var result: [ProcessMemory] = []
        var anyReadable = false
        for (pid, p) in paths {
            let name = (p as NSString).lastPathComponent
            let isMain = mainPids.contains(pid)
            let belongs: Bool
            if isMain {
                belongs = true
            } else if let responsibleFor {
                belongs = mainPids.contains(responsibleFor(pid))
            } else {
                // Fallback without attribution: WebKit helpers (may include other WebKit apps).
                belongs = name.hasPrefix("com.apple.WebKit.")
            }
            guard belongs, let bytes = footprint(of: pid) else { continue }
            anyReadable = true
            result.append(ProcessMemory(pid: pid, name: name,
                                        kind: kind(for: name, path: p, pid: pid, isMain: isMain, browser: target.name),
                                        bytes: bytes))
        }
        result.sort { $0.bytes > $1.bytes }
        return (result, !mainPids.isEmpty, responsibleFor != nil, anyReadable)
    }

    static func systemMemory() -> [String: Any] {
        let total = ProcessInfo.processInfo.physicalMemory
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return ["totalBytes": total] }

        let page = UInt64(vm_kernel_page_size)
        let app = (UInt64(stats.internal_page_count) - UInt64(stats.purgeable_count)) * page
        let wired = UInt64(stats.wire_count) * page
        let compressed = UInt64(stats.compressor_page_count) * page
        return [
            "totalBytes": total,
            "usedBytes": app + wired + compressed,
            "appBytes": app,
            "wiredBytes": wired,
            "compressedBytes": compressed,
        ]
    }

    /// Property-list/JSON-compatible snapshot sent to the extension.
    static func snapshot(for target: BrowserTarget) -> [String: Any] {
        let s = processes(of: target)
        let total = s.processes.reduce(UInt64(0)) { $0 + $1.bytes }
        return [
            "ok": true,
            "timestamp": Date().timeIntervalSince1970 * 1000,
            "browser": [
                "name": target.name,
                "running": s.running,
                "totalBytes": total,
                "processCount": s.processes.count,
            ],
            "processes": s.processes.map {
                ["pid": Int($0.pid), "name": $0.name, "kind": $0.kind, "bytes": $0.bytes] as [String: Any]
            },
            "system": systemMemory(),
            "perProcessAvailable": s.readable,
            "attributedByResponsiblePid": s.attributed,
        ]
    }
}
