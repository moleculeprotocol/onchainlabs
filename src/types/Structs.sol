// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {CallType, CallerPolicy} from "./Types.sol";

/// @notice Typed payload used to install an executor module.
/// @dev `executorData` is forwarded as-is to the module `onInstall` callback.
struct InstallExecutorData {
    bytes executorData;
}

/// @notice Typed payload used to install a fallback selector module.
/// @dev This structure is decoded with `abi.decode` in `installModule`.
struct InstallFallbackData {
    bytes4 selector;
    CallType callType;
    CallerPolicy callerPolicy;
    bool overwrite;
    bytes selectorData;
}
