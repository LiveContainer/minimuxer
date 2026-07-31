//
//  ConnectivitySessionState.swift
//  MinimuxerDomain
//
//  Copyright © 2026 SideStore. All rights reserved.
//

public enum ConnectivitySessionProtocol: String, Codable, Sendable {
    case lockdown
    case remotePairing = "remotePairing"

    public var requiresHeartbeat: Bool {
        self == .lockdown
    }

    public var heartbeatRequiresLocalUsbmuxd: Bool {
        requiresHeartbeat
    }
}

public struct ConnectivitySessionState: Sendable {
    public let generation: UInt64
    public let pairingProtocol: ConnectivitySessionProtocol
    public private(set) var heartbeatOwnerGeneration: UInt64?
    public private(set) var heartbeatReady: Bool

    public init(
        generation: UInt64,
        pairingProtocol: ConnectivitySessionProtocol
    ) {
        self.generation = generation
        self.pairingProtocol = pairingProtocol
        self.heartbeatOwnerGeneration = nil
        self.heartbeatReady = false
    }

    public var requiresHeartbeat: Bool {
        pairingProtocol.requiresHeartbeat
    }

    public var heartbeatRequiresLocalUsbmuxd: Bool {
        pairingProtocol.heartbeatRequiresLocalUsbmuxd
    }

    public var allowsStartupChildServiceOperations: Bool {
        return !requiresHeartbeat || heartbeatReady
    }

    public mutating func claimHeartbeatOwner(for generation: UInt64) -> Bool {
        guard requiresHeartbeat,
              generation == self.generation,
              heartbeatOwnerGeneration == nil else {
            return false
        }
        heartbeatOwnerGeneration = generation
        return true
    }

    @discardableResult
    public mutating func recordHeartbeatReady(for generation: UInt64) -> Bool {
        guard generation == self.generation,
              heartbeatOwnerGeneration == generation else {
            return false
        }
        heartbeatReady = true
        return true
    }

    @discardableResult
    public mutating func recordHeartbeatUnavailable(for generation: UInt64) -> Bool {
        guard generation == self.generation else {
            return false
        }
        heartbeatReady = false
        return true
    }
}
