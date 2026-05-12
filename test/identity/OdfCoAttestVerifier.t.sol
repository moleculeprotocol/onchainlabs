// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {IAccessControl} from "@openzeppelin-contracts-5.6.0/access/IAccessControl.sol";

import {OdfCoAttestVerifier} from "src/identity/OdfCoAttestVerifier.sol";
import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {
    ODF_CO_ATTEST_VERIFIER_ID,
    CO_ATTESTATION_BINDING_TYPEHASH,
    ODF_CO_ATTEST_VERIFIER_EIP712_NAME,
    ODF_CO_ATTEST_VERIFIER_EIP712_VERSION,
    DID_REGISTRY_EIP712_DOMAIN_TYPEHASH
} from "src/types/Constants.sol";

contract OdfCoAttestVerifierTest is Test {
    OdfCoAttestVerifier internal verifier;

    address internal admin;
    uint256 internal kamuKey;
    address internal kamuAddr;
    uint256 internal moleculeKey;
    address internal moleculeAddr;
    address internal randomUser;

    function setUp() public {
        admin = makeAddr("admin");
        randomUser = makeAddr("random-user");
        (kamuAddr, kamuKey) = makeAddrAndKey("kamu-attester");
        (moleculeAddr, moleculeKey) = makeAddrAndKey("molecule-attester");

        verifier = new OdfCoAttestVerifier(kamuAddr, moleculeAddr, admin);
    }

    // ============================================================================
    // HELPERS
    // ============================================================================

    function _buildAttestations(bytes memory kamuSig, bytes memory moleculeSig)
        internal
        pure
        returns (IMoleculeOclDidRegistry.LinkDidAttestation[] memory)
    {
        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[](2);
        attestations[0] =
            IMoleculeOclDidRegistry.LinkDidAttestation({verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: kamuSig});
        attestations[1] =
            IMoleculeOclDidRegistry.LinkDidAttestation({verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: moleculeSig});
        return attestations;
    }

    function _buildReverseAttestations(bytes memory kamuSig, bytes memory moleculeSig)
        internal
        pure
        returns (IMoleculeOclDidRegistry.LinkDidAttestation[] memory)
    {
        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[](2);
        attestations[0] =
            IMoleculeOclDidRegistry.LinkDidAttestation({verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: moleculeSig});
        attestations[1] =
            IMoleculeOclDidRegistry.LinkDidAttestation({verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: kamuSig});
        return attestations;
    }

    /// @dev Kamu signs `proofHash` as raw ECDSA (no personal_sign prefix).
    function _signKamu(bytes32 proofHash, uint256 key) internal pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, proofHash);
        return abi.encodePacked(r, s, v);
    }

    /// @dev Molecule signs EIP-712 CoAttestationBinding under verifier's domain.
    function _signMolecule(bytes32 requestHash, bytes32 proofHash, uint256 key) internal view returns (bytes memory) {
        bytes32 bindingHash =
            keccak256(abi.encode(CO_ATTESTATION_BINDING_TYPEHASH, requestHash, ODF_CO_ATTEST_VERIFIER_ID, proofHash));
        bytes32 domainSeparator = keccak256(
            abi.encode(
                DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes(ODF_CO_ATTEST_VERIFIER_EIP712_NAME)),
                keccak256(bytes(ODF_CO_ATTEST_VERIFIER_EIP712_VERSION)),
                block.chainid,
                address(verifier)
            )
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", domainSeparator, bindingHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }

    // ============================================================================
    // CONSTRUCTOR
    // ============================================================================

    function test_RevertWhen_ConstructorKamuZero() public {
        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.InvalidAttesterAddress.selector, address(0)));
        new OdfCoAttestVerifier(address(0), moleculeAddr, admin);
    }

    function test_RevertWhen_ConstructorMoleculeZero() public {
        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.InvalidAttesterAddress.selector, address(0)));
        new OdfCoAttestVerifier(kamuAddr, address(0), admin);
    }

    function test_RevertWhen_AttestersConfiguredToSameAddress() public {
        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.AttesterCollision.selector, kamuAddr));
        new OdfCoAttestVerifier(kamuAddr, kamuAddr, admin);
    }

    /// @notice Asserts the constructor rejects a zero admin. Without this check, deploying
    ///         with `_admin == address(0)` permanently locks attester rotation — no
    ///         callable address holds DEFAULT_ADMIN_ROLE.
    function test_RevertWhen_DeployedWithZeroAdmin() public {
        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.InvalidAdminAddress.selector, address(0)));
        new OdfCoAttestVerifier(kamuAddr, moleculeAddr, address(0));
    }

    // ============================================================================
    // VERIFY HAPPY PATH
    // ============================================================================

    function test_Verify_HappyPath_BothAttestersValid() public {
        bytes memory proof = hex"aabbccdd";
        bytes32 proofHash = keccak256(proof);
        bytes32 requestHash = keccak256("test-request");

        bytes memory kamuSig = _signKamu(proofHash, kamuKey);
        bytes memory moleculeSig = _signMolecule(requestHash, proofHash, moleculeKey);

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations = _buildAttestations(kamuSig, moleculeSig);

        IMoleculeOclDidRegistry.VerificationTier tier = verifier.verify(requestHash, proof, attestations);
        assertEq(uint8(tier), uint8(IMoleculeOclDidRegistry.VerificationTier.CO_ATTESTED), "should return CO_ATTESTED");
    }

    function test_Verify_AttestationOrderIndependent() public {
        bytes memory proof = hex"112233445566";
        bytes32 proofHash = keccak256(proof);
        bytes32 requestHash = keccak256("order-test");

        bytes memory kamuSig = _signKamu(proofHash, kamuKey);
        bytes memory moleculeSig = _signMolecule(requestHash, proofHash, moleculeKey);

        // Reverse order: molecule first, kamu second
        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations =
            _buildReverseAttestations(kamuSig, moleculeSig);

        IMoleculeOclDidRegistry.VerificationTier tier = verifier.verify(requestHash, proof, attestations);
        assertEq(uint8(tier), uint8(IMoleculeOclDidRegistry.VerificationTier.CO_ATTESTED), "order should not matter");
    }

    // ============================================================================
    // VERIFY FAILURE CASES
    // ============================================================================

    function test_RevertWhen_KamuAttestationInvalid() public {
        bytes memory proof = hex"aabbccdd";
        bytes32 proofHash = keccak256(proof);
        bytes32 requestHash = keccak256("bad-kamu");

        (, uint256 wrongKey) = makeAddrAndKey("wrong-kamu");
        bytes memory badKamuSig = _signKamu(proofHash, wrongKey);
        bytes memory moleculeSig = _signMolecule(requestHash, proofHash, moleculeKey);

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations = _buildAttestations(badKamuSig, moleculeSig);

        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.MissingAttester.selector, kamuAddr));
        verifier.verify(requestHash, proof, attestations);
    }

    function test_RevertWhen_MoleculeAttestationInvalid() public {
        bytes memory proof = hex"aabbccdd";
        bytes32 proofHash = keccak256(proof);
        bytes32 requestHash = keccak256("bad-molecule");

        bytes memory kamuSig = _signKamu(proofHash, kamuKey);
        (, uint256 wrongKey) = makeAddrAndKey("wrong-molecule");
        bytes memory badMolecSig = _signMolecule(requestHash, proofHash, wrongKey);

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations = _buildAttestations(kamuSig, badMolecSig);

        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.MissingAttester.selector, moleculeAddr));
        verifier.verify(requestHash, proof, attestations);
    }

    function test_RevertWhen_BothAttestationsFromSameSigner() public {
        bytes memory proof = hex"aabbccdd";
        bytes32 proofHash = keccak256(proof);
        bytes32 requestHash = keccak256("dup-signer");

        // Both signed by kamu key — kamu raw ECDSA
        bytes memory kamuSig1 = _signKamu(proofHash, kamuKey);
        bytes memory kamuSig2 = _signKamu(proofHash, kamuKey);

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations = _buildAttestations(kamuSig1, kamuSig2);

        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.DuplicateAttester.selector, kamuAddr));
        verifier.verify(requestHash, proof, attestations);
    }

    function test_RevertWhen_WrongVerifierId() public {
        bytes memory proof = hex"aabbccdd";
        bytes32 proofHash = keccak256(proof);
        bytes32 requestHash = keccak256("wrong-vid");

        bytes memory kamuSig = _signKamu(proofHash, kamuKey);
        bytes memory moleculeSig = _signMolecule(requestHash, proofHash, moleculeKey);

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[](2);
        attestations[0] = IMoleculeOclDidRegistry.LinkDidAttestation({
            verifierId: keccak256("wrong/verifier/id"), signature: kamuSig
        });
        attestations[1] =
            IMoleculeOclDidRegistry.LinkDidAttestation({verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: moleculeSig});

        vm.expectRevert(
            abi.encodeWithSelector(
                OdfCoAttestVerifier.VerifierIdMismatch.selector,
                ODF_CO_ATTEST_VERIFIER_ID,
                keccak256("wrong/verifier/id")
            )
        );
        verifier.verify(requestHash, proof, attestations);
    }

    function test_RevertWhen_OnlyOneAttestation() public {
        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[](1);
        attestations[0] =
            IMoleculeOclDidRegistry.LinkDidAttestation({verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: hex"00"});

        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.InvalidAttestationCount.selector, 1));
        verifier.verify(bytes32(0), hex"00", attestations);
    }

    function test_RevertWhen_ThreeAttestations() public {
        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[](3);
        for (uint256 i = 0; i < 3; i++) {
            attestations[i] =
                IMoleculeOclDidRegistry.LinkDidAttestation({verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: hex"00"});
        }

        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.InvalidAttestationCount.selector, 3));
        verifier.verify(bytes32(0), hex"00", attestations);
    }

    function test_RevertWhen_ZeroProofBytes() public {
        bytes memory emptyProof = hex"";
        bytes32 proofHash = keccak256(emptyProof);
        bytes32 requestHash = keccak256("zero-proof");

        // Sign over keccak256("") — won't match unless kamu actually signed that
        (, uint256 randomKey) = makeAddrAndKey("random-signer");
        bytes memory badKamuSig = _signKamu(proofHash, randomKey);
        bytes memory moleculeSig = _signMolecule(requestHash, proofHash, moleculeKey);

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations = _buildAttestations(badKamuSig, moleculeSig);

        // Random signer won't match kamu → MissingAttester
        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.MissingAttester.selector, kamuAddr));
        verifier.verify(requestHash, emptyProof, attestations);
    }

    // ============================================================================
    // SIGNATURE SEMANTICS
    // ============================================================================

    /// @notice Kamu signs proofHash as raw ECDSA (no EIP-712 prefix, no personal_sign prefix).
    function test_KamuSignsRawProofHash() public {
        bytes memory proof = hex"deadbeef";
        bytes32 proofHash = keccak256(proof);
        bytes32 requestHash = keccak256("raw-test");

        // Sign proofHash directly (raw ECDSA, no prefix)
        bytes memory kamuSig = _signKamu(proofHash, kamuKey);
        bytes memory moleculeSig = _signMolecule(requestHash, proofHash, moleculeKey);

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations = _buildAttestations(kamuSig, moleculeSig);

        IMoleculeOclDidRegistry.VerificationTier tier = verifier.verify(requestHash, proof, attestations);
        assertEq(uint8(tier), uint8(IMoleculeOclDidRegistry.VerificationTier.CO_ATTESTED));
    }

    /// @notice Molecule signs full EIP-712 CoAttestationBinding under verifier's domain.
    function test_MoleculeSignsEIP712CoAttestationBinding() public {
        bytes memory proof = hex"cafebabe";
        bytes32 proofHash = keccak256(proof);
        bytes32 requestHash = keccak256("eip712-test");

        bytes memory kamuSig = _signKamu(proofHash, kamuKey);
        bytes memory moleculeSig = _signMolecule(requestHash, proofHash, moleculeKey);

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations = _buildAttestations(kamuSig, moleculeSig);

        IMoleculeOclDidRegistry.VerificationTier tier = verifier.verify(requestHash, proof, attestations);
        assertEq(uint8(tier), uint8(IMoleculeOclDidRegistry.VerificationTier.CO_ATTESTED));
    }

    /// @notice Molecule signature under wrong domain (e.g., different contract address) is rejected.
    function test_RevertWhen_MoleculeSignsUnderWrongDomain() public {
        bytes memory proof = hex"badd0000";
        bytes32 proofHash = keccak256(proof);
        bytes32 requestHash = keccak256("wrong-domain");

        bytes memory kamuSig = _signKamu(proofHash, kamuKey);

        // Sign under wrong domain (different verifyingContract)
        bytes32 bindingHash =
            keccak256(abi.encode(CO_ATTESTATION_BINDING_TYPEHASH, requestHash, ODF_CO_ATTEST_VERIFIER_ID, proofHash));
        bytes32 wrongDomainSep = keccak256(
            abi.encode(
                DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes(ODF_CO_ATTEST_VERIFIER_EIP712_NAME)),
                keccak256(bytes(ODF_CO_ATTEST_VERIFIER_EIP712_VERSION)),
                block.chainid,
                address(0xBEEF) // wrong contract
            )
        );
        bytes32 wrongDigest = keccak256(abi.encodePacked("\x19\x01", wrongDomainSep, bindingHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(moleculeKey, wrongDigest);
        bytes memory badMolecSig = abi.encodePacked(r, s, v);

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations = _buildAttestations(kamuSig, badMolecSig);

        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.MissingAttester.selector, moleculeAddr));
        verifier.verify(requestHash, proof, attestations);
    }

    // ============================================================================
    // ATTESTER ADMIN
    // ============================================================================

    function test_SetKamuAttester_AdminOnly() public {
        address newKamu = makeAddr("new-kamu");

        vm.expectEmit(true, true, false, false, address(verifier));
        emit OdfCoAttestVerifier.KamuAttesterUpdated(kamuAddr, newKamu);

        vm.prank(admin);
        verifier.setKamuAttester(newKamu);
        assertEq(verifier.kamuAttester(), newKamu);

        // Non-admin revert
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, verifier.ADMIN_ROLE()
            )
        );
        vm.prank(randomUser);
        verifier.setKamuAttester(makeAddr("another"));
    }

    function test_SetMoleculeAttester_AdminOnly() public {
        address newMolecule = makeAddr("new-molecule");

        vm.expectEmit(true, true, false, false, address(verifier));
        emit OdfCoAttestVerifier.MoleculeAttesterUpdated(moleculeAddr, newMolecule);

        vm.prank(admin);
        verifier.setMoleculeAttester(newMolecule);
        assertEq(verifier.moleculeAttester(), newMolecule);

        // Non-admin revert
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, verifier.ADMIN_ROLE()
            )
        );
        vm.prank(randomUser);
        verifier.setMoleculeAttester(makeAddr("another"));
    }

    function test_RevertWhen_SetKamuAttesterZero() public {
        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.InvalidAttesterAddress.selector, address(0)));
        vm.prank(admin);
        verifier.setKamuAttester(address(0));
    }

    function test_RevertWhen_SetMoleculeAttesterZero() public {
        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.InvalidAttesterAddress.selector, address(0)));
        vm.prank(admin);
        verifier.setMoleculeAttester(address(0));
    }

    function test_RevertWhen_SetKamuAttesterCollidesWithMolecule() public {
        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.AttesterCollision.selector, moleculeAddr));
        vm.prank(admin);
        verifier.setKamuAttester(moleculeAddr);
    }

    function test_RevertWhen_SetMoleculeAttesterCollidesWithKamu() public {
        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.AttesterCollision.selector, kamuAddr));
        vm.prank(admin);
        verifier.setMoleculeAttester(kamuAddr);
    }

    // ============================================================================
    // ATOMIC ATTESTER ROTATION
    // ============================================================================

    /// @notice Asserts the atomic setter writes both slots and emits both update events
    ///         within a single transaction.
    function test_SetAttesters_AtomicSwap() public {
        address newKamu = makeAddr("atomic-new-kamu");
        address newMolecule = makeAddr("atomic-new-molecule");

        vm.expectEmit(true, true, false, false, address(verifier));
        emit OdfCoAttestVerifier.KamuAttesterUpdated(kamuAddr, newKamu);
        vm.expectEmit(true, true, false, false, address(verifier));
        emit OdfCoAttestVerifier.MoleculeAttesterUpdated(moleculeAddr, newMolecule);

        vm.prank(admin);
        verifier.setAttesters(newKamu, newMolecule);

        assertEq(verifier.kamuAttester(), newKamu, "kamu not updated");
        assertEq(verifier.moleculeAttester(), newMolecule, "molecule not updated");
    }

    /// @notice Asserts the atomic setter handles a rotation whose new pair overlaps the
    ///         current pair — promoting the existing Molecule attester into Kamu's slot
    ///         while introducing a fresh Molecule attester. The per-attester setters
    ///         cannot perform such a rotation directly because each enforces non-collision
    ///         against the unchanged sibling; the atomic path only checks the two new
    ///         addresses against each other.
    function test_SetAttesters_HandlesOverlapWithCurrent() public {
        address newKamu = moleculeAddr; // promote molecule into kamu's slot
        address newMolecule = makeAddr("fresh-molecule");

        vm.prank(admin);
        verifier.setAttesters(newKamu, newMolecule);

        assertEq(verifier.kamuAttester(), newKamu, "kamu must be the prior molecule address");
        assertEq(verifier.moleculeAttester(), newMolecule, "molecule must be the fresh address");
    }

    function test_RevertWhen_SetAttesters_KamuZero() public {
        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.InvalidAttesterAddress.selector, address(0)));
        vm.prank(admin);
        verifier.setAttesters(address(0), makeAddr("any-molecule"));
    }

    function test_RevertWhen_SetAttesters_MoleculeZero() public {
        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.InvalidAttesterAddress.selector, address(0)));
        vm.prank(admin);
        verifier.setAttesters(makeAddr("any-kamu"), address(0));
    }

    function test_RevertWhen_SetAttesters_Collision() public {
        address dupe = makeAddr("dupe");
        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.AttesterCollision.selector, dupe));
        vm.prank(admin);
        verifier.setAttesters(dupe, dupe);
    }

    function test_RevertWhen_SetAttesters_NonAdmin() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, verifier.ADMIN_ROLE()
            )
        );
        vm.prank(randomUser);
        verifier.setAttesters(makeAddr("k"), makeAddr("m"));
    }

    // ============================================================================
    // ROTATION
    // ============================================================================

    function test_Verify_AfterAttesterRotation() public {
        (address newKamu, uint256 newKamuKey) = makeAddrAndKey("new-kamu-rotated");

        vm.prank(admin);
        verifier.setKamuAttester(newKamu);

        bytes memory proof = hex"aabb0011";
        bytes32 proofHash = keccak256(proof);
        bytes32 requestHash = keccak256("rotation-test");

        bytes memory kamuSig = _signKamu(proofHash, newKamuKey);
        bytes memory moleculeSig = _signMolecule(requestHash, proofHash, moleculeKey);

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations = _buildAttestations(kamuSig, moleculeSig);

        IMoleculeOclDidRegistry.VerificationTier tier = verifier.verify(requestHash, proof, attestations);
        assertEq(uint8(tier), uint8(IMoleculeOclDidRegistry.VerificationTier.CO_ATTESTED));
    }

    function test_RevertWhen_OldAttesterAfterRotation() public {
        (address newKamu,) = makeAddrAndKey("new-kamu-rotated2");
        vm.prank(admin);
        verifier.setKamuAttester(newKamu);

        bytes memory proof = hex"cc000011";
        bytes32 proofHash = keccak256(proof);
        bytes32 requestHash = keccak256("old-key-test");

        // Sign with OLD key
        bytes memory oldKamuSig = _signKamu(proofHash, kamuKey);
        bytes memory moleculeSig = _signMolecule(requestHash, proofHash, moleculeKey);

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations = _buildAttestations(oldKamuSig, moleculeSig);

        vm.expectRevert(abi.encodeWithSelector(OdfCoAttestVerifier.MissingAttester.selector, newKamu));
        verifier.verify(requestHash, proof, attestations);
    }
}
