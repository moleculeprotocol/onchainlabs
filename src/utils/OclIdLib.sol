// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {OCL_CANONICAL_SALT_DOMAIN, OCL_ID_EVM_PREFIX} from "src/types/Constants.sol";

/// @title OclIdLib
/// @notice Shared derivation helpers for OCL identity and canonical account salt.
library OclIdLib {
    /// @notice Derives the OCL identity for an EVM canonical account primitive.
    /// @dev MUST remain spec-exact: keccak256(abi.encodePacked("ocl:1|evm|", bytes20(tba))).
    function deriveEvmOclId(address tba) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(OCL_ID_EVM_PREFIX, bytes20(tba)));
    }

    /// @notice Derives a versioned deterministic salt for canonical OCL account creation.
    /// @dev Includes token contract and token id so one token has one canonical account.
    function deriveCanonicalSalt(address tokenContract, uint256 tokenId) internal pure returns (bytes32) {
        return keccak256(abi.encode(OCL_CANONICAL_SALT_DOMAIN, tokenContract, tokenId));
    }
}
