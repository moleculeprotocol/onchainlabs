// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IFallback} from "src/interfaces/IERC7579Modules.sol";

/// @title MockDelegatecallTarget
/// @notice Minimal fallback module for delegatecall storage mutation testing.
/// @dev Writes to a deterministic storage slot so tests can verify writes land on the account.
contract MockDelegatecallTarget is IFallback {
    /// @dev Deterministic slot used for testing: keccak256("mock.delegatecall.test.slot") - 1
    bytes32 public constant TEST_SLOT = 0x48d5a4be723740db3c7d7bcf22a1e35fc75a5e60ca18e6a6a5c4c09a97efe3f5;

    mapping(address => bytes) public data;

    function onInstall(bytes calldata _data) external payable override {
        data[msg.sender] = _data;
    }

    function onUninstall(bytes calldata) external payable override {
        delete data[msg.sender];
    }

    function isModuleType(uint256 moduleTypeId) external pure override returns (bool) {
        return moduleTypeId == 3;
    }

    function isInitialized(address smartAccount) external view override returns (bool) {
        return data[smartAccount].length > 0;
    }

    /// @notice Writes a value to the deterministic test slot.
    /// @dev When called via delegatecall, writes to the caller's (account's) storage.
    function writeSlot(uint256 value) external {
        assembly {
            // TEST_SLOT constant
            sstore(0x48d5a4be723740db3c7d7bcf22a1e35fc75a5e60ca18e6a6a5c4c09a97efe3f5, value)
        }
    }

    /// @notice Reads the test slot value.
    function readSlot() external view returns (uint256 value) {
        assembly {
            value := sload(0x48d5a4be723740db3c7d7bcf22a1e35fc75a5e60ca18e6a6a5c4c09a97efe3f5)
        }
    }

    /// @notice Always reverts — for testing revert propagation through delegatecall.
    function alwaysReverts() external pure {
        revert("delegatecall revert test");
    }
}
