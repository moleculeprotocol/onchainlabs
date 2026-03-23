// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

// -----------------------------------------------------------------------------
// Gas snapshot tests — read this before using numbers for budgeting
// -----------------------------------------------------------------------------
//
// What is measured:
//   Named regions via `vm.startSnapshotGas` / `stopSnapshotGas` only. Each value is
//   the gas consumed inside that region within one test (after `setUp()`).
//
// What is NOT measured:
//   - `setUp()` (fork, LabNFT/factory/6551 stack, DID registry deploy, verifier deploy).
//   - Per-transaction fixed costs on a real network (e.g. 21k base gas per tx, L1
//     calldata on rollups). A “full onboarding” may be 2–3 user-facing transactions;
//     these snapshots run as one continuous test execution, not separate txs.
//   - Off-chain work (indexing, API, Kamu services).
//
// Production fidelity:
//   - Mint/create uses the same forked fixture as the rest of the suite (`OnChainLabTestSetup`).
//   - DID links use `OdfCoAttestVerifier` with the same shape as production: Kamu signs
//     `keccak256(proof)` (raw ECDSA), Molecule signs the EIP-712 `CoAttestationBinding`
//     for each `LinkDidRequest` hash. Attestation bytes are real secp256k1 signatures
//     from test keys (`vm.sign`), so verifier gas includes `ecrecover` and EIP-712 work
//     as in production.
//   - Proof bytes here are fixed test blobs (as in `MoleculeOclDidRegistryFlow.t.sol`);
//     length affects `keccak256(proof)` cost slightly. Real proof sizes may differ.
//
// Named JSON snapshots (`snapshots/OclFullCreationGasTest.json`) map 1:1 to the
// `startSnapshotGas` labels in the tests below.
// -----------------------------------------------------------------------------

import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";

import {OnChainLabTestSetup} from "test/base/OnChainLabTestSetup.sol";
import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {OdfCoAttestVerifier} from "src/identity/OdfCoAttestVerifier.sol";
import {OnChainLab} from "src/OnChainLab.sol";
import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {IDidVerifier} from "src/interfaces/IDidVerifier.sol";
import {
    DID_REGISTRY_PROVIDER_ODF,
    DID_REGISTRY_SUBJECT_ACCOUNT,
    DID_REGISTRY_SUBJECT_DATA_ROOM,
    DID_REGISTRY_LINK_DID_REQUEST_TYPEHASH,
    DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
    ODF_CO_ATTEST_VERIFIER_ID,
    CO_ATTESTATION_BINDING_TYPEHASH,
    ODF_CO_ATTEST_VERIFIER_EIP712_NAME,
    ODF_CO_ATTEST_VERIFIER_EIP712_VERSION,
    MOLECULE_OCL_DID_REGISTRY_EIP712_NAME,
    MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION
} from "src/types/Constants.sol";

/// @title OclFullCreationGasTest
/// @notice End-to-end gas for OCL onboarding: `mintAndCreateAccount` plus DID registry links (account + data room)
///         using `OdfCoAttestVerifier` and valid co-attestation signatures. See file header for scope and limits.
contract OclFullCreationGasTest is OnChainLabTestSetup {
    MoleculeOclDidRegistry internal didRegistry;
    OdfCoAttestVerifier internal odfVerifier;

    address internal didAdmin;
    address internal didRelayer;

    uint256 internal kamuKey;
    address internal kamuAddr;
    uint256 internal moleculeKey;
    address internal moleculeAddr;

    function setUp() public override {
        super.setUp();

        didAdmin = makeAddr("OclFullCreationGas_didAdmin");
        didRelayer = makeAddr("OclFullCreationGas_didRelayer");
        (kamuAddr, kamuKey) = makeAddrAndKey("OclFullCreationGas_kamu");
        (moleculeAddr, moleculeKey) = makeAddrAndKey("OclFullCreationGas_molecule");

        MoleculeOclDidRegistry impl = new MoleculeOclDidRegistry();
        bytes memory initData = abi.encodeCall(MoleculeOclDidRegistry.initialize, (didAdmin, didRelayer));
        didRegistry = MoleculeOclDidRegistry(address(new ERC1967Proxy(address(impl), initData)));

        vm.startPrank(didAdmin);
        didRegistry.setDerivationConfig(address(oclDerivationConfig));
        odfVerifier = new OdfCoAttestVerifier(kamuAddr, moleculeAddr, didAdmin);
        didRegistry.setVerifier(
            DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, IDidVerifier(address(odfVerifier))
        );
        didRegistry.setVerifier(
            DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM, IDidVerifier(address(odfVerifier))
        );
        vm.stopPrank();
    }

    function _hashRequest(IMoleculeOclDidRegistry.LinkDidRequest memory req) internal pure returns (bytes32) {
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

    function _domainBoundHash(bytes32 structHash) internal view returns (bytes32) {
        bytes32 domainSeparator = keccak256(
            abi.encode(
                DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_NAME)),
                keccak256(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION)),
                block.chainid,
                address(didRegistry)
            )
        );
        return keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash));
    }

    function _signKamu(bytes32 proofHash) internal view returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(kamuKey, proofHash);
        return abi.encodePacked(r, s, v);
    }

    function _signMolecule(bytes32 requestHash, bytes32 proofHash) internal view returns (bytes memory) {
        bytes32 bindingHash =
            keccak256(abi.encode(CO_ATTESTATION_BINDING_TYPEHASH, requestHash, ODF_CO_ATTEST_VERIFIER_ID, proofHash));
        bytes32 domainSeparator = keccak256(
            abi.encode(
                DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes(ODF_CO_ATTEST_VERIFIER_EIP712_NAME)),
                keccak256(bytes(ODF_CO_ATTEST_VERIFIER_EIP712_VERSION)),
                block.chainid,
                address(odfVerifier)
            )
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", domainSeparator, bindingHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(moleculeKey, digest);
        return abi.encodePacked(r, s, v);
    }

    function _buildAttestations(bytes memory kamuSig, bytes memory moleculeSig)
        internal
        pure
        returns (IMoleculeOclDidRegistry.LinkDidAttestation[] memory)
    {
        IMoleculeOclDidRegistry.LinkDidAttestation[] memory a = new IMoleculeOclDidRegistry.LinkDidAttestation[](2);
        a[0] = IMoleculeOclDidRegistry.LinkDidAttestation({verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: kamuSig});
        a[1] =
            IMoleculeOclDidRegistry.LinkDidAttestation({verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: moleculeSig});
        return a;
    }

    /// @notice One snapshot: `mintAndCreateAccount` + `linkDidBatch` (account DID + data-room DID) with co-attestations.
    function test_Gas_FullOclCreation_MintCreateAndLinkAccountAndDataroomBatch() public {
        bytes memory proof = hex"ed2551900aabbcc0";
        bytes32 proofHash = keccak256(proof);

        vm.startSnapshotGas("OclFullCreation_MintCreate_LinkDidBatch_AccountAndDataroom");

        vm.prank(user1);
        (address account,) = onChainLabFactory.mintAndCreateAccount(user1);

        bytes32 oclId = OnChainLab(payable(account)).oclId();

        IMoleculeOclDidRegistry.LinkDidRequest[] memory reqs = new IMoleculeOclDidRegistry.LinkDidRequest[](2);
        reqs[0] = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: "did:odf:ed25519:gas-full-account",
            requestId: bytes32(uint256(950_001)),
            deadline: block.timestamp + 1 days
        });
        reqs[1] = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_DATA_ROOM,
            did: "did:odf:ed25519:gas-full-dataroom",
            requestId: bytes32(uint256(950_002)),
            deadline: block.timestamp + 1 days
        });

        bytes[] memory proofs = new bytes[](2);
        proofs[0] = proof;
        proofs[1] = proof;

        IMoleculeOclDidRegistry.LinkDidAttestation[][] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[][](2);
        attestations[0] =
            _buildAttestations(_signKamu(proofHash), _signMolecule(_domainBoundHash(_hashRequest(reqs[0])), proofHash));
        attestations[1] =
            _buildAttestations(_signKamu(proofHash), _signMolecule(_domainBoundHash(_hashRequest(reqs[1])), proofHash));

        vm.prank(didRelayer);
        didRegistry.linkDidBatch(reqs, proofs, attestations);

        uint256 gasUsed = vm.stopSnapshotGas("OclFullCreation_MintCreate_LinkDidBatch_AccountAndDataroom");
        gasUsed;

        assertEq(
            didRegistry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            reqs[0].did,
            "account DID not linked"
        );
        assertEq(
            didRegistry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM),
            reqs[1].did,
            "data room DID not linked"
        );
    }

    /// @notice Same flow with two `linkDid` calls instead of one batch (three tx shapes when modeled on-chain).
    function test_Gas_FullOclCreation_MintCreateAndSequentialAccountThenDataroomLinks() public {
        bytes memory proof = hex"ed2551900aabbcc0";
        bytes32 proofHash = keccak256(proof);

        vm.startSnapshotGas("OclFullCreation_MintCreate_SequentialLinkDids");

        vm.prank(user1);
        (address account,) = onChainLabFactory.mintAndCreateAccount(user1);

        bytes32 oclId = OnChainLab(payable(account)).oclId();

        IMoleculeOclDidRegistry.LinkDidRequest memory accountReq = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: "did:odf:ed25519:gas-seq-account",
            requestId: bytes32(uint256(950_011)),
            deadline: block.timestamp + 1 days
        });
        IMoleculeOclDidRegistry.LinkDidRequest memory dataroomReq = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_DATA_ROOM,
            did: "did:odf:ed25519:gas-seq-dataroom",
            requestId: bytes32(uint256(950_012)),
            deadline: block.timestamp + 1 days
        });

        bytes32 accHash = _domainBoundHash(_hashRequest(accountReq));
        bytes32 drHash = _domainBoundHash(_hashRequest(dataroomReq));

        vm.startPrank(didRelayer);
        didRegistry.linkDid(
            accountReq, proof, _buildAttestations(_signKamu(proofHash), _signMolecule(accHash, proofHash))
        );
        didRegistry.linkDid(
            dataroomReq, proof, _buildAttestations(_signKamu(proofHash), _signMolecule(drHash, proofHash))
        );
        vm.stopPrank();

        uint256 gasUsed = vm.stopSnapshotGas("OclFullCreation_MintCreate_SequentialLinkDids");
        gasUsed;

        assertEq(
            didRegistry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT), accountReq.did
        );
        assertEq(
            didRegistry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM), dataroomReq.did
        );
    }
}
