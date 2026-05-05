// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {OnChainLab} from "src/OnChainLab.sol";
import {IEntryPoint} from "src/interfaces/IEntryPoint.sol";
import {ExecLib} from "src/utils/ExecLib.sol";

/// @title MockUpgradedOnChainLab
/// @notice A mock upgraded implementation for testing beacon upgrade functionality
/// @dev This contract extends OnChainLab and adds a new function to verify upgrades work correctly
///      The key requirement is that storage layout must be compatible (same variables in same slots)
contract MockUpgradedOnChainLab is OnChainLab {
    /// @notice A new function added in the upgrade to verify the upgrade worked
    /// @dev This function doesn't exist in the original implementation
    /// @return A version string indicating this is the upgraded version
    function getVersion() external pure returns (string memory) {
        return "v2.0.0-upgraded";
    }

    /// @notice A new state variable to test storage layout compatibility
    /// @dev This is safe to add because it comes after all existing storage variables
    ///      Solidity storage layout appends new variables at the end
    uint256 public upgradeVersion;

    /// @notice Constructor that matches the original OnChainLab constructor
    /// @dev Must match the original constructor signature exactly for upgrade compatibility
    /// @param _entrypoint The EntryPoint contract address
    /// @param rootValidator The root validator address
    /// @param _beacon The beacon address that supplies the trusted-attester set
    constructor(IEntryPoint _entrypoint, address rootValidator, address _beacon)
        OnChainLab(_entrypoint, rootValidator, _beacon)
    {}

    /// @notice Override execute to add upgrade verification
    /// @dev This demonstrates that upgraded logic can be used while maintaining compatibility
    ///      We override the ERC-6551 execute function (4 parameters) to add upgrade tracking
    ///      Note: We duplicate the parent logic here since super.execute() has inheritance complexity
    function execute(address to, uint256 value, bytes calldata data, uint8 operation)
        external
        payable
        override(OnChainLab)
        onlyEntryPointOrOwner
        returns (bytes memory result)
    {
        // Duplicate parent logic to maintain compatibility
        // This is the same as the parent execute() but with upgrade tracking
        require(operation == 0, "only call operations are supported");

        state++;

        // Execute the call
        result = ExecLib.execute(to, value, data);

        // Increment upgrade version to track that upgraded code executed
        upgradeVersion++;
    }
}

