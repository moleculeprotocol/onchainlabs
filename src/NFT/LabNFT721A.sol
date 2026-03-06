// Basic test NFT contract using ERC721A.

// SPDX-License-Identifier: MIT

pragma solidity ^0.8.33;

import {ERC721A} from "erc721a-4.3.0/contracts/ERC721A.sol";
import {Ownable} from "@openzeppelin-contracts-5.6.0/access/Ownable.sol";
import {IOclDerivationConfig} from "src/interfaces/IOclDerivationConfig.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";

// aderyn-fp-next-line(contract-locks-ether)
contract LabNFT is ERC721A, Ownable {
    // ============================================================================
    // EVENTS
    // ============================================================================

    event Mint(address indexed to, uint256 indexed tokenId);
    event DerivationConfigUpdated(address indexed config);
    event OclIdentityCreated(
        address indexed account, bytes32 indexed oclId, uint256 indexed tokenId, bytes32 salt, uint256 canonicalChainId
    );

    // ============================================================================
    // ERRORS
    // ============================================================================

    error InvalidFactory();
    error InvalidDerivationConfig();
    error DerivationConfigAlreadySet();

    // ============================================================================
    // STATE VARIABLES
    // ============================================================================

    IOclDerivationConfig public derivationConfig;
    mapping(uint256 tokenId => bool notified) private _identityNotified;

    // ============================================================================
    // CONSTRUCTOR
    // ============================================================================

    constructor() ERC721A("LabNFT", "LAB") Ownable(msg.sender) {}

    // ============================================================================
    // EXTERNAL FUNCTIONS
    // ============================================================================

    /// @notice Mints a new LabNFT to the provided recipient and returns the minted tokenId.
    /// @param to The recipient address that will receive the newly minted NFT.
    /// @return tokenId The tokenId that was minted for the recipient.
    function mint(address to) external payable returns (uint256 tokenId) {
        // Capture the next tokenId before minting (ERC721A increments after mint).
        tokenId = ERC721A._nextTokenId();
        // Mint exactly one token to the requested recipient.
        ERC721A._mint(to, 1);
        // Emit the mint event with the tokenId that was just minted.
        emit Mint(to, tokenId);
    }

    /// @notice Configures the canonical derivation config contract.
    function setDerivationConfig(address newConfig) external onlyOwner {
        if (address(derivationConfig) != address(0)) revert DerivationConfigAlreadySet();
        if (newConfig == address(0)) revert InvalidDerivationConfig();
        derivationConfig = IOclDerivationConfig(newConfig);
        emit DerivationConfigUpdated(newConfig);
    }

    /// @notice Emits canonical identity creation data once per token.
    /// @dev No-op on repeated calls to preserve idempotent createAccount behavior.
    function notifyIdentityCreated(uint256 tokenId) external {
        IOclDerivationConfig config = derivationConfig;
        if (address(config) == address(0)) revert InvalidDerivationConfig();
        if (_identityNotified[tokenId]) {
            return;
        }
        _identityNotified[tokenId] = true;
        if (msg.sender != config.factory()) revert InvalidFactory();

        address account = config.accountOf(tokenId);
        bytes32 oclId = OclIdLib.deriveEvmOclId(account);
        bytes32 salt = OclIdLib.deriveCanonicalSalt(address(this), tokenId);

        emit OclIdentityCreated(account, oclId, tokenId, salt, config.CANONICAL_CHAIN_ID());
    }

    /// @notice Returns the deterministic canonical account for a LabNFT token id.
    function accountOf(uint256 tokenId) external view returns (address) {
        if (address(derivationConfig) == address(0)) revert InvalidDerivationConfig();
        return derivationConfig.accountOf(tokenId);
    }

    /// @notice Returns the deterministic canonical oclId for a LabNFT token id.
    function oclIdOf(uint256 tokenId) external view returns (bytes32) {
        if (address(derivationConfig) == address(0)) revert InvalidDerivationConfig();
        return OclIdLib.deriveEvmOclId(derivationConfig.accountOf(tokenId));
    }

    // function withdraw() external {
    //     (bool success,) = payable(msg.sender).call{value: address(this).balance}("");
    //     require(success, "Withdraw failed");
    // }
}
