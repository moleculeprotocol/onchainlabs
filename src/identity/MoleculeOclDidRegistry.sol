// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {AccessControl} from "@openzeppelin-contracts-5.6.0/access/AccessControl.sol";
import {Pausable} from "@openzeppelin-contracts-5.6.0/utils/Pausable.sol";
import {EIP712} from "@openzeppelin-contracts-5.6.0/utils/cryptography/EIP712.sol";
import {ECDSA} from "@openzeppelin-contracts-5.6.0/utils/cryptography/ECDSA.sol";
import {Strings} from "@openzeppelin-contracts-5.6.0/utils/Strings.sol";
import {UUPSUpgradeable} from "@openzeppelin-contracts-5.6.0/proxy/utils/UUPSUpgradeable.sol";
import {Initializable} from "@openzeppelin-contracts-5.6.0/proxy/utils/Initializable.sol";

import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";
import {
    DID_PKH_EIP155_PREFIX,
    MOLECULE_OCL_DID_REGISTRY_EIP712_NAME,
    MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION,
    DID_REGISTRY_PROVIDER_ODF,
    DID_REGISTRY_SUBJECT_ACCOUNT,
    DID_REGISTRY_SUBJECT_DATA_ROOM,
    DID_REGISTRY_ODF_DATA_ROOM_INFO_TYPEHASH,
    DID_REGISTRY_LINK_ODF_DATA_ROOM_REQUEST_TYPEHASH
} from "src/types/Constants.sol";

// aderyn-fp-next-line(contract-locks-ether)
/// @title Molecule OCL DID Registry
/// @notice UUPS-upgradeable registry that links OCL entities to canonical `did:pkh` identifiers.
/// @dev
///  - Access control:
///    - `DEFAULT_ADMIN_ROLE` manages pause/unpause and role assignment.
///    - `RELAYER_ROLE` submits signed DID-link requests.
///    - `UPGRADER_ROLE` authorizes implementation upgrades.
///  - Security model:
///    - Requests are EIP-712 signed by both the account DID owner and data room DID owner.
///    - `requestId` replay protection guarantees each request is consumed once.
///    - Pausable circuit breaker can halt link operations.
///  - Data model:
///    - `activeDidHash` stores the currently active DID hash for each `(oclId, provider, subject)`.
///    - `didRecord` stores historical versions and active status for each DID hash.
contract MoleculeOclDidRegistry is
    Initializable,
    AccessControl,
    Pausable,
    EIP712,
    UUPSUpgradeable,
    IMoleculeOclDidRegistry
{
    using ECDSA for bytes32;

    /// @notice Role allowed to submit signed link requests to `linkOdfDataRoom`.
    bytes32 public constant RELAYER_ROLE = keccak256("RELAYER_ROLE");
    /// @notice Role allowed to authorize UUPS implementation upgrades.
    bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");

    /// @notice Tracks consumed request IDs to prevent replay across all OCL IDs.
    mapping(bytes32 requestId => bool used) public usedRequestId;
    /// @notice Active DID hash for each `(oclId, provider, subject)` tuple.
    mapping(bytes32 oclId => mapping(bytes32 provider => mapping(bytes32 subject => bytes32 didHash))) public activeDidHash;
    /// @notice Full DID version history and metadata keyed by `(oclId, provider, subject, didHash)`.
    mapping(
        bytes32 oclId
            => mapping(bytes32 provider => mapping(bytes32 subject => mapping(bytes32 didHash => DidLinkRecord record)))
    ) public didRecord;

    /// @notice Reverts when a signed link request is submitted after its deadline.
    error RequestExpired(uint256 deadline, uint256 nowTs);
    /// @notice Reverts when a request ID has already been consumed.
    error RequestAlreadyUsed(bytes32 requestId);
    /// @notice Reverts when DID format is not `did:pkh:eip155:<chainId>:<checksumAddress>`.
    error InvalidDidFormat(string did);
    /// @notice Reverts when DID chain ID is missing, malformed, or zero.
    error InvalidDidChainId(string did);
    /// @notice Reverts when address inside DID is not EIP-55 checksummed.
    error InvalidDidChecksum(string did);
    /// @notice Reverts when recovered signer does not match address encoded in the DID.
    error InvalidDidSignature(string did, address recovered, address expected);
    /// @notice Reverts when ECDSA signature length is not exactly 65 bytes.
    error InvalidSignatureLength(uint256 length);
    /// @notice Reverts when the supplied oclId fails structural validation.
    error InvalidOclId(bytes32 oclId);
    /// @notice Reverts when both DID upserts are no-ops (both DIDs already active).
    error LinkNoOp(bytes32 oclId, bytes32 requestId);
    /// @notice Reverts when initializer admin is zero address.
    error InvalidAdmin(address admin);
    /// @notice Reverts when initializer relayer is zero address.
    error InvalidRelayer(address relayer);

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
        if (admin == address(0)) {
            revert InvalidAdmin(admin);
        }
        if (relayer == address(0)) {
            revert InvalidRelayer(relayer);
        }
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(UPGRADER_ROLE, admin);
        _grantRole(RELAYER_ROLE, relayer);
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

    /// @notice Links account and data room DIDs to an OCL ID using dual EIP-712 signatures.
    /// @param req EIP-712 request payload containing OCL ID, DID info, replay ID, and deadline.
    /// @param sigs Signatures from both subject DIDs over the same typed request digest.
    /// @dev
    ///  - Only callable by `RELAYER_ROLE`.
    ///  - Enforces deadline and request replay protection.
    ///  - Verifies each signer against its corresponding DID-encoded address.
    ///  - Upserts both account and data room DID records atomically.
    function linkOdfDataRoom(LinkOdfDataRoomRequest calldata req, LinkOdfDataRoomSignatures calldata sigs)
        external
        onlyRole(RELAYER_ROLE)
        whenNotPaused
    {
        if (!OclIdLib.isStructurallyValid(req.oclId)) {
            revert InvalidOclId(req.oclId);
        }
        if (req.deadline < block.timestamp) {
            revert RequestExpired(req.deadline, block.timestamp);
        }
        if (usedRequestId[req.requestId]) {
            revert RequestAlreadyUsed(req.requestId);
        }

        bytes32 digest = _hashTypedDataV4(_hashRequest(req));
        // Recover both signers from the same typed data digest.
        address accountSigner = _recover(digest, sigs.accountSig);
        address dataRoomSigner = _recover(digest, sigs.dataRoomSig);

        // Bind each signature to the DID subject by parsing the DID-encoded address.
        address accountDidAddress = _didPkhToAddress(req.info.accountDid);
        if (accountSigner != accountDidAddress) {
            revert InvalidDidSignature(req.info.accountDid, accountSigner, accountDidAddress);
        }
        address dataRoomDidAddress = _didPkhToAddress(req.info.dataRoomDid);
        if (dataRoomSigner != dataRoomDidAddress) {
            revert InvalidDidSignature(req.info.dataRoomDid, dataRoomSigner, dataRoomDidAddress);
        }

        // Mark replay nonce as consumed before state mutations complete.
        usedRequestId[req.requestId] = true;

        bool accountMutated = _upsertDid(
            req.oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, req.info.accountDid, req.requestId
        );
        bool dataRoomMutated = _upsertDid(
            req.oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM, req.info.dataRoomDid, req.requestId
        );

        // Revert when both upserts are no-ops to avoid silently burning request IDs.
        if (!accountMutated && !dataRoomMutated) {
            revert LinkNoOp(req.oclId, req.requestId);
        }
    }

    /// @notice Activates a DID for a subject and preserves prior DID history.
    /// @param oclId OCL entity ID namespace.
    /// @param provider DID provider key (e.g. Kamu).
    /// @param subject Subject slot within provider namespace.
    /// @param canonicalDid Canonical `did:pkh` string to activate.
    /// @param requestId Request ID used for replay-safe audit trail in events.
    /// @return mutated True if the record was changed, false if the DID was already active (no-op).
    /// @dev
    ///  - Deactivates prior active DID if it differs from `canonicalDid`.
    ///  - Maintains monotonic version progression for DID transitions.
    ///  - Re-linking an already-active DID returns false (no state change).
    function _upsertDid(
        bytes32 oclId,
        bytes32 provider,
        bytes32 subject,
        string calldata canonicalDid,
        bytes32 requestId
    ) internal returns (bool mutated) {
        bytes32 newDidHash = keccak256(bytes(canonicalDid));
        bytes32 previousDidHash = activeDidHash[oclId][provider][subject];

        // No-op for same active DID: skip redundant writes/events.
        if (previousDidHash == newDidHash) {
            return false;
        }

        // Deactivate the previous active DID when rotating to a new one.
        // Note: `previousDidHash != newDidHash` is guaranteed here because the early return
        // above handles the equal case.
        if (previousDidHash != bytes32(0)) {
            DidLinkRecord storage previous = didRecord[oclId][provider][subject][previousDidHash];
            previous.active = false;
            emit DidDeactivated(oclId, provider, subject, previousDidHash, previous.version, requestId);
        }

        DidLinkRecord storage next = didRecord[oclId][provider][subject][newDidHash];
        if (next.version == 0) {
            // First time this DID hash appears: derive version from prior active record.
            uint64 previousVersion =
                previousDidHash == bytes32(0) ? 0 : didRecord[oclId][provider][subject][previousDidHash].version;
            next.version = previousVersion + 1;
        } else {
            // DID hash existed historically and is being re-activated: advance version.
            next.version += 1;
        }
        next.active = true;
        next.updatedAt = uint64(block.timestamp);

        activeDidHash[oclId][provider][subject] = newDidHash;
        emit DidLinked(oclId, provider, subject, newDidHash, canonicalDid, next.version, requestId);
        return true;
    }

    /// @notice Builds the EIP-712 struct hash for a link request.
    /// @param req Request payload to hash.
    /// @return Struct hash used with `_hashTypedDataV4` for signature verification.
    /// @dev Nested struct fields that are dynamic strings are hashed as `keccak256(bytes(...))`.
    function _hashRequest(LinkOdfDataRoomRequest calldata req) internal pure returns (bytes32) {
        return keccak256(
            abi.encode(
                DID_REGISTRY_LINK_ODF_DATA_ROOM_REQUEST_TYPEHASH,
                req.oclId,
                keccak256(
                    abi.encode(
                        DID_REGISTRY_ODF_DATA_ROOM_INFO_TYPEHASH,
                        keccak256(bytes(req.info.accountDid)),
                        keccak256(bytes(req.info.dataRoomDid))
                    )
                ),
                req.requestId,
                req.deadline
            )
        );
    }

    /// @notice Recovers an EOA signer from a 65-byte ECDSA signature.
    /// @param digest EIP-712 message digest.
    /// @param signature Signature bytes `(r,s,v)`.
    /// @return signer Recovered signer address.
    /// @dev Enforces strict 65-byte signatures before calling OpenZeppelin `ECDSA.recover`.
    function _recover(bytes32 digest, bytes calldata signature) internal pure returns (address signer) {
        if (signature.length != 65) {
            revert InvalidSignatureLength(signature.length);
        }
        signer = digest.recover(signature);
    }

    /// @notice Parses and validates a `did:pkh:eip155` DID string into an EVM address.
    /// @param did Canonical DID string: `did:pkh:eip155:<chainId>:<EIP55 address>`.
    /// @return Parsed address component from the DID.
    /// @dev
    ///  - Validates static prefix and numeric non-zero chain ID format.
    ///  - Enforces exact address length (`0x` + 40 hex chars).
    ///  - Recomputes EIP-55 checksum and compares byte-for-byte.
    function _didPkhToAddress(string calldata did) internal pure returns (address) {
        bytes memory didBytes = bytes(did);
        bytes memory prefixBytes = bytes(DID_PKH_EIP155_PREFIX);
        uint256 didLength = didBytes.length;
        uint256 prefixLength = prefixBytes.length;
        // DID must contain more bytes than the static prefix, otherwise
        // required segments (`<chainId>:<address>`) are missing.
        if (didLength <= prefixLength) {
            revert InvalidDidFormat(did);
        }

        // Byte-by-byte prefix check avoids allocating substrings and enforces
        // exact canonical form (e.g. `did:pkh:eip155:`).
        for (uint256 i = 0; i < prefixLength; i++) {
            if (didBytes[i] != prefixBytes[i]) {
                revert InvalidDidFormat(did);
            }
        }

        // Parse `<chainId>` until the next ':' delimiter.
        uint256 chainIdStart = prefixLength;
        uint256 idx = chainIdStart;
        // Scan the chainId segment until the next ':' and only allow digits.
        while (idx < didLength && didBytes[idx] != ":") {
            uint8 charCode = uint8(didBytes[idx]);
            if (charCode < 48 || charCode > 57) {
                revert InvalidDidChainId(did);
            }
            idx++;
        }
        // Reject empty chainId (`...::...`) or missing delimiter/address suffix.
        if (idx == chainIdStart || idx >= didLength) {
            revert InvalidDidChainId(did);
        }
        // Reject leading zeros to keep a single canonical textual encoding.
        if (didBytes[chainIdStart] == "0" && idx - chainIdStart > 1) {
            revert InvalidDidChainId(did);
        }
        // Parse validated decimal chainId and enforce non-zero network id.
        // Note: The chain ID inside the DID is validated for format only (non-zero, no leading
        // zeros). It is intentionally NOT compared to `block.chainid` so that the registry
        // accepts DIDs referencing any valid chain. Cross-chain signature replay is already
        // prevented by the EIP-712 domain separator which binds to `block.chainid` and
        // `address(this)`.
        uint256 chainId = Strings.parseUint(did, chainIdStart, idx);
        if (chainId == 0) {
            revert InvalidDidChainId(did);
        }

        // The address segment must be exactly `0x` + 40 hex characters.
        uint256 addrStart = idx + 1;
        if (didLength - addrStart != 42) {
            revert InvalidDidFormat(did);
        }
        address parsedAddress = Strings.parseAddress(did, addrStart, didLength);
        // Enforce canonical EIP-55 checksum formatting.
        bytes memory checksumAddress = bytes(Strings.toChecksumHexString(parsedAddress));
        for (uint256 j = 0; j < 42; j++) {
            if (didBytes[addrStart + j] != checksumAddress[j]) {
                revert InvalidDidChecksum(did);
            }
        }
        return parsedAddress;
    }

    /// @notice UUPS authorization hook for implementation upgrades.
    /// @dev Restricted to `UPGRADER_ROLE`.
    function _authorizeUpgrade(address) internal override onlyRole(UPGRADER_ROLE) {}
}
