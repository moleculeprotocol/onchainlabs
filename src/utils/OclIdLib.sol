// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {
    OCL_CANONICAL_SALT_DOMAIN,
    OCL_ID_VERSION_1,
    OCL_ID_NAMESPACE_EVM
} from "src/types/Constants.sol";

/// @title OclIdLib
/// @notice Shared derivation helpers for OCL identity and canonical account salt.
/// @dev v1 layout: [version(1B)][namespace(1B)][tokenId(10B)][address(20B)]
library OclIdLib {
    /// @notice Reverts when `address(0)` is passed to `deriveEvmOclId`.
    error ZeroAddressOclId();
    /// @notice Reverts when `tokenId` exceeds the 80-bit oclId token field.
    error TokenIdTooLarge(uint256 tokenId);

    /// @notice Derives the OCL identity for an EVM canonical account primitive.
    /// @dev Packs version, namespace, tokenId, and account address into a structured bytes32.
    /// @param tba The ERC-6551 token-bound account address. Must not be `address(0)`.
    /// @param tokenId The bound LabNFT tokenId. Must fit in 80 bits.
    function deriveEvmOclId(address tba, uint256 tokenId) internal pure returns (bytes32) {
        if (tba == address(0)) revert ZeroAddressOclId();
        if (tokenId > type(uint80).max) revert TokenIdTooLarge(tokenId);
        return bytes32(
            uint256(OCL_ID_VERSION_1) << 248 | uint256(OCL_ID_NAMESPACE_EVM) << 240 | uint256(tokenId) << 160
                | uint256(uint160(tba))
        );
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

    /// @notice Returns the embedded tokenId (bytes 2-11) from a packed oclId.
    function extractTokenId(bytes32 id) internal pure returns (uint80) {
        return uint80((uint256(id) >> 160) & 0xFFFFFFFFFFFFFFFFFFFF);
    }

    /// @notice Validates structural integrity of a packed oclId.
    /// @dev Checks: non-zero version and non-zero namespace.
    ///      Uses lenient validation: version and namespace must be non-zero
    ///      but are not restricted to currently-known values, enabling forward compatibility
    ///      with future version/namespace assignments.
    function isStructurallyValid(bytes32 id) internal pure returns (bool) {
        uint256 raw = uint256(id);
        // forge-lint: disable-next-line(unsafe-typecast) // Shift bounds ensure the value fits in uint8.
        uint8 v = uint8(raw >> 248);
        // forge-lint: disable-next-line(unsafe-typecast) // Shift bounds ensure the value fits in uint8.
        uint8 ns = uint8(raw >> 240);
        return v != 0 && ns != 0;
    }

    /// @notice Derives a versioned deterministic salt for canonical OCL account creation.
    /// @dev Includes token contract and token id so one token has one canonical account.
    function deriveCanonicalSalt(address tokenContract, uint256 tokenId) internal pure returns (bytes32) {
        return keccak256(abi.encode(OCL_CANONICAL_SALT_DOMAIN, tokenContract, tokenId));
    }
}
