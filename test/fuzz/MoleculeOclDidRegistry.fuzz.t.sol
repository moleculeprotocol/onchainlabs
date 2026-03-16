// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";
import {Strings} from "@openzeppelin-contracts-5.6.0/utils/Strings.sol";

import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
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

contract MoleculeOclDidRegistryFuzzTest is Test {
    address internal admin;
    address internal relayer;

    MoleculeOclDidRegistry internal registry;

    function setUp() public {
        admin = makeAddr("admin");
        relayer = makeAddr("relayer");

        MoleculeOclDidRegistry implementation = new MoleculeOclDidRegistry();
        bytes memory initData = abi.encodeCall(MoleculeOclDidRegistry.initialize, (admin, relayer));
        ERC1967Proxy proxy = new ERC1967Proxy(address(implementation), initData);
        registry = MoleculeOclDidRegistry(address(proxy));
    }

    function _buildRequest(
        bytes32 oclId,
        string memory accountDid,
        string memory dataRoomDid,
        bytes32 requestId,
        uint256 ttl
    ) internal view returns (IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req) {
        req.oclId = oclId;
        req.info = IMoleculeOclDidRegistry.OdfDataRoomInfo({accountDid: accountDid, dataRoomDid: dataRoomDid});
        req.requestId = requestId;
        req.deadline = block.timestamp + ttl;
    }

    function _signRequestWithKeys(
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req,
        uint256 accountKey,
        uint256 dataRoomKey
    ) internal view returns (IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs) {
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

    function testFuzz_Link_ValidInputsWriteActiveHashes(
        uint256 accountKeySeed,
        uint256 dataRoomKeySeed,
        address oclIdSeed,
        bytes32 requestId,
        uint32 ttl
    ) public {
        accountKeySeed = uint256(bound(accountKeySeed, 1, SECP256K1_ORDER - 1));
        dataRoomKeySeed = uint256(bound(dataRoomKeySeed, 1, SECP256K1_ORDER - 1));
        vm.assume(accountKeySeed != dataRoomKeySeed);
        vm.assume(oclIdSeed != address(0));
        vm.assume(requestId != bytes32(0));
        bytes32 oclId = OclIdLib.deriveEvmOclId(oclIdSeed);

        address accountSigner = vm.addr(accountKeySeed);
        address dataRoomSigner = vm.addr(dataRoomKeySeed);

        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            oclId,
            _didFromAddress(accountSigner),
            _didFromAddress(dataRoomSigner),
            requestId,
            uint256(bound(ttl, 1, 30 days))
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs =
            _signRequestWithKeys(req, accountKeySeed, dataRoomKeySeed);

        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);

        bytes32 accountHash = keccak256(bytes(req.info.accountDid));
        bytes32 dataRoomHash = keccak256(bytes(req.info.dataRoomDid));
        assertEq(
            registry.activeDidHash(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            accountHash,
            "active account hash mismatch"
        );
        assertEq(
            registry.activeDidHash(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM),
            dataRoomHash,
            "active data room hash mismatch"
        );
    }

    function testFuzz_RevertWhen_RequestIdReused(
        uint256 accountKeySeed,
        uint256 dataRoomKeySeed,
        address oclIdSeed,
        bytes32 requestId
    ) public {
        accountKeySeed = uint256(bound(accountKeySeed, 1, SECP256K1_ORDER - 1));
        dataRoomKeySeed = uint256(bound(dataRoomKeySeed, 1, SECP256K1_ORDER - 1));
        vm.assume(oclIdSeed != address(0));
        vm.assume(requestId != bytes32(0));
        bytes32 oclId = OclIdLib.deriveEvmOclId(oclIdSeed);

        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            oclId,
            _didFromAddress(vm.addr(accountKeySeed)),
            _didFromAddress(vm.addr(dataRoomKeySeed)),
            requestId,
            1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs =
            _signRequestWithKeys(req, accountKeySeed, dataRoomKeySeed);

        vm.startPrank(relayer);
        registry.linkOdfDataRoom(req, sigs);
        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.RequestAlreadyUsed.selector, requestId));
        registry.linkOdfDataRoom(req, sigs);
        vm.stopPrank();
    }

    function testFuzz_RevertWhen_MalformedDid(
        uint256 accountKeySeed,
        uint256 dataRoomKeySeed,
        address oclIdSeed,
        bytes32 requestId,
        bytes32 garbage
    ) public {
        accountKeySeed = uint256(bound(accountKeySeed, 1, SECP256K1_ORDER - 1));
        dataRoomKeySeed = uint256(bound(dataRoomKeySeed, 1, SECP256K1_ORDER - 1));
        vm.assume(oclIdSeed != address(0));
        vm.assume(requestId != bytes32(0));
        bytes32 oclId = OclIdLib.deriveEvmOclId(oclIdSeed);

        string memory malformedDid =
            string.concat("did:pkh:eip155:", vm.toString(block.chainid), ":", vm.toString(uint256(garbage)));
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req =
            _buildRequest(oclId, malformedDid, _didFromAddress(vm.addr(dataRoomKeySeed)), requestId, 1 days);
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs =
            _signRequestWithKeys(req, accountKeySeed, dataRoomKeySeed);

        vm.expectRevert();
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
    }
}
