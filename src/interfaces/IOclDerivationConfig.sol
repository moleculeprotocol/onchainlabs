// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

interface IOclDerivationConfig {
    function REGISTRY() external view returns (address);
    function ROUTER() external view returns (address);
    function LAB_NFT() external view returns (address);
    function CANONICAL_CHAIN_ID() external view returns (uint256);
    function factory() external view returns (address);
    function accountOf(uint256 tokenId) external view returns (address account);

    /// @notice Sets the currently authorized factory for identity notifications.
    /// @param newFactory The new factory address.
    function setFactory(address newFactory) external;
}
