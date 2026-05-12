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

    /// @notice Property: across N successful rotations on a single tuple, each record's stored
    ///         version is strictly greater than the previous record's version.
    function testFuzz_VersionsAreStrictlyMonotonic(
        address accountSeed,
        uint80 tokenIdSeed,
        bytes32 requestSalt,
        uint16[8] memory didSeeds
    ) public {
        vm.assume(accountSeed != address(0));
        vm.assume(requestSalt != bytes32(0));
        mockDerivationConfig.setAccount(tokenIdSeed, accountSeed);
        bytes32 oclId = OclIdLib.deriveEvmOclId(accountSeed, tokenIdSeed);

        uint64 last = 0;
        for (uint256 i = 0; i < didSeeds.length; i++) {
            string memory did = string(abi.encodePacked("did:odf:fuzz:", vm.toString(didSeeds[i])));
            bytes32 didHash = keccak256(bytes(did));

            // Skip the no-op early-return path (re-link of currently active hash is not a transition).
            if (didHash == registry.activeDidHash(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT)) {
                continue;
            }

            IMoleculeOclDidRegistry.LinkDidRequest memory req = IMoleculeOclDidRegistry.LinkDidRequest({
                oclId: oclId,
                provider: DID_REGISTRY_PROVIDER_ODF,
                subject: DID_REGISTRY_SUBJECT_ACCOUNT,
                did: did,
                requestId: keccak256(abi.encode(requestSalt, i)),
                deadline: block.timestamp + 1 days
            });

            vm.prank(relayer);
            registry.linkDid(req, _emptyProof(), _emptyAttestations());

            (,, uint64 v,,,,) =
                registry.didRecord(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, didHash);
            assertGt(v, last, "version not strictly increasing");
            last = v;
        }
    }

    /// @notice Property: a shared `requestId` is independently consumable across two distinct
    ///         `oclId` tuples (same provider, same subject). The replay nullifier is scoped to
    ///         the full `(oclId, provider, subject)` binding tuple.
    function testFuzz_RequestIdReusableAcrossDifferentTuples(
        address accountSeedA,
        address accountSeedB,
        uint80 tokenIdA,
        uint80 tokenIdB,
        bytes32 requestId
    ) public {
        vm.assume(accountSeedA != address(0) && accountSeedB != address(0));
        vm.assume(requestId != bytes32(0));
        // Distinct tokenIds keep the derivation config's `accountOf(tokenId)` lookup unambiguous
        // for both tuples, so each oclId resolves to its own canonical account.
        vm.assume(tokenIdA != tokenIdB);
        bytes32 oclIdA = OclIdLib.deriveEvmOclId(accountSeedA, tokenIdA);
        bytes32 oclIdB = OclIdLib.deriveEvmOclId(accountSeedB, tokenIdB);
        vm.assume(oclIdA != oclIdB);

        mockDerivationConfig.setAccount(tokenIdA, accountSeedA);
        mockDerivationConfig.setAccount(tokenIdB, accountSeedB);

        IMoleculeOclDidRegistry.LinkDidRequest memory rA = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclIdA,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: "did:odf:fuzz:cross-a",
            requestId: requestId,
            deadline: block.timestamp + 1 days
        });
        IMoleculeOclDidRegistry.LinkDidRequest memory rB = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclIdB,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: "did:odf:fuzz:cross-b",
            requestId: requestId,
            deadline: block.timestamp + 1 days
        });

        vm.startPrank(relayer);
        registry.linkDid(rA, _emptyProof(), _emptyAttestations());
        registry.linkDid(rB, _emptyProof(), _emptyAttestations());
        vm.stopPrank();

        assertTrue(
            registry.usedRequestId(oclIdA, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, requestId),
            "tuple A nullifier not set"
        );
        assertTrue(
            registry.usedRequestId(oclIdB, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, requestId),
            "tuple B nullifier not set"
        );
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
