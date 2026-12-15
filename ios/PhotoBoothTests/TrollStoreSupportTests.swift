#if TROLLSTORE
import XCTest
@testable import Sajin

/// Runs only in TROLLSTORE test builds: see DISTRIBUTION.md "Verification".
final class TrollStoreSupportTests: XCTestCase {
    func testBatteryHealthParsesRegistryProperties() {
        let raw: [String: Any] = ["Temperature": 3050, "CycleCount": 812, "DesignCapacity": 7340,
                                  "AppleRawMaxCapacity": 5872, "MaxCapacity": 100, "ExternalConnected": true]
        XCTAssertEqual(BatteryHealth(properties: raw),
                       BatteryHealth(temperatureCelsius: 30.5, cycleCount: 812, capacityPercent: 80, externalPower: true))
        // Older firmware: MaxCapacity in mAh, no raw key. Percentage-style MaxCapacity is ignored.
        XCTAssertEqual(BatteryHealth(properties: ["DesignCapacity": 1000, "MaxCapacity": 900]).capacityPercent, 90)
        XCTAssertNil(BatteryHealth(properties: ["DesignCapacity": 1000, "MaxCapacity": 95]).capacityPercent)
    }

    /// Off by default; when on, the real IOKit lookup runs and must not crash (nil on a Mac without a battery).
    func testFailsSoft() {
        UserDefaults.standard.removeObject(forKey: "trollstore.batteryHealth")
        XCTAssertNil(TrollStoreSupport.batteryHealth())
        TrollStoreSupport.batteryHealthEnabled = true
        defer { TrollStoreSupport.batteryHealthEnabled = false }
        print("batteryHealth on simulator:", String(describing: TrollStoreSupport.batteryHealth()))
        XCTAssertFalse(TrollStoreSupport.isInstalledViaTrollStore)
    }
}
#endif
