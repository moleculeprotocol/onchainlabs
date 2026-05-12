// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {UpgradeableBeacon} from "@openzeppelin-contracts-5.6.0/proxy/beacon/UpgradeableBeacon.sol";
import {IOnChainLabBeacon} from "src/interfaces/IOnChainLabBeacon.sol";

/// @title OnChainLabBeacon
/// @notice Beacon controlling the active implementation for all OnChainLab
///         ERC-6551+4337 accounts routed via the OnChainLabRouter, and the
///         canonical source of the trusted-attester set those accounts
///         consult during ERC-7484 attestation checks.
/// @dev    Owned by protocol governance (multisig / timelock). The
///         implementation pointer is inherited from `UpgradeableBeacon`;
///         the trusted-attester set is owner-gated state added on top.
contract OnChainLabBeacon is UpgradeableBeacon, IOnChainLabBeacon {
    // ============================================================================
    // STATE VARIABLES
    // ============================================================================

    /// @notice Sorted, unique attester addresses trusted by every OnChainLab
    ///         account routed through this beacon.
    /// @dev    Stored privately so callers always go through the audited
    ///         getter, which returns the array as a memory copy.
    address[] private _trustedAttesters;

    /// @notice Minimum number of valid attestations required for a module
    ///         to pass an attestation check.
    uint256 private _trustedAttesterThreshold;

    // ============================================================================
    // EVENTS
    // ============================================================================

    /// @notice Emitted when the beacon owner replaces the trusted-attester set.
    /// @param attesters Sorted, unique attester addresses now in effect.
    /// @param threshold Minimum number of valid attestations required.
    event TrustedAttestersUpdated(address[] attesters, uint256 threshold);

    // ============================================================================
    // ERRORS
    // ============================================================================

    /// @notice Thrown when the proposed attester list is empty or not strictly
    ///         ascending without duplicates.
    error InvalidTrustedAttesters();

    /// @notice Thrown when the proposed threshold is zero or exceeds the
    ///         length of the attester list.
    error InvalidTrustedAttesterThreshold();

    // ============================================================================
    // CONSTRUCTOR
    // ============================================================================

    /// @param initialImplementation The first OnChainLab implementation to
    ///        which proxy accounts will delegate. May be upgraded later by
    ///        the beacon owner.
    /// @param initialOwner Beacon governance address (multisig / timelock).
    constructor(address initialImplementation, address initialOwner)
        UpgradeableBeacon(initialImplementation, initialOwner)
    {}

    // ============================================================================
    // EXTERNAL FUNCTIONS — Owner-gated mutations
    // ============================================================================

    /// @notice Replaces the trusted-attester set used by every account routed
    ///         through this beacon.
    /// @dev    Restricted to the beacon owner. The list must be strictly
    ///         ascending with no duplicates so the registry's external
    ///         attester check can rely on canonical ordering.
    /// @param attesters Sorted, unique attester addresses.
    /// @param threshold Minimum number of valid attestations required
    ///        (must satisfy 1 <= threshold <= attesters.length).
    function setTrustedAttesters(address[] calldata attesters, uint256 threshold) external onlyOwner {
        // Reject empty lists outright so the registry never receives a
        // configuration that would render every module check trivially
        // unsatisfiable or trivially satisfiable.
        if (attesters.length == 0) revert InvalidTrustedAttesters();
        if (threshold == 0 || threshold > attesters.length) revert InvalidTrustedAttesterThreshold();

        // Walk the list to enforce strict ascending order, which doubles as
        // a uniqueness check.
        for (uint256 i = 1; i < attesters.length; i++) {
            if (attesters[i] <= attesters[i - 1]) revert InvalidTrustedAttesters();
        }

        _trustedAttesters = attesters;
        _trustedAttesterThreshold = threshold;
        emit TrustedAttestersUpdated(attesters, threshold);
    }

    // ============================================================================
    // EXTERNAL FUNCTIONS — Read-only views
    // ============================================================================

    /// @inheritdoc IOnChainLabBeacon
    function getTrustedAttesters() external view returns (address[] memory attesters, uint256 threshold) {
        attesters = _trustedAttesters;
        threshold = _trustedAttesterThreshold;
    }
}
