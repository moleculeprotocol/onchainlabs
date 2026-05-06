// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {AccessControl} from "@openzeppelin-contracts-5.6.0/access/AccessControl.sol";
import {Pausable} from "@openzeppelin-contracts-5.6.0/utils/Pausable.sol";
import {EIP712} from "@openzeppelin-contracts-5.6.0/utils/cryptography/EIP712.sol";
import {UUPSUpgradeable} from "@openzeppelin-contracts-5.6.0/proxy/utils/UUPSUpgradeable.sol";
import {Initializable} from "@openzeppelin-contracts-5.6.0/proxy/utils/Initializable.sol";
import {IERC5267} from "@openzeppelin-contracts-5.6.0/interfaces/IERC5267.sol";

import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {IDidVerifier} from "src/interfaces/IDidVerifier.sol";
import {IOclDerivationConfig} from "src/interfaces/IOclDerivationConfig.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";
import {
    MOLECULE_OCL_DID_REGISTRY_EIP712_NAME,
    MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION,
    DID_REGISTRY_LINK_DID_REQUEST_TYPEHASH,
    OCL_ID_VERSION_1,
    OCL_ID_NAMESPACE_EVM
} from "src/types/Constants.sol";

// aderyn-fp-next-line(contract-locks-ether)
/// @title Molecule OCL DID Registry
/// @notice UUPS-upgradeable registry that links OCL entities to canonical DID identifiers via pluggable verifiers.
/// @dev
///  - Access control:
///    - `DEFAULT_ADMIN_ROLE` manages pause/unpause, role assignment, and verifier registration.
///    - `RELAYER_ROLE` submits verified DID-link requests.
///    - `UPGRADER_ROLE` authorizes implementation upgrades.
///  - Security model:
///    - Verification is delegated to pluggable `IDidVerifier` contracts per (provider, subject).
///    - Registry enforces deadline, replay, and oclId checks BEFORE verifier dispatch.
///    - `requestId` replay protection guarantees each request is consumed once.
///    - Pausable circuit breaker can halt link operations.
///  - Data model:
///    - `activeDidHash` stores the currently active DID hash for each `(oclId, provider, subject)`.
///    - `didRecord` stores historical versions, active status, DID string, tier, and proof data.
///  - EIP-712 domain (`EIP712` inheritance) serves a dual purpose:
///    1. Defines the canonical domain parameters ("MoleculeOclDidRegistry", "1") that off-chain
///       signers (e.g. Kamu's EIP-712 signing endpoint) must use when computing the full EIP-712
///       digest for ed25519 proof generation.
///    2. Provides `_hashTypedDataV4()` used on-chain to domain-bind the `requestHash` before
///       passing it to verifiers, ensuring cross-chain and cross-contract replay protection at
///       the registry level.
contract MoleculeOclDidRegistry is
    Initializable,
    AccessControl,
    Pausable,
    EIP712,
    UUPSUpgradeable,
    IMoleculeOclDidRegistry
{
    /// @notice Role allowed to submit verified link requests.
    bytes32 public constant RELAYER_ROLE = keccak256("RELAYER_ROLE");
    /// @notice Role allowed to authorize UUPS implementation upgrades.
    bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");

    /// @notice Tracks consumed request IDs scoped to the `(oclId, provider, subject)` tuple
    ///         that signs and binds them. A single `requestId` value can be independently
    ///         consumed within distinct tuples; replay within the same tuple is rejected.
    mapping(
        bytes32 oclId
            => mapping(bytes32 provider => mapping(bytes32 subject => mapping(bytes32 requestId => bool used)))
    ) public usedRequestId;
    /// @notice Active DID hash for each `(oclId, provider, subject)` tuple.
    mapping(bytes32 oclId => mapping(bytes32 provider => mapping(bytes32 subject => bytes32 didHash))) public
        activeDidHash;
    /// @notice Full DID version history and metadata keyed by `(oclId, provider, subject, didHash)`.
    mapping(
        bytes32 oclId
            => mapping(bytes32 provider => mapping(bytes32 subject => mapping(bytes32 didHash => DidLinkRecord record)))
    ) public didRecord;
    /// @notice Verifier contract for each (provider, subject) pair.
    mapping(bytes32 provider => mapping(bytes32 subject => IDidVerifier)) public verifier;
    /// @notice Trusted canonical derivation source for `(tokenId => canonical account)` resolution.
    IOclDerivationConfig public derivationConfig;
    /// @notice Monotonic version counter for each `(oclId, provider, subject)` DID lineage.
    /// @dev Incremented on every successful DID transition. Guarantees that no two
    ///      `DidLinkRecord`s within the same tuple ever share a `version`, and that
    ///      versions are strictly increasing across the lineage.
    mapping(bytes32 oclId => mapping(bytes32 provider => mapping(bytes32 subject => uint64 version))) public
        didVersionCounter;

    /// @dev Reserved storage to allow future state additions without disturbing slot
    ///      derivations of inherited bases on impl swaps. Subtract from this gap when
    ///      introducing new state; do not reorder existing variables.
    uint256[50] private __gap;

    /// @notice Reverts when a signed link request is submitted after its deadline.
    error RequestExpired(uint256 deadline, uint256 nowTs);
    /// @notice Reverts when a request ID has already been consumed within its
    ///         `(oclId, provider, subject)` binding tuple.
    error RequestAlreadyUsed(bytes32 requestId);
    /// @notice Reverts when the supplied oclId fails structural validation.
    error InvalidOclId(bytes32 oclId);
    /// @notice Reverts when initializer admin is zero address.
    error InvalidAdmin(address admin);
    /// @notice Reverts when a relayer parameter is zero or, in `setRelayer`, when the
    ///         supplied `oldRelayer` does not currently hold `RELAYER_ROLE`.
    error InvalidRelayer(address relayer);
    /// @notice Reverts when no verifier is configured for the requested provider/subject.
    error NoVerifierConfigured(bytes32 provider, bytes32 subject);
    /// @notice Reverts when attempting to set a zero-address verifier.
    error InvalidVerifier(address verifier);
    /// @notice Reverts when `setVerifier` is called with a zero `provider` or `subject`
    ///         key. Both fields participate in EIP-712 binding scope; a zero key would
    ///         pollute the verifier registry under a slot that off-chain pipelines never
    ///         sign against.
    error InvalidProviderOrSubject(bytes32 provider, bytes32 subject);
    /// @notice Reverts when batch array lengths do not match.
    error BatchLengthMismatch(uint256 reqs, uint256 proofs, uint256 attestations);
    /// @notice Reverts when an empty batch is submitted.
    error BatchEmpty();
    /// @notice Reverts when the DID string is empty.
    error EmptyDid();
    /// @notice Reverts when `setDerivationConfig` receives a zero or non-contract address.
    error InvalidDerivationConfig(address derivationConfig);
    /// @notice Reverts when setting derivation config more than once.
    error DerivationConfigAlreadySet();
    /// @notice Reverts when EVM v1 semantic validation is required but config is unset.
    error DerivationConfigNotSet();
    /// @notice Reverts when embedded `(tokenId,address)` does not match canonical derivation output.
    error OclIdTokenAccountBindingMismatch(
        bytes32 oclId, uint256 tokenId, address packedAccount, address canonicalAccount
    );
    /// @notice Reverts on upgrade when the new implementation's EIP-712 domain `name`
    ///         does not match the current implementation's. Off-chain signers depend on
    ///         the domain remaining stable across upgrades.
    error EIP712NameChanged();
    /// @notice Reverts on upgrade when the new implementation's EIP-712 domain `version`
    ///         does not match the current implementation's.
    error EIP712VersionChanged();

    /// @custom:oz-upgrades-unsafe-allow constructor
    /// @dev The EIP-712 domain separator is safe behind a UUPS proxy because OpenZeppelin 5.x's
    ///      EIP712 computes it lazily from `block.chainid` and `address(this)` at call time, not
    ///      at construction time. The `name` and `version` strings set here are stored as
    ///      immutables in the implementation bytecode, which the proxy delegates into — so they
    ///      are shared correctly. Only the implementation's initializers are disabled; the proxy's
    ///      `initialize()` sets up access control roles.
    constructor() EIP712(MOLECULE_OCL_DID_REGISTRY_EIP712_NAME, MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION) {
        _disableInitializers();
    }

    /// @notice Initializes role assignments for the upgradeable instance.
    /// @param admin Address granted `DEFAULT_ADMIN_ROLE` and `UPGRADER_ROLE`.
    /// @param relayer Address granted `RELAYER_ROLE`.
    /// @dev Can only be called once due to `initializer`.
    function initialize(address admin, address relayer) external initializer {
        if (admin == address(0)) revert InvalidAdmin(admin);
        if (relayer == address(0)) revert InvalidRelayer(relayer);
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(UPGRADER_ROLE, admin);
        _grantRole(RELAYER_ROLE, relayer);
    }

    /// @notice Rotates relayer authorization from one address to another.
    /// @param oldRelayer Address that currently holds `RELAYER_ROLE`. Reverts with
    ///        `InvalidRelayer(oldRelayer)` if it does not.
    /// @param newRelayer Address to grant `RELAYER_ROLE`.
    /// @dev Restricted to `DEFAULT_ADMIN_ROLE`.
    function setRelayer(address oldRelayer, address newRelayer) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (newRelayer == address(0)) revert InvalidRelayer(newRelayer);
        if (!_revokeRole(RELAYER_ROLE, oldRelayer)) revert InvalidRelayer(oldRelayer);
        _grantRole(RELAYER_ROLE, newRelayer);
        emit RelayerUpdated(oldRelayer, newRelayer);
    }

    /// @notice Pauses DID linking operations.
    /// @dev Restricted to `DEFAULT_ADMIN_ROLE`.
    function pause() external onlyRole(DEFAULT_ADMIN_ROLE) {
        _pause();
    }

    /// @notice Unpauses DID linking operations.
    /// @dev Restricted to `DEFAULT_ADMIN_ROLE`.
    function unpause() external onlyRole(DEFAULT_ADMIN_ROLE) {
        _unpause();
    }

    /// @notice Registers a verifier contract for a (provider, subject) pair.
    /// @param provider DID provider key (e.g. `keccak256("odf")`).
    /// @param subject Subject slot within provider namespace (e.g. `keccak256("account")`).
    /// @param _verifier Verifier contract implementing `IDidVerifier`.
    function setVerifier(bytes32 provider, bytes32 subject, IDidVerifier _verifier)
        external
        onlyRole(DEFAULT_ADMIN_ROLE)
    {
        if (provider == bytes32(0) || subject == bytes32(0)) {
            revert InvalidProviderOrSubject(provider, subject);
        }
        if (address(_verifier) == address(0)) revert InvalidVerifier(address(0));
        verifier[provider][subject] = _verifier;
        emit VerifierSet(provider, subject, address(_verifier));
    }

    /// @notice Binds a trusted canonical derivation source once.
    /// @dev Restricted to `DEFAULT_ADMIN_ROLE`. Immutable after first set to reduce trust drift.
    function setDerivationConfig(address _derivationConfig) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (_derivationConfig == address(0) || _derivationConfig.code.length == 0) {
            revert InvalidDerivationConfig(_derivationConfig);
        }
        if (address(derivationConfig) != address(0)) revert DerivationConfigAlreadySet();
        derivationConfig = IOclDerivationConfig(_derivationConfig);
        emit DerivationConfigSet(_derivationConfig);
    }

    /// @notice Links a single DID to an OCL ID via a pluggable verifier.
    /// @param req EIP-712 request payload containing OCL ID, provider, subject, DID, replay ID, and deadline.
    /// @param proof Verifier-specific proof bytes (e.g. raw ed25519 signature).
    /// @param attestations Array of attestation signatures for the verifier.
    function linkDid(LinkDidRequest calldata req, bytes calldata proof, LinkDidAttestation[] calldata attestations)
        external
        onlyRole(RELAYER_ROLE)
        whenNotPaused
    {
        _linkDid(req, proof, attestations);
    }

    /// @notice Links multiple DIDs atomically in a single transaction.
    /// @param reqs Array of link requests.
    /// @param proofs Array of proof bytes (one per request).
    /// @param attestations Array of attestation arrays (one per request).
    function linkDidBatch(
        LinkDidRequest[] calldata reqs,
        bytes[] calldata proofs,
        LinkDidAttestation[][] calldata attestations
    ) external onlyRole(RELAYER_ROLE) whenNotPaused {
        uint256 len = reqs.length;
        if (len == 0) revert BatchEmpty();
        if (len != proofs.length || len != attestations.length) {
            revert BatchLengthMismatch(len, proofs.length, attestations.length);
        }

        for (uint256 i = 0; i < len; i++) {
            _linkDid(reqs[i], proofs[i], attestations[i]);
        }
    }

    /// @notice Returns the active DID string for an (oclId, provider, subject) tuple.
    /// @param oclId OCL entity ID.
    /// @param provider DID provider key.
    /// @param subject Subject slot within provider namespace.
    /// @return The active DID string, or empty string if no DID is linked.
    function getActiveDid(bytes32 oclId, bytes32 provider, bytes32 subject) external view returns (string memory) {
        bytes32 didHash = activeDidHash[oclId][provider][subject];
        return didRecord[oclId][provider][subject][didHash].did;
    }

    /// @notice Shared internal logic for linking a single DID.
    /// @dev Enforces shared controls (oclId, deadline, replay) BEFORE verifier dispatch.
    function _linkDid(LinkDidRequest calldata req, bytes calldata proof, LinkDidAttestation[] calldata attestations)
        internal
    {
        // --- Shared controls ---
        if (!OclIdLib.isStructurallyValid(req.oclId)) revert InvalidOclId(req.oclId);
        _validateOclIdSemanticBinding(req.oclId);
        if (bytes(req.did).length == 0) revert EmptyDid();
        if (req.deadline < block.timestamp) revert RequestExpired(req.deadline, block.timestamp);
        if (usedRequestId[req.oclId][req.provider][req.subject][req.requestId]) {
            revert RequestAlreadyUsed(req.requestId);
        }

        // --- Compute domain-bound request hash ---
        bytes32 requestHash = _hashTypedDataV4(_hashRequest(req));

        // --- Resolve verifier ---
        IDidVerifier v = verifier[req.provider][req.subject];
        if (address(v) == address(0)) revert NoVerifierConfigured(req.provider, req.subject);

        // --- Mark replay nonce consumed ---
        bytes32 proofHash = keccak256(proof);
        usedRequestId[req.oclId][req.provider][req.subject][req.requestId] = true;

        // --- Verification MUST pass before state mutation ---
        VerificationTier tier = v.verify(requestHash, proof, attestations);

        // --- Upsert ---
        _upsertDid(
            req.oclId,
            req.provider,
            req.subject,
            req.did,
            req.requestId,
            tier,
            proofHash,
            requestHash,
            proof,
            attestations
        );
    }

    /// @notice Activates a DID for a subject and preserves prior DID history.
    /// @dev
    ///  - Deactivates the prior active DID when rotating to a different DID hash.
    ///  - Each transition advances a per-`(oclId, provider, subject)` lineage counter, so every
    ///    record produced by this function carries a `version` that is unique and strictly
    ///    increasing within its tuple. Re-linking a previously used DID hash overwrites that
    ///    record's `version` with the latest activation index; earlier activations remain
    ///    observable through `DidLinked` and `DidDeactivated` event history.
    ///  - Re-linking an already-active DID is a no-op: no state change, no revert, no event.
    function _upsertDid(
        bytes32 oclId,
        bytes32 provider,
        bytes32 subject,
        string calldata did,
        bytes32 requestId,
        VerificationTier tier,
        bytes32 proofHash,
        bytes32 requestHash,
        bytes calldata proof,
        LinkDidAttestation[] calldata attestations
    ) internal {
        bytes32 newDidHash = keccak256(bytes(did));
        bytes32 previousDidHash = activeDidHash[oclId][provider][subject];

        // No-op for same active DID: skip redundant writes/events.
        if (previousDidHash == newDidHash) {
            return;
        }

        // Deactivate the previous active DID when rotating to a new one.
        if (previousDidHash != bytes32(0)) {
            DidLinkRecord storage previous = didRecord[oclId][provider][subject][previousDidHash];
            uint64 prevVersion = previous.version;
            previous.active = false;
            emit DidDeactivated(oclId, provider, subject, previousDidHash, prevVersion, requestId);
        }

        DidLinkRecord storage next = didRecord[oclId][provider][subject][newDidHash];
        // Lineage counter advances once per successful transition, ensuring versions are
        // unique and strictly monotonic across the (oclId, provider, subject) tuple.
        uint64 nextVersion = ++didVersionCounter[oclId][provider][subject];
        next.version = nextVersion;
        next.did = did;
        next.active = true;
        next.updatedAt = uint64(block.timestamp);
        next.tier = tier;
        next.proofHash = proofHash;
        next.proofBlockNumber = block.number;

        activeDidHash[oclId][provider][subject] = newDidHash;
        emit DidLinked(oclId, provider, subject, did, newDidHash, nextVersion, tier, requestHash, proof, attestations);
    }

    /// @notice Builds the EIP-712 struct hash for a link request.
    /// @param req Request payload to hash.
    /// @return EIP-712 struct hash of the link request. Combined with the registry's domain separator
    ///         in `_linkDid` before being passed to verifiers.
    function _hashRequest(LinkDidRequest calldata req) internal view returns (bytes32) {
        return keccak256(
            abi.encode(
                DID_REGISTRY_LINK_DID_REQUEST_TYPEHASH,
                req.oclId,
                req.provider,
                req.subject,
                keccak256(bytes(req.did)),
                req.requestId,
                req.deadline
            )
        );
    }

    /// @notice Enforces semantic token-account binding for EVM v1 oclIds.
    /// @dev No-op for non-EVM or non-v1 oclId formats to preserve forward compatibility.
    function _validateOclIdSemanticBinding(bytes32 oclId) internal view {
        if (OclIdLib.version(oclId) != OCL_ID_VERSION_1 || OclIdLib.namespace(oclId) != OCL_ID_NAMESPACE_EVM) return;

        IOclDerivationConfig config = derivationConfig;
        if (address(config) == address(0)) revert DerivationConfigNotSet();

        uint256 tokenId = uint256(OclIdLib.extractTokenId(oclId));
        address packedAccount = OclIdLib.extractAddress(oclId);
        address canonicalAccount = config.accountOf(tokenId);
        if (packedAccount != canonicalAccount) {
            revert OclIdTokenAccountBindingMismatch(oclId, tokenId, packedAccount, canonicalAccount);
        }
    }

    /// @notice UUPS authorization hook for implementation upgrades.
    /// @dev Restricted to `UPGRADER_ROLE`. Verifies that the new implementation preserves
    ///      the EIP-712 domain `name` and `version` so off-chain signers and any in-flight
    ///      signed requests are not silently invalidated by a domain swap on upgrade.
    function _authorizeUpgrade(address newImplementation) internal override onlyRole(UPGRADER_ROLE) {
        (, string memory newName, string memory newVersion,,,,) = IERC5267(newImplementation).eip712Domain();
        if (keccak256(bytes(newName)) != keccak256(bytes(_EIP712Name()))) revert EIP712NameChanged();
        if (keccak256(bytes(newVersion)) != keccak256(bytes(_EIP712Version()))) revert EIP712VersionChanged();
    }
}
