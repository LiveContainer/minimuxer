//
//  HeartbeatService.swift
//  Minimuxer
//
//  Original Rust Implementation by @jkcoxson
//  Swift Port created by Magesh K on 02/03/26.
//

import Foundation
import MinimuxerDomain

final internal class HeartbeatService {
    enum Event: Sendable {
        case ready
        case disconnected
        case stopped
    }

    private actor MutableState {
        private var generation: UInt64?
        private var task: Task<Void, Never>?

        func start(
            generation: UInt64,
            operation: @escaping @Sendable () async -> Void
        ) -> Bool {
            guard task == nil else { return false }
            self.generation = generation
            task = Task.detached(priority: .background) {
                await operation()
            }
            return true
        }

        func taskToStop() -> Task<Void, Never>? {
            task?.cancel()
            return task
        }

        func finish(generation: UInt64) {
            guard self.generation == generation else { return }
            self.generation = nil
            task = nil
        }
    }

    private static let state = MutableState()

    @discardableResult
    static func start(
        generation: UInt64,
        pairingProtocol: ConnectivitySessionProtocol,
        eventSink: @escaping @Sendable (Event) async -> Void
    ) async -> Bool {
        guard pairingProtocol.requiresHeartbeat else {
            debugLog(
                "[minimuxer] heartbeat-task: rejected for protocol=" +
                "\(pairingProtocol.rawValue) generation=\(generation)"
            )
            return false
        }

        let started = await state.start(generation: generation) {
            verboseLog(
                "[minimuxer] heartbeat-task: started " +
                "generation=\(generation) " +
                "protocol=\(pairingProtocol.rawValue)"
            )
            await heartbeatLoop(
                generation: generation,
                pairingProtocol: pairingProtocol,
                eventSink: eventSink
            )
            await eventSink(.stopped)
            await state.finish(generation: generation)
            verboseLog(
                "[minimuxer] heartbeat-task: stopped " +
                "generation=\(generation) " +
                "protocol=\(pairingProtocol.rawValue)"
            )
        }

        if started {
            verboseLog(
                "[minimuxer] Starting heartbeat task for " +
                "generation=\(generation) " +
                "protocol=\(pairingProtocol.rawValue)"
            )
        } else {
            verboseLog("[minimuxer] Heartbeat owner already active; ignored generation=\(generation)")
        }
        return started
    }

    static func stop() async {
        guard let task = await state.taskToStop() else { return }
        await task.value
        verboseLog("[minimuxer] HeartbeatService stop completed")
    }

    private static func heartbeatLoop(
        generation: UInt64,
        pairingProtocol: ConnectivitySessionProtocol,
        eventSink: @escaping @Sendable (Event) async -> Void
    ) async {
        var lastMessage: String?

        func logIfNeeded(_ message: String, isVerbose: Bool = false) {
            guard message != lastMessage else { return }
            if isVerbose {
                verboseLog(
                    "[minimuxer] heartbeat-task: \(message) " +
                    "generation=\(generation) " +
                    "protocol=\(pairingProtocol.rawValue)"
                )
            } else {
                debugLog(
                    "[minimuxer] heartbeat-task: \(message) " +
                    "generation=\(generation) " +
                    "protocol=\(pairingProtocol.rawValue)"
                )
            }
            lastMessage = message
        }

        while !Task.isCancelled &&
                pairingProtocol.heartbeatRequiresLocalUsbmuxd &&
                !MuxerService.isListening {
            logIfNeeded("waitingForUsbmuxd", isVerbose: true)
            do {
                try await Task.sleep(nanoseconds: MinimuxerConstants.heartbeatSleepNs)
            } catch {
                return
            }
        }
        guard !Task.isCancelled else { return }
        if pairingProtocol.heartbeatRequiresLocalUsbmuxd {
            verboseLog(
                "[minimuxer] heartbeat-task: usbmuxdReady " +
                "generation=\(generation)"
            )
        }

        var wasReady = false
        var hasEverBeenReady = false

        while !Task.isCancelled {
            if pairingProtocol.heartbeatRequiresLocalUsbmuxd &&
                !MuxerService.isListening {
                logIfNeeded("waitingForUsbmuxd", isVerbose: true)
                if wasReady {
                    wasReady = false
                    await eventSink(.disconnected)
                }
                do {
                    try await Task.sleep(nanoseconds: MinimuxerConstants.heartbeatSleepNs)
                } catch {
                    return
                }
                continue
            }

            let client: OpaquePointer
            do {
                client = try IdeviceGateway.shared.connectHeartbeat()
                lastMessage = nil
                verboseLog(
                    "[minimuxer] heartbeat-task: connected " +
                    "generation=\(generation) " +
                    "protocol=\(pairingProtocol.rawValue)"
                )
            } catch {
                logIfNeeded(
                    "connectFailed error=\(error.localizedDescription)"
                )
                await sleepBeforeReconnect()
                continue
            }

            var receiveTimeout = HeartbeatTiming.initialReceiveTimeoutSeconds
            do {
                while !Task.isCancelled {
                    let requestedInterval = try IdeviceGateway.shared.exchangeHeartbeat(
                        client: client,
                        interval: receiveTimeout
                    )
                    receiveTimeout = HeartbeatTiming.receiveTimeoutSeconds(
                        forRequestedInterval: requestedInterval
                    )
                    if !wasReady {
                        wasReady = true
                        lastMessage = nil
                        let readinessEvent = hasEverBeenReady
                            ? "reconnected"
                            : "ready"
                        hasEverBeenReady = true
                        debugLog(
                            "[minimuxer] heartbeat-task: marcoReceived poloSent " +
                            "\(readinessEvent) generation=\(generation) " +
                            "protocol=\(pairingProtocol.rawValue) " +
                            "nextInterval=\(requestedInterval) " +
                            "receiveTimeout=\(receiveTimeout)"
                        )
                        await eventSink(.ready)
                    }
                }
            } catch {
                logIfNeeded(
                    "serviceDisconnected error=\(error.localizedDescription)"
                )
                if wasReady {
                    wasReady = false
                    await eventSink(.disconnected)
                }
            }

            IdeviceGateway.shared.disconnectHeartbeat(client)
            guard !Task.isCancelled else { return }
            await sleepBeforeReconnect()
        }
    }

    private static func sleepBeforeReconnect() async {
        try? await Task.sleep(
            nanoseconds: MinimuxerConstants.heartbeatSleepNs
        )
    }
}
