// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";

/// @title IDidVerifier
/// @notice Strategy interface for DID-link verification policies.
/// @dev Implementations are routed by `verifierId` from the registry. Different verifier
///      policies (CO_ATTESTED, ATTESTED, COMMUNITY, future stake- or ZK-backed tiers) may
///      use entirely different cryptography and state models.
interface IDidVerifier {
    /// @notice Verifies a DID-link request under this verifier's policy.
    /// @dev Intentionally non-view. The current implementation is read-only (ECDSA recovery,
    ///      EIP-712 hashing, storage reads of attester allowlists), but the interface is
    ///      left mutable to support future implementations that legitimately write state —
    ///      e.g., proof-level replay nullifiers at verifier scope, per-attester rate
    ///      limits or cooldowns, slashing or reputation hooks, or verifiers that issue
    ///      on-chain attestations as a side effect. Callers that require a view-context
    ///      invocation should not bind to this interface.
    /// @param requestHash EIP-712 struct hash of the request being verified.
    /// @param proof Implementation-defined proof bytes (e.g., raw signature).
    /// @param attestations Caller-supplied attestation set; format is policy-defined.
    /// @return tier The verification tier achieved on success; the function reverts otherwise.
    function verify(
        bytes32 requestHash,
        bytes calldata proof,
        IMoleculeOclDidRegistry.LinkDidAttestation[] calldata attestations
    ) external returns (IMoleculeOclDidRegistry.VerificationTier tier);
}
