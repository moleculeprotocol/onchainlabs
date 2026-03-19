// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";

import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {IDidVerifier} from "src/interfaces/IDidVerifier.sol";
import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {MockDidVerifier} from "test/mock/MockDidVerifier.sol";
import {MockOclDerivationConfig} from "test/mock/MockOclDerivationConfig.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";
import {
    DID_REGISTRY_PROVIDER_ODF,
    DID_REGISTRY_SUBJECT_ACCOUNT,
    DID_REGISTRY_SUBJECT_DATA_ROOM
} from "src/types/Constants.sol";

contract MoleculeOclDidRegistryFuzzTest is Test {
    address internal admin;
    address internal relayer;

    MoleculeOclDidRegistry internal registry;
    MockDidVerifier internal mockVerifier;
    MockOclDerivationConfig internal mockDerivationConfig;

    function setUp() public {
        admin = makeAddr("admin");
        relayer = makeAddr("relayer");

        MoleculeOclDidRegistry implementation = new MoleculeOclDidRegistry();
        bytes memory initData = abi.encodeCall(MoleculeOclDidRegistry.initialize, (admin, relayer));
        ERC1967Proxy proxy = new ERC1967Proxy(address(implementation), initData);
        registry = MoleculeOclDidRegistry(address(proxy));

        mockVerifier = new MockDidVerifier();
        mockDerivationConfig = new MockOclDerivationConfig();

        vm.startPrank(admin);
        registry.setDerivationConfig(address(mockDerivationConfig));
        registry.setVerifier(
            DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, IDidVerifier(address(mockVerifier))
        );
        registry.setVerifier(
            DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM, IDidVerifier(address(mockVerifier))
        );
        vm.stopPrank();
    }

    function _emptyProof() internal pure returns (bytes memory) {
        return hex"deadbeef";
    }

    function _emptyAttestations() internal pure returns (IMoleculeOclDidRegistry.LinkDidAttestation[] memory) {
        return new IMoleculeOclDidRegistry.LinkDidAttestation[](0);
    }

    function testFuzz_Link_ValidInputsWriteActiveHashes(
        address accountSeed,
        uint80 tokenIdSeed,
        bytes32 requestId,
        uint32 ttl,
        bytes32 didSeed
    ) public {
        vm.assume(accountSeed != address(0));
        vm.assume(requestId != bytes32(0));
        mockDerivationConfig.setAccount(tokenIdSeed, accountSeed);
        bytes32 oclId = OclIdLib.deriveEvmOclId(accountSeed, tokenIdSeed);

        string memory did = string(abi.encodePacked("did:odf:ed25519:", didSeed));
        uint256 boundTtl = uint256(bound(ttl, 1, 30 days));

        IMoleculeOclDidRegistry.LinkDidRequest memory req = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: did,
            requestId: requestId,
            deadline: block.timestamp + boundTtl
        });

        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        bytes32 didHash = keccak256(bytes(did));
        assertEq(
            registry.activeDidHash(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            didHash,
            "active hash mismatch"
        );
        assertEq(
            registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            did,
            "getActiveDid mismatch"
        );
    }

    function testFuzz_RevertWhen_RequestIdReused(address accountSeed, uint80 tokenIdSeed, bytes32 requestId) public {
        vm.assume(accountSeed != address(0));
        vm.assume(requestId != bytes32(0));
        mockDerivationConfig.setAccount(tokenIdSeed, accountSeed);
        bytes32 oclId = OclIdLib.deriveEvmOclId(accountSeed, tokenIdSeed);

        IMoleculeOclDidRegistry.LinkDidRequest memory req = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: "did:odf:ed25519:fuzz-replay",
            requestId: requestId,
            deadline: block.timestamp + 1 days
        });

        vm.startPrank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.RequestAlreadyUsed.selector, requestId));
        registry.linkDid(req, _emptyProof(), _emptyAttestations());
        vm.stopPrank();
    }

    function testFuzz_RevertWhen_OclIdTokenAccountBindingMismatch(
        address canonicalAccount,
        address packedAccount,
        uint80 tokenIdSeed,
        bytes32 requestId
    ) public {
        vm.assume(canonicalAccount != address(0));
        vm.assume(packedAccount != address(0));
        vm.assume(canonicalAccount != packedAccount);
        vm.assume(requestId != bytes32(0));

        mockDerivationConfig.setAccount(tokenIdSeed, canonicalAccount);
        bytes32 mismatchedOclId = OclIdLib.deriveEvmOclId(packedAccount, tokenIdSeed);

        IMoleculeOclDidRegistry.LinkDidRequest memory req = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: mismatchedOclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: "did:odf:ed25519:fuzz-semantic-mismatch",
            requestId: requestId,
            deadline: block.timestamp + 1 days
        });

        vm.expectRevert(
            abi.encodeWithSelector(
                MoleculeOclDidRegistry.OclIdTokenAccountBindingMismatch.selector,
                mismatchedOclId,
                uint256(tokenIdSeed),
                packedAccount,
                canonicalAccount
            )
        );
        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());
    }
}
