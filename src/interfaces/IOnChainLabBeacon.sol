// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

/// @title IOnChainLabBeacon
/// @notice Read-only view exposed by the OnChainLab beacon for accounts that
///         need to consult the canonical trusted-attester set at runtime.
/// @dev    The full beacon contract also exposes IBeacon.implementation()
///         and an owner-gated setter; this interface is intentionally
///         narrowed to the surface used by the account during registry
///         attestation checks.
interface IOnChainLabBeacon {
    /// @notice Returns the trusted-attester set and threshold used by every
    ///         OnChainLab account routed through this beacon when calling
    ///         the ERC-7484 registry's external-attesters check overload.
    /// @return attesters Sorted, unique list of trusted attester addresses.
    /// @return threshold Minimum number of valid attestations required.
    function getTrustedAttesters() external view returns (address[] memory attesters, uint256 threshold);
}
