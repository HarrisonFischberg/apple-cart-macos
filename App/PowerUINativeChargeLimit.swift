import Core
import Foundation
import ObjectiveC

/// macOS's own charge limit, set through PowerUI's `PowerUISmartChargeClient` (the private client System Settings uses for
/// Battery > Charging > Charge Limit) and read back with `pmset -g battlimit`. Needs no root and no helper.
///
/// The calls match what other open-source limiters use on macOS 27, where the SMC charge-inhibit keys are gone:
/// `initWithClientName:`, `isMCLSupported`, `isMCLCurrentlyEnabled:`, `enableMCL:`, `disableMCL:` and `setMCLLimit:error:`
/// (80...100; it crashes below 80, so the range is checked first). Every selector and its type encoding is checked at
/// run time before it is called; anything missing or unexpected means "not supported" and the app keeps cutting the charger.
final class PowerUINativeChargeLimit: NativeChargeLimit, @unchecked Sendable {
    private static let frameworkPath = "/System/Library/PrivateFrameworks/PowerUI.framework"
    private let queue = DispatchQueue(label: "app.rarecreatures.applecart.native-limit")
    private var client: NSObject?
    private var loaded = false

    func isSupported() async -> Bool {
        await run { self.withClient { c in self.callBool(c, "isMCLSupported") ?? false } ?? false }
    }

    func current() async -> NativeLimitReading? {
        await run { self.withClient { c in self.reading(c) } ?? nil }
    }

    func setLimit(_ percent: Int) async -> NativeLimitReading? {
        guard NativeChargeLimits.range.contains(percent) else { return nil }
        return await run {
            self.withClient { c -> NativeLimitReading? in
                guard let before = self.reading(c), before.overrideActive != true else { return nil }
                if before.confirms(percent) { return before }
                if percent >= 100 {
                    guard self.callError(c, "disableMCL:") == true else { return nil }
                } else {
                    guard self.callSetLimit(c, percent) else { return nil }
                    if self.number(c, "isMCLCurrentlyEnabled:") == 0, self.callError(c, "enableMCL:") != true { return nil }
                }
                // macOS applies it asynchronously; give it a moment before reading back.
                var back = self.reading(c)
                for _ in 0..<5 where back?.confirms(percent) != true {
                    Thread.sleep(forTimeInterval: 0.2)
                    back = self.reading(c)
                }
                return back
            } ?? nil
        }
    }

    /// The limit as macOS reports it: on or off from the client (pmset's listing when the client cannot say), the percent
    /// from pmset.
    private func reading(_ c: NSObject) -> NativeLimitReading? {
        let status = number(c, "isMCLCurrentlyEnabled:")
        let value = number(c, "getMCLLimitWithError:").flatMap(Int.init(exactly:))
        return NativeChargeLimits.resolve(status: status, value: value, listed: pmsetLimit())
    }

    private func resultType(_ obj: NSObject, _ selector: Selector) -> String? {
        guard let m = class_getInstanceMethod(type(of: obj), selector) else { return nil }
        let p = method_copyReturnType(m)
        defer { free(p) }
        return String(cString: p)
    }

    // Match the actual ABI. In particular, Q is not BOOL, and C can carry a percentage.
    private func number(_ obj: NSObject, _ name: String) -> UInt64? {
        let sel = NSSelectorFromString(name)
        guard argumentTypes(obj, sel) == ["^@"] else { return nil }
        typealias ErrorPtr = AutoreleasingUnsafeMutablePointer<NSError?>?
        var error: NSError?
        let n: UInt64
        switch resultType(obj, sel) {
        case "Q":
            typealias Read = @convention(c) (AnyObject, Selector, ErrorPtr) -> UInt64
            n = unsafeBitCast(obj.method(for: sel), to: Read.self)(obj, sel, &error)
        case "C":
            typealias Read = @convention(c) (AnyObject, Selector, ErrorPtr) -> UInt8
            n = UInt64(unsafeBitCast(obj.method(for: sel), to: Read.self)(obj, sel, &error))
        case "B", "c":
            guard name == "isMCLCurrentlyEnabled:", let on = callError(obj, name) else { return nil }
            return on ? 1 : 0
        default: return nil
        }
        return error == nil ? n : nil
    }

    // MARK: Plumbing (all on `queue`)

    private func run<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { cont in queue.async { cont.resume(returning: body()) } }
    }

    private func withClient<T>(_ body: (NSObject) -> T) -> T? {
        if client == nil, !loaded {
            loaded = true
            guard let bundle = Bundle(path: Self.frameworkPath), bundle.load(),
                  let cls = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type else { return nil }
            let initSel = NSSelectorFromString("initWithClientName:")
            guard cls.instancesRespond(to: initSel),
                  // alloc's +1 is consumed by init, which hands back its own +1.
                  let allocated = (cls as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject,
                  let made = allocated.perform(initSel, with: "Apple Cart" as NSString)?.takeRetainedValue() as? NSObject else { return nil }
            client = made
        }
        return client.map(body)
    }

    /// The argument types of `selector` as the runtime reports them (after self and _cmd), or nil when it does not exist.
    private func argumentTypes(_ obj: NSObject, _ selector: Selector) -> [String]? {
        guard let method = class_getInstanceMethod(type(of: obj), selector) else { return nil }
        let count = method_getNumberOfArguments(method)
        return (2..<count).map { i in
            guard let p = method_copyArgumentType(method, i) else { return "" }
            defer { free(p) }
            return String(cString: p)
        }
    }

    private func returnsBool(_ obj: NSObject, _ selector: Selector) -> Bool {
        guard let method = class_getInstanceMethod(type(of: obj), selector) else { return false }
        let p = method_copyReturnType(method)
        defer { free(p) }
        return ["B", "c", "C"].contains(String(cString: p))
    }

    private func callBool(_ obj: NSObject, _ name: String) -> Bool? {
        let sel = NSSelectorFromString(name)
        guard argumentTypes(obj, sel) == [], returnsBool(obj, sel) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(obj.method(for: sel), to: Fn.self)(obj, sel)
    }

    /// `- (BOOL)name:(NSError **)error`
    private func callError(_ obj: NSObject, _ name: String) -> Bool? {
        let sel = NSSelectorFromString(name)
        guard let args = argumentTypes(obj, sel), args.count == 1, args[0].hasPrefix("^"), returnsBool(obj, sel) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
        var error: NSError?
        let result = unsafeBitCast(obj.method(for: sel), to: Fn.self)(obj, sel, &error)
        return error == nil ? result : nil
    }

    private func callSetLimit(_ obj: NSObject, _ percent: Int) -> Bool {
        let sel = NSSelectorFromString("setMCLLimit:error:")
        guard let args = argumentTypes(obj, sel), args.count == 2, args[1] == "^@", returnsBool(obj, sel) else { return false }
        var error: NSError?
        typealias ErrorPtr = AutoreleasingUnsafeMutablePointer<NSError?>?
        switch args[0] {
        case "C":
            typealias SetValue = @convention(c) (AnyObject, Selector, UInt8, ErrorPtr) -> Bool
            return unsafeBitCast(obj.method(for: sel), to: SetValue.self)(obj, sel, UInt8(percent), &error) && error == nil
        case "q", "Q":
            typealias SetValue = @convention(c) (AnyObject, Selector, Int, ErrorPtr) -> Bool
            return unsafeBitCast(obj.method(for: sel), to: SetValue.self)(obj, sel, percent, &error) && error == nil
        default: return false
        }
    }

    private func pmsetLimit() -> Int? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["-g", "battlimit"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        // Bound a stalled system query. Never block the UI or the protection loop indefinitely.
        let deadline = ProcessInfo.processInfo.systemUptime + 1
        while p.isRunning && ProcessInfo.processInfo.systemUptime < deadline { Thread.sleep(forTimeInterval: 0.01) }
        if p.isRunning { p.terminate(); return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        guard p.terminationStatus == 0 else { return nil }
        return NativeChargeLimits.manualLimit(fromPmset: String(decoding: data, as: UTF8.self))
    }
}

/// A diagnostic only. No log entry changes how Apple Cart controls charging.
/// Query just two powerd messages once per sustained overshoot, off the policy loop.
enum GaugingCheck {
    static func recent() async -> Bool {
        await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
            process.arguments = ["show", "--last", "30m", "--style", "compact", "--predicate",
                #"process == "powerd" AND (eventMessage CONTAINS "periodicChargeToFullCheck run gauging mitigation policy" OR eventMessage CONTAINS "SOC limit policy suspend due to mitigation active:")"#]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return false }
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while process.isRunning && ContinuousClock.now < deadline {
                try? await Task.sleep(for:.milliseconds(100))
            }
            if process.isRunning { process.terminate(); return false }
            guard process.terminationStatus == 0 else { return false }
            return GaugingEvidence.confirmed(String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(), as:UTF8.self))
        }.value
    }
}
