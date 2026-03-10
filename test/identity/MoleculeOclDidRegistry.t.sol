// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";

import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";
import {IAccessControl} from "@openzeppelin-contracts-5.6.0/access/IAccessControl.sol";
import {Initializable} from "@openzeppelin-contracts-5.6.0/proxy/utils/Initializable.sol";
import {Strings} from "@openzeppelin-contracts-5.6.0/utils/Strings.sol";

import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {MockUpgradedMoleculeOclDidRegistry} from "test/mock/MockUpgradedMoleculeOclDidRegistry.sol";
import {
    DID_REGISTRY_ODF_DATA_ROOM_INFO_TYPEHASH,
    DID_REGISTRY_LINK_ODF_DATA_ROOM_REQUEST_TYPEHASH,
    DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
    DID_REGISTRY_PROVIDER_KAMU,
    DID_REGISTRY_SUBJECT_ACCOUNT,
    DID_REGISTRY_SUBJECT_DATA_ROOM,
    MOLECULE_OCL_DID_REGISTRY_EIP712_NAME,
    MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION
} from "src/types/Constants.sol";

contract MoleculeOclDidRegistryTest is Test {
    address internal admin;
    address internal relayer;
    uint256 internal accountDidKey;
    address internal accountDidSigner;
    uint256 internal dataRoomDidKey;
    address internal dataRoomDidSigner;

    address internal randomUser;

    MoleculeOclDidRegistry internal implementation;
    MoleculeOclDidRegistry internal registry;

    function setUp() public {
        admin = makeAddr("admin");
        relayer = makeAddr("relayer");
        randomUser = makeAddr("random-user");

        (accountDidSigner, accountDidKey) = makeAddrAndKey("account-did-signer");
        (dataRoomDidSigner, dataRoomDidKey) = makeAddrAndKey("dataroom-did-signer");

        implementation = new MoleculeOclDidRegistry();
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

    function _signRequest(IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req)
        internal
        view
        returns (IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs)
    {
        return _signRequestWithKeys(req, accountDidKey, dataRoomDidKey);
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

    function _didLowerCaseFromAddress(address signer) internal view returns (string memory) {
        bytes memory checksummed = bytes(Strings.toChecksumHexString(signer));
        bytes memory lower = new bytes(checksummed.length);
        for (uint256 i = 0; i < checksummed.length; i++) {
            bytes1 char = checksummed[i];
            if (char >= "A" && char <= "Z") {
                lower[i] = bytes1(uint8(char) + 32);
            } else {
                lower[i] = char;
            }
        }
        return string.concat("did:pkh:eip155:", vm.toString(block.chainid), ":", string(lower));
    }

    function test_Initialize_GrantsExpectedRoles() public view {
        assertTrue(registry.hasRole(registry.DEFAULT_ADMIN_ROLE(), admin), "admin role missing");
        assertTrue(registry.hasRole(registry.UPGRADER_ROLE(), admin), "upgrader role missing");
        assertTrue(registry.hasRole(registry.RELAYER_ROLE(), relayer), "relayer role missing");
    }

    function test_RevertWhen_ReinitializeProxy() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        registry.initialize(admin, relayer);
    }

    function test_RevertWhen_InitializeWithZeroAdmin() public {
        MoleculeOclDidRegistry impl = new MoleculeOclDidRegistry();
        bytes memory initData = abi.encodeCall(MoleculeOclDidRegistry.initialize, (address(0), relayer));
        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidAdmin.selector, address(0)));
        new ERC1967Proxy(address(impl), initData);
    }

    function test_RevertWhen_InitializeWithZeroRelayer() public {
        MoleculeOclDidRegistry impl = new MoleculeOclDidRegistry();
        bytes memory initData = abi.encodeCall(MoleculeOclDidRegistry.initialize, (admin, address(0)));
        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidRelayer.selector, address(0)));
        new ERC1967Proxy(address(impl), initData);
    }

    function test_RevertWhen_UnauthorizedUpgrade() public {
        MockUpgradedMoleculeOclDidRegistry upgraded = new MockUpgradedMoleculeOclDidRegistry();
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, registry.UPGRADER_ROLE()
            )
        );
        vm.prank(randomUser);
        registry.upgradeToAndCall(address(upgraded), "");
    }

    function test_UpgradeToAndCall_AuthorizedAndStatePreserved() public {
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            bytes32(uint256(101)), _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(777)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);

        bytes32 activeBefore =
            registry.activeDidHash(req.oclId, DID_REGISTRY_PROVIDER_KAMU, DID_REGISTRY_SUBJECT_ACCOUNT);
        assertTrue(activeBefore != bytes32(0), "pre-upgrade state not written");

        MockUpgradedMoleculeOclDidRegistry upgraded = new MockUpgradedMoleculeOclDidRegistry();
        vm.prank(admin);
        registry.upgradeToAndCall(address(upgraded), "");

        MockUpgradedMoleculeOclDidRegistry proxiedUpgraded = MockUpgradedMoleculeOclDidRegistry(address(registry));
        assertEq(proxiedUpgraded.getVersion(), "v2.0.0-registry", "upgrade did not take effect");
        assertEq(
            proxiedUpgraded.activeDidHash(req.oclId, DID_REGISTRY_PROVIDER_KAMU, DID_REGISTRY_SUBJECT_ACCOUNT),
            activeBefore,
            "state drift after upgrade"
        );
    }

    function test_RevertWhen_ExpiredRequest() public {
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            bytes32(uint256(102)), _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(778)), 0
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.warp(block.timestamp + 1);
        vm.expectRevert(
            abi.encodeWithSelector(MoleculeOclDidRegistry.RequestExpired.selector, req.deadline, block.timestamp)
        );
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
    }

    function test_RevertWhen_ReusedRequestId() public {
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            bytes32(uint256(103)), _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(779)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.startPrank(relayer);
        registry.linkOdfDataRoom(req, sigs);
        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.RequestAlreadyUsed.selector, req.requestId));
        registry.linkOdfDataRoom(req, sigs);
        vm.stopPrank();
    }

    function test_RevertWhen_InvalidDidPrefix() public {
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            bytes32(uint256(104)),
            "did:bad:eip155:1:0xC945C7Ee6360eb2375FB2ABcAEAD114AB4ac733B",
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(780)),
            1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidDidFormat.selector, req.info.accountDid));
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
    }

    function test_RevertWhen_InvalidDidChecksum() public {
        string memory lowerCaseDid = _didLowerCaseFromAddress(accountDidSigner);
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            bytes32(uint256(105)), lowerCaseDid, _didFromAddress(dataRoomDidSigner), bytes32(uint256(781)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidDidChecksum.selector, req.info.accountDid));
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
    }

    function test_RevertWhen_DidChainIdNotCanonical() public {
        uint256 wrongChainId = block.chainid == 1 ? 8453 : 1;
        string memory accountDidWrongChain =
            string.concat("did:pkh:eip155:", vm.toString(wrongChainId), ":", Strings.toChecksumHexString(accountDidSigner));
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            bytes32(uint256(1051)), accountDidWrongChain, _didFromAddress(dataRoomDidSigner), bytes32(uint256(7811)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidDidChainId.selector, req.info.accountDid));
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
    }

    function test_RevertWhen_SignatureDoesNotMatchDid() public {
        (address wrongSigner,) = makeAddrAndKey("wrong-signer");
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            bytes32(uint256(106)), _didFromAddress(wrongSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(782)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.expectRevert();
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
    }

    function test_Link_FirstWriteSetsActiveHashesAndVersion() public {
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            bytes32(uint256(107)), _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(783)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);

        bytes32 accountHash = keccak256(bytes(req.info.accountDid));
        bytes32 dataRoomHash = keccak256(bytes(req.info.dataRoomDid));
        assertEq(
            registry.activeDidHash(req.oclId, DID_REGISTRY_PROVIDER_KAMU, DID_REGISTRY_SUBJECT_ACCOUNT),
            accountHash,
            "account did hash mismatch"
        );
        assertEq(
            registry.activeDidHash(req.oclId, DID_REGISTRY_PROVIDER_KAMU, DID_REGISTRY_SUBJECT_DATA_ROOM),
            dataRoomHash,
            "data room did hash mismatch"
        );

        (bool accountActive, uint64 accountVersion,) = registry.didRecord(
            req.oclId, DID_REGISTRY_PROVIDER_KAMU, DID_REGISTRY_SUBJECT_ACCOUNT, accountHash
        );
        assertTrue(accountActive, "account record not active");
        assertEq(accountVersion, 1, "account version mismatch");
    }

    function test_Link_RelinkMarksOldInactiveAndIncrementsVersion() public {
        bytes32 oclId = bytes32(uint256(108));
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req1 = _buildRequest(
            oclId, _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(784)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs1 = _signRequest(req1);
        vm.prank(relayer);
        registry.linkOdfDataRoom(req1, sigs1);

        (address newAccountSigner, uint256 newAccountKey) = makeAddrAndKey("account-did-signer-v2");
        string memory rotatedAccountDid = _didFromAddress(newAccountSigner);
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req2 = _buildRequest(
            oclId, rotatedAccountDid, _didFromAddress(dataRoomDidSigner), bytes32(uint256(785)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs2 = _signRequestWithKeys(req2, newAccountKey, dataRoomDidKey);
        vm.prank(relayer);
        registry.linkOdfDataRoom(req2, sigs2);

        bytes32 oldHash = keccak256(bytes(req1.info.accountDid));
        bytes32 newHash = keccak256(bytes(rotatedAccountDid));
        assertEq(
            registry.activeDidHash(oclId, DID_REGISTRY_PROVIDER_KAMU, DID_REGISTRY_SUBJECT_ACCOUNT),
            newHash,
            "active account hash mismatch"
        );

        (bool oldActive, uint64 oldVersion,) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_KAMU, DID_REGISTRY_SUBJECT_ACCOUNT, oldHash);
        (bool newActive, uint64 newVersion,) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_KAMU, DID_REGISTRY_SUBJECT_ACCOUNT, newHash);
        assertFalse(oldActive, "old account hash should be inactive");
        assertEq(oldVersion, 1, "old account version mismatch");
        assertTrue(newActive, "new account hash should be active");
        assertEq(newVersion, 2, "new account version mismatch");
    }

    function test_Link_RelinkWithSameDid_SkipsRecordMutation() public {
        bytes32 oclId = bytes32(uint256(1081));
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req1 = _buildRequest(
            oclId, _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(7841)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs1 = _signRequest(req1);
        vm.prank(relayer);
        registry.linkOdfDataRoom(req1, sigs1);

        bytes32 accountHash = keccak256(bytes(req1.info.accountDid));
        (bool activeBefore, uint64 versionBefore, uint64 updatedAtBefore) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_KAMU, DID_REGISTRY_SUBJECT_ACCOUNT, accountHash);
        assertTrue(activeBefore, "account should be active after first link");
        assertEq(versionBefore, 1, "account version should start at 1");

        vm.warp(block.timestamp + 100);
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req2 = _buildRequest(
            oclId, _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(7842)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs2 = _signRequest(req2);
        vm.prank(relayer);
        registry.linkOdfDataRoom(req2, sigs2);

        (bool activeAfter, uint64 versionAfter, uint64 updatedAtAfter) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_KAMU, DID_REGISTRY_SUBJECT_ACCOUNT, accountHash);
        assertTrue(activeAfter, "account should stay active");
        assertEq(versionAfter, versionBefore, "version should not change on same DID relink");
        assertEq(updatedAtAfter, updatedAtBefore, "updatedAt should not change on same DID relink");
    }

    function test_RevertWhen_UnauthorizedRelayer() public {
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            bytes32(uint256(109)), _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(786)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, registry.RELAYER_ROLE()
            )
        );
        vm.prank(randomUser);
        registry.linkOdfDataRoom(req, sigs);
    }

    // ============================================================================
    // GAS SNAPSHOT TESTS
    // ============================================================================

    function test_Gas_LinkOdfDataRoom_FirstLink() public {
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            bytes32(uint256(201)), _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(9001)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.startSnapshotGas("MoleculeOclDidRegistry_FirstLink");
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
        uint256 gasUsed = vm.stopSnapshotGas("MoleculeOclDidRegistry_FirstLink");
        gasUsed;
    }

    function test_Gas_LinkOdfDataRoom_RotationRelink() public {
        bytes32 oclId = bytes32(uint256(202));
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req1 = _buildRequest(
            oclId, _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(9002)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs1 = _signRequest(req1);

        vm.prank(relayer);
        registry.linkOdfDataRoom(req1, sigs1);

        (address accountDidSignerV2, uint256 accountDidKeyV2) = makeAddrAndKey("account-did-signer-gas-v2");
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req2 = _buildRequest(
            oclId, _didFromAddress(accountDidSignerV2), _didFromAddress(dataRoomDidSigner), bytes32(uint256(9003)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs2 =
            _signRequestWithKeys(req2, accountDidKeyV2, dataRoomDidKey);

        vm.startSnapshotGas("MoleculeOclDidRegistry_RotationRelink");
        vm.prank(relayer);
        registry.linkOdfDataRoom(req2, sigs2);
        uint256 gasUsed = vm.stopSnapshotGas("MoleculeOclDidRegistry_RotationRelink");
        gasUsed;
    }

    function test_Gas_LinkOdfDataRoom_RevertOnReusedRequestId() public {
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            bytes32(uint256(203)), _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(9004)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);

        vm.startSnapshotGas("MoleculeOclDidRegistry_ReusedRequestIdRevert");
        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.RequestAlreadyUsed.selector, req.requestId));
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
        uint256 gasUsed = vm.stopSnapshotGas("MoleculeOclDidRegistry_ReusedRequestIdRevert");
        gasUsed;
    }
}
