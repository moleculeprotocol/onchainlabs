// SPDX-License-Identifier: MIT

pragma solidity ^0.8.33;

import {IERC6551Registry} from "src/interfaces/IERC6551Registry.sol";
import {OnChainLabBeacon} from "src/core/OnChainLabBeacon.sol";
import {OnChainLabRouter} from "src/core/OnChainLabRouter.sol";
import {OnChainLab} from "src/OnChainLab.sol";
import {IEntryPoint} from "src/interfaces/IEntryPoint.sol";
import {ValidationId} from "src/types/Types.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";
import {IOclDerivationConfig} from "src/interfaces/IOclDerivationConfig.sol";
import {IERC721} from "@openzeppelin-contracts-5.6.0/interfaces/IERC721.sol";

/// @notice Minimal interface for minting a LabNFT to a recipient and returning the tokenId.
interface ILabNFTMint {
    /// @notice Mints a LabNFT to the recipient and returns the minted tokenId.
    function mint(address to) external payable returns (uint256 tokenId);

    /// @notice Emits canonical identity event once for token creation.
    function notifyIdentityCreated(uint256 tokenId) external;

    /// @notice Returns derivation config contract used by the LabNFT.
    function derivationConfig() external view returns (address);
}

/// @title OnChainLabFactory
/// @notice Factory for creating OnChainLab accounts.
// aderyn-fp-next-line(contract-locks-ether)
contract OnChainLabFactory {
    // ============================================================================
    // STATE VARIABLES
    // ============================================================================

    address public immutable IMPLEMENTATION; // This is the implementation contract that sits at the end of the wrapped proxy chain. `6551 minimal proxy -> Router -> implementation`.
    address public immutable ROUTER; // This is the router contract that will be used to route the calls to the implementation.
    address public immutable BEACON; // Optional: set when using the beacon upgrade pattern.
    address public immutable ERC7484_REGISTRY; // This is the module registry contract that will be used to check if modules are approved by the MoleculeRegistryAttestor address.
    address public immutable MOLECULE_REGISTRY_ATTESTOR; // This is the address that will be used to approve modules to the ERC7484registry.
    address public immutable DEPLOYER;
    IOclDerivationConfig public derivationConfig;

    // ============================================================================
    // EVENTS
    // ============================================================================

    /// @notice Emitted when rootValidator() call fails unexpectedly during idempotency check
    /// @dev This should never happen in normal operation - if it does, it indicates a serious issue
    ///      with the account contract or router/beacon configuration
    event UnexpectedRootValidatorCheckFailure(address indexed account);

    // ============================================================================
    // ERRORS
    // ============================================================================

    error InitializeError();
    error ImplementationNotDeployed();
    error RegistryNotDeployed();
    error RouterNotDeployed();
    error EntryPointNotDeployed();
    error InvalidBeaconOwner();
    error OclIdMismatch(bytes32 expected, bytes32 actual);
    error CanonicalAccountMismatch(address expected, address actual);
    error DerivationConfigNotSet();
    error FactoryNotAuthorizedByDerivationConfig(address expectedFactory, address actualFactory);
    error DerivationConfigRouterMismatch(address expectedRouter, address actualRouter);
    error UnauthorizedCreateAccountCaller(address tokenOwner, address caller);
    error UnauthorizedFactoryConfigurator(address expectedDeployer, address caller);
    error DerivationConfigAlreadySet();
    error DerivationConfigLabNftPointerMismatch(address expectedConfig, address actualConfig);

    // ============================================================================
    // CONSTRUCTOR
    // ============================================================================

    /// @notice Deploys the account implementation and optional beacon/router infrastructure.
    /// @dev The factory must deploy the implementation so that it is the only address allowed to
    ///      call initialize() on accounts (enforced by the FACTORY immutable in the implementation).
    constructor(
        address _erc6551Registry,
        address _erc7484registry,
        address _labNftContract,
        address _moleculeRegistryAttestor,
        address _entryPoint,
        address _rootValidator,
        address _beaconOwner
    ) {
        if (address(_erc6551Registry).code.length == 0) revert RegistryNotDeployed();
        if (address(_entryPoint).code.length == 0) revert EntryPointNotDeployed();
        if (_moleculeRegistryAttestor == address(0)) revert InitializeError();
        if (_labNftContract == address(0) || _labNftContract.code.length == 0) revert InitializeError();

        ERC7484_REGISTRY = _erc7484registry;
        MOLECULE_REGISTRY_ATTESTOR = _moleculeRegistryAttestor;
        DEPLOYER = msg.sender;

        // Deploy the implementation from the factory so FACTORY == address(this).
        OnChainLab impl = new OnChainLab(IEntryPoint(_entryPoint), _rootValidator);
        IMPLEMENTATION = address(impl);
        if (IMPLEMENTATION.code.length == 0) revert ImplementationNotDeployed();

        if (_beaconOwner == address(0)) revert InvalidBeaconOwner();
        OnChainLabBeacon deployedBeacon = new OnChainLabBeacon(IMPLEMENTATION, _beaconOwner);
        BEACON = address(deployedBeacon);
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
        return _createAccount(config, labNftContract, tokenId);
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
        tokenId = ILabNFTMint(labNftContract).mint{value: msg.value}(to);
        // Create and initialize the account bound to the freshly minted tokenId.
        account = _createAccount(config, labNftContract, tokenId);
    }

    /// @notice Binds the canonical derivation config once after deployment.
    /// @dev Called once by deployer after LabNFT/config are wired.
    function setDerivationConfig(address newConfig) external {
        if (msg.sender != DEPLOYER) revert UnauthorizedFactoryConfigurator(DEPLOYER, msg.sender);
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

        address nftConfigPointer = ILabNFTMint(config.LAB_NFT()).derivationConfig();
        if (nftConfigPointer != newConfig) {
            revert DerivationConfigLabNftPointerMismatch(newConfig, nftConfigPointer);
        }
    }
    /// @notice Returns the canonical account address for a LabNFT tokenId.
    function accountOfToken(uint256 tokenId) public view returns (address account) {
        return _getDerivationConfig().accountOf(tokenId);
    }

    /// @notice Returns the canonical oclId for a LabNFT tokenId.
    function oclIdOfToken(uint256 tokenId) external view returns (bytes32) {
        return OclIdLib.deriveEvmOclId(accountOfToken(tokenId));
    }


    /// @notice Re-runs account initialization checks through the factory.
    /// @dev Account creation already initializes accounts, but this entrypoint remains useful
    ///      as an explicit idempotent initialization trigger.
    ///      Public access is intentional; the implementation enforces the factory gate.
    // aderyn-fp-next-line(unprotected-initializer)
    function initializeAccount(address account) external {
        OnChainLab accountContract = OnChainLab(payable(account));
        _initializeAccount(accountContract);
    }

    // ============================================================================
    // INTERNAL FUNCTIONS
    // ============================================================================

    /// @notice Internal helper to create and initialize a canonical account for a LabNFT token.
    /// @dev Shared by createAccount and mintAndCreateAccount to keep behavior consistent.
    function _createAccount(IOclDerivationConfig config, address labNftContract, uint256 tokenId)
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

        address expectedCanonical = config.accountOf(tokenId);
        if (expectedCanonical != account) revert CanonicalAccountMismatch(expectedCanonical, account);

        // Cast the account as our OnChainLab so we can check if it's already initialized.
        // This makes the factory idempotent - multiple calls with same params return same address
        // and don't fail if the account is already initialized.
        OnChainLab accountContract = OnChainLab(payable(account));

        _initializeAccount(accountContract);

        bytes32 expectedOclId = OclIdLib.deriveEvmOclId(account);
        bytes32 actualOclId = accountContract.oclId();
        if (actualOclId != expectedOclId) revert OclIdMismatch(expectedOclId, actualOclId);

        ILabNFTMint(labNftContract).notifyIdentityCreated(tokenId);

        return account;
    }

    /// @notice Returns bound derivation config or reverts when unset.
    function _getDerivationConfig() internal view returns (IOclDerivationConfig config) {
        config = derivationConfig;
        if (address(config) == address(0)) revert DerivationConfigNotSet();
    }

    /// @notice Internal initializer with idempotency and safety checks.
    /// @dev All initialization flows should go through this function to ensure consistent behavior.
    function _initializeAccount(OnChainLab accountContract) internal {
        // Use encodePacked for the account address so exactly 20 bytes are produced.
        // RootValidator.onInstall() reads the first 20 bytes as the account address.
        bytes memory validatorData = abi.encodePacked(address(accountContract));

        address[] memory attesters = new address[](1);
        attesters[0] = MOLECULE_REGISTRY_ATTESTOR;
        uint8 threshold = 1;

        // Check if rootValidator is set (non-zero means initialized)
        // We query rootValidator() which returns ValidationId (bytes21)
        // If it's zero, the account is not initialized yet
        try accountContract.rootValidator() returns (ValidationId rootValidatorId) {
            // If rootValidator is non-zero, account is already initialized - skip initialization
            if (ValidationId.unwrap(rootValidatorId) != bytes21(0)) {
                return;
            }
            // Account is not initialized - proceed to initialize below (no try/catch needed
            // since we know it's not initialized, any revert is a real error)
        } catch {
            // If rootValidator() call fails (shouldn't happen, but handle gracefully)
            // This could indicate a serious problem with the account contract or router/beacon configuration
            // Emit event for monitoring/debugging purposes
            emit UnexpectedRootValidatorCheckFailure(address(accountContract));
            // We don't know if the account is initialized, so attempt initialization
            // and catch AlreadyInitialized to maintain idempotency
            try accountContract.initialize(ERC7484_REGISTRY, attesters, threshold, validatorData) {
            // Initialization succeeded - account was not initialized
            }
            catch (bytes memory reason) {
                // Check if the revert was due to AlreadyInitialized error
                bytes4 alreadyInitializedSelector = OnChainLab.AlreadyInitialized.selector;
                // forge-lint: disable-next-line(unsafe-typecast)
                bytes4 errorSelector = bytes4(reason);

                // If it's AlreadyInitialized, that's fine - account is already initialized (idempotent)
                // Otherwise, rethrow the error as it indicates a real problem
                if (errorSelector != alreadyInitializedSelector) {
                    assembly {
                        revert(add(32, reason), mload(reason))
                    }
                }
                // AlreadyInitialized - account was already initialized, which is fine for idempotency
            }
            return;
        }

        // Account is not initialized, so initialize it now
        // No try/catch needed here since we verified it's not initialized above
        accountContract.initialize(ERC7484_REGISTRY, attesters, threshold, validatorData);
    }
}
