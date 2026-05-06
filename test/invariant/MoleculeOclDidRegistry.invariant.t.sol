// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {StdInvariant} from "forge-std-1.12.0/src/StdInvariant.sol";
import {Test} from "forge-std-1.12.0/src/Test.sol";
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";

import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {IDidVerifier} from "src/interfaces/IDidVerifier.sol";
import {MockDidVerifier} from "test/mock/MockDidVerifier.sol";
import {MockOclDerivationConfig} from "test/mock/MockOclDerivationConfig.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";
import {
    DID_REGISTRY_PROVIDER_ODF,
    DID_REGISTRY_SUBJECT_ACCOUNT,
    DID_REGISTRY_SUBJECT_DATA_ROOM
} from "src/types/Constants.sol";

contract MoleculeOclDidRegistryHandler is Test {
    struct TupleKey {
        bytes32 oclId;
        bytes32 provider;
        bytes32 subject;
    }

    MoleculeOclDidRegistry public registry;
    address public relayer;
    MockOclDerivationConfig public derivationConfig;

    struct ConsumedKey {
        bytes32 oclId;
        bytes32 provider;
        bytes32 subject;
        bytes32 requestId;
    }

    TupleKey[] internal tupleKeys;
    mapping(bytes32 keyHash => bool seen) internal seenTuple;

    ConsumedKey[] internal consumedKeys;
    mapping(bytes32 keyHash => bool seen) internal seenConsumedKey;

    uint256 internal nextRequestIdSeed;

    constructor(MoleculeOclDidRegistry _registry, address _relayer, MockOclDerivationConfig _derivationConfig) {
        registry = _registry;
        relayer = _relayer;
        derivationConfig = _derivationConfig;
    }

    function link(address accountSeed, uint80 tokenIdSeed, bytes32 didSeed, uint32 ttl) external {
        if (accountSeed == address(0)) return;
        derivationConfig.setAccount(tokenIdSeed, accountSeed);
        bytes32 oclId = OclIdLib.deriveEvmOclId(accountSeed, tokenIdSeed);

        nextRequestIdSeed++;
        bytes32 requestId = keccak256(abi.encodePacked(nextRequestIdSeed, didSeed, accountSeed, tokenIdSeed));
        bytes32 consumedKeyHash =
            keccak256(abi.encodePacked(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, requestId));
        if (seenConsumedKey[consumedKeyHash]) return;

        string memory did = string(abi.encodePacked("did:odf:ed25519:", didSeed));

        IMoleculeOclDidRegistry.LinkDidRequest memory req = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: did,
            requestId: requestId,
            deadline: block.timestamp + uint256(bound(ttl, 1, 30 days))
        });

        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[](0);

        vm.prank(relayer);
        try registry.linkDid(req, hex"deadbeef", attestations) {
            _trackTuple(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT);
            consumedKeys.push(
                ConsumedKey({
                    oclId: oclId,
                    provider: DID_REGISTRY_PROVIDER_ODF,
                    subject: DID_REGISTRY_SUBJECT_ACCOUNT,
                    requestId: requestId
                })
            );
            seenConsumedKey[consumedKeyHash] = true;
        } catch {}
    }

    function tupleCount() external view returns (uint256) {
        return tupleKeys.length;
    }

    function tupleAt(uint256 i) external view returns (TupleKey memory) {
        return tupleKeys[i];
    }

    function consumedKeyCount() external view returns (uint256) {
        return consumedKeys.length;
    }

    function consumedKeyAt(uint256 i) external view returns (ConsumedKey memory) {
        return consumedKeys[i];
    }

    function _trackTuple(bytes32 oclId, bytes32 provider, bytes32 subject) internal {
        bytes32 key = keccak256(abi.encodePacked(oclId, provider, subject));
        if (!seenTuple[key]) {
            seenTuple[key] = true;
            tupleKeys.push(TupleKey({oclId: oclId, provider: provider, subject: subject}));
        }
    }
}

contract MoleculeOclDidRegistryInvariantTest is StdInvariant, Test {
    MoleculeOclDidRegistry public registry;
    MoleculeOclDidRegistryHandler public handler;
    MockOclDerivationConfig public mockDerivationConfig;

    address internal admin;
    address internal relayer;

    function setUp() public {
        admin = makeAddr("admin");
        relayer = makeAddr("relayer");

        MoleculeOclDidRegistry implementation = new MoleculeOclDidRegistry();
        bytes memory initData = abi.encodeCall(MoleculeOclDidRegistry.initialize, (admin, relayer));
        ERC1967Proxy proxy = new ERC1967Proxy(address(implementation), initData);
        registry = MoleculeOclDidRegistry(address(proxy));

        MockDidVerifier mockVerifier = new MockDidVerifier();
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

        handler = new MoleculeOclDidRegistryHandler(registry, relayer, mockDerivationConfig);
        targetContract(address(handler));
    }

    function invariant_ActivePointerAlwaysPointsToActiveRecord() external view {
        uint256 tuples = handler.tupleCount();
        for (uint256 i = 0; i < tuples; i++) {
            MoleculeOclDidRegistryHandler.TupleKey memory key = handler.tupleAt(i);
            bytes32 activeHash = registry.activeDidHash(key.oclId, key.provider, key.subject);
            if (activeHash != bytes32(0)) {
                (, bool active,,,,,) = registry.didRecord(key.oclId, key.provider, key.subject, activeHash);
                assertTrue(active, "active pointer must reference active record");
            }
        }
    }

    function invariant_SuccessfulRequestIdsRemainConsumed() external view {
        uint256 count = handler.consumedKeyCount();
        for (uint256 i = 0; i < count; i++) {
            MoleculeOclDidRegistryHandler.ConsumedKey memory key = handler.consumedKeyAt(i);
            assertTrue(
                registry.usedRequestId(key.oclId, key.provider, key.subject, key.requestId),
                "successful request id must remain consumed"
            );
        }
    }

    function invariant_GetActiveDidMatchesStoredRecord() external view {
        uint256 tuples = handler.tupleCount();
        for (uint256 i = 0; i < tuples; i++) {
            MoleculeOclDidRegistryHandler.TupleKey memory key = handler.tupleAt(i);
            bytes32 activeHash = registry.activeDidHash(key.oclId, key.provider, key.subject);
            if (activeHash != bytes32(0)) {
                string memory viewDid = registry.getActiveDid(key.oclId, key.provider, key.subject);
                (string memory storedDid,,,,,,) = registry.didRecord(key.oclId, key.provider, key.subject, activeHash);
                assertEq(
                    keccak256(bytes(viewDid)), keccak256(bytes(storedDid)), "getActiveDid must match stored record"
                );
            }
        }
    }
}
