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

    mapping(address => EcdsaValidatorStorage) public ecdsaValidatorStorage;

    // ============================================================================
    // EVENTS
    // ============================================================================

    /// @notice Emitted when a root validator is registered for an OnChainLab account.
    event RootValidatorRegistered(address indexed onchainlab);

    /// @notice Emitted when a root validator is unregistered from an OnChainLab account.
    event RootValidatorUnregistered(address indexed onchainlab);

    // ============================================================================
    // EXTERNAL FUNCTIONS
    // ============================================================================

    function onInstall(bytes calldata _data) external payable override {
        address payable onchainlab = payable(address(bytes20(_data[0:20])));
        ecdsaValidatorStorage[msg.sender].onchainlab = onchainlab;
        emit RootValidatorRegistered(onchainlab);
    }

    function onUninstall(bytes calldata) external payable override {
        if (!_isInitialized(msg.sender)) revert NotInitialized(msg.sender);
        emit RootValidatorUnregistered(ecdsaValidatorStorage[msg.sender].onchainlab);
        delete ecdsaValidatorStorage[msg.sender];
    }

    function validateUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash)
        external
        payable
        override
        returns (uint256)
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

    function isInitialized(address smartAccount) external view override returns (bool) {
        return _isInitialized(smartAccount);
    }

    function isValidSignatureWithSender(address, bytes32 hash, bytes calldata sig)
        external
        view
        override
        returns (bytes4)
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

    function isModuleType(uint256 typeId) external pure override returns (bool) {
        return typeId == MODULE_TYPE_VALIDATOR;
    }

    // function preCheck(address msgSender, uint256 value, bytes calldata)
    //     external
    //     payable
    //     override
    //     returns (bytes memory)
    // {
    //     require(msgSender == ecdsaValidatorStorage[msg.sender].owner, "ECDSAValidator: sender is not owner");
    //     return hex"";
    // }

    // function postCheck(bytes calldata hookData) external payable override {}

    // ============================================================================
    // INTERNAL FUNCTIONS
    // ============================================================================

    function _isInitialized(address smartAccount) internal view returns (bool) {
        return ecdsaValidatorStorage[smartAccount].onchainlab != address(0);
    }
}
