// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IOclDerivationConfig} from "src/interfaces/IOclDerivationConfig.sol";

/// @title ILabNFT
/// @notice Interface for the LabNFT token used to bind OnChainLab accounts.
interface ILabNFT {
    // ============================================================================
    // EVENTS
    // ============================================================================

    /// @notice Emitted when a new LabNFT is minted.
    event Mint(address indexed to, uint256 indexed tokenId);

    /// @notice Emitted when the derivation config is set.
    event DerivationConfigUpdated(address indexed config);

    /// @notice Emitted when a canonical OCL identity is created for a token.
    event OclIdentityCreated(
        address indexed account, bytes32 indexed oclId, uint256 indexed tokenId, bytes32 salt, uint256 canonicalChainId
    );

    /// @notice Emitted when a LabNFT transfer lifecycle event touches a canonical OCL identity.
    /// @dev Mirrors ERC-721 `Transfer` while attaching the canonical `oclId` for indexers.
    event OclTransfer(bytes32 indexed oclId, address indexed from, address indexed to, uint256 tokenId);

    /// @notice Emitted when ETH is withdrawn from the contract.
    event Withdrawn(address indexed to, uint256 amount);

    /// @notice Emitted when the base URI for token metadata is updated.
    event BaseURIUpdated(string newBaseURI);

    /// @notice Emitted when the mint fee is updated.
    /// @param newFee The new fee in wei that each public mint must forward.
    event MintFeeUpdated(uint256 newFee);

    // ============================================================================
    // ERRORS
    // ============================================================================

    /// @notice Thrown when a caller is not the authorized factory.
    error InvalidFactory();

    /// @notice Thrown when a derivation-config address is rejected — either zero, lacking
    ///         deployed code at the supplied address, or unset on a path that requires it.
    /// @param config The offending address.
    error InvalidDerivationConfig(address config);

    /// @notice Thrown when setDerivationConfig is called more than once.
    error DerivationConfigAlreadySet();

    /// @notice Thrown when the admin address is zero during initialization.
    error InvalidAdmin(address admin);

    /// @notice Thrown when an ETH withdrawal transfer fails.
    error WithdrawFailed();

    /// @notice Thrown when mint is called with insufficient msg.value to cover the configured fee.
    /// @param provided The msg.value forwarded by the caller.
    /// @param required The currently configured mint fee in wei.
    error InsufficientMintFee(uint256 provided, uint256 required);

    /// @notice Thrown when setMintFee is called with a value above the upper bound.
    /// @param newFee The fee the caller attempted to set.
    /// @param maximum The maximum permitted fee in wei.
    error MintFeeExceedsMaximum(uint256 newFee, uint256 maximum);

    /// @notice Thrown when a transfer or mint would land the LabNFT at its own bound account.
    /// @param tokenId The tokenId being transferred or minted.
    /// @param boundAccount The bound account address derived from derivationConfig.
    error TransferToBoundAccountForbidden(uint256 tokenId, address boundAccount);

    // ============================================================================
    // EXTERNAL FUNCTIONS — State-changing
    // ============================================================================

    /// @notice Initializes the LabNFT proxy instance.
    /// @param admin Address granted admin and upgrader roles.
    function initialize(address admin) external;

    /// @notice Mints a new LabNFT to the provided recipient.
    /// @param to The recipient address.
    /// @return tokenId The minted tokenId.
    function mint(address to) external payable returns (uint256 tokenId);

    /// @notice Emits canonical identity creation data once per token.
    /// @param tokenId The tokenId for which to emit identity data.
    function notifyIdentityCreated(uint256 tokenId) external;

    /// @notice Configures the canonical derivation config contract.
    /// @param newConfig Address of the IOclDerivationConfig implementation.
    function setDerivationConfig(address newConfig) external;

    /// @notice Updates the base URI for token metadata.
    /// @param newBaseURI The new base URI.
    function setBaseURI(string calldata newBaseURI) external;

    /// @notice Updates the public-mint fee (in wei).
    /// @param newFee The new fee in wei. Pass 0 to disable the fee.
    function setMintFee(uint256 newFee) external;

    /// @notice Withdraws all ETH held by the contract to the caller.
    function withdraw() external;

    // ============================================================================
    // EXTERNAL FUNCTIONS — View
    // ============================================================================

    /// @notice Returns the derivation config contract.
    function derivationConfig() external view returns (IOclDerivationConfig);

    /// @notice Returns the deterministic canonical account for a LabNFT token id.
    /// @param tokenId The tokenId to query.
    /// @return The canonical account address.
    function accountOf(uint256 tokenId) external view returns (address);

    /// @notice Returns the deterministic canonical oclId for a LabNFT token id.
    /// @param tokenId The tokenId to query.
    /// @return The canonical oclId.
    function oclIdOf(uint256 tokenId) external view returns (bytes32);

    /// @notice Returns the next tokenId that will be assigned by a public sequential mint.
    function nextTokenId() external view returns (uint256);

    /// @notice Returns the current public-mint fee in wei.
    function mintFeeWei() external view returns (uint256);

    /// @notice Returns the total number of tokens minted.
    function totalSupply() external view returns (uint256);

    /// @notice Returns the token collection name.
    function name() external view returns (string memory);

    /// @notice Returns the token collection symbol.
    function symbol() external view returns (string memory);

    /// @notice Returns the metadata URI for a given token.
    /// @param id The tokenId to query.
    function tokenURI(uint256 id) external view returns (string memory);
}
