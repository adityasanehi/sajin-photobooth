#if TROLLSTORE
import Foundation

/// Optional extras for TIPA builds (compiled only with the TROLLSTORE condition, see scripts/build-tipa.sh).
/// The core app never depends on this; every call fails soft (false / nil).
enum TrollStoreSupport {
    /// True when TrollStore installed this bundle: it drops a `_TrollStore` marker next to the .app.
    static var isInstalledViaTrollStore: Bool {
        let marker = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("_TrollStore")
        return FileManager.default.fileExists(atPath: marker.path)
    }

    /// UNTESTED ON DEVICE, off by default. Admin toggle should set this.
    static var batteryHealthEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "trollstore.batteryHealth") }
        set { UserDefaults.standard.set(newValue, forKey: "trollstore.batteryHealth") }
    }

    /// Battery temperature / cycles / wear from IOKit's AppleSmartBattery. Needs the no-sandbox
    /// entitlement; nil when disabled, sandboxed, or the registry entry is missing.
    static func batteryHealth() -> BatteryHealth? {
        guard batteryHealthEnabled, let props = SmartBattery.properties() else { return nil }
        return BatteryHealth(properties: props)
    }
}

/// Things public APIs (UIDevice battery level/state) don't expose; matters for an iPad on a charger 24/7.
struct BatteryHealth: Equatable {
    var temperatureCelsius: Double?
    var cycleCount: Int?
    /// Full-charge capacity as a percentage of design capacity.
    var capacityPercent: Int?
    var externalPower: Bool?

    init(temperatureCelsius: Double? = nil, cycleCount: Int? = nil, capacityPercent: Int? = nil, externalPower: Bool? = nil) {
        self.temperatureCelsius = temperatureCelsius
        self.cycleCount = cycleCount
        self.capacityPercent = capacityPercent
        self.externalPower = externalPower
    }

    init(properties p: [String: Any]) {
        func int(_ key: String) -> Int? { (p[key] as? NSNumber)?.intValue }
        temperatureCelsius = int("Temperature").map { Double($0) / 100 }   // hundredths of °C
        cycleCount = int("CycleCount")
        externalPower = (p["ExternalConnected"] as? NSNumber)?.boolValue
        // Newer firmwares report MaxCapacity as a percentage; raw mAh lives in AppleRawMaxCapacity.
        let full = int("AppleRawMaxCapacity") ?? int("NominalChargeCapacity") ?? int("MaxCapacity").flatMap { $0 > 100 ? $0 : nil }
        if let full = full, let design = int("DesignCapacity"), design > 0 {
            capacityPercent = Int((Double(full) / Double(design) * 100).rounded())
        }
    }
}

/// IOKit has no iOS SDK headers, so resolve the four C functions at runtime.
private enum SmartBattery {
    typealias Matching = @convention(c) (UnsafePointer<CChar>) -> Unmanaged<CFMutableDictionary>?
    typealias GetService = @convention(c) (mach_port_t, Unmanaged<CFMutableDictionary>?) -> UInt32
    typealias CreateProperties = @convention(c) (UInt32, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, CFAllocator?, UInt32) -> Int32
    typealias Release = @convention(c) (UInt32) -> Int32

    static func properties() -> [String: Any]? {
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let m = dlsym(h, "IOServiceMatching"), let g = dlsym(h, "IOServiceGetMatchingService"),
              let c = dlsym(h, "IORegistryEntryCreateCFProperties"), let r = dlsym(h, "IOObjectRelease")
        else { return nil }
        let matching = unsafeBitCast(m, to: Matching.self)("AppleSmartBattery")
        // GetMatchingService consumes the matching dictionary.
        let service = unsafeBitCast(g, to: GetService.self)(0 /* kIOMainPortDefault */, matching)
        guard service != 0 else { return nil }
        defer { _ = unsafeBitCast(r, to: Release.self)(service) }
        var out: Unmanaged<CFMutableDictionary>?
        guard unsafeBitCast(c, to: CreateProperties.self)(service, &out, kCFAllocatorDefault, 0) == 0,
              let dict = out?.takeRetainedValue() as NSDictionary? else { return nil }
        return dict as? [String: Any]
    }
}
#endif
