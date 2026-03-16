// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IModule} from "../interfaces/IERC7579Modules.sol";
import {IERC7579Account} from "../interfaces/IERC7579Account.sol";
import {CallType, CallerPolicy} from "../types/Types.sol";
import {
    SELECTOR_MANAGER_STORAGE_SLOT,
    CALLTYPE_SINGLE,
    CALLTYPE_DELEGATECALL,
    MODULE_TYPE_FALLBACK
} from "../types/Constants.sol";

abstract contract SelectorManager {
    // ============================================================================
    // TYPE DECLARATIONS
    // ============================================================================

    struct SelectorConfig {
        address module; // 20 bytes for fallback module address
        CallType callType; // 1 byte for call type (0x00 = CALLTYPE_SINGLE, 0xff = CALLTYPE_DELEGATECALL)
        CallerPolicy callerPolicy; // Access policy enforced at dispatch time.
    }

    struct SelectorStorage {
        mapping(bytes4 => SelectorConfig) selectorConfig;
    }

    // ============================================================================
    // ERRORS
    // ============================================================================

    error InvalidCallType();
    error InvalidCallerPolicy();
    error SelectorAlreadyAssigned();

    // ============================================================================
    // EXTERNAL FUNCTIONS
    // ============================================================================

    function selectorConfig(bytes4 selector) external view returns (SelectorConfig memory) {
        return _selectorConfig(selector);
    }

    // ============================================================================
    // INTERNAL FUNCTIONS
    // ============================================================================

    function _installSelector(
        bytes4 selector,
        address module,
        CallType callType,
        CallerPolicy callerPolicy,
        bytes memory selectorData,
        bool overwrite
    ) internal {
        if (callerPolicy != CallerPolicy.ENTRYPOINT_ONLY) {
            revert InvalidCallerPolicy();
        }
        // Get the selector config storage object for the given selector
        SelectorConfig storage ss = _selectorStorage().selectorConfig[selector];
        if (!overwrite && ss.module != address(0)) {
            revert SelectorAlreadyAssigned();
        }
        if (callType == CALLTYPE_SINGLE) {
            IModule(module).onInstall(selectorData);
        } else if (callType != CALLTYPE_DELEGATECALL) {
            // No need to call onInstall for delegatecall because it will be operating in the context of the Lab's storage
            revert InvalidCallType();
        }
        // Store the selector config values
        ss.module = module;
        ss.callType = callType;
        ss.callerPolicy = callerPolicy;
        emit IERC7579Account.ModuleInstalled(MODULE_TYPE_FALLBACK, module);
    }

    function _selectorConfig(bytes4 selector) internal view returns (SelectorConfig storage config) {
        config = _selectorStorage().selectorConfig[selector];
    }

    function _selectorStorage() internal pure returns (SelectorStorage storage ss) {
        bytes32 slot = SELECTOR_MANAGER_STORAGE_SLOT;
        assembly {
            ss.slot := slot
        }
    }

    function _clearSelectorData(bytes4 selector) internal returns (address target, CallType callType) {
        SelectorConfig storage ss = _selectorConfig(selector);
        target = ss.module;
        callType = ss.callType;
        ss.module = address(0);
        ss.callType = CallType.wrap(bytes1(0x00));
    }
}
