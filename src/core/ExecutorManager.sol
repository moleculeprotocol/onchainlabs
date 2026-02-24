// SPDX-License-Identifier: MIT

pragma solidity ^0.8.33;

import {IExecutor, IModule} from "../interfaces/IERC7579Modules.sol";
import {IERC7579Account} from "../interfaces/IERC7579Account.sol";
import {EXECUTOR_MANAGER_STORAGE_SLOT, MODULE_TYPE_EXECUTOR} from "../types/Constants.sol";

abstract contract ExecutorManager {
    // ============================================================================
    // TYPE DECLARATIONS
    // ============================================================================

    struct ExecutorConfig {
        bool installed;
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

    function _installExecutor(IExecutor executor, bytes memory executorData) internal {
        _installExecutorWithoutInit(executor);
        if (executorData.length > 0) {
            (bool success,) = address(executor).call(abi.encodeWithSelector(IModule.onInstall.selector, executorData)); // ignore the return value
        } else {
            executor.onInstall(executorData);
        }
    }

    function _installExecutorWithoutInit(IExecutor executor) internal {
        ExecutorConfig storage config = _executorConfig(executor);
        config.installed = true;
        emit IERC7579Account.ModuleInstalled(MODULE_TYPE_EXECUTOR, address(executor));
    }

    function _executorConfig(IExecutor executor) internal view returns (ExecutorConfig storage config) {
        ExecutorStorage storage es;
        bytes32 slot = EXECUTOR_MANAGER_STORAGE_SLOT;
        assembly {
            es.slot := slot
        }
        config = es.executorConfig[executor];
    }

    function _clearExecutorData(IExecutor executor) internal {
        ExecutorConfig storage config = _executorConfig(executor);
        config.installed = false;
    }
}
