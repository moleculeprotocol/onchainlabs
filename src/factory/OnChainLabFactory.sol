// SPDX-License-Identifier: MIT

pragma solidity ^0.8.33;

import {IERC6551Registry} from "src/interfaces/IERC6551Registry.sol";
import {OnChainLabBeacon} from "src/core/OnChainLabBeacon.sol";
import {OnChainLabRouter} from "src/core/OnChainLabRouter.sol";
import {OnChainLab} from "src/OnChainLab.sol";
import {LibRLP} from "solady-0.1.26/src/utils/LibRLP.sol";
import {IEntryPoint} from "src/interfaces/IEntryPoint.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";
import {IOclDerivationConfig} from "src/interfaces/IOclDerivationConfig.sol";
import {IERC721} from "@openzeppelin-contracts-5.6.0/interfaces/IERC721.sol";
import {IOnChainLabFactory} from "src/interfaces/IOnChainLabFactory.sol";
import {IOnChainLab} from "src/interfaces/IOnChainLab.sol";
import {ILabNFT} from "src/interfaces/ILabNFT.sol";

/// @title OnChainLabFactory
/// @notice Factory for creating OnChainLab accounts.
// aderyn-fp-next-line(contract-locks-ether)
contract OnChainLabFactory is IOnChainLabFactory {
    // ============================================================================
    // STATE VARIABLES
    // ============================================================================

    address public immutable IMPLEMENTATION; // This is the implementation contract that sits at the end of the wrapped proxy chain. `6551 minimal proxy -> Router -> implementation`.
    address public immutable ROUTER; // This is the router contract that will be used to route the calls to the implementation.
    address public immutable BEACON; // Optional: set when using the beacon upgrade pattern.
    address public immutable ERC7484_REGISTRY; // This is the module registry contract that will be used to check if modules are approved by the MoleculeRegistryAttestor address.
    address public immutable MOLECULE_REGISTRY_ATTESTOR; // This is the address that will be used to approve modules to the ERC7484registry.
    /// @notice Address authorized to call setDerivationConfig(). Explicit arg replaces msg.sender
    ///         to support deterministic CREATE2 deployment via 0x4e59...deployer.
    address public immutable FACTORY_CONFIGURATOR;
    IOclDerivationConfig public derivationConfig;

    // ============================================================================
    // CONSTRUCTOR
    // ============================================================================

    /// @notice Deploys the account implementation and optional beacon/router infrastructure.
    /// @dev The factory must deploy the implementation so that it is the only address allowed to
    ///      call initialize() on accounts (enforced by the FACTORY immutable in the implementation).
    /// @param _factoryConfigurator Address authorized to call setDerivationConfig(). Must be
    ///        explicitly supplied (not msg.sender) so the factory can be deployed via CREATE2
    ///        through the deterministic deployer without losing configurator access.
    constructor(
        address _erc6551Registry,
        address _erc7484registry,
        address _labNftContract,
        address _moleculeRegistryAttestor,
        address _entryPoint,
        address _rootValidator,
        address _beaconOwner,
        address _factoryConfigurator
    ) {
        if (address(_erc6551Registry).code.length == 0) revert RegistryNotDeployed();
        if (address(_entryPoint).code.length == 0) revert EntryPointNotDeployed();
        if (_moleculeRegistryAttestor == address(0)) revert InitializeError();
        if (_labNftContract == address(0) || _labNftContract.code.length == 0) revert InitializeError();
        if (_factoryConfigurator == address(0)) revert InvalidFactoryConfigurator();

        ERC7484_REGISTRY = _erc7484registry;
        MOLECULE_REGISTRY_ATTESTOR = _moleculeRegistryAttestor;
        FACTORY_CONFIGURATOR = _factoryConfigurator;

        if (_beaconOwner == address(0)) revert InvalidBeaconOwner();

        // The OnChainLab implementation captures the beacon address as an
        // immutable, so the beacon address must be known before the
        // implementation is deployed. The beacon's runtime address depends
        // only on the factory address and the deployment nonce, so we can
        // compute it ahead of time and bake it into the implementation.
        // Order of CREATE inside this constructor:
        //   nonce 1 -> OnChainLab implementation
        //   nonce 2 -> OnChainLabBeacon
        //   nonce 3 -> OnChainLabRouter
        BEACON = LibRLP.computeAddress(address(this), 2);

        // Deploy the implementation first (nonce 1) with the predicted
        // beacon address. FACTORY on the implementation == address(this).
        OnChainLab impl = new OnChainLab(IEntryPoint(_entryPoint), _rootValidator, BEACON);
        IMPLEMENTATION = address(impl);
        if (IMPLEMENTATION.code.length == 0) revert ImplementationNotDeployed();

        // Deploy the beacon (nonce 2). It lands at the predicted address
        // because it is the second CREATE from this factory. The factory
        // takes initial ownership so the trusted-attester set can be
        // seeded atomically before being handed to protocol governance.
        OnChainLabBeacon deployedBeacon = new OnChainLabBeacon(IMPLEMENTATION, address(this));
        if (address(deployedBeacon) != BEACON) revert ImplementationNotDeployed();

        // Seed the beacon's trusted-attester set with the production
        // attester so installs and executor dispatches have a valid set
        // to consult immediately. Once seeding is complete, hand beacon
        // ownership to the configured governance address — the factory
        // can never rotate the set after this point.
        address[] memory initialAttesters = new address[](1);
        initialAttesters[0] = _moleculeRegistryAttestor;
        deployedBeacon.setTrustedAttesters(initialAttesters, 1);
        deployedBeacon.transferOwnership(_beaconOwner);

        // Deploy the router (nonce 3) pointing at the now-configured beacon.
        OnChainLabRouter deployedRouter = new OnChainLabRouter(BEACON);
        ROUTER = address(deployedRouter);
        if (ROUTER.code.length == 0) revert RouterNotDeployed();
    }

    // ============================================================================
    // EXTERNAL FUNCTIONS
    // ============================================================================

    /// @notice Creates a new OnChainLab account or returns an existing one if already created (idempotent)
    /// @dev This function is idempotent - calling it multiple times with the same parameters will:
    ///      1. Return the same account address (via ERC6551Registry.createAccount which is idempotent)
    ///      2. Only initialize the account if it hasn't been initialized yet
    /// @param tokenId The token ID to bind the account to
    /// @return The address of the created or existing account
    function createAccount(uint256 tokenId) external returns (address) {
        IOclDerivationConfig config = _getDerivationConfig();
        address labNftContract = config.LAB_NFT();
        // Restrict account creation to the current NFT owner.
        // This prevents pre-mint arbitrary creation and third-party creation for someone else's token.
        address tokenOwner = IERC721(labNftContract).ownerOf(tokenId);
        if (msg.sender != tokenOwner) revert UnauthorizedCreateAccountCaller(tokenOwner, msg.sender);
        // Route to the internal helper so the logic is shared with mintAndCreateAccount.
        return _createAccount(config, labNftContract, tokenId, false);
    }

    /// @notice Mints a LabNFT and creates/initializes a bound account in one transaction.
    /// @dev The NFT is minted directly to the caller and the account is created for that tokenId.
    /// @param to The address to mint the LabNFT to.
    /// @return account The created or existing account address.
    /// @return tokenId The tokenId that was minted and bound to the account.
    function mintAndCreateAccount(address to) external payable returns (address account, uint256 tokenId) {
        IOclDerivationConfig config = _getDerivationConfig();
        address labNftContract = config.LAB_NFT();
        // Mint the NFT directly to the to address.
        tokenId = ILabNFT(labNftContract).mint{value: msg.value}(to);
        // Create and initialize the account bound to the freshly minted tokenId.
        account = _createAccount(config, labNftContract, tokenId, true);
    }

    /// @notice Binds the canonical derivation config once after deployment.
    /// @dev Called once by deployer after LabNFT/config are wired.
    function setDerivationConfig(address newConfig) external {
        if (msg.sender != FACTORY_CONFIGURATOR) {
            revert UnauthorizedFactoryConfigurator(FACTORY_CONFIGURATOR, msg.sender);
        }
        if (address(derivationConfig) != address(0)) revert DerivationConfigAlreadySet();
        if (newConfig == address(0)) revert DerivationConfigNotSet();

        IOclDerivationConfig config = IOclDerivationConfig(newConfig);
        // Set once up-front so any re-entrant attempt during downstream external reads fails closed.
        // If any validation below fails, the entire transaction reverts and this assignment is rolled back.
        derivationConfig = config;

        address configuredRouter = config.ROUTER();
        if (configuredRouter != ROUTER) {
            revert DerivationConfigRouterMismatch(ROUTER, configuredRouter);
        }
        address expectedFactory = config.factory();
        if (expectedFactory != address(this)) {
            revert FactoryNotAuthorizedByDerivationConfig(expectedFactory, address(this));
        }

        address nftConfigPointer = address(ILabNFT(config.LAB_NFT()).derivationConfig());
        if (nftConfigPointer != newConfig) {
            revert DerivationConfigLabNftPointerMismatch(newConfig, nftConfigPointer);
        }

        emit DerivationConfigBound(newConfig, msg.sender);
    }

    /// @notice Returns the canonical account address for a LabNFT tokenId.
    function accountOfToken(uint256 tokenId) public view returns (address account) {
        return _getDerivationConfig().accountOf(tokenId);
    }

    /// @notice Returns the canonical oclId for a LabNFT tokenId.
    function oclIdOfToken(uint256 tokenId) external view returns (bytes32) {
        return OclIdLib.deriveEvmOclId(accountOfToken(tokenId), tokenId);
    }

    /// @notice Returns canonical account addresses for multiple LabNFT tokenIds in a single call.
    /// @param tokenIds Array of tokenIds to query.
    /// @return accounts Array of canonical account addresses, positionally matching the input.
    function accountsOfTokens(uint256[] calldata tokenIds) external view returns (address[] memory accounts) {
        IOclDerivationConfig config = _getDerivationConfig();
        uint256 len = tokenIds.length;
        accounts = new address[](len);
        for (uint256 i = 0; i < len; i++) {
            accounts[i] = config.accountOf(tokenIds[i]);
        }
    }

    /// @notice Returns canonical oclIds for multiple LabNFT tokenIds in a single call.
    /// @param tokenIds Array of tokenIds to query.
    /// @return ids Array of canonical oclIds, positionally matching the input.
    function oclIdsOfTokens(uint256[] calldata tokenIds) external view returns (bytes32[] memory ids) {
        uint256 len = tokenIds.length;
        ids = new bytes32[](len);
        for (uint256 i = 0; i < len; i++) {
            ids[i] = OclIdLib.deriveEvmOclId(accountOfToken(tokenIds[i]), tokenIds[i]);
        }
    }

    /// @notice Returns the key derivation config parameters in a single call.
    /// @dev Convenience getter that saves frontends from a second RPC call to the config contract.
    /// @return registry The ERC-6551 registry address.
    /// @return router The router address.
    /// @return labNft The LabNFT contract address.
    /// @return canonicalChainId The canonical chain ID.
    function getDerivationConfigDetails()
        external
        view
        returns (address registry, address router, address labNft, uint256 canonicalChainId)
    {
        IOclDerivationConfig config = _getDerivationConfig();
        registry = config.REGISTRY();
        router = config.ROUTER();
        labNft = config.LAB_NFT();
        canonicalChainId = config.CANONICAL_CHAIN_ID();
    }

    /// @notice Re-runs canonical account initialization for a LabNFT tokenId.
    /// @dev Permissionless and idempotent. The factory derives the canonical account itself —
    ///      callers cannot redirect this to off-canonical addresses, accounts bound to other
    ///      NFT contracts, or accounts for ghost tokenIds. `ownerOf` reverts on unminted ids;
    ///      `accountOf` returns the deterministic canonical address for the bound LabNFT
    ///      tokenId on the canonical chain. The internal `_initializeAccount` helper preserves
    ///      idempotent behavior via the existing `try/catch AlreadyInitialized` path.
    /// @param tokenId The LabNFT token ID whose canonical account should be initialized.
    // aderyn-fp-next-line(unprotected-initializer)
    function initializeAccount(uint256 tokenId) external {
        IOclDerivationConfig config = _getDerivationConfig();
        // Existence gate: solady's ERC721 reverts `TokenDoesNotExist()` on unminted ids.
        IERC721(config.LAB_NFT()).ownerOf(tokenId);
        address account = config.accountOf(tokenId);
        _initializeAccount(OnChainLab(payable(account)));
    }

    // ============================================================================
    // INTERNAL FUNCTIONS
    // ============================================================================

    /// @notice Internal helper to create and initialize a canonical account for a LabNFT token.
    /// @dev Shared by createAccount and mintAndCreateAccount to keep behavior consistent.
    function _createAccount(IOclDerivationConfig config, address labNftContract, uint256 tokenId, bool mintedInSameTx)
        internal
        returns (address)
    {
        address expectedFactory = config.factory();
        if (expectedFactory != address(this)) {
            revert FactoryNotAuthorizedByDerivationConfig(expectedFactory, address(this));
        }

        uint256 canonicalChainId = config.CANONICAL_CHAIN_ID();
        address router = ROUTER;
        IERC6551Registry registry = IERC6551Registry(config.REGISTRY());
        bytes32 canonicalSalt = OclIdLib.deriveCanonicalSalt(labNftContract, tokenId);
        // This deploys a new account, which is an 1167 minimal proxy that points to the router contract.
        // During the deployment of the minimal proxy, the router address is embedded in the bytecode.
        address account = registry.createAccount(router, canonicalSalt, canonicalChainId, labNftContract, tokenId);

        // Cast the account as our OnChainLab so we can check if it's already initialized.
        // This makes the factory idempotent - multiple calls with same params return same address
        // and don't fail if the account is already initialized.
        OnChainLab accountContract = OnChainLab(payable(account));

        _initializeAccount(accountContract);

        bytes32 expectedOclId = OclIdLib.deriveEvmOclId(account, tokenId);
        bytes32 actualOclId = accountContract.oclId();
        if (actualOclId != expectedOclId) revert OclIdMismatch(expectedOclId, actualOclId);

        ILabNFT(labNftContract).notifyIdentityCreated(tokenId);

        emit AccountProvisioned(tokenId, account, msg.sender, mintedInSameTx);

        return account;
    }

    /// @notice Returns bound derivation config or reverts when unset.
    function _getDerivationConfig() internal view returns (IOclDerivationConfig config) {
        config = derivationConfig;
        if (address(config) == address(0)) revert DerivationConfigNotSet();
    }

    /// @notice Internal initializer with idempotent behavior.
    /// @dev Optimized for the first-create path: attempt initialize directly and tolerate AlreadyInitialized.
    function _initializeAccount(OnChainLab accountContract) internal {
        // Use encodePacked for the account address so exactly 20 bytes are produced.
        // RootValidator.onInstall() reads the first 20 bytes as the account address.
        bytes memory validatorData = abi.encodePacked(address(accountContract));

        // Try initialize immediately; if it was already initialized, keep
        // idempotent behavior. The trusted-attester set used by registry
        // checks is sourced from the beacon at call time, so it is not
        // passed through here.
        try accountContract.initialize(ERC7484_REGISTRY, validatorData) {}
        catch (bytes memory reason) {
            bytes4 alreadyInitializedSelector = IOnChainLab.AlreadyInitialized.selector;
            // forge-lint: disable-next-line(unsafe-typecast)
            bytes4 errorSelector = bytes4(reason);
            if (errorSelector != alreadyInitializedSelector) {
                assembly {
                    revert(add(32, reason), mload(reason))
                }
            }
        }
    }
}
