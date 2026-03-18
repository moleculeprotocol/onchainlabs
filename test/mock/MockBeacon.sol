// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

/// @title MockBeacon
/// @notice A configurable mock beacon for testing OnChainLabRouter in isolation.
/// @dev Supports returning a configurable implementation address or reverting on `implementation()` calls.
contract MockBeacon {
    address private _implementation;
    bool private _shouldRevert;

    /// @notice Deploys a mock beacon that returns `impl` from `implementation()`.
    /// @param impl The address to return (can be address(0), an EOA, or a contract).
    constructor(address impl) {
        _implementation = impl;
    }

    /// @notice Toggle revert mode — when enabled, `implementation()` reverts.
    function setRevertMode(bool shouldRevert) external {
        _shouldRevert = shouldRevert;
    }

    /// @notice Update the implementation address returned by `implementation()`.
    function setImplementation(address impl) external {
        _implementation = impl;
    }

    /// @notice Returns the configured implementation address, or reverts in revert mode.
    function implementation() external view returns (address) {
        require(!_shouldRevert, "MockBeacon: forced revert");
        return _implementation;
    }
}
