// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";

import {LabNFT} from "src/NFT/LabNFT.sol";
import {ERC6551Registry} from "src/core/ERC6551Registry.sol";
import {ERC7484Registry} from "src/ERC7484Registry/ERC7484Registry.sol";
import {RootValidator} from "src/modules/validator/RootValidator.sol";
import {OnChainLabFactory} from "src/factory/OnChainLabFactory.sol";
import {OnChainLab} from "src/OnChainLab.sol";
import {OclDerivationConfig} from "src/core/OclDerivationConfig.sol";

import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {IDidVerifier} from "src/interfaces/IDidVerifier.sol";
import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {OdfCoAttestVerifier} from "src/identity/OdfCoAttestVerifier.sol";
import {
    DID_REGISTRY_PROVIDER_ODF,
    DID_REGISTRY_SUBJECT_ACCOUNT,
    DID_REGISTRY_SUBJECT_DATA_ROOM,
    ODF_CO_ATTEST_VERIFIER_ID,
    CO_ATTESTATION_BINDING_TYPEHASH,
    ODF_CO_ATTEST_VERIFIER_EIP712_NAME,
    ODF_CO_ATTEST_VERIFIER_EIP712_VERSION,
    DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
    MOLECULE_OCL_DID_REGISTRY_EIP712_NAME,
    MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION
} from "src/types/Constants.sol";

contract MockEntryPoint {
    // No-op code-bearing contract used to satisfy factory constructor code-length checks.

    }

contract MoleculeOclDidRegistryFlowTest is Test {
    address internal deployer;
    address internal user;
    address internal relayer;
    address internal moleculeRegistryAttestor;

    uint256 internal kamuKey;
    address internal kamuAddr;
    uint256 internal moleculeKey;
    address internal moleculeAddr;

    LabNFT internal labNft;
    ERC6551Registry internal erc6551Registry;
    ERC7484Registry internal erc7484Registry;
    RootValidator internal rootValidator;
    OnChainLabFactory internal onChainLabFactory;
    OclDerivationConfig internal oclDerivationConfig;
    MoleculeOclDidRegistry internal didRegistry;
    OdfCoAttestVerifier internal odfVerifier;

    function setUp() public {
        deployer = makeAddr("deployer");
        user = makeAddr("user");
        relayer = makeAddr("relayer");
        moleculeRegistryAttestor = makeAddr("moleculeRegistryAttestor");

        (kamuAddr, kamuKey) = makeAddrAndKey("kamu-attester");
        (moleculeAddr, moleculeKey) = makeAddrAndKey("molecule-attester");

        vm.startPrank(deployer);
        LabNFT labNftImpl = new LabNFT();
        ERC1967Proxy labNftProxy = new ERC1967Proxy(address(labNftImpl), abi.encodeCall(LabNFT.initialize, (deployer)));
        labNft = LabNFT(address(labNftProxy));
        erc6551Registry = new ERC6551Registry();
        erc7484Registry = new ERC7484Registry();
        rootValidator = new RootValidator();

        MockEntryPoint entryPoint = new MockEntryPoint();
        onChainLabFactory = new OnChainLabFactory(
            address(erc6551Registry),
            address(erc7484Registry),
            address(labNft),
            moleculeRegistryAttestor,
            address(entryPoint),
            address(rootValidator),
            deployer,
            deployer
        );

        oclDerivationConfig =
            new OclDerivationConfig(address(erc6551Registry), onChainLabFactory.ROUTER(), address(labNft), deployer);
        oclDerivationConfig.setFactory(address(onChainLabFactory));
        labNft.setDerivationConfig(address(oclDerivationConfig));
        onChainLabFactory.setDerivationConfig(address(oclDerivationConfig));
        // This suite exercises DID-registry flows, not mint-fee economics — mint for free.
        labNft.setMintFee(0);

        // Deploy registry
        MoleculeOclDidRegistry registryImpl = new MoleculeOclDidRegistry();
        bytes memory initData = abi.encodeCall(MoleculeOclDidRegistry.initialize, (deployer, relayer));
        ERC1967Proxy proxy = new ERC1967Proxy(address(registryImpl), initData);
        didRegistry = MoleculeOclDidRegistry(address(proxy));
        didRegistry.setDerivationConfig(address(oclDerivationConfig));

        // Deploy OdfCoAttestVerifier
        odfVerifier = new OdfCoAttestVerifier(kamuAddr, moleculeAddr, deployer);

        // Wire verifier to registry for both subjects
        didRegistry.setVerifier(
            DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, IDidVerifier(address(odfVerifier))
        );
        didRegistry.setVerifier(
            DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM, IDidVerifier(address(odfVerifier))
        );

        vm.stopPrank();
    }

    // ============================================================================
    // HELPERS
    // ============================================================================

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

    function _hashRequest(IMoleculeOclDidRegistry.LinkDidRequest memory req) internal pure returns (bytes32) {
        return keccak256(
            abi.encode(
                keccak256(
                    "LinkDidRequest(bytes32 oclId,bytes32 provider,bytes32 subject,string did,bytes32 requestId,uint256 deadline)"
                ),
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

    // ============================================================================
    // FULL FLOW: MINT -> CREATE -> LINK DID BATCH
    // ============================================================================

    function test_Flow_MintCreateThenBindDid() public {
        vm.prank(user);
        (address account,) = onChainLabFactory.mintAndCreateAccount(user);
        bytes32 oclId = OnChainLab(payable(account)).oclId();

        string memory accountDid = "did:odf:ed25519:z6MkhaXgBZDvotAccount";
        string memory dataRoomDid = "did:odf:ed25519:z6MkhaXgBZDvotDataRoom";
        bytes memory proof = hex"ed2551900aabbcc0";
        bytes32 proofHash = keccak256(proof);

        // Build batch requests
        IMoleculeOclDidRegistry.LinkDidRequest[] memory reqs = new IMoleculeOclDidRegistry.LinkDidRequest[](2);
        reqs[0] = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: accountDid,
            requestId: keccak256("flow-req-account"),
            deadline: block.timestamp + 1 days
        });
        reqs[1] = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_DATA_ROOM,
            did: dataRoomDid,
            requestId: keccak256("flow-req-dataroom"),
            deadline: block.timestamp + 1 days
        });

        bytes[] memory proofs = new bytes[](2);
        proofs[0] = proof;
        proofs[1] = proof;

        // Build attestations for each request
        IMoleculeOclDidRegistry.LinkDidAttestation[][] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[][](2);

        bytes32 reqHash0 = _domainBoundHash(_hashRequest(reqs[0]));
        bytes32 reqHash1 = _domainBoundHash(_hashRequest(reqs[1]));

        attestations[0] = _buildAttestations(_signKamu(proofHash), _signMolecule(reqHash0, proofHash));
        attestations[1] = _buildAttestations(_signKamu(proofHash), _signMolecule(reqHash1, proofHash));

        vm.prank(relayer);
        didRegistry.linkDidBatch(reqs, proofs, attestations);

        // Verify results
        assertEq(
            didRegistry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            accountDid,
            "account DID mismatch"
        );
        assertEq(
            didRegistry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM),
            dataRoomDid,
            "data room DID mismatch"
        );
        assertTrue(
            didRegistry.usedRequestId(
                oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, keccak256("flow-req-account")
            ),
            "account requestId not consumed"
        );
        assertTrue(
            didRegistry.usedRequestId(
                oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM, keccak256("flow-req-dataroom")
            ),
            "dataroom requestId not consumed"
        );
    }

    function test_RevertWhen_FlowUsesWrongDomainVerifier() public {
        vm.prank(user);
        (address account,) = onChainLabFactory.mintAndCreateAccount(user);
        bytes32 oclId = OnChainLab(payable(account)).oclId();

        bytes memory proof = hex"ed2551900aabbcc0";
        bytes32 proofHash = keccak256(proof);

        IMoleculeOclDidRegistry.LinkDidRequest memory req = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: "did:odf:ed25519:wrongdomain",
            requestId: keccak256("flow-req-wrongdomain"),
            deadline: block.timestamp + 1 days
        });

        bytes32 requestHash = _domainBoundHash(_hashRequest(req));
        bytes memory kamuSig = _signKamu(proofHash);

        // Molecule signs under wrong domain (address(0xBEEF) instead of odfVerifier)
        bytes32 bindingHash =
            keccak256(abi.encode(CO_ATTESTATION_BINDING_TYPEHASH, requestHash, ODF_CO_ATTEST_VERIFIER_ID, proofHash));
        bytes32 wrongDomain = keccak256(
            abi.encode(
                DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes(ODF_CO_ATTEST_VERIFIER_EIP712_NAME)),
                keccak256(bytes(ODF_CO_ATTEST_VERIFIER_EIP712_VERSION)),
                block.chainid,
                address(0xBEEF)
            )
        );
        bytes32 wrongDigest = keccak256(abi.encodePacked("\x19\x01", wrongDomain, bindingHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(moleculeKey, wrongDigest);
        bytes memory badMolecSig = abi.encodePacked(r, s, v);

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations = _buildAttestations(kamuSig, badMolecSig);

        vm.expectRevert();
        vm.prank(relayer);
        didRegistry.linkDid(req, proof, attestations);
    }

    function test_Flow_LinkDidBatch_AccountAndDataRoom() public {
        vm.prank(user);
        (address account,) = onChainLabFactory.mintAndCreateAccount(user);
        bytes32 oclId = OnChainLab(payable(account)).oclId();

        string memory accountDid = "did:odf:ed25519:batchAcct";
        string memory dataRoomDid = "did:odf:ed25519:batchDR";
        bytes memory proof = hex"ba7c1100ff";
        bytes32 proofHash = keccak256(proof);

        IMoleculeOclDidRegistry.LinkDidRequest[] memory reqs = new IMoleculeOclDidRegistry.LinkDidRequest[](2);
        reqs[0] = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: accountDid,
            requestId: keccak256("batch-acct"),
            deadline: block.timestamp + 1 days
        });
        reqs[1] = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_DATA_ROOM,
            did: dataRoomDid,
            requestId: keccak256("batch-dr"),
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

        vm.prank(relayer);
        didRegistry.linkDidBatch(reqs, proofs, attestations);

        assertEq(didRegistry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT), accountDid);
        assertEq(
            didRegistry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM), dataRoomDid
        );
    }

    function test_Flow_RotateDidViaNewBatch() public {
        vm.prank(user);
        (address account,) = onChainLabFactory.mintAndCreateAccount(user);
        bytes32 oclId = OnChainLab(payable(account)).oclId();

        bytes memory proof = hex"aabb001122";
        bytes32 proofHash = keccak256(proof);

        // Initial link
        IMoleculeOclDidRegistry.LinkDidRequest memory req1 = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: "did:odf:ed25519:original",
            requestId: keccak256("rotate-1"),
            deadline: block.timestamp + 1 days
        });

        bytes32 reqHash1 = _domainBoundHash(_hashRequest(req1));
        IMoleculeOclDidRegistry.LinkDidAttestation[] memory att1 =
            _buildAttestations(_signKamu(proofHash), _signMolecule(reqHash1, proofHash));

        vm.prank(relayer);
        didRegistry.linkDid(req1, proof, att1);

        assertEq(
            didRegistry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            "did:odf:ed25519:original"
        );

        // Rotate
        bytes memory proof2 = hex"ccdd001122";
        bytes32 proofHash2 = keccak256(proof2);
        IMoleculeOclDidRegistry.LinkDidRequest memory req2 = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: "did:odf:ed25519:rotated",
            requestId: keccak256("rotate-2"),
            deadline: block.timestamp + 1 days
        });

        bytes32 reqHash2 = _domainBoundHash(_hashRequest(req2));
        IMoleculeOclDidRegistry.LinkDidAttestation[] memory att2 =
            _buildAttestations(_signKamu(proofHash2), _signMolecule(reqHash2, proofHash2));

        vm.prank(relayer);
        didRegistry.linkDid(req2, proof2, att2);

        assertEq(
            didRegistry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            "did:odf:ed25519:rotated"
        );

        // Verify old is deactivated
        bytes32 oldHash = keccak256(bytes("did:odf:ed25519:original"));
        (, bool oldActive,,,,,) =
            didRegistry.didRecord(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, oldHash);
        assertFalse(oldActive, "old DID should be deactivated after rotation");
    }

    // ============================================================================
    // DOMAIN BINDING TESTS
    // ============================================================================

    function test_LinkDid_DifferentRegistryAddressProducesDifferentRequestHash() public {
        // Deploy a second registry instance at a different address
        vm.startPrank(deployer);
        MoleculeOclDidRegistry registryImpl2 = new MoleculeOclDidRegistry();
        bytes memory initData2 = abi.encodeCall(MoleculeOclDidRegistry.initialize, (deployer, relayer));
        ERC1967Proxy proxy2 = new ERC1967Proxy(address(registryImpl2), initData2);
        MoleculeOclDidRegistry didRegistry2 = MoleculeOclDidRegistry(address(proxy2));
        vm.stopPrank();

        // Same request parameters
        IMoleculeOclDidRegistry.LinkDidRequest memory req = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: bytes32(uint256(1)),
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: "did:odf:ed25519:domaintest",
            requestId: keccak256("domain-test-1"),
            deadline: block.timestamp + 1 days
        });

        bytes32 structHash = _hashRequest(req);

        // Compute domain-bound hashes for each registry
        bytes32 domainSep1 = keccak256(
            abi.encode(
                DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_NAME)),
                keccak256(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION)),
                block.chainid,
                address(didRegistry)
            )
        );
        bytes32 domainSep2 = keccak256(
            abi.encode(
                DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_NAME)),
                keccak256(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION)),
                block.chainid,
                address(didRegistry2)
            )
        );

        bytes32 requestHash1 = keccak256(abi.encodePacked("\x19\x01", domainSep1, structHash));
        bytes32 requestHash2 = keccak256(abi.encodePacked("\x19\x01", domainSep2, structHash));

        assertNotEq(requestHash1, requestHash2, "domain-bound hashes must differ for different registry addresses");
    }

    function test_RevertWhen_MoleculeAttestationFromDifferentRegistryDomain() public {
        vm.prank(user);
        (address account,) = onChainLabFactory.mintAndCreateAccount(user);
        bytes32 oclId = OnChainLab(payable(account)).oclId();

        // Deploy a second registry instance
        vm.startPrank(deployer);
        MoleculeOclDidRegistry registryImpl2 = new MoleculeOclDidRegistry();
        bytes memory initData2 = abi.encodeCall(MoleculeOclDidRegistry.initialize, (deployer, relayer));
        ERC1967Proxy proxy2 = new ERC1967Proxy(address(registryImpl2), initData2);
        MoleculeOclDidRegistry didRegistry2 = MoleculeOclDidRegistry(address(proxy2));
        didRegistry2.setDerivationConfig(address(oclDerivationConfig));
        didRegistry2.setVerifier(
            DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, IDidVerifier(address(odfVerifier))
        );
        vm.stopPrank();

        bytes memory proof = hex"ed2551900aabbcc0";
        bytes32 proofHash = keccak256(proof);

        IMoleculeOclDidRegistry.LinkDidRequest memory req = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: "did:odf:ed25519:crosscontract",
            requestId: keccak256("cross-registry-1"),
            deadline: block.timestamp + 1 days
        });

        // Sign Molecule attestation against registry1's domain-bound requestHash
        bytes32 registry1DomainSep = keccak256(
            abi.encode(
                DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_NAME)),
                keccak256(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION)),
                block.chainid,
                address(didRegistry)
            )
        );
        bytes32 structHash = _hashRequest(req);
        bytes32 requestHashForRegistry1 = keccak256(abi.encodePacked("\x19\x01", registry1DomainSep, structHash));

        bytes memory kamuSig = _signKamu(proofHash);
        bytes memory moleculeSig = _signMolecule(requestHashForRegistry1, proofHash);
        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations = _buildAttestations(kamuSig, moleculeSig);

        // Submit to registry2 — should fail because requestHash differs
        vm.expectRevert();
        vm.prank(relayer);
        didRegistry2.linkDid(req, proof, attestations);
    }

    function test_LinkDid_KamuAttestationUnaffectedByDomainChange() public {
        vm.prank(user);
        (address account,) = onChainLabFactory.mintAndCreateAccount(user);
        bytes32 oclId = OnChainLab(payable(account)).oclId();

        bytes memory proof = hex"ed2551900aabbcc0";
        bytes32 proofHash = keccak256(proof);

        IMoleculeOclDidRegistry.LinkDidRequest memory req = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: "did:odf:ed25519:kamuindependent",
            requestId: keccak256("kamu-domain-test"),
            deadline: block.timestamp + 1 days
        });

        // Kamu signs proofHash — completely independent of requestHash and domain
        bytes memory kamuSig = _signKamu(proofHash);

        // Molecule signs with the correct domain-bound requestHash
        bytes32 requestHash = _domainBoundHash(_hashRequest(req));
        bytes memory moleculeSig = _signMolecule(requestHash, proofHash);

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations = _buildAttestations(kamuSig, moleculeSig);

        // Should succeed — Kamu attestation is unaffected by domain binding
        vm.prank(relayer);
        didRegistry.linkDid(req, proof, attestations);

        assertEq(
            didRegistry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            "did:odf:ed25519:kamuindependent",
            "Kamu attestation should work with domain-bound requestHash"
        );
    }
}
