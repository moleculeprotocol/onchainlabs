// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {EIP712} from "@openzeppelin-contracts-5.6.0/utils/cryptography/EIP712.sol";
import {IValidator} from "src/interfaces/IERC7579Modules.sol";
import {IERC7579Account} from "src/interfaces/IERC7579Account.sol";
import {ExecutorManager} from "src/core/ExecutorManager.sol";
import {SelectorManager} from "src/core/SelectorManager.sol";
import {ValidatorLib} from "src/utils/ValidationTypeLib.sol";
import {ValidationId, ValidationType, ValidationMode, ValidationData} from "src/types/Types.sol";
import {PackedUserOperation} from "src/interfaces/PackedUserOperation.sol";
import {
    VALIDATION_MANAGER_STORAGE_SLOT,
    VALIDATION_TYPE_VALIDATOR,
    VALIDATION_TYPE_ROOT,
    VALIDATION_TYPE_PERMISSION,
    MODULE_TYPE_VALIDATOR,
    MAX_NONCE_INCREMENT_SIZE
} from "src/types/Constants.sol";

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

    struct ValidationConfig {
        /// @notice Installation nonce for this validator/permission module (not related tx nonces). Used to track validator versions
        //         and enable revocation. When a nonce is invalidated via `invalidateNonce()`, all validators
        //         with nonces less than the invalidated nonce become unusable. Must equal `currentNonce` at
        //         installation time. Root validator nonces are not checked during validation.
        uint32 nonce; // 4bytes
    }

    struct ValidationStorage {
        /// @notice Root validator module that is always installed and cannot be uninstalled.
        ///         This is the default validator that is used to validate all transactions.
        ValidationId rootValidator;
        /// @notice Current validator nonce for the account (not related to tx nonces)
        uint32 currentNonce;
        /// @notice Minimum valid nonce for the account (not related to tx nonces)
        uint32 validNonceFrom;
        /// @notice Configuration for each validator/permission module.
        mapping(ValidationId => ValidationConfig) validationConfig;
    }

    // ============================================================================
    // EVENTS
    // ============================================================================

    event RootValidatorUpdated(ValidationId rootValidator);
    event NonceInvalidated(uint32 newNonce);

    // ============================================================================
    // ERRORS
    // ============================================================================

    /// @notice Custom error for invalid nonce
    /// @dev This error is thrown when the nonce is invalid
    error InvalidNonce();
    error NonceInvalidationError();

    /// @notice Custom error for invalid validation type
    /// @dev This error is thrown when the validation type is invalid
    error InvalidValidationType();

    // ============================================================================
    // EXTERNAL FUNCTIONS
    // ============================================================================

    function rootValidator() external view returns (ValidationId) {
        return _validationStorage().rootValidator;
    }

    function currentNonce() external view returns (uint32) {
        return _validationStorage().currentNonce;
    }

    function validNonceFrom() external view returns (uint32) {
        return _validationStorage().validNonceFrom;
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
        emit RootValidatorUpdated(_rootValidator);
    }

    function _installValidation(
        ValidationId vId,
        ValidationConfig memory config,
        bytes calldata validatorData
    ) internal {
        ValidationStorage storage state = _validationStorage();
        if (state.validationConfig[vId].nonce == state.currentNonce) {
            // Only increment the nonce if it is the same as the current nonce
            unchecked {
                state.currentNonce++;
            }
        }
        // Since we are installing a new validator, the nonce must be the same as the current nonce.
        // Also, the nonce that is already stored in the account for this validator should be less than the new nonce.
        // If this validator has never been installed before, then the nonce that is already stored in the account for this validator will be 0 (since 0 is the default null value for uint32)
        if (state.currentNonce != config.nonce || state.validationConfig[vId].nonce >= config.nonce) {
            revert InvalidNonce();
        }
        // Store the new validator config for this validator
        state.validationConfig[vId] = config;
        ValidationType vType = ValidatorLib.getType(vId);
        if (vType == VALIDATION_TYPE_VALIDATOR || vType == VALIDATION_TYPE_ROOT) {
            // If the validatorType is validator or root, install the validator
            // Get the address of the validator from the ValidationId
            IValidator validator = ValidatorLib.getValidator(vId);
            validator.onInstall(validatorData);
            emit IERC7579Account.ModuleInstalled(MODULE_TYPE_VALIDATOR, address(validator));
        } else if (vType == VALIDATION_TYPE_PERMISSION) {
            // If the validator is a permission, install the permission
            // PLACEHOLDER: Call `_installPermission` function to install the permission
        }
    }

    /// @notice Invalidates validator nonces below `nonce`.
    /// @dev Allows raising the validity floor independently of current install cursor.
    function _invalidateNonce(uint32 nonce) internal {
        ValidationStorage storage state = _validationStorage();
        // As a precaution, cast to uint256 so `currentNonce + MAX_NONCE_INCREMENT_SIZE` cannot overflow at uint32 max.
        if (uint256(state.currentNonce) + uint256(MAX_NONCE_INCREMENT_SIZE) < uint256(nonce)) {
            revert NonceInvalidationError();
        }
        if (nonce <= state.validNonceFrom) {
            revert InvalidNonce();
        }
        state.validNonceFrom = nonce;
        if (state.currentNonce < state.validNonceFrom) {
            state.currentNonce = state.validNonceFrom;
        }
    }

    function _validateUserOp(
        ValidationMode vMode,
        ValidationId vId,
        PackedUserOperation calldata op,
        bytes32 userOpHash
    ) internal returns (ValidationData validationData) {
        // Get the ValidationStorage object from the account's storage
        ValidationStorage storage vs = _validationStorage();
        // Save the userOp to the memory so we can modify it
        PackedUserOperation memory userOp = op;
        // Extract the signature from the userOp
        bytes calldata userOpSig = op.signature;
        unchecked {
            // Extract the type of the validator from the ValidationId
            // This should be root validator
            ValidationType vType = ValidatorLib.getType(vId);
            // We currently only support root validator
            if (vType != VALIDATION_TYPE_ROOT) {
                revert InvalidValidationType();
            }
            // call getValidator which returns the IValidator interface and call validateUserOp on it, returning the result as a ValidationData
            validationData = ValidationData.wrap(ValidatorLib.getValidator(vId).validateUserOp(userOp, userOpHash));
        }
    }

    /**
     * @dev Returns a pointer to the ValidationStorage struct stored at the predefined storage slot.
     *      This function allows internal contracts to read and modify the ValidationStorage state of the account, such as the root validator,
     *      current nonce, valid nonce range, and configs for different validator modules, in a consistent and upgradeable way.
     *      sUses inline assembly to set the storage pointer to the slot defined by VALIDATION_MANAGER_STORAGE_SLOT.
     * @return state A storage pointer to the ValidationStorage struct at the predefined slot
     */
    function _validationStorage() internal pure returns (ValidationStorage storage state) {
        assembly {
            state.slot := VALIDATION_MANAGER_STORAGE_SLOT
        }
    }
}
