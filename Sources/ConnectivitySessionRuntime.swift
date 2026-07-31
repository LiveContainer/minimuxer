//
//  ConnectivitySessionRuntime.swift
//  Minimuxer
//
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import MinimuxerDomain

actor ConnectivitySessionRuntime {
    static let shared = ConnectivitySessionRuntime()

    private var nextGeneration: UInt64 = 0
    private var pairingProtocol: ConnectivitySessionProtocol?
    private var session: ConnectivitySessionState?
    private var startupChildServiceWaiters: [
        UUID: CheckedContinuation<Bool, Never>
    ] = [:]

    private init() {}

    func configure(pairingProtocol: PairingProtocol) async -> UInt64? {
        guard let connectivityProtocol =
                pairingProtocol.connectivitySessionProtocol else {
            self.pairingProtocol = nil
            await stopHeartbeatAndClearSession(reason: "unsupportedPairingProtocol")
            debugLog(
                "[minimuxer] connectivity-session: rejected " +
                "protocol=\(pairingProtocol.rawValue)"
            )
            return nil
        }
        self.pairingProtocol = connectivityProtocol
        return await replaceSession(reason: "configured")
    }

    func tunnelPeerWillChange() async {
        guard pairingProtocol != nil else { return }
        await stopHeartbeatAndClearSession(reason: "tunnelPeerChanging")
    }

    func tunnelPeerDidChange(isAvailable: Bool) async {
        guard pairingProtocol != nil else { return }
        if isAvailable {
            _ = await replaceSession(reason: "tunnelPeerChanged")
        } else if session != nil {
            await stopHeartbeatAndClearSession(reason: "tunnelPeerUnavailable")
        }
    }

    func shutdown() async {
        pairingProtocol = nil
        await stopHeartbeatAndClearSession(reason: "minimuxerStopped")
    }

    func startupChildServiceOperationsAreReady(generation: UInt64) -> Bool {
        guard let session, session.generation == generation else {
            return false
        }
        return session.allowsStartupChildServiceOperations
    }

    func waitForStartupChildServiceOperations() async -> Bool {
        guard pairingProtocol != nil else {
            return false
        }
        if session?.allowsStartupChildServiceOperations == true {
            return true
        }

        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled,
                      self.pairingProtocol != nil else {
                    continuation.resume(returning: false)
                    return
                }
                if self.session?.allowsStartupChildServiceOperations == true {
                    continuation.resume(returning: true)
                    return
                }
                startupChildServiceWaiters[waiterID] = continuation
            }
        } onCancel: {
            Task {
                await self.cancelStartupChildServiceWaiter(id: waiterID)
            }
        }
    }

    func currentGeneration() -> UInt64? {
        session?.generation
    }

    func childServiceOperationsAreReady() -> Bool {
        session?.allowsStartupChildServiceOperations == true
    }

    func revalidateAfterForeground() async {
        guard pairingProtocol != nil else { return }
        _ = await replaceSession(reason: "foregroundRevalidation")
    }

    private func replaceSession(reason: String) async -> UInt64 {
        await HeartbeatService.stop()

        nextGeneration &+= 1
        guard let pairingProtocol else {
            session = nil
            return nextGeneration
        }

        var newSession = ConnectivitySessionState(
            generation: nextGeneration,
            pairingProtocol: pairingProtocol
        )
        let generation = nextGeneration
        if newSession.requiresHeartbeat {
            _ = newSession.claimHeartbeatOwner(for: generation)
        }
        session = newSession
        if newSession.allowsStartupChildServiceOperations {
            resumeStartupChildServiceWaiters(allowingOperations: true)
        }

        debugLog(
            "[minimuxer] connectivity-session: generation=\(nextGeneration) " +
            "protocol=\(pairingProtocol.rawValue) " +
            "reason=\(reason)"
        )

        if newSession.requiresHeartbeat {
            _ = await HeartbeatService.start(
                generation: generation,
                pairingProtocol: pairingProtocol
            ) { event in
                await ConnectivitySessionRuntime.shared.recordHeartbeatEvent(
                    event,
                    generation: generation
                )
            }
        } else {
            debugLog(
                "[minimuxer] connectivity-session: heartbeat not required " +
                "generation=\(generation) protocol=\(pairingProtocol.rawValue)"
            )
        }
        return generation
    }

    private func stopHeartbeatAndClearSession(reason: String) async {
        let generation = session?.generation
        session = nil
        await HeartbeatService.stop()
        if pairingProtocol == nil {
            resumeStartupChildServiceWaiters(allowingOperations: false)
        }
        let generationLabel = generation.map(String.init) ?? "none"
        debugLog(
            "[minimuxer] connectivity-session: stopped " +
            "generation=\(generationLabel) reason=\(reason)"
        )
    }

    private func recordHeartbeatEvent(
        _ event: HeartbeatService.Event,
        generation: UInt64
    ) {
        guard var current = session else { return }

        switch event {
        case .ready:
            guard current.recordHeartbeatReady(for: generation) else { return }
            session = current
            resumeStartupChildServiceWaiters(allowingOperations: true)
            return
        case .disconnected:
            guard current.recordHeartbeatUnavailable(for: generation) else { return }
        case .stopped:
            guard current.recordHeartbeatUnavailable(for: generation) else { return }
            session = current
            return
        }
        session = current
    }

    private func resumeStartupChildServiceWaiters(
        allowingOperations: Bool
    ) {
        let waiters = startupChildServiceWaiters
        startupChildServiceWaiters.removeAll()
        for waiter in waiters.values {
            waiter.resume(returning: allowingOperations)
        }
    }

    private func cancelStartupChildServiceWaiter(id: UUID) {
        guard let waiter = startupChildServiceWaiters.removeValue(
            forKey: id
        ) else {
            return
        }
        waiter.resume(returning: false)
    }
}

private extension PairingProtocol {
    var connectivitySessionProtocol: ConnectivitySessionProtocol? {
        switch self {
        case .lockdown:
            return .lockdown
        case .rppairing:
            return .remotePairing
        case .unknown:
            return nil
        }
    }
}
