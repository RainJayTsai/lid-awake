import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import SwiftUI

@MainActor
final class Controller: ObservableObject {
    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "enabled")
            apply()
        }
    }
    @Published var batteryAwake: Bool {
        didSet {
            UserDefaults.standard.set(batteryAwake, forKey: "batteryAwake")
            apply()
        }
    }
    @Published var batteryStopPercent: Int {
        didSet {
            UserDefaults.standard.set(batteryStopPercent, forKey: "batteryStopPercent")
            apply()
        }
    }
    @Published private(set) var onAC = false
    @Published private(set) var batteryPercent: Int?
    @Published private(set) var idleAssertion: IOPMAssertionID = 0
    @Published private(set) var acSleepOff = false
    @Published private(set) var sleepDisabled = false
    @Published private(set) var lastError: String?
    @Published var muteWhenClosed: Bool {
        didSet {
            UserDefaults.standard.set(muteWhenClosed, forKey: "muteWhenClosed")
            updateMute()
        }
    }
    // Persisted so a restart while the lid is closed still restores the sound later.
    @Published private(set) var mutedByUs: Bool {
        didSet { UserDefaults.standard.set(mutedByUs, forKey: "mutedByUs") }
    }

    private var powerSource: CFRunLoopSource?
    private var timer: Timer?
    private var lidTimer: Timer?

    static let stopPercentChoices = [10, 20, 30, 40, 50]

    var active: Bool { enabled && onAC && acSleepOff }
    var batteryAwakeActive: Bool { idleAssertion != 0 }
    var batteryTooLow: Bool { (batteryPercent ?? 100) <= batteryStopPercent }

    init() {
        enabled = UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true
        batteryAwake = UserDefaults.standard.bool(forKey: "batteryAwake")
        batteryStopPercent = UserDefaults.standard.object(forKey: "batteryStopPercent") as? Int ?? 20
        muteWhenClosed = UserDefaults.standard.bool(forKey: "muteWhenClosed")
        mutedByUs = UserDefaults.standard.bool(forKey: "mutedByUs")
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            let controller = Unmanaged<Controller>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { controller.apply() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            powerSource = source
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        }
        // Lid changes raise no power notification, so poll the (cheap) clamshell flag.
        lidTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateMute() }
        }
        apply()
    }

    func apply() {
        refresh()
        updateIdleAssertion()
        guard active != sleepDisabled else { return }
        let want = active
        lastError = sudoPmset(["-a", "disablesleep", want ? "1" : "0"])
        if !want && lidClosed() {
            lastError = sudoPmset(["sleepnow"]) ?? lastError
        }
        refresh()
        updateMute()
    }

    func quit() {
        if mutedByUs {
            restoreSound()
        }
        if sleepDisabled {
            _ = sudoPmset(["-a", "disablesleep", "0"])
        }
        NSApplication.shared.terminate(nil)
    }

    // Battery only: blocks idle sleep, but closing the lid still sleeps the Mac.
    // Released once the battery drops to batteryStopPercent so it can't run the Mac flat.
    private func updateIdleAssertion() {
        let want = batteryAwake && !onAC && !batteryTooLow
        if want && idleAssertion == 0 {
            var id: IOPMAssertionID = 0
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "LidAwake battery keep-awake" as CFString,
                &id)
            if result == kIOReturnSuccess { idleAssertion = id }
        } else if !want && idleAssertion != 0 {
            IOPMAssertionRelease(idleAssertion)
            idleAssertion = 0
        }
    }

    // Mute when the lid closes while sleep is disabled; once muted, stay muted until the
    // lid opens (even if unplugging sends the Mac to sleep), then put the sound back.
    private func updateMute() {
        let want = muteWhenClosed && lidClosed() && (sleepDisabled || mutedByUs)
        if want && !mutedByUs {
            guard let (volume, muted) = soundSettings() else { return }
            UserDefaults.standard.set(volume, forKey: "volumeBefore")
            UserDefaults.standard.set(muted, forKey: "mutedBefore")
            _ = osascript("set volume with output muted")
            mutedByUs = true
        } else if !want && mutedByUs {
            restoreSound()
        }
    }

    private func restoreSound() {
        let defaults = UserDefaults.standard
        if let volume = defaults.object(forKey: "volumeBefore") as? Int {
            _ = osascript("set volume output volume \(volume)")
        }
        _ = osascript(defaults.bool(forKey: "mutedBefore")
            ? "set volume with output muted" : "set volume without output muted")
        mutedByUs = false
    }

    private func soundSettings() -> (volume: Int?, muted: Bool)? {
        let output = osascript(
            "set s to get volume settings\nreturn (output volume of s as text) & \",\" & (output muted of s as text)")
        let parts = output.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 2 else { return nil }
        return (Int(parts[0]), parts[1] == "true")
    }

    private func osascript(_ script: String) -> String {
        run("/usr/bin/osascript", ["-e", script]).output
    }

    private func refresh() {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let type = IOPSGetProvidingPowerSourceType(info).takeUnretainedValue() as String
        onAC = type == kIOPMACPowerKey
        batteryPercent = internalBatteryPercent(info)
        acSleepOff = acSleepSetting() == 0
        sleepDisabled = currentSleepDisabled()
    }

    private func internalBatteryPercent(_ info: CFTypeRef) -> Int? {
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?
                .takeUnretainedValue() as? [String: Any],
                description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                let current = description[kIOPSCurrentCapacityKey] as? Int,
                let max = description[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            return current * 100 / max
        }
        return nil
    }

    private func acSleepSetting() -> Int? {
        let output = run("/usr/bin/pmset", ["-g", "custom"]).output
        guard let acSection = output.components(separatedBy: "AC Power:").last else { return nil }
        for line in acSection.split(separator: "\n") {
            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts.count >= 2, parts[0] == "sleep" { return Int(parts[1]) }
        }
        return nil
    }

    private func currentSleepDisabled() -> Bool {
        let output = run("/usr/bin/pmset", ["-g"]).output
        for line in output.split(separator: "\n") {
            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts.count >= 2, parts[0] == "SleepDisabled" { return parts[1] == "1" }
        }
        return false
    }

    private func lidClosed() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
        return (value?.takeRetainedValue() as? Bool) ?? false
    }

    private func sudoPmset(_ args: [String]) -> String? {
        let result = run("/usr/bin/sudo", ["-n", "/usr/bin/pmset"] + args)
        guard result.status != 0 else { return nil }
        return "pmset \(args.joined(separator: " ")) 失敗：\(result.output.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    private func run(_ path: String, _ args: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return (-1, error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

struct MenuContent: View {
    @ObservedObject var controller: Controller

    var body: some View {
        Text(controller.sleepDisabled ? "闔蓋不睡：生效中" : "闔蓋不睡：未生效")
        Toggle("接電源時闔蓋不睡", isOn: $controller.enabled)
        Toggle("用電池也不睡（闔蓋仍會睡）", isOn: $controller.batteryAwake)
        Picker("電量低於多少就停止", selection: $controller.batteryStopPercent) {
            ForEach(Controller.stopPercentChoices, id: \.self) { Text("\($0)%").tag($0) }
        }
        if controller.batteryAwakeActive {
            Text("用電池不睡：生效中")
        } else if controller.batteryAwake && !controller.onAC && controller.batteryTooLow {
            Text("電量 ≤ \(controller.batteryStopPercent)%，用電池不睡已停止")
        }
        Toggle("闔蓋不睡時自動靜音（打開後恢復）", isOn: $controller.muteWhenClosed)
        if controller.mutedByUs {
            Text("已自動靜音，打開蓋子後恢復")
        }
        Divider()
        Text("電源：\(controller.onAC ? "電源轉接器" : "電池")"
            + (controller.batteryPercent.map { "，電量 \($0)%" } ?? ""))
        Text("「顯示器關閉時避免自動睡眠」：\(controller.acSleepOff ? "開" : "關")")
        if let error = controller.lastError {
            Divider()
            Text(error)
        }
        Divider()
        Button("結束（恢復闔蓋睡眠）") { controller.quit() }
            .keyboardShortcut("q")
    }
}

@main
struct LidAwakeApp: App {
    @StateObject private var controller = Controller()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(controller: controller)
        } label: {
            Image(systemName: controller.sleepDisabled ? "cup.and.saucer.fill" : "moon.zzz")
        }
    }
}
