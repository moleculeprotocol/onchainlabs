// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {EIP712} from "@openzeppelin-contracts-5.6.0/utils/cryptography/EIP712.sol";
import {IValidator} from "src/interfaces/IERC7579Modules.sol";
import {IERC7579Account} from "src/interfaces/IERC7579Account.sol";
import {ExecutorManager} from "src/core/ExecutorManager.sol";
import {SelectorManager} from "src/core/SelectorManager.sol";
import {ValidatorLib} from "src/utils/ValidationTypeLib.sol";
import {ValidationId, ValidationType, ValidationData} from "src/types/Types.sol";
import {PackedUserOperation} from "src/interfaces/PackedUserOperation.sol";
import {
    VALIDATION_MANAGER_STORAGE_SLOT,
    VALIDATION_TYPE_VALIDATOR,
    VALIDATION_TYPE_ROOT,
    MODULE_TYPE_VALIDATOR
} from "src/types/Constants.sol";
import {IOnChainLab} from "src/interfaces/IOnChainLab.sol";

/**
 * ValidationManager inherits from SelectorManager and ExecutorManager to provide
 * integrated module management (in the future). Validators will control selector access through allowedSelectors, and
 * when enabling validators they can install fallback modules (SelectorManager), register executor
 * modules if the fallback is also an executor (ExecutorManager). This unified inheritance will allow
 * validators to manage permissions and selector access in one cohesive system in the future.
 */
abstract contract ValidationManager is EIP712, ExecutorManager, SelectorManager {
    // ============================================================================
    // TYPE DECLARATIONS
    // ============================================================================

    struct ValidationStorage {
        /// @notice Root validator module bound to the account. Set once at initialization
        ///         by `_setRootValidator` and never reassigned thereafter; the binding is
        ///         the canonical signal that the account is initialized.
        ValidationId rootValidator;
    }

    // ============================================================================
    // ERRORS
    // ============================================================================

    /// @notice Custom error for invalid validation type
    /// @dev This error is thrown when the validation type is invalid
    error InvalidValidationType();

    // ============================================================================
    // EXTERNAL FUNCTIONS
    // ============================================================================

    /// @notice Returns the root validator configured for this account.
    function rootValidator() external view returns (ValidationId) {
        return _validationStorage().rootValidator;
    }

    // ============================================================================
    // INTERNAL FUNCTIONS
    // ============================================================================

    /// @notice Sets the root validator for the account
    /// @dev This function sets the root validator for the account and emits an event
    /// @param _rootValidator The new root ValidationId to set
    function _setRootValidator(ValidationId _rootValidator) internal {
        ValidationStorage storage vs = _validationStorage();
        vs.rootValidator = _rootValidator;
        emit IOnChainLab.RootValidatorUpdated(_rootValidator);
    }

    /// @notice Dispatches the validator's onInstall hook and emits the lifecycle event.
    /// @dev Only validator and root validation types are recognised; any other type is a no-op.
    ///      Callers (e.g. `OnChainLab.initialize`) are expected to enforce type expectations
    ///      ahead of this call.
    function _installValidation(ValidationId vId, bytes calldata validatorData) internal {
        ValidationType vType = ValidatorLib.getType(vId);
        if (vType == VALIDATION_TYPE_VALIDATOR || vType == VALIDATION_TYPE_ROOT) {
            IValidator validator = ValidatorLib.getValidator(vId);
            validator.onInstall(validatorData);
            emit IERC7579Account.ModuleInstalled(MODULE_TYPE_VALIDATOR, address(validator));
        }
    }

    /// @notice Dispatches signature validation for a UserOperation to the bound validator.
    /// @dev Forwards the calldata UserOp directly so the per-tx hot path avoids a memory copy.
    ///      Only the root validation type is currently supported; any other type reverts with
    ///      InvalidValidationType.
    function _validateUserOp(ValidationId vId, PackedUserOperation calldata op, bytes32 userOpHash)
        internal
        returns (ValidationData validationData)
    {
        ValidationType vType = ValidatorLib.getType(vId);
        if (vType != VALIDATION_TYPE_ROOT) revert InvalidValidationType();
        validationData = ValidationData.wrap(ValidatorLib.getValidator(vId).validateUserOp(op, userOpHash));
    }

    /**
     * @dev Returns a pointer to the ValidationStorage struct stored at the predefined storage slot.
     *      Allows internal contracts to read and write the account's bound root validator in an
     *      upgrade-safe way. Uses inline assembly to set the storage pointer to the slot defined
     *      by VALIDATION_MANAGER_STORAGE_SLOT.
     * @return state A storage pointer to the ValidationStorage struct at the predefined slot
     */
    function _validationStorage() internal pure returns (ValidationStorage storage state) {
        assembly {
            state.slot := VALIDATION_MANAGER_STORAGE_SLOT
        }
    }
}
