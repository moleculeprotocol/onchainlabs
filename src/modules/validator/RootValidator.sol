// SPDX-License-Identifier: MIT

pragma solidity ^0.8.33;

import {ECDSA} from "solady-0.1.26/src/utils/ECDSA.sol";
import {IValidator} from "src/interfaces/IERC7579Modules.sol";
import {PackedUserOperation} from "src/interfaces/PackedUserOperation.sol";
import {
    SIG_VALIDATION_SUCCESS_UINT,
    SIG_VALIDATION_FAILED_UINT,
    MODULE_TYPE_VALIDATOR,
    ERC1271_MAGICVALUE,
    ERC1271_INVALID
} from "src/types/Constants.sol";

import {OnChainLab} from "src/OnChainLab.sol";

/// @title RootValidator
contract RootValidator is IValidator {
    // ============================================================================
    // TYPE DECLARATIONS
    // ============================================================================

    struct EcdsaValidatorStorage {
        address payable onchainlab;
    }

    // ============================================================================
    // STATE VARIABLES
    // ============================================================================

    mapping(address smartAccount => EcdsaValidatorStorage store) public ecdsaValidatorStorage;

    // ============================================================================
    // EVENTS
    // ============================================================================

    /// @notice Emitted when a root validator is registered for an OnChainLab account.
    event RootValidatorRegistered(address indexed onchainlab);

    /// @notice Emitted when a root validator is unregistered from an OnChainLab account.
    event RootValidatorUnregistered(address indexed onchainlab);

    // ============================================================================
    // ERRORS
    // ============================================================================

    /// @notice Reverts when install data is shorter than the 20-byte address payload.
    error InvalidInstallData(uint256 length);

    /// @notice Reverts when the install caller does not match the bound account in the payload.
    error InstallSenderMismatch(address caller, address bound);

    /// @notice Reverts on any attempt to uninstall the root validator.
    error RootValidatorIsPermanent();

    // ============================================================================
    // EXTERNAL FUNCTIONS
    // ============================================================================

    /// @notice Installs the root validator for the calling smart account.
    /// @param _data ABI-encoded install data whose first 20 bytes contain the bound `OnChainLab` address.
    /// @dev Set-once binding: `msg.sender` must equal the bound address and storage must be empty.
    ///      Reverts with `InvalidInstallData` if the payload is short, `InstallSenderMismatch` if
    ///      the bound address does not match `msg.sender`, or `AlreadyInitialized` if a binding
    ///      already exists for `msg.sender`.
    function onInstall(bytes calldata _data) external payable override {
        if (_data.length < 20) revert InvalidInstallData(_data.length);
        address payable onchainlab = payable(address(bytes20(_data[0:20])));
        if (onchainlab != msg.sender) revert InstallSenderMismatch(msg.sender, onchainlab);
        if (ecdsaValidatorStorage[msg.sender].onchainlab != address(0)) {
            revert AlreadyInitialized(msg.sender);
        }
        ecdsaValidatorStorage[msg.sender].onchainlab = onchainlab;
        emit RootValidatorRegistered(onchainlab);
    }

    /// @notice Disallowed: the root validator binding is permanent for the lifetime of the account.
    /// @dev Always reverts with `RootValidatorIsPermanent`. The `IModule` interface requires this
    ///      function to be implemented, but no caller path is authorized to remove the binding.
    function onUninstall(bytes calldata) external payable override {
        revert RootValidatorIsPermanent();
    }

    /// @notice Validates a user operation signature for the calling smart account.
    /// @param userOp The packed ERC-4337 user operation containing the signature to verify.
    /// @param userOpHash The hash of the user operation supplied by the EntryPoint flow.
    /// @return validationResult ERC-4337 validation result encoded as a `uint256`.
    /// @dev Attempts recovery against both the raw hash and the EIP-191 prefixed hash for wallet compatibility.
    function validateUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash)
        external
        payable
        override
        returns (uint256 validationResult)
    {
        address payable onchainlabAddr = ecdsaValidatorStorage[msg.sender].onchainlab;
        OnChainLab onchainlab = OnChainLab(onchainlabAddr);
        address owner = onchainlab.signer();

        // The next two if-blocks attempt signature verification using two common ECDSA "message hash" encodings:
        //   1. First, we check if the recovered signer of the raw userOpHash (as passed in) matches the NFT owner.
        //      ERC-4337 entry points may sign the raw userOpHash directly, so we try this first for compatibility.
        bytes calldata sig = userOp.signature;
        if (owner == ECDSA.recover(userOpHash, sig)) {
            return SIG_VALIDATION_SUCCESS_UINT;
        }
        //   2. If that fails, we try again using an "Ethereum Signed Message" hash (EIP-191 prefix).
        //      Wallet UIs and libraries (like MetaMask or ethers.js) often apply this prefix before signing.
        // This dual check maximizes compatibility with both direct (raw) and standard Ethereum-signed ("personal sign") signatures.
        bytes32 ethHash = ECDSA.toEthSignedMessageHash(userOpHash);
        address recovered = ECDSA.recover(ethHash, sig);
        if (owner != recovered) {
            return SIG_VALIDATION_FAILED_UINT;
        }
        return SIG_VALIDATION_SUCCESS_UINT;
    }

    /// @notice Returns whether this validator has been initialized for a smart account.
    /// @param smartAccount The smart account whose validator state is being checked.
    /// @return isReady True if the validator storage contains a linked `OnChainLab` address.
    function isInitialized(address smartAccount) external view override returns (bool) {
        return _isInitialized(smartAccount);
    }

    /// @notice Validates an ERC-1271 signature for the calling smart account.
    /// @param hash The digest that was signed.
    /// @param sig The signature bytes to recover against the account owner.
    /// @return validationResult `ERC1271_MAGICVALUE` when valid, otherwise `ERC1271_INVALID`.
    /// @dev Attempts recovery against both the raw digest and the EIP-191 prefixed digest for wallet compatibility.
    function isValidSignatureWithSender(address, bytes32 hash, bytes calldata sig)
        external
        view
        override
        returns (bytes4 validationResult)
    {
        address payable onchainlabAddr = ecdsaValidatorStorage[msg.sender].onchainlab;
        OnChainLab onchainlab = OnChainLab(onchainlabAddr);
        address owner = onchainlab.signer();
        // The next two if-blocks attempt signature verification using two common ECDSA "message hash" encodings:
        //   1. First, we check if the recovered signer of the raw userOpHash (as passed in) matches the NFT owner.
        //      ERC-4337 entry points may sign the raw userOpHash directly, so we try this first for compatibility.
        if (owner == ECDSA.recover(hash, sig)) {
            return ERC1271_MAGICVALUE;
        }
        //   2. If that fails, we try again using an "Ethereum Signed Message" hash (EIP-191 prefix).
        //      Wallet UIs and libraries (like MetaMask or ethers.js) often apply this prefix before signing.
        // This dual check maximizes compatibility with both direct (raw) and standard Ethereum-signed ("personal sign")
        bytes32 ethHash = ECDSA.toEthSignedMessageHash(hash);
        address recovered = ECDSA.recover(ethHash, sig);
        if (owner != recovered) {
            return ERC1271_INVALID;
        }
        return ERC1271_MAGICVALUE;
    }

    /// @notice Returns whether a module type identifier is supported by this module.
    /// @param typeId The ERC-7579 module type identifier to check.
    /// @return isValidatorModule True when `typeId` matches `MODULE_TYPE_VALIDATOR`.
    function isModuleType(uint256 typeId) external pure override returns (bool) {
        return typeId == MODULE_TYPE_VALIDATOR;
    }

    // ============================================================================
    // INTERNAL FUNCTIONS
    // ============================================================================

    function _isInitialized(address smartAccount) internal view returns (bool) {
        return ecdsaValidatorStorage[smartAccount].onchainlab != address(0);
    }
}
