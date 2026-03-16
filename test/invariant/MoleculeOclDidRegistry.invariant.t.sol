// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {StdInvariant} from "forge-std-1.12.0/src/StdInvariant.sol";
import {Test} from "forge-std-1.12.0/src/Test.sol";
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";
import {Strings} from "@openzeppelin-contracts-5.6.0/utils/Strings.sol";

import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";
import {
    SECP256K1_ORDER,
    DID_REGISTRY_ODF_DATA_ROOM_INFO_TYPEHASH,
    DID_REGISTRY_LINK_ODF_DATA_ROOM_REQUEST_TYPEHASH,
    DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
    DID_REGISTRY_PROVIDER_ODF,
    DID_REGISTRY_SUBJECT_ACCOUNT,
    DID_REGISTRY_SUBJECT_DATA_ROOM,
    MOLECULE_OCL_DID_REGISTRY_EIP712_NAME,
    MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION
} from "src/types/Constants.sol";

contract MoleculeOclDidRegistryHandler is Test {
    struct TupleKey {
        bytes32 oclId;
        bytes32 provider;
        bytes32 subject;
    }

    MoleculeOclDidRegistry public registry;
    address public relayer;

    TupleKey[] internal tupleKeys;
    mapping(bytes32 keyHash => bool seen) internal seenTuple;

    bytes32[] internal successfulRequestIds;
    mapping(bytes32 requestId => bool seen) internal seenRequestId;

    constructor(MoleculeOclDidRegistry _registry, address _relayer) {
        registry = _registry;
        relayer = _relayer;
    }

    function link(uint256 accountKeySeed, uint256 dataRoomKeySeed, address oclIdSeed, bytes32 requestId, uint32 ttl)
        external
    {
        accountKeySeed = uint256(bound(accountKeySeed, 1, SECP256K1_ORDER - 1));
        dataRoomKeySeed = uint256(bound(dataRoomKeySeed, 1, SECP256K1_ORDER - 1));
        if (accountKeySeed == dataRoomKeySeed) dataRoomKeySeed += 1;
        if (oclIdSeed == address(0) || requestId == bytes32(0)) return;
        bytes32 oclId = OclIdLib.deriveEvmOclId(oclIdSeed);

        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = IMoleculeOclDidRegistry.LinkOdfDataRoomRequest({
            oclId: oclId,
            info: IMoleculeOclDidRegistry.OdfDataRoomInfo({
                accountDid: _didFromAddress(vm.addr(accountKeySeed)),
                dataRoomDid: _didFromAddress(vm.addr(dataRoomKeySeed))
            }),
            requestId: requestId,
            deadline: block.timestamp + uint256(bound(ttl, 1, 30 days))
        });
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _sign(req, accountKeySeed, dataRoomKeySeed);

        vm.prank(relayer);
        try registry.linkOdfDataRoom(req, sigs) {
            _trackTuple(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT);
            _trackTuple(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM);
            if (!seenRequestId[requestId]) {
                successfulRequestIds.push(requestId);
                seenRequestId[requestId] = true;
            }
        } catch {}
    }

    function tupleCount() external view returns (uint256) {
        return tupleKeys.length;
    }

    function tupleAt(uint256 i) external view returns (TupleKey memory) {
        return tupleKeys[i];
    }

    function successfulRequestIdCount() external view returns (uint256) {
        return successfulRequestIds.length;
    }

    function successfulRequestIdAt(uint256 i) external view returns (bytes32) {
        return successfulRequestIds[i];
    }

    function _trackTuple(bytes32 oclId, bytes32 provider, bytes32 subject) internal {
        bytes32 key = keccak256(abi.encodePacked(oclId, provider, subject));
        if (!seenTuple[key]) {
            seenTuple[key] = true;
            tupleKeys.push(TupleKey({oclId: oclId, provider: provider, subject: subject}));
        }
    }

    function _sign(IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req, uint256 accountKey, uint256 dataRoomKey)
        internal
        view
        returns (IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs)
    {
        bytes32 digest = _digest(req);
        (uint8 va, bytes32 ra, bytes32 sa) = vm.sign(accountKey, digest);
        sigs.accountSig = abi.encodePacked(ra, sa, va);
        (uint8 vd, bytes32 rd, bytes32 sd) = vm.sign(dataRoomKey, digest);
        sigs.dataRoomSig = abi.encodePacked(rd, sd, vd);
    }

    function _digest(IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req) internal view returns (bytes32) {
        bytes32 structHash = keccak256(
            abi.encode(
                DID_REGISTRY_LINK_ODF_DATA_ROOM_REQUEST_TYPEHASH,
                req.oclId,
                keccak256(
                    abi.encode(
                        DID_REGISTRY_ODF_DATA_ROOM_INFO_TYPEHASH,
                        keccak256(bytes(req.info.accountDid)),
                        keccak256(bytes(req.info.dataRoomDid))
                    )
                ),
                req.requestId,
                req.deadline
            )
        );
        bytes32 domainSeparator = keccak256(
            abi.encode(
                DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_NAME)),
                keccak256(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION)),
                block.chainid,
                address(registry)
            )
        );
        return keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash));
    }

    function _didFromAddress(address signer) internal view returns (string memory) {
        return string.concat("did:pkh:eip155:", vm.toString(block.chainid), ":", Strings.toChecksumHexString(signer));
    }
}

contract MoleculeOclDidRegistryInvariantTest is StdInvariant, Test {
    MoleculeOclDidRegistry public registry;
    MoleculeOclDidRegistryHandler public handler;

    address internal admin;
    address internal relayer;

    function setUp() public {
        admin = makeAddr("admin");
        relayer = makeAddr("relayer");

        MoleculeOclDidRegistry implementation = new MoleculeOclDidRegistry();
        bytes memory initData = abi.encodeCall(MoleculeOclDidRegistry.initialize, (admin, relayer));
        ERC1967Proxy proxy = new ERC1967Proxy(address(implementation), initData);
        registry = MoleculeOclDidRegistry(address(proxy));

        handler = new MoleculeOclDidRegistryHandler(registry, relayer);
        targetContract(address(handler));
    }

    function invariant_ActivePointerAlwaysPointsToActiveRecord() external view {
        uint256 tuples = handler.tupleCount();
        for (uint256 i = 0; i < tuples; i++) {
            MoleculeOclDidRegistryHandler.TupleKey memory key = handler.tupleAt(i);
            bytes32 activeHash = registry.activeDidHash(key.oclId, key.provider, key.subject);
            if (activeHash != bytes32(0)) {
                (bool active,,) = registry.didRecord(key.oclId, key.provider, key.subject, activeHash);
                assertTrue(active, "active pointer must reference active record");
            }
        }
    }

    function invariant_SuccessfulRequestIdsRemainConsumed() external view {
        uint256 count = handler.successfulRequestIdCount();
        for (uint256 i = 0; i < count; i++) {
            bytes32 requestId = handler.successfulRequestIdAt(i);
            assertTrue(registry.usedRequestId(requestId), "successful request id must remain consumed");
        }
    }
}
