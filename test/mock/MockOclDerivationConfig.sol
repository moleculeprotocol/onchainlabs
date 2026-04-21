// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IOclDerivationConfig} from "src/interfaces/IOclDerivationConfig.sol";

/// @notice Test helper for deterministic tokenId -> canonical account resolution.
contract MockOclDerivationConfig is IOclDerivationConfig {
    mapping(uint256 tokenId => address account) internal _accountOverride;

    function setAccount(uint256 tokenId, address account) external {
        _accountOverride[tokenId] = account;
    }

    function accountOf(uint256 tokenId) external view returns (address account) {
        address overrideAccount = _accountOverride[tokenId];
        if (overrideAccount != address(0)) return overrideAccount;

        // Default deterministic fallback used by tests that derive oclId as (address(uint160(tokenId)), tokenId).
        if (tokenId == 0) return address(0x1);
        return address(uint160(tokenId));
    }

    function REGISTRY() external pure returns (address) {
        return address(0x1111);
    }

    function ROUTER() external pure returns (address) {
        return address(0x2222);
    }

    function LAB_NFT() external pure returns (address) {
        return address(0x3333);
    }

    function CANONICAL_CHAIN_ID() external pure returns (uint256) {
        return 8453;
    }

    function factory() external pure returns (address) {
        return address(0x4444);
    }

    function setFactory(address) external {}
}
