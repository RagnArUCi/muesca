import Foundation
import IOKit.ps
import Combine

/// Batería del Mac por eventos (IOPSNotificationCreateRunLoopSource): cero sondeo.
final class BatteryService: ObservableObject {
    static let shared = BatteryService()

    @Published private(set) var percent: Int = 100
    @Published private(set) var charging = false
    @Published private(set) var pluggedIn = false
    @Published private(set) var hasBattery = false
    @Published private(set) var minutesToFull: Int?
    @Published private(set) var minutesToEmpty: Int?
    @Published private(set) var lowPower = false
    /// Se activa unos segundos al enchufar/desenchufar para la actividad en vivo.
    @Published private(set) var flash = false

    private var source: CFRunLoopSource?

    func start() {
        read(initial: true)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let me = Unmanaged<BatteryService>.fromOpaque(ctx).takeUnretainedValue()
            DispatchQueue.main.async { me.read(initial: false) }
        }, ctx)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private func read(initial: Bool) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            hasBattery = true
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            percent = max > 0 ? Int((Double(cur) / Double(max) * 100).rounded()) : cur
            let wasPlugged = pluggedIn
            pluggedIn = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let tf = d[kIOPSTimeToFullChargeKey] as? Int ?? -1
            let te = d[kIOPSTimeToEmptyKey] as? Int ?? -1
            minutesToFull = tf > 0 ? tf : nil
            minutesToEmpty = te > 0 ? te : nil
            if !initial && wasPlugged != pluggedIn && UserDefaults.standard.bool(forKey: Pref.batteryActivity) {
                flash = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in self?.flash = false }
            }
        }
    }
}
