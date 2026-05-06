// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {EIP712} from "@openzeppelin-contracts-5.6.0/utils/cryptography/EIP712.sol";
import {ECDSA} from "@openzeppelin-contracts-5.6.0/utils/cryptography/ECDSA.sol";
import {AccessControl} from "@openzeppelin-contracts-5.6.0/access/AccessControl.sol";

import {IDidVerifier} from "src/interfaces/IDidVerifier.sol";
import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {
    ODF_CO_ATTEST_VERIFIER_ID,
    CO_ATTESTATION_BINDING_TYPEHASH,
    ODF_CO_ATTEST_VERIFIER_EIP712_NAME,
    ODF_CO_ATTEST_VERIFIER_EIP712_VERSION
} from "src/types/Constants.sol";

/// @title ODF Co-Attestation Verifier
/// @notice Asymmetric co-attestation verifier for Kamu ed25519 DIDs.
/// @dev
///  - Kamu signs `proofHash` as raw ECDSA (no EIP-191 prefix, no EIP-712 wrapping).
///  - Molecule signs `CoAttestationBinding` EIP-712 digest under the verifier's own domain.
///  - Attestation signer identity is resolved by `ecrecover` result, not array position.
///  - Both `kamuAttester` and `moleculeAttester` must be present and distinct.
contract OdfCoAttestVerifier is EIP712, AccessControl, IDidVerifier {
    bytes32 public constant ADMIN_ROLE = DEFAULT_ADMIN_ROLE;

    /// @notice Allowlisted Kamu attestation address.
    address public kamuAttester;
    /// @notice Allowlisted Molecule attestation address.
    address public moleculeAttester;
    /// @notice Immutable verifier policy ID.
    bytes32 public immutable VERIFIER_ID;

    error InvalidKamuAttestation(address recovered, address expected);
    error InvalidMoleculeAttestation(address recovered, address expected);
    error MissingAttester(address expected);
    error DuplicateAttester(address attester);
    error InvalidAttesterAddress(address attester);
    /// @notice Reverts when the constructor is supplied a zero `_admin`. Without a non-zero
    ///         admin, no callable address would hold `DEFAULT_ADMIN_ROLE` and attester
    ///         rotation would be permanently locked.
    error InvalidAdminAddress(address admin);
    error AttesterCollision(address attester);
    error InvalidAttestationCount(uint256 count);
    error VerifierIdMismatch(bytes32 expected, bytes32 actual);

    event KamuAttesterUpdated(address indexed oldAttester, address indexed newAttester);
    event MoleculeAttesterUpdated(address indexed oldAttester, address indexed newAttester);

    /// @notice Deploys the verifier with initial attester addresses.
    /// @param _kamuAttester Kamu's secp256k1 attestation address.
    /// @param _moleculeAttester Molecule's secp256k1 attestation address.
    /// @param _admin Admin address for attester rotation.
    constructor(address _kamuAttester, address _moleculeAttester, address _admin)
        EIP712(ODF_CO_ATTEST_VERIFIER_EIP712_NAME, ODF_CO_ATTEST_VERIFIER_EIP712_VERSION)
    {
        if (_kamuAttester == address(0)) revert InvalidAttesterAddress(_kamuAttester);
        if (_moleculeAttester == address(0)) revert InvalidAttesterAddress(_moleculeAttester);
        if (_kamuAttester == _moleculeAttester) revert AttesterCollision(_kamuAttester);
        if (_admin == address(0)) revert InvalidAdminAddress(_admin);

        kamuAttester = _kamuAttester;
        moleculeAttester = _moleculeAttester;
        VERIFIER_ID = ODF_CO_ATTEST_VERIFIER_ID;

        _grantRole(DEFAULT_ADMIN_ROLE, _admin);
    }

    /// @notice Verifies asymmetric co-attestation from Kamu and Molecule.
    /// @param requestHash EIP-712 struct hash of the `LinkDidRequest`.
    /// @param proof Raw ed25519 signature bytes from Kamu response.
    /// @param attestations Exactly 2 attestations (order-independent).
    /// @return CO_ATTESTED verification tier.
    function verify(
        bytes32 requestHash,
        bytes calldata proof,
        IMoleculeOclDidRegistry.LinkDidAttestation[] calldata attestations
    ) external returns (IMoleculeOclDidRegistry.VerificationTier) {
        if (attestations.length != 2) revert InvalidAttestationCount(attestations.length);

        bytes32 proofHash = keccak256(proof);

        // Resolve attestations by recovered signer
        address kamuRecovered;
        address moleculeRecovered;

        for (uint256 i = 0; i < 2; i++) {
            if (attestations[i].verifierId != VERIFIER_ID) {
                revert VerifierIdMismatch(VERIFIER_ID, attestations[i].verifierId);
            }

            // Try Kamu: raw ECDSA over proofHash (no personal_sign prefix)
            address recovered = ECDSA.recover(proofHash, attestations[i].signature);
            if (recovered == kamuAttester) {
                if (kamuRecovered != address(0)) revert DuplicateAttester(recovered);
                kamuRecovered = recovered;
            } else {
                // Try Molecule: EIP-712 CoAttestationBinding
                bytes32 bindingHash = _hashCoAttestationBinding(requestHash, VERIFIER_ID, proofHash);
                bytes32 moleculeDigest = _hashTypedDataV4(bindingHash);
                recovered = ECDSA.recover(moleculeDigest, attestations[i].signature);
                if (recovered == moleculeAttester) {
                    if (moleculeRecovered != address(0)) revert DuplicateAttester(recovered);
                    moleculeRecovered = recovered;
                }
            }
        }

        if (kamuRecovered == address(0)) revert MissingAttester(kamuAttester);
        if (moleculeRecovered == address(0)) revert MissingAttester(moleculeAttester);

        return IMoleculeOclDidRegistry.VerificationTier.CO_ATTESTED;
    }

    /// @notice Rotates the Kamu attester address.
    /// @param _attester New Kamu attestation address.
    function setKamuAttester(address _attester) external onlyRole(ADMIN_ROLE) {
        if (_attester == address(0)) revert InvalidAttesterAddress(_attester);
        if (_attester == moleculeAttester) revert AttesterCollision(_attester);
        emit KamuAttesterUpdated(kamuAttester, _attester);
        kamuAttester = _attester;
    }

    /// @notice Rotates the Molecule attester address.
    /// @param _attester New Molecule attestation address.
    function setMoleculeAttester(address _attester) external onlyRole(ADMIN_ROLE) {
        if (_attester == address(0)) revert InvalidAttesterAddress(_attester);
        if (_attester == kamuAttester) revert AttesterCollision(_attester);
        emit MoleculeAttesterUpdated(moleculeAttester, _attester);
        moleculeAttester = _attester;
    }

    /// @notice Atomically rotates both attester addresses in a single call.
    /// @dev Necessary when the new pair overlaps the current pair (e.g. promoting the
    ///      existing Molecule attester into Kamu's slot while introducing a fresh Molecule
    ///      attester). The per-attester setters cannot perform such a rotation directly
    ///      because each enforces non-collision against the unchanged sibling; this setter
    ///      assigns both at once and only checks collision between the two new addresses.
    /// @param _kamu New Kamu attestation address.
    /// @param _molecule New Molecule attestation address.
    function setAttesters(address _kamu, address _molecule) external onlyRole(ADMIN_ROLE) {
        if (_kamu == address(0)) revert InvalidAttesterAddress(_kamu);
        if (_molecule == address(0)) revert InvalidAttesterAddress(_molecule);
        if (_kamu == _molecule) revert AttesterCollision(_kamu);
        emit KamuAttesterUpdated(kamuAttester, _kamu);
        emit MoleculeAttesterUpdated(moleculeAttester, _molecule);
        kamuAttester = _kamu;
        moleculeAttester = _molecule;
    }

    /// @notice Computes the EIP-712 struct hash for a `CoAttestationBinding`.
    function _hashCoAttestationBinding(bytes32 requestHash, bytes32 verifierId, bytes32 proofHash)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(CO_ATTESTATION_BINDING_TYPEHASH, requestHash, verifierId, proofHash));
    }
}
