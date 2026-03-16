// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";

import {OdfCoAttestVerifier} from "src/identity/OdfCoAttestVerifier.sol";
import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {
    SECP256K1_ORDER,
    ODF_CO_ATTEST_VERIFIER_ID,
    CO_ATTESTATION_BINDING_TYPEHASH,
    ODF_CO_ATTEST_VERIFIER_EIP712_NAME,
    ODF_CO_ATTEST_VERIFIER_EIP712_VERSION,
    DID_REGISTRY_EIP712_DOMAIN_TYPEHASH
} from "src/types/Constants.sol";

contract OdfCoAttestVerifierFuzzTest is Test {
    OdfCoAttestVerifier internal verifier;

    address internal admin;
    uint256 internal kamuKey;
    address internal kamuAddr;
    uint256 internal moleculeKey;
    address internal moleculeAddr;

    function setUp() public {
        admin = makeAddr("admin");
        (kamuAddr, kamuKey) = makeAddrAndKey("kamu-attester");
        (moleculeAddr, moleculeKey) = makeAddrAndKey("molecule-attester");

        verifier = new OdfCoAttestVerifier(kamuAddr, moleculeAddr, admin);
    }

    function _signKamu(bytes32 proofHash, uint256 key) internal pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, proofHash);
        return abi.encodePacked(r, s, v);
    }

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

    function testFuzz_Verify_AttestationOrderDoesNotMatter(bool reverseOrder) public {
        bytes memory proof = hex"f022";
        bytes32 proofHash = keccak256(proof);
        bytes32 requestHash = keccak256("fuzz-order");

        bytes memory kamuSig = _signKamu(proofHash, kamuKey);
        bytes memory moleculeSig = _signMolecule(requestHash, proofHash, moleculeKey);

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[](2);

        if (reverseOrder) {
            attestations[0] = IMoleculeOclDidRegistry.LinkDidAttestation({
                verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: moleculeSig
            });
            attestations[1] =
                IMoleculeOclDidRegistry.LinkDidAttestation({verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: kamuSig});
        } else {
            attestations[0] =
                IMoleculeOclDidRegistry.LinkDidAttestation({verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: kamuSig});
            attestations[1] = IMoleculeOclDidRegistry.LinkDidAttestation({
                verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: moleculeSig
            });
        }

        IMoleculeOclDidRegistry.VerificationTier tier = verifier.verify(requestHash, proof, attestations);
        assertEq(uint8(tier), uint8(IMoleculeOclDidRegistry.VerificationTier.CO_ATTESTED));
    }

    function testFuzz_Verify_DifferentProofBytesProduceDifferentProofHash(bytes calldata proof1, bytes calldata proof2)
        public
    {
        vm.assume(keccak256(proof1) != keccak256(proof2));
        bytes32 requestHash = keccak256("diff-proof");

        // Sign over proof1
        bytes32 proofHash1 = keccak256(proof1);
        bytes memory kamuSig = _signKamu(proofHash1, kamuKey);
        bytes memory moleculeSig = _signMolecule(requestHash, proofHash1, moleculeKey);

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[](2);
        attestations[0] =
            IMoleculeOclDidRegistry.LinkDidAttestation({verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: kamuSig});
        attestations[1] =
            IMoleculeOclDidRegistry.LinkDidAttestation({verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: moleculeSig});

        // Verify with proof2 should fail (different proofHash)
        vm.expectRevert();
        verifier.verify(requestHash, proof2, attestations);
    }

    function testFuzz_RevertWhen_RandomSignerNotAllowlisted(uint256 randomKey) public {
        randomKey = uint256(bound(randomKey, 1, SECP256K1_ORDER - 1));
        address randomAddr = vm.addr(randomKey);
        vm.assume(randomAddr != kamuAddr && randomAddr != moleculeAddr);

        bytes memory proof = hex"aa11bb22";
        bytes32 proofHash = keccak256(proof);
        bytes32 requestHash = keccak256("random-signer");

        bytes memory randomSig1 = _signKamu(proofHash, randomKey);
        bytes memory randomSig2 = _signKamu(proofHash, randomKey);

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[](2);
        attestations[0] =
            IMoleculeOclDidRegistry.LinkDidAttestation({verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: randomSig1});
        attestations[1] =
            IMoleculeOclDidRegistry.LinkDidAttestation({verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: randomSig2});

        vm.expectRevert();
        verifier.verify(requestHash, proof, attestations);
    }
}
