// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {UpgradeableBeacon} from "@openzeppelin-contracts-5.5.0/proxy/beacon/UpgradeableBeacon.sol";

/// @title OnChainLabBeacon
/// @notice Beacon controlling the active implementation for all OnChainLab
///         ERC-6551+4337 accounts routed via the OnChainLabRouter.
/// @dev Owned by protocol governance (multisig / timelock).
contract OnChainLabBeacon is UpgradeableBeacon {
    // ============================================================================
    // CONSTRUCTOR
    // ============================================================================

    constructor(address initialImplementation, address initialOwner)
        UpgradeableBeacon(initialImplementation, initialOwner)
    {}
}
