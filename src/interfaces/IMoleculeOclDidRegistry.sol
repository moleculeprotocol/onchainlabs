// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IDidVerifier} from "src/interfaces/IDidVerifier.sol";

interface IMoleculeOclDidRegistry {
    enum VerificationTier {
        ONCHAIN_VERIFIED,
        CO_ATTESTED
    }

    struct LinkDidRequest {
        bytes32 oclId;
        bytes32 provider;
        bytes32 subject;
        string did;
        bytes32 requestId;
        uint256 deadline;
    }

    struct LinkDidAttestation {
        bytes32 verifierId;
        bytes signature;
    }

    struct DidLinkRecord {
        string did;
        bool active;
        uint64 version;
        uint64 updatedAt;
        VerificationTier tier;
        bytes32 proofHash;
        uint256 proofBlockNumber;
    }

    event DidLinked(
        bytes32 indexed oclId,
        bytes32 indexed provider,
        bytes32 subject,
        string did,
        bytes32 didHash,
        uint64 version,
        VerificationTier tier,
        bytes32 requestHash,
        bytes proof,
        LinkDidAttestation[] attestations
    );

    event DidDeactivated(
        bytes32 indexed oclId,
        bytes32 indexed provider,
        bytes32 indexed subject,
        bytes32 didHash,
        uint64 version,
        bytes32 requestId
    );

    event VerifierSet(bytes32 indexed provider, bytes32 indexed subject, address verifier);
    event RelayerUpdated(address indexed oldRelayer, address indexed newRelayer);
    event DerivationConfigSet(address indexed derivationConfig);

    function linkDid(LinkDidRequest calldata req, bytes calldata proof, LinkDidAttestation[] calldata attestations)
        external;

    function linkDidBatch(
        LinkDidRequest[] calldata reqs,
        bytes[] calldata proofs,
        LinkDidAttestation[][] calldata attestations
    ) external;

    function getActiveDid(bytes32 oclId, bytes32 provider, bytes32 subject) external view returns (string memory);

    function setVerifier(bytes32 provider, bytes32 subject, IDidVerifier verifier) external;

    function setDerivationConfig(address derivationConfig) external;

    function setRelayer(address oldRelayer, address newRelayer) external;

    /// @notice Initializes the registry proxy instance.
    /// @param admin Address granted admin roles.
    /// @param relayer Address granted the relayer role.
    function initialize(address admin, address relayer) external;

    /// @notice Pauses all DID operations.
    function pause() external;

    /// @notice Unpauses all DID operations.
    function unpause() external;
}
