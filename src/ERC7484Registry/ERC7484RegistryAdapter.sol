// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IERC7484Registry} from "src/interfaces/IERC7484Registry.sol";

/**
 * @title RegistryAdapter
 */
abstract contract ERC7484RegistryAdapter {
    // ============================================================================
    // STATE VARIABLES
    // ============================================================================

    IERC7484Registry public registry;

    // ============================================================================
    // EVENTS
    // ============================================================================

    event RegistryConfigured(address indexed registry);

    // ============================================================================
    // ERRORS
    // ============================================================================

    error InvalidConfig();

    // ============================================================================
    // INTERNAL FUNCTIONS
    // ============================================================================

    function setRegistry(IERC7484Registry _registry, address[] calldata attesters, uint8 threshold) internal {
        if (address(_registry) == address(0)) revert InvalidConfig();
        if (attesters.length == 0) revert InvalidConfig();
        if (threshold == 0) revert InvalidConfig();
        registry = _registry;
        registry.trustAttesters(threshold, attesters);
        emit RegistryConfigured(address(registry));
    }
}
