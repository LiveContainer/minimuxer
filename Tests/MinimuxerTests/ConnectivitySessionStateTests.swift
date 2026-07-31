import XCTest
import MinimuxerDomain

final class ConnectivitySessionStateTests: XCTestCase {
    func testOnlyLockdownRequiresSessionHeartbeat() {
        let lockdownSession = ConnectivitySessionState(
            generation: 1,
            pairingProtocol: .lockdown
        )
        let remotePairingSession = ConnectivitySessionState(
            generation: 2,
            pairingProtocol: .remotePairing
        )

        XCTAssertTrue(lockdownSession.requiresHeartbeat)
        XCTAssertFalse(remotePairingSession.requiresHeartbeat)
    }

    func testOnlyLockdownHeartbeatWaitsForLocalUsbmuxd() {
        let lockdownSession = ConnectivitySessionState(
            generation: 3,
            pairingProtocol: .lockdown
        )
        let remotePairingSession = ConnectivitySessionState(
            generation: 4,
            pairingProtocol: .remotePairing
        )

        XCTAssertTrue(lockdownSession.heartbeatRequiresLocalUsbmuxd)
        XCTAssertFalse(remotePairingSession.heartbeatRequiresLocalUsbmuxd)
    }

    func testLockdownClaimsOnlyOneHeartbeatOwner() {
        var session = ConnectivitySessionState(
            generation: 7,
            pairingProtocol: .lockdown
        )

        XCTAssertTrue(session.claimHeartbeatOwner(for: 7))
        XCTAssertFalse(session.claimHeartbeatOwner(for: 7))
    }

    func testRemotePairingDoesNotClaimHeartbeatOwner() {
        var session = ConnectivitySessionState(
            generation: 8,
            pairingProtocol: .remotePairing
        )

        XCTAssertFalse(session.claimHeartbeatOwner(for: 8))
        XCTAssertNil(session.heartbeatOwnerGeneration)
    }

    func testStaleHeartbeatUpdateDoesNotChangeCurrentSessionReadiness() {
        var session = ConnectivitySessionState(
            generation: 7,
            pairingProtocol: .lockdown
        )
        XCTAssertTrue(session.claimHeartbeatOwner(for: 7))

        XCTAssertFalse(session.recordHeartbeatReady(for: 6))
        XCTAssertFalse(session.heartbeatReady)
    }

    func testHeartbeatLossRevokesStartupChildServiceReadiness() {
        var session = ConnectivitySessionState(
            generation: 11,
            pairingProtocol: .lockdown
        )
        XCTAssertTrue(session.claimHeartbeatOwner(for: 11))
        XCTAssertTrue(session.recordHeartbeatReady(for: 11))
        XCTAssertTrue(session.allowsStartupChildServiceOperations)

        XCTAssertTrue(session.recordHeartbeatUnavailable(for: 11))
        XCTAssertFalse(session.heartbeatReady)
        XCTAssertFalse(session.allowsStartupChildServiceOperations)
    }

    func testLockdownDefersStartupChildServicesUntilHeartbeatReady() {
        let generation: UInt64 = 15
        var session = ConnectivitySessionState(
            generation: generation,
            pairingProtocol: .lockdown
        )
        XCTAssertTrue(session.claimHeartbeatOwner(for: generation))

        XCTAssertFalse(session.allowsStartupChildServiceOperations)

        XCTAssertTrue(session.recordHeartbeatReady(for: generation))
        XCTAssertTrue(session.allowsStartupChildServiceOperations)
    }

    func testRemotePairingAllowsStartupChildServicesWithoutHeartbeat() {
        let session = ConnectivitySessionState(
            generation: 16,
            pairingProtocol: .remotePairing
        )

        XCTAssertFalse(session.requiresHeartbeat)
        XCTAssertTrue(session.allowsStartupChildServiceOperations)
    }
}
