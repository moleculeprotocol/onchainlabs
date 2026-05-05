// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IModule} from "../interfaces/IERC7579Modules.sol";
import {CallType, CallerPolicy} from "../types/Types.sol";
import {SELECTOR_MANAGER_STORAGE_SLOT, CALLTYPE_SINGLE, CALLTYPE_DELEGATECALL} from "../types/Constants.sol";
import {ModuleLib} from "../utils/ModuleLib.sol";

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
    // EVENTS
    // ============================================================================

    /// @notice Emitted when a fallback selector is installed.
    event FallbackSelectorInstalled(
        bytes4 indexed selector, address indexed module, CallType callType, CallerPolicy callerPolicy
    );

    /// @notice Emitted when a fallback selector is uninstalled.
    event FallbackSelectorUninstalled(bytes4 indexed selector, address indexed module);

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
        // Capture the prior module before overwriting so the displaced module
        // is notified and the uninstall event is emitted in lockstep with the
        // new install. Mirrors the legitimate uninstall path, including its
        // rule of skipping the onUninstall callback for non-SINGLE modules
        // (those run in the account's storage context and have no separate
        // state to deinitialize). The callback uses ExcessivelySafeCall so a
        // misbehaving displaced module cannot block the rebind.
        address displaced = ss.module;
        CallType displacedCallType = ss.callType;
        if (displaced != address(0)) {
            _clearSelectorData(selector);
            if (displacedCallType == CALLTYPE_SINGLE) {
                ModuleLib.uninstallModule(displaced, bytes(""));
            }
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
        emit FallbackSelectorInstalled(selector, module, callType, callerPolicy);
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
        if (target != address(0)) {
            emit FallbackSelectorUninstalled(selector, target);
        }
    }
}
