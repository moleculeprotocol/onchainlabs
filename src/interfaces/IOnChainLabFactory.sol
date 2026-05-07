// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

/// @title IOnChainLabFactory
/// @notice Interface for the OnChainLab account factory.
interface IOnChainLabFactory {
    // ============================================================================
    // EVENTS
    // ============================================================================

    /// @notice Emitted when a new OnChainLab account is provisioned for a LabNFT token.
    /// @param tokenId The LabNFT token ID bound to the account.
    /// @param account The address of the created account.
    /// @param initiator The address that triggered the account creation.
    /// @param mintedInSameTx True if the LabNFT was minted in the same transaction.
    event AccountProvisioned(
        uint256 indexed tokenId, address indexed account, address indexed initiator, bool mintedInSameTx
    );

    /// @notice Emitted when the canonical derivation config is bound to the factory.
    /// @param config The derivation config contract address.
    /// @param configurator The address that bound the config.
    event DerivationConfigBound(address indexed config, address indexed configurator);

    // ============================================================================
    // ERRORS
    // ============================================================================

    /// @notice Thrown when the factory constructor receives invalid parameters.
    error InitializeError();
    /// @notice Thrown when the implementation contract has no code after deployment.
    error ImplementationNotDeployed();
    /// @notice Thrown when the ERC-6551 registry has no code.
    error RegistryNotDeployed();
    /// @notice Thrown when the router has no code after deployment.
    error RouterNotDeployed();
    /// @notice Thrown when the EntryPoint has no code.
    error EntryPointNotDeployed();
    /// @notice Thrown when the beacon owner is the zero address.
    error InvalidBeaconOwner();
    /// @notice Thrown when the oclId derived after account creation does not match the expected value.
    error OclIdMismatch(bytes32 expected, bytes32 actual);
    /// @notice Thrown when the derivation config has not been set.
    error DerivationConfigNotSet();
    /// @notice Thrown when the derivation config's factory pointer does not match this factory.
    error FactoryNotAuthorizedByDerivationConfig(address expectedFactory, address actualFactory);
    /// @notice Thrown when the derivation config's router does not match the factory's router.
    error DerivationConfigRouterMismatch(address expectedRouter, address actualRouter);
    /// @notice Thrown when createAccount is called by someone other than the token owner.
    error UnauthorizedCreateAccountCaller(address tokenOwner, address caller);
    /// @notice Thrown when setDerivationConfig is called by someone other than the factory configurator.
    error UnauthorizedFactoryConfigurator(address expectedConfigurator, address caller);
    /// @notice Thrown when the factory configurator address is zero.
    error InvalidFactoryConfigurator();
    /// @notice Thrown when setDerivationConfig is called more than once.
    error DerivationConfigAlreadySet();
    /// @notice Thrown when the LabNFT's derivation config pointer does not match the provided config.
    error DerivationConfigLabNftPointerMismatch(address expectedConfig, address actualConfig);

    // ============================================================================
    // EXTERNAL FUNCTIONS — State-changing
    // ============================================================================

    /// @notice Creates a new OnChainLab account for an existing LabNFT token.
    /// @param tokenId The token ID to bind the account to.
    /// @return The address of the created or existing account.
    function createAccount(uint256 tokenId) external returns (address);

    /// @notice Mints a LabNFT and creates/initializes a bound account in one transaction.
    /// @param to The address to mint the LabNFT to.
    /// @return account The created or existing account address.
    /// @return tokenId The tokenId that was minted and bound to the account.
    function mintAndCreateAccount(address to) external payable returns (address account, uint256 tokenId);

    /// @notice Binds the canonical derivation config once after deployment.
    /// @param newConfig Address of the derivation config contract.
    function setDerivationConfig(address newConfig) external;

    /// @notice Re-runs canonical account initialization for a LabNFT tokenId.
    /// @param tokenId The LabNFT token ID whose canonical account should be initialized.
    function initializeAccount(uint256 tokenId) external;

    // ============================================================================
    // EXTERNAL FUNCTIONS — View (existing)
    // ============================================================================

    /// @notice Returns the canonical account address for a LabNFT tokenId.
    /// @param tokenId The tokenId to query.
    /// @return account The canonical account address.
    function accountOfToken(uint256 tokenId) external view returns (address account);

    /// @notice Returns the canonical oclId for a LabNFT tokenId.
    /// @param tokenId The tokenId to query.
    /// @return The canonical oclId.
    function oclIdOfToken(uint256 tokenId) external view returns (bytes32);

    // ============================================================================
    // EXTERNAL FUNCTIONS — View (batch getters)
    // ============================================================================

    /// @notice Returns canonical account addresses for multiple LabNFT tokenIds in a single call.
    /// @param tokenIds Array of tokenIds to query.
    /// @return accounts Array of canonical account addresses, positionally matching the input.
    function accountsOfTokens(uint256[] calldata tokenIds) external view returns (address[] memory accounts);

    /// @notice Returns canonical oclIds for multiple LabNFT tokenIds in a single call.
    /// @param tokenIds Array of tokenIds to query.
    /// @return ids Array of canonical oclIds, positionally matching the input.
    function oclIdsOfTokens(uint256[] calldata tokenIds) external view returns (bytes32[] memory ids);

    // ============================================================================
    // EXTERNAL FUNCTIONS — View (convenience getter)
    // ============================================================================

    /// @notice Returns the key derivation config parameters in a single call.
    /// @return registry The ERC-6551 registry address.
    /// @return router The router address.
    /// @return labNft The LabNFT contract address.
    /// @return canonicalChainId The canonical chain ID.
    function getDerivationConfigDetails()
        external
        view
        returns (address registry, address router, address labNft, uint256 canonicalChainId);
}
