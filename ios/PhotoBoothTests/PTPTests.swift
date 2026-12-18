import XCTest
@testable import Sajin

final class PTPTests: XCTestCase {
    private func le(_ values: [UInt32]) -> Data {
        var d = Data(); values.forEach { v in withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }; return d
    }
    private func le16(_ values: [UInt16]) -> Data {
        var d = Data(); values.forEach { v in withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }; return d
    }

    func testContainersAndParsing() {
        // RemoteReleaseOn(2, 0), transaction 7
        XCTAssertEqual(PTP.command(0x9128, [2, 0], transaction: 7),
                       le([20]) + le16([1, 0x9128]) + le([7, 2, 0]))
        XCTAssertEqual(PTP.responseCode(le([12]) + le16([3, 0x2001]) + le([7])), 0x2001)

        // DeviceInfo: version, vendor ext 0xB, ext version, "ab" + NUL, functional mode, 3 operations
        let info = le16([100]) + le([0xB]) + le16([100]) + Data([3]) + le16([0x61, 0x62, 0]) + le16([0])
            + le([3]) + le16([0x1001, 0x9128, 0x9153])
        XCTAssertEqual(PTP.supportedOperations(info), [0x1001, 0x9128, 0x9153])
        // Same bytes wrapped in a data container header are unwrapped.
        let wrapped = le([UInt32(info.count + 12)]) + le16([2, 0x1001]) + le([1]) + info
        XCTAssertEqual(PTP.supportedOperations(wrapped), [0x1001, 0x9128, 0x9153])

        // GetEvent: a property change, then a JPEG ObjectAddedEx (handle, storage, format), then the terminator.
        let events = le([12, 0xC189, 0xD1B0]) + le([24, 0xC181, 0x9194_17D2, 0x0001_0001]) + le16([0x3801, 0])
            + le([0]) + le([8, 0])
        let added = PTP.addedObjects(events)
        XCTAssertEqual(added.count, 1)
        XCTAssertEqual(added.first?.handle, 0x9194_17D2)
        XCTAssertEqual(added.first?.format, PTP.formatJPEG)

        // Live view: record header, then the JPEG from its SOI marker.
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0xFF, 0xD9])
        XCTAssertEqual(PTP.liveViewJPEG(le([UInt32(jpeg.count + 8), 1]) + jpeg), jpeg)
        XCTAssertNil(PTP.liveViewJPEG(le([8, 1])))
    }
}
