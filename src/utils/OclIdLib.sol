// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {
    OCL_CANONICAL_SALT_DOMAIN,
    OCL_ID_VERSION_1,
    OCL_ID_NAMESPACE_EVM,
    OCL_ID_NAMESPACE_SVM
} from "src/types/Constants.sol";

/// @title OclIdLib
/// @notice Shared derivation helpers for OCL identity and canonical account salt.
/// @dev v2 layout: [version(1B)][namespace(1B)][padding(10B)][address(20B)]
library OclIdLib {
    /// @notice Reverts when `address(0)` is passed to `deriveEvmOclId`.
    error ZeroAddressOclId();

    /// @notice Derives the OCL identity for an EVM canonical account primitive.
    /// @dev Packs version, namespace, and address into a structured bytes32.
    /// @param tba The ERC-6551 token-bound account address. Must not be `address(0)`.
    function deriveEvmOclId(address tba) internal pure returns (bytes32) {
        if (tba == address(0)) revert ZeroAddressOclId();
        return bytes32(uint256(OCL_ID_VERSION_1) << 248 | uint256(OCL_ID_NAMESPACE_EVM) << 240 | uint256(uint160(tba)));
    }

    /// @notice Extracts the 20-byte address from a packed oclId.
    function extractAddress(bytes32 id) internal pure returns (address) {
        return address(uint160(uint256(id)));
    }

    /// @notice Returns the version byte (byte 0) of a packed oclId.
    function version(bytes32 id) internal pure returns (uint8) {
        return uint8(uint256(id) >> 248);
    }

    /// @notice Returns the namespace byte (byte 1) of a packed oclId.
    function namespace(bytes32 id) internal pure returns (uint8) {
        return uint8(uint256(id) >> 240);
    }

    /// @notice Validates structural integrity of a packed oclId.
    /// @dev Checks: non-zero version, non-zero namespace, zero padding (bytes 2-11).
    ///      Uses lenient validation per spec §8.1: version and namespace must be non-zero
    ///      but are not restricted to currently-known values, enabling forward compatibility
    ///      with future version/namespace assignments.
    function isStructurallyValid(bytes32 id) internal pure returns (bool) {
        uint256 raw = uint256(id);
        uint8 v = uint8(raw >> 248);
        uint8 ns = uint8(raw >> 240);
        uint256 paddingBits = (raw >> 160) & 0xFFFFFFFFFFFFFFFFFFFF;
        return v != 0 && ns != 0 && paddingBits == 0;
    }

    /// @notice Derives a versioned deterministic salt for canonical OCL account creation.
    /// @dev Includes token contract and token id so one token has one canonical account.
    function deriveCanonicalSalt(address tokenContract, uint256 tokenId) internal pure returns (bytes32) {
        return keccak256(abi.encode(OCL_CANONICAL_SALT_DOMAIN, tokenContract, tokenId));
    }
}
