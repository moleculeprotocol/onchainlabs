// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {ERC721} from "solady-0.1.26/src/tokens/ERC721.sol";
import {LibString} from "solady-0.1.26/src/utils/LibString.sol";
import {SafeTransferLib} from "solady-0.1.26/src/utils/SafeTransferLib.sol";
import {Initializable} from "@openzeppelin-contracts-5.6.0/proxy/utils/Initializable.sol";
import {AccessControl} from "@openzeppelin-contracts-5.6.0/access/AccessControl.sol";
import {UUPSUpgradeable} from "@openzeppelin-contracts-5.6.0/proxy/utils/UUPSUpgradeable.sol";
import {IOclDerivationConfig} from "src/interfaces/IOclDerivationConfig.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";
import {ILabNFT} from "src/interfaces/ILabNFT.sol";
import {INITIAL_LAB_MINT_FEE_WEI, MAX_LAB_MINT_FEE_WEI} from "src/types/Constants.sol";

/// @title LabNFT
/// @notice ERC-721 token used to bind OnChainLab accounts. Deployed behind an ERC1967 proxy (UUPS).
// aderyn-fp-next-line(contract-locks-ether)
contract LabNFT is Initializable, ERC721, AccessControl, UUPSUpgradeable, ILabNFT {
    // ============================================================================
    // CONSTANTS
    // ============================================================================

    /// @notice Role authorizing UUPS implementation upgrades.
    bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");

    // ============================================================================
    // STATE VARIABLES
    // ============================================================================

    /// @notice Canonical derivation config contract for identity derivation.
    IOclDerivationConfig public derivationConfig;

    /// @dev Tracks whether `notifyIdentityCreated` has fired for a given tokenId.
    mapping(uint256 tokenId => bool notified) private _identityNotified;

    /// @dev Counter for the next sequential tokenId assigned by `mint()`.
    uint256 private _nextTokenId;

    /// @notice Total number of tokens minted.
    uint256 public totalSupply;

    /// @dev Base URI for off-chain token metadata.
    string private _baseTokenURI;

    /// @notice Current public-mint fee in wei. Every `mint` call must forward at least this amount.
    uint256 public mintFeeWei;

    /// @dev Reserved storage to allow future state additions without disturbing slot
    ///      derivations of inherited bases on impl swaps. Subtract from this gap when
    ///      introducing new state; do not reorder existing variables.
    uint256[50] private __gap;

    // ============================================================================
    // CONSTRUCTOR
    // ============================================================================

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    // ============================================================================
    // INITIALIZER
    // ============================================================================

    /// @notice Initializes the LabNFT proxy instance.
    /// @dev Can only be called once. Grants DEFAULT_ADMIN_ROLE and UPGRADER_ROLE to admin
    ///      and seeds `mintFeeWei` with the initial value so the contract is
    ///      ready to collect the public mint fee without a follow-up admin call.
    /// @param admin Address granted admin and upgrader roles.
    function initialize(address admin) external initializer {
        if (admin == address(0)) revert InvalidAdmin(admin);
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(UPGRADER_ROLE, admin);
        mintFeeWei = INITIAL_LAB_MINT_FEE_WEI;
        emit MintFeeUpdated(INITIAL_LAB_MINT_FEE_WEI);
    }

    // ============================================================================
    // EXTERNAL FUNCTIONS
    // ============================================================================

    /// @notice Mints a new LabNFT to the provided recipient and returns the minted tokenId.
    /// @dev Caller must forward at least `mintFeeWei` or the call reverts with `InsufficientMintFee`.
    ///      Excess ETH is retained by the contract (no refund) and is recoverable via `withdraw`.
    /// @param to The recipient address that will receive the newly minted NFT.
    /// @return tokenId The tokenId that was minted for the recipient.
    function mint(address to) external payable returns (uint256 tokenId) {
        uint256 fee = mintFeeWei;
        if (msg.value < fee) revert InsufficientMintFee(msg.value, fee);
        tokenId = _nextTokenId++;
        _mint(to, tokenId);
        ++totalSupply;
        emit Mint(to, tokenId);
    }

    /// @notice Updates the public-mint fee.
    /// @dev Pass 0 to disable the fee (e.g., promotional minting windows or testnet deployments).
    ///      Reverts if `newFee` exceeds `MAX_LAB_MINT_FEE_WEI` to prevent values that would
    ///      brick `mint()` (e.g. an accidentally fat-fingered admin call).
    /// @param newFee The new fee in wei. Must be <= MAX_LAB_MINT_FEE_WEI.
    function setMintFee(uint256 newFee) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (newFee > MAX_LAB_MINT_FEE_WEI) revert MintFeeExceedsMaximum(newFee, MAX_LAB_MINT_FEE_WEI);
        mintFeeWei = newFee;
        emit MintFeeUpdated(newFee);
    }

    /// @notice Configures the canonical derivation config contract.
    /// @dev Set-once guard prevents identity-surface drift.
    /// @param newConfig Address of the IOclDerivationConfig implementation.
    function setDerivationConfig(address newConfig) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (address(derivationConfig) != address(0)) revert DerivationConfigAlreadySet();
        if (newConfig == address(0) || newConfig.code.length == 0) {
            revert InvalidDerivationConfig(newConfig);
        }
        derivationConfig = IOclDerivationConfig(newConfig);
        emit DerivationConfigUpdated(newConfig);
    }

    /// @notice Emits canonical identity creation data once per token.
    /// @dev No-op on repeated calls to preserve idempotent createAccount behavior.
    /// @param tokenId The tokenId for which to emit identity data.
    function notifyIdentityCreated(uint256 tokenId) external {
        IOclDerivationConfig config = derivationConfig;
        if (address(config) == address(0)) revert InvalidDerivationConfig(address(0));
        if (_identityNotified[tokenId]) {
            return;
        }
        _identityNotified[tokenId] = true;
        if (msg.sender != config.factory()) revert InvalidFactory();

        address account = config.accountOf(tokenId);
        bytes32 oclId = OclIdLib.deriveEvmOclId(account, tokenId);
        bytes32 salt = OclIdLib.deriveCanonicalSalt(address(this), tokenId);

        emit OclIdentityCreated(account, oclId, tokenId, salt, config.CANONICAL_CHAIN_ID());
    }

    /// @notice Returns the deterministic canonical account for a LabNFT token id.
    /// @param tokenId The tokenId to query.
    /// @return The canonical account address derived from the derivation config.
    function accountOf(uint256 tokenId) external view returns (address) {
        if (address(derivationConfig) == address(0)) revert InvalidDerivationConfig(address(0));
        return derivationConfig.accountOf(tokenId);
    }

    /// @notice Returns the deterministic canonical oclId for a LabNFT token id.
    /// @param tokenId The tokenId to query.
    /// @return The canonical oclId derived from the derivation config.
    function oclIdOf(uint256 tokenId) external view returns (bytes32) {
        if (address(derivationConfig) == address(0)) revert InvalidDerivationConfig(address(0));
        return OclIdLib.deriveEvmOclId(derivationConfig.accountOf(tokenId), tokenId);
    }

    /// @notice Returns the next tokenId that will be assigned by a public sequential mint.
    /// @return The next tokenId.
    function nextTokenId() external view returns (uint256) {
        return _nextTokenId;
    }

    /// @notice Updates the base URI for token metadata.
    /// @dev Can be called multiple times (not set-once). Passing an empty string disables tokenURI output.
    /// @param newBaseURI The new base URI (e.g., "https://api.molecule.to/nft/metadata/").
    function setBaseURI(string calldata newBaseURI) external onlyRole(DEFAULT_ADMIN_ROLE) {
        _baseTokenURI = newBaseURI;
        emit BaseURIUpdated(newBaseURI);
    }

    /// @notice Withdraws all ETH held by the contract to the caller.
    /// @dev Restricted to DEFAULT_ADMIN_ROLE. Uses solady's SafeTransferLib so the
    ///      recipient cannot inflate caller memory by returning a large payload — the
    ///      call site never copies returndata. Reverts with
    ///      SafeTransferLib.ETHTransferFailed if the transfer is rejected.
    function withdraw() external onlyRole(DEFAULT_ADMIN_ROLE) {
        uint256 balance = address(this).balance;
        SafeTransferLib.safeTransferETH(msg.sender, balance);
        emit Withdrawn(msg.sender, balance);
    }

    // ============================================================================
    // PUBLIC VIEW OVERRIDES
    // ============================================================================

    /// @notice Returns the token collection name.
    function name() public pure override(ERC721, ILabNFT) returns (string memory) {
        return "LabNFT";
    }

    /// @notice Returns the token collection symbol.
    function symbol() public pure override(ERC721, ILabNFT) returns (string memory) {
        return "LAB";
    }

    /// @notice Returns the metadata URI for a given token.
    /// @dev Reverts if the token does not exist. Returns an empty string if _baseTokenURI is not set.
    /// @param id The tokenId to query.
    function tokenURI(uint256 id) public view override(ERC721, ILabNFT) returns (string memory) {
        if (_ownerOf(id) == address(0)) revert TokenDoesNotExist();
        string memory baseURI = _baseTokenURI;
        if (bytes(baseURI).length == 0) return "";
        return string(abi.encodePacked(baseURI, LibString.toString(id)));
    }

    /// @notice ERC-165 interface detection for ERC721 and AccessControl.
    /// @param interfaceId The interface identifier to check.
    /// @return True if the interface is supported.
    function supportsInterface(bytes4 interfaceId) public view override(ERC721, AccessControl) returns (bool) {
        return ERC721.supportsInterface(interfaceId) || AccessControl.supportsInterface(interfaceId);
    }

    // ============================================================================
    // INTERNAL OVERRIDES
    // ============================================================================

    /// @notice Reverts when a transfer or mint would land a LabNFT at its own bound account.
    /// @dev Catches the unsafe transferFrom path, safeTransferFrom, and _mint uniformly via the
    ///      Solady pre-transfer hook — every ownership-changing path funnels through here. Skipped
    ///      while derivationConfig is unset (deployment window) so initial wiring is unblocked.
    function _beforeTokenTransfer(address from, address to, uint256 tokenId) internal override {
        super._beforeTokenTransfer(from, to, tokenId);

        IOclDerivationConfig config = derivationConfig;
        if (address(config) == address(0)) return;

        if (to == config.accountOf(tokenId)) revert TransferToBoundAccountForbidden(tokenId, to);
    }

    /// @notice Emits OCL-aware transfer metadata whenever a token lifecycle transfer occurs.
    /// @dev Mirrors ERC-721 mint, transfer, and burn semantics whenever derivation config is available.
    function _afterTokenTransfer(address from, address to, uint256 tokenId) internal override {
        super._afterTokenTransfer(from, to, tokenId);

        IOclDerivationConfig config = derivationConfig;
        if (address(config) == address(0)) return;

        emit OclTransfer(OclIdLib.deriveEvmOclId(config.accountOf(tokenId), tokenId), from, to, tokenId);
    }

    /// @notice UUPS authorization hook for implementation upgrades.
    /// @dev Restricted to UPGRADER_ROLE.
    function _authorizeUpgrade(address) internal override onlyRole(UPGRADER_ROLE) {}
}
