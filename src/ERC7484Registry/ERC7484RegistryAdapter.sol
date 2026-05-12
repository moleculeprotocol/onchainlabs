// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IERC7484Registry} from "src/interfaces/IERC7484Registry.sol";

/**
 * @title RegistryAdapter
 * @notice Stores the ERC-7484 registry address used by the inheriting account
 *         when performing module attestation checks. The trusted-attester set
 *         is sourced separately by the account at call time and is not
 *         stored against this adapter or against the registry's per-account
 *         slot.
 */
abstract contract ERC7484RegistryAdapter {
    // ============================================================================
    // STATE VARIABLES
    // ============================================================================

    /// @notice Address of the ERC-7484 registry that records module
    ///         attestations. Read by the inheriting account when performing
    ///         the external-attesters check overload.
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

    /// @dev Stores the registry address. Intentionally avoids writing any
    ///      per-account configuration into the registry itself: the trusted
    ///      attester set used by checks is sourced from elsewhere at call
    ///      time, so the account never relies on a registry-side slot it
    ///      could later mutate via execute().
    function setRegistry(IERC7484Registry _registry) internal {
        if (address(_registry) == address(0)) revert InvalidConfig();
        registry = _registry;
        emit RegistryConfigured(address(registry));
    }
}
