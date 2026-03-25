// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IExecutor} from "src/interfaces/IERC7579Modules.sol";

/// @title MockRevertingExecutor
/// @notice Executor mock whose onInstall always reverts, for testing revert propagation.
contract MockRevertingExecutor is IExecutor {
    error OnInstallReverted(string reason);

    function onInstall(bytes calldata) external payable override {
        revert OnInstallReverted("intentional revert");
    }

    function onUninstall(bytes calldata) external payable override {}

    function isModuleType(uint256 moduleTypeId) external pure override returns (bool) {
        return moduleTypeId == 2;
    }

    function isInitialized(address) external pure override returns (bool) {
        return false;
    }
}
