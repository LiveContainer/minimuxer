import XCTest
import MinimuxerDomain

final class HeartbeatTimingTests: XCTestCase {
    func testReceiveTimeoutKeepsMarginBeyondDeviceInterval() {
        XCTAssertEqual(
            HeartbeatTiming.receiveTimeoutSeconds(
                forRequestedInterval: 10
            ),
            15
        )
    }

    func testReceiveTimeoutSaturatesOnOverflow() {
        XCTAssertEqual(
            HeartbeatTiming.receiveTimeoutSeconds(
                forRequestedInterval: UInt64.max
            ),
            UInt64.max
        )
    }
}
