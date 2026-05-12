// SPDX-License-Identifier: MIT

pragma solidity ^0.8.33;

import {IExecutor, IModule} from "../interfaces/IERC7579Modules.sol";
import {EXECUTOR_MANAGER_STORAGE_SLOT} from "../types/Constants.sol";

abstract contract ExecutorManager {
    // ============================================================================
    // TYPE DECLARATIONS
    // ============================================================================

    /// @notice Per-executor configuration stored against the account.
    /// @param installed Whether the executor module is currently installed
    ///        for this account.
    /// @param ownerAtInstall Address that owned the bound NFT at the moment
    ///        the executor was installed. Captured so that callers can
    ///        compare against the current owner before honoring an executor
    ///        invocation.
    struct ExecutorConfig {
        bool installed;
        address ownerAtInstall;
    }

    struct ExecutorStorage {
        mapping(IExecutor => ExecutorConfig) executorConfig;
    }

    // ============================================================================
    // EXTERNAL FUNCTIONS
    // ============================================================================

    function executorConfig(IExecutor executor) external view returns (ExecutorConfig memory) {
        return _executorConfig(executor);
    }

    // ============================================================================
    // INTERNAL FUNCTIONS
    // ============================================================================

    /// @dev Installs `executor` and records `ownerAtInstall` so the bound
    ///      account can later refuse executor calls that originate after a
    ///      change in ownership of the underlying NFT.
    function _installExecutor(IExecutor executor, address ownerAtInstall, bytes memory executorData) internal {
        _installExecutorWithoutInit(executor, ownerAtInstall);
        if (executorData.length > 0) {
            (bool success, bytes memory returnData) =
                address(executor).call(abi.encodeWithSelector(IModule.onInstall.selector, executorData));
            if (!success) {
                assembly {
                    revert(add(returnData, 0x20), mload(returnData))
                }
            }
        } else {
            executor.onInstall(executorData);
        }
    }

    function _installExecutorWithoutInit(IExecutor executor, address ownerAtInstall) internal {
        ExecutorConfig storage config = _executorConfig(executor);
        config.installed = true;
        config.ownerAtInstall = ownerAtInstall;
    }

    function _executorConfig(IExecutor executor) internal view returns (ExecutorConfig storage config) {
        ExecutorStorage storage es;
        bytes32 slot = EXECUTOR_MANAGER_STORAGE_SLOT;
        assembly {
            es.slot := slot
        }
        config = es.executorConfig[executor];
    }

    /// @dev Resets every field on the executor's config so a subsequent
    ///      reinstall captures a fresh owner snapshot rather than reusing
    ///      a stale one from a previous installation.
    function _clearExecutorData(IExecutor executor) internal {
        ExecutorConfig storage config = _executorConfig(executor);
        config.installed = false;
        config.ownerAtInstall = address(0);
    }
}
