// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Ownable} from "@openzeppelin-contracts-5.6.0/access/Ownable.sol";
import {IERC6551Registry} from "src/interfaces/IERC6551Registry.sol";
import {CANONICAL_CHAIN_ID as DEFAULT_CANONICAL_CHAIN_ID} from "src/types/Constants.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";

/// @title OclDerivationConfig
/// @notice Canonical source for deterministic OCL account derivation inputs.
contract OclDerivationConfig is Ownable {
    IERC6551Registry public immutable REGISTRY;
    address public immutable ROUTER;
    address public immutable LAB_NFT;
    uint256 public immutable CANONICAL_CHAIN_ID_VALUE;

    address public factory;

    event FactoryUpdated(address indexed factory);

    error InvalidFactory();
    error InvalidAddress();
    /// @notice Reverts when `setFactory` is called after the factory has already been set.
    ///         Prevents silently breaking the active factory's `notifyIdentityCreated` call
    ///         path on `LabNFT` (which gates on `msg.sender == config.factory()`).
    error FactoryAlreadySet();

    constructor(address registry_, address router_, address labNft_, address owner_) Ownable(owner_) {
        if (registry_ == address(0) || router_ == address(0) || labNft_ == address(0) || owner_ == address(0)) {
            revert InvalidAddress();
        }

        REGISTRY = IERC6551Registry(registry_);
        ROUTER = router_;
        LAB_NFT = labNft_;
        CANONICAL_CHAIN_ID_VALUE = DEFAULT_CANONICAL_CHAIN_ID;
    }

    /// @notice Binds the authorized factory once. Immutable after first set to avoid
    ///         silently breaking the active factory's `notifyIdentityCreated` call path
    ///         on `LabNFT`.
    function setFactory(address newFactory) external onlyOwner {
        if (factory != address(0)) revert FactoryAlreadySet();
        if (newFactory == address(0)) revert InvalidFactory();
        factory = newFactory;
        emit FactoryUpdated(newFactory);
    }

    /// @notice Returns the deterministic canonical account for a LabNFT tokenId.
    function accountOf(uint256 tokenId) external view returns (address account) {
        bytes32 canonicalSalt = OclIdLib.deriveCanonicalSalt(LAB_NFT, tokenId);
        return REGISTRY.account(ROUTER, canonicalSalt, CANONICAL_CHAIN_ID_VALUE, LAB_NFT, tokenId);
    }

    /// @notice Exposes canonical chain id through interface-compatible name.
    function CANONICAL_CHAIN_ID() external view returns (uint256) {
        return CANONICAL_CHAIN_ID_VALUE;
    }
}
