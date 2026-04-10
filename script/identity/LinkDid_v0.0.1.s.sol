// NOTE: Post-deployment script to link kamu/ODF DIDs to an existing OCL account.
// Simulates both Kamu and Molecule co-attestation signatures for testnet use.
// For mainnet, Kamu signs off-chain and sends the signature to the Molecule relayer.
//
// Prerequisites:
// 1. Full stack deployed via DeployOnChainLab_v0.1.0.s.sol
// 2. Account created via MintAndCreateAccount_v0.0.1.s.sol
//
// Required env vars:
// - RELAYER_PRIVATE_KEY              — must hold RELAYER_ROLE on the DID registry
// - ODF_KAMU_ATTESTER_PRIVATE_KEY    — must match odfVerifier.kamuAttester()
// - ODF_MOLECULE_ATTESTER_PRIVATE_KEY — must match odfVerifier.moleculeAttester()
// - ACCOUNT_ADDRESS                  — the TBA returned by MintAndCreateAccount
// - ACCOUNT_DID                      — DID string to link for the account subject
// - DATA_ROOM_DID (optional)         — DID string to link for the data_room subject

/*
forge script script/identity/LinkDid_v0.0.1.s.sol:LinkDid \
  --rpc-url $SEPOLIA_RPC \
  --broadcast \
  -vvvv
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
/// @notice Links ODF DIDs (account and optionally data_room) to an existing OCL account via the
///         MoleculeOclDidRegistry. Constructs EIP-712 signed requests and co-attestation signatures,
///         then submits as the relayer.
/// @dev For testnet: both Kamu and Molecule attestation signatures are generated locally using
///      private keys from env vars. For mainnet: Kamu signs off-chain and provides the signature
///      to the Molecule relayer — Molecule never holds Kamu's private key.
contract LinkDid is Script {
    using stdJson for string;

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
        // LOAD KEYS — all required, no fallbacks
        // =====================================================================

        uint256 relayerKey = vm.envUint("RELAYER_PRIVATE_KEY");
        uint256 kamuKey = vm.envUint("ODF_KAMU_ATTESTER_PRIVATE_KEY");
        uint256 moleculeKey = vm.envUint("ODF_MOLECULE_ATTESTER_PRIVATE_KEY");

        address relayerAddr = vm.addr(relayerKey);
        address kamuAddr = vm.addr(kamuKey);
        address moleculeAddr = vm.addr(moleculeKey);

        // =====================================================================
        // PRE-FLIGHT VALIDATION — verify keys match on-chain contract state
        // =====================================================================

        require(
            registry.hasRole(registry.RELAYER_ROLE(), relayerAddr),
            string.concat(
                "RELAYER_PRIVATE_KEY produces ",
                vm.toString(relayerAddr),
                " which does not have RELAYER_ROLE on the DID registry"
            )
        );

        address expectedKamu = odfVerifier.kamuAttester();
        require(
            kamuAddr == expectedKamu,
            string.concat(
                "ODF_KAMU_ATTESTER_PRIVATE_KEY produces ",
                vm.toString(kamuAddr),
                " but odfVerifier.kamuAttester() is ",
                vm.toString(expectedKamu)
            )
        );

        address expectedMolecule = odfVerifier.moleculeAttester();
        require(
            moleculeAddr == expectedMolecule,
            string.concat(
                "ODF_MOLECULE_ATTESTER_PRIVATE_KEY produces ",
                vm.toString(moleculeAddr),
                " but odfVerifier.moleculeAttester() is ",
                vm.toString(expectedMolecule)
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

        // Data room DID is optional — omit to link only the account DID.
        string memory dataRoomDid = vm.envOr("DATA_ROOM_DID", string(""));
        bool hasDataRoom = bytes(dataRoomDid).length > 0;

        // =====================================================================
        // DERIVE OCL ID FROM ACCOUNT
        // =====================================================================

        bytes32 oclId = OnChainLab(payable(account)).oclId();

        console2.log("=== LinkDid Parameters ===");
        console2.log("Account:", account);
        console2.log("OCL ID:");
        console2.logBytes32(oclId);
        console2.log("Relayer:", relayerAddr);
        console2.log("Kamu attester:", kamuAddr);
        console2.log("Molecule attester:", moleculeAddr);
        console2.log("Account DID:", accountDid);
        if (hasDataRoom) console2.log("Data Room DID:", dataRoomDid);

        // =====================================================================
        // BUILD REQUESTS
        // =====================================================================

        // Testnet proof placeholder. In production, proof bytes come from Kamu's ODF
        // verification node and represent the cryptographic evidence of DID ownership.
        bytes memory proof = hex"ed2551900aabbcc0";
        bytes32 proofHash = keccak256(proof);

        uint256 deadline = block.timestamp + 1 days;
        uint256 requestCount = hasDataRoom ? 2 : 1;

        IMoleculeOclDidRegistry.LinkDidRequest[] memory reqs =
            new IMoleculeOclDidRegistry.LinkDidRequest[](requestCount);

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
        // SIGN ATTESTATIONS
        // =====================================================================

        bytes[] memory proofs = new bytes[](requestCount);
        IMoleculeOclDidRegistry.LinkDidAttestation[][] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[][](requestCount);

        for (uint256 i = 0; i < requestCount; i++) {
            proofs[i] = proof;

            bytes32 requestHash = _domainBoundHash(didRegistryProxy, _hashRequest(reqs[i]));
            bytes memory kamuSig = _signKamu(kamuKey, proofHash);
            bytes memory moleculeSig = _signMolecule(moleculeKey, odfVerifierAddr, requestHash, proofHash);

            attestations[i] = new IMoleculeOclDidRegistry.LinkDidAttestation[](2);
            attestations[i][0] =
                IMoleculeOclDidRegistry.LinkDidAttestation({verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: kamuSig});
            attestations[i][1] = IMoleculeOclDidRegistry.LinkDidAttestation({
                verifierId: ODF_CO_ATTEST_VERIFIER_ID, signature: moleculeSig
            });
        }

        // =====================================================================
        // SUBMIT TO REGISTRY
        // =====================================================================

        vm.startBroadcast(relayerKey);
        if (requestCount == 1) {
            registry.linkDid(reqs[0], proofs[0], attestations[0]);
        } else {
            registry.linkDidBatch(reqs, proofs, attestations);
        }
        vm.stopBroadcast();

        // =====================================================================
        // VERIFY RESULTS
        // =====================================================================

        console2.log("=== Results ===");

        string memory activeAccountDid =
            registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT);
        console2.log("Active account DID:", activeAccountDid);

        if (hasDataRoom) {
            string memory activeDataRoomDid =
                registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM);
            console2.log("Active data room DID:", activeDataRoomDid);
        }
    }

    // =========================================================================
    // INTERNAL HELPERS — mirrors MoleculeOclDidRegistryFlowTest signing logic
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
