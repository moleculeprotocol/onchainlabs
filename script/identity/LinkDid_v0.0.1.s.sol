// SPDX-License-Identifier: MIT
/*
End-to-end smoke test for the DID linking flow.

For an existing OCL account, this script:
  1. Reads the registry state BEFORE linking (current active DID hash + version
     for each (oclId, provider, subject) it is about to write).
  2. Builds one or two LinkDidRequests (account-DID always; data-room-DID if
     DATA_ROOM_DID is set).
  3. Co-signs each: Kamu signs raw ECDSA over the proofHash; Molecule signs an
     EIP-712 CoAttestationBinding under the verifier's domain.
  4. Submits via RELAYER_PRIVATE_KEY (linkDid or linkDidBatch depending on count).
  5. Asserts every post-link invariant we can read back: requestId consumed,
     activeDidHash updated, didRecord fields (active/tier/version/proofHash) all
     match expectations.

  forge script script/identity/LinkDid_v0.0.1.s.sol:LinkDid \
    --rpc-url $BASE_SEPOLIA_RPC \
    --broadcast \
    -vvvv

Required env:
  - RELAYER_PRIVATE_KEY              — must hold RELAYER_ROLE on the DID registry
  - ODF_KAMU_ATTESTER_PRIVATE_KEY    — must match odfVerifier.kamuAttester()
  - ODF_MOLECULE_ATTESTER_PRIVATE_KEY — must match odfVerifier.moleculeAttester()
  - ACCOUNT_ADDRESS                  — the TBA whose oclId we are linking DIDs for
  - ACCOUNT_DID                      — DID string for the account subject

Optional env:
  - DATA_ROOM_DID                    — if set, also links the data_room subject in a batch

Registry / verifier addresses are read from ./deployments/out/deployments.generated.json
so the script auto-targets whichever chain was deployed to last.

Testnet note: Kamu's signature is produced locally using ODF_KAMU_ATTESTER_PRIVATE_KEY.
In production Kamu signs off-chain and ships only the signature bytes to the relayer —
Molecule never holds Kamu's key.
*/

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Script, console2} from "forge-std-1.12.0/src/Script.sol";
import {stdJson} from "forge-std-1.12.0/src/StdJson.sol";

import {OnChainLab} from "src/OnChainLab.sol";
import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {OdfCoAttestVerifier} from "src/identity/OdfCoAttestVerifier.sol";
import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {
    DID_REGISTRY_PROVIDER_ODF,
    DID_REGISTRY_SUBJECT_ACCOUNT,
    DID_REGISTRY_SUBJECT_DATA_ROOM,
    DID_REGISTRY_LINK_DID_REQUEST_TYPEHASH,
    DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
    MOLECULE_OCL_DID_REGISTRY_EIP712_NAME,
    MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION,
    ODF_CO_ATTEST_VERIFIER_ID,
    CO_ATTESTATION_BINDING_TYPEHASH,
    ODF_CO_ATTEST_VERIFIER_EIP712_NAME,
    ODF_CO_ATTEST_VERIFIER_EIP712_VERSION
} from "src/types/Constants.sol";

/// @title LinkDid
/// @notice Co-attested DID linking smoke test. Links one or two ODF DIDs to an existing
///         OCL account and asserts the resulting registry state.
contract LinkDid is Script {
    using stdJson for string;

    /// @dev Captured registry state for a single (oclId, provider, subject) slot prior to broadcast.
    /// @dev Used after broadcast to assert version increments and detect surprises.
    struct PreState {
        bytes32 activeDidHash;
        uint64 priorVersion;
    }

    function run() public {
        // =====================================================================
        // LOAD DEPLOYED ADDRESSES
        // =====================================================================
        string memory json = vm.readFile("./deployments/out/deployments.generated.json");
        address didRegistryProxy = json.readAddress(".did_registry_proxy");
        address odfVerifierAddr = json.readAddress(".odf_verifier");

        require(didRegistryProxy != address(0), "DID registry address missing from deployments JSON");
        require(odfVerifierAddr != address(0), "ODF verifier address missing from deployments JSON");
        require(didRegistryProxy.code.length > 0, "DID registry not deployed at expected address");
        require(odfVerifierAddr.code.length > 0, "ODF verifier not deployed at expected address");

        MoleculeOclDidRegistry registry = MoleculeOclDidRegistry(didRegistryProxy);
        OdfCoAttestVerifier odfVerifier = OdfCoAttestVerifier(odfVerifierAddr);

        // =====================================================================
        // LOAD + VALIDATE KEYS
        // =====================================================================
        uint256 relayerKey = vm.envUint("RELAYER_PRIVATE_KEY");
        uint256 kamuKey = vm.envUint("ODF_KAMU_ATTESTER_PRIVATE_KEY");
        uint256 moleculeKey = vm.envUint("ODF_MOLECULE_ATTESTER_PRIVATE_KEY");

        address relayerAddr = vm.addr(relayerKey);
        address kamuAddr = vm.addr(kamuKey);
        address moleculeAddr = vm.addr(moleculeKey);

        require(
            registry.hasRole(registry.RELAYER_ROLE(), relayerAddr),
            string.concat(
                "RELAYER_PRIVATE_KEY produces ", vm.toString(relayerAddr), " which lacks RELAYER_ROLE on the registry"
            )
        );
        require(
            kamuAddr == odfVerifier.kamuAttester(),
            string.concat(
                "ODF_KAMU_ATTESTER_PRIVATE_KEY signer ",
                vm.toString(kamuAddr),
                " != odfVerifier.kamuAttester() ",
                vm.toString(odfVerifier.kamuAttester())
            )
        );
        require(
            moleculeAddr == odfVerifier.moleculeAttester(),
            string.concat(
                "ODF_MOLECULE_ATTESTER_PRIVATE_KEY signer ",
                vm.toString(moleculeAddr),
                " != odfVerifier.moleculeAttester() ",
                vm.toString(odfVerifier.moleculeAttester())
            )
        );

        // =====================================================================
        // LOAD PARAMETERS
        // =====================================================================
        address account = vm.envAddress("ACCOUNT_ADDRESS");
        require(account != address(0), "ACCOUNT_ADDRESS env var missing");
        require(account.code.length > 0, "Account not deployed at ACCOUNT_ADDRESS");

        string memory accountDid = vm.envString("ACCOUNT_DID");
        require(bytes(accountDid).length > 0, "ACCOUNT_DID env var missing");

        string memory dataRoomDid = vm.envOr("DATA_ROOM_DID", string(""));
        bool hasDataRoom = bytes(dataRoomDid).length > 0;

        bytes32 oclId = OnChainLab(payable(account)).oclId();

        // =====================================================================
        // BUILD REQUESTS
        // =====================================================================
        // Testnet placeholder proof. Production proofs come from Kamu's ODF verifier node.
        bytes memory proof = hex"ed2551900aabbcc0";
        bytes32 proofHash = keccak256(proof);

        uint256 deadline = block.timestamp + 1 days;
        uint256 reqCount = hasDataRoom ? 2 : 1;

        IMoleculeOclDidRegistry.LinkDidRequest[] memory reqs =
            new IMoleculeOclDidRegistry.LinkDidRequest[](reqCount);

        reqs[0] = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: accountDid,
            requestId: keccak256(abi.encodePacked("link-did-account-", oclId, block.timestamp)),
            deadline: deadline
        });

        if (hasDataRoom) {
            reqs[1] = IMoleculeOclDidRegistry.LinkDidRequest({
                oclId: oclId,
                provider: DID_REGISTRY_PROVIDER_ODF,
                subject: DID_REGISTRY_SUBJECT_DATA_ROOM,
                did: dataRoomDid,
                requestId: keccak256(abi.encodePacked("link-did-dataroom-", oclId, block.timestamp)),
                deadline: deadline
            });
        }

        // =====================================================================
        // PRE-LINK STATE
        // =====================================================================
        PreState[] memory pre = new PreState[](reqCount);
        for (uint256 i = 0; i < reqCount; i++) {
            bytes32 priorHash = registry.activeDidHash(reqs[i].oclId, reqs[i].provider, reqs[i].subject);
            uint64 priorVersion;
            if (priorHash != bytes32(0)) {
                (, bool active, uint64 version,,,,) =
                    registry.didRecord(reqs[i].oclId, reqs[i].provider, reqs[i].subject, priorHash);
                require(active, "Pre-state invariant: activeDidHash points to inactive record");
                priorVersion = version;
            }
            pre[i] = PreState({activeDidHash: priorHash, priorVersion: priorVersion});
        }

        console2.log("=== LinkDid PARAMETERS ===");
        console2.log("Chain id:           ", block.chainid);
        console2.log("Registry:           ", didRegistryProxy);
        console2.log("ODF verifier:       ", odfVerifierAddr);
        console2.log("Account:            ", account);
        console2.log("OclId:");
        console2.logBytes32(oclId);
        console2.log("Relayer:            ", relayerAddr);
        console2.log("Kamu attester:      ", kamuAddr);
        console2.log("Molecule attester:  ", moleculeAddr);
        console2.log("Account DID:        ", accountDid);
        if (hasDataRoom) console2.log("Data Room DID:      ", dataRoomDid);
        console2.log("Request count:      ", reqCount);
        console2.log("Deadline:           ", deadline);

        // =====================================================================
        // SIGN ATTESTATIONS
        // =====================================================================
        bytes[] memory proofs = new bytes[](reqCount);
        IMoleculeOclDidRegistry.LinkDidAttestation[][] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[][](reqCount);

        for (uint256 i = 0; i < reqCount; i++) {
            proofs[i] = proof;

            bytes32 requestHash = _domainBoundHash(didRegistryProxy, _hashRequest(reqs[i]));
            bytes memory kamuSig = _signKamu(kamuKey, proofHash);
            bytes memory moleculeSig = _signMolecule(moleculeKey, odfVerifierAddr, requestHash, proofHash);

            attestations[i] = new IMoleculeOclDidRegistry.LinkDidAttestation[](2);
            attestations[i][0] = IMoleculeOclDidRegistry.LinkDidAttestation({
                verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: kamuSig
            });
            attestations[i][1] = IMoleculeOclDidRegistry.LinkDidAttestation({
                verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: moleculeSig
            });
        }

        // =====================================================================
        // BROADCAST
        // =====================================================================
        vm.startBroadcast(relayerKey);
        if (reqCount == 1) {
            registry.linkDid(reqs[0], proofs[0], attestations[0]);
        } else {
            registry.linkDidBatch(reqs, proofs, attestations);
        }
        vm.stopBroadcast();

        // =====================================================================
        // VERIFY
        // =====================================================================
        console2.log("");
        console2.log("=== VERIFICATION ===");

        for (uint256 i = 0; i < reqCount; i++) {
            IMoleculeOclDidRegistry.LinkDidRequest memory req = reqs[i];

            // 1) requestId now consumed in this tuple.
            bool used = registry.usedRequestId(req.oclId, req.provider, req.subject, req.requestId);
            require(used, "requestId not marked used after linkDid");

            // 2) activeDidHash points at the new DID.
            bytes32 expectedDidHash = keccak256(bytes(req.did));
            bytes32 newActiveHash = registry.activeDidHash(req.oclId, req.provider, req.subject);
            require(newActiveHash == expectedDidHash, "activeDidHash != keccak(did)");

            // 3) didRecord at the new hash matches expectations.
            (
                string memory storedDid,
                bool active,
                uint64 version,
                ,
                IMoleculeOclDidRegistry.VerificationTier tier,
                bytes32 storedProofHash,
            ) = registry.didRecord(req.oclId, req.provider, req.subject, newActiveHash);

            require(keccak256(bytes(storedDid)) == expectedDidHash, "stored did string mismatch");
            require(active, "stored record not active");
            require(tier == IMoleculeOclDidRegistry.VerificationTier.CO_ATTESTED, "tier != CO_ATTESTED");
            require(storedProofHash == proofHash, "stored proofHash mismatch");
            require(version == pre[i].priorVersion + 1, "version did not increment by 1");

            // 4) getActiveDid returns the same DID string.
            string memory activeDid = registry.getActiveDid(req.oclId, req.provider, req.subject);
            require(keccak256(bytes(activeDid)) == expectedDidHash, "getActiveDid != requested did");

            // 5) If this was a rotation, previous active hash must now be inactive.
            if (pre[i].activeDidHash != bytes32(0) && pre[i].activeDidHash != newActiveHash) {
                (,bool wasActive,,,,,) =
                    registry.didRecord(req.oclId, req.provider, req.subject, pre[i].activeDidHash);
                require(!wasActive, "previous DID still marked active after rotation");
            }

            console2.log("--- Subject:");
            console2.logBytes32(req.subject);
            console2.log("[OK] requestId consumed");
            console2.log("[OK] activeDidHash == keccak(did)");
            console2.log("[OK] didRecord.active == true");
            console2.log("[OK] didRecord.tier == CO_ATTESTED");
            console2.log("[OK] didRecord.proofHash matches");
            console2.log("[OK] didRecord.version == prior + 1 (now:", uint256(version), ")");
            console2.log("[OK] getActiveDid:", activeDid);
            if (pre[i].activeDidHash != bytes32(0) && pre[i].activeDidHash != newActiveHash) {
                console2.log("[OK] previous DID deactivated (rotation)");
            }
        }

        console2.log("");
        console2.log("LinkDid smoke test PASSED.");
    }

    // =========================================================================
    // SIGNING HELPERS — mirror MoleculeOclDidRegistryFlowTest
    // =========================================================================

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

    function _domainBoundHash(address registryAddr, bytes32 structHash) internal view returns (bytes32) {
        bytes32 domainSeparator = keccak256(
            abi.encode(
                DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_NAME)),
                keccak256(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION)),
                block.chainid,
                registryAddr
            )
        );
        return keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash));
    }

    /// @dev Kamu signs the proofHash directly — raw ECDSA, no EIP-191/EIP-712 wrapping.
    function _signKamu(uint256 kamuPrivateKey, bytes32 proofHash) internal pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(kamuPrivateKey, proofHash);
        return abi.encodePacked(r, s, v);
    }

    /// @dev Molecule signs an EIP-712 CoAttestationBinding under the verifier's own domain.
    function _signMolecule(uint256 moleculePrivateKey, address verifierAddr, bytes32 requestHash, bytes32 proofHash)
        internal
        view
        returns (bytes memory)
    {
        bytes32 bindingHash =
            keccak256(abi.encode(CO_ATTESTATION_BINDING_TYPEHASH, requestHash, ODF_CO_ATTEST_VERIFIER_ID, proofHash));
        bytes32 domainSeparator = keccak256(
            abi.encode(
                DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes(ODF_CO_ATTEST_VERIFIER_EIP712_NAME)),
                keccak256(bytes(ODF_CO_ATTEST_VERIFIER_EIP712_VERSION)),
                block.chainid,
                verifierAddr
            )
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", domainSeparator, bindingHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(moleculePrivateKey, digest);
        return abi.encodePacked(r, s, v);
    }
}
