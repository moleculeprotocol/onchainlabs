// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

/// @title MockLargeReturnContract
/// @notice Returns a large bytes payload for testing assembly returndatacopy in the router.
contract MockLargeReturnContract {
    /// @notice Returns a deterministic ~10KB bytes payload.
    function largeReturn() external pure returns (bytes memory) {
        bytes memory data = new bytes(10240);
        for (uint256 i = 0; i < 10240; i++) {
            data[i] = bytes1(uint8(i % 256));
        }
        return data;
    }
}
