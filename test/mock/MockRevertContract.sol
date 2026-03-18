// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

/// @title MockRevertContract
/// @notice Reverts with a specific custom error for testing revert data propagation through the router.
contract MockRevertContract {
    error MockError(uint256 code, address sender);

    /// @notice Always reverts with MockError containing the provided code and msg.sender.
    function alwaysReverts(uint256 code) external view {
        revert MockError(code, msg.sender);
    }
}
