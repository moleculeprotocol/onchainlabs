// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";

import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";
import {IAccessControl} from "@openzeppelin-contracts-5.6.0/access/IAccessControl.sol";
import {Initializable} from "@openzeppelin-contracts-5.6.0/proxy/utils/Initializable.sol";
import {Pausable} from "@openzeppelin-contracts-5.6.0/utils/Pausable.sol";
import {Strings} from "@openzeppelin-contracts-5.6.0/utils/Strings.sol";

import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {MockUpgradedMoleculeOclDidRegistry} from "test/mock/MockUpgradedMoleculeOclDidRegistry.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";
import {
    DID_REGISTRY_ODF_DATA_ROOM_INFO_TYPEHASH,
    DID_REGISTRY_LINK_ODF_DATA_ROOM_REQUEST_TYPEHASH,
    DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
    DID_REGISTRY_PROVIDER_ODF,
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

    function _validOclId(uint256 n) internal pure returns (bytes32) {
        return OclIdLib.deriveEvmOclId(address(uint160(n)));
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
            _validOclId(101),
            _didFromAddress(accountDidSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(777)),
            1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);

        bytes32 activeBefore =
            registry.activeDidHash(req.oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT);
        assertTrue(activeBefore != bytes32(0), "pre-upgrade state not written");

        MockUpgradedMoleculeOclDidRegistry upgraded = new MockUpgradedMoleculeOclDidRegistry();
        vm.prank(admin);
        registry.upgradeToAndCall(address(upgraded), "");

        MockUpgradedMoleculeOclDidRegistry proxiedUpgraded = MockUpgradedMoleculeOclDidRegistry(address(registry));
        assertEq(proxiedUpgraded.getVersion(), "v2.0.0-registry", "upgrade did not take effect");
        assertEq(
            proxiedUpgraded.activeDidHash(req.oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            activeBefore,
            "state drift after upgrade"
        );
    }

    function test_RevertWhen_ExpiredRequest() public {
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            _validOclId(102),
            _didFromAddress(accountDidSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(778)),
            0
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
            _validOclId(103),
            _didFromAddress(accountDidSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(779)),
            1 days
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
            _validOclId(104),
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
            _validOclId(105), lowerCaseDid, _didFromAddress(dataRoomDidSigner), bytes32(uint256(781)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidDidChecksum.selector, req.info.accountDid));
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
    }

    function test_RevertWhen_DidChainIdIsZero() public {
        string memory zeroChainIdDid = string.concat("did:pkh:eip155:0:", Strings.toChecksumHexString(accountDidSigner));
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            _validOclId(1051), zeroChainIdDid, _didFromAddress(dataRoomDidSigner), bytes32(uint256(7811)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidDidChainId.selector, req.info.accountDid));
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
    }

    /// @notice DIDs with a non-local chain ID are accepted (chain ID is format-validated only).
    function test_Link_AcceptsCrossChainDid() public {
        uint256 otherChainId = block.chainid == 1 ? 8453 : 1;
        string memory crossChainAccountDid = string.concat(
            "did:pkh:eip155:", vm.toString(otherChainId), ":", Strings.toChecksumHexString(accountDidSigner)
        );
        string memory crossChainDataRoomDid = string.concat(
            "did:pkh:eip155:", vm.toString(otherChainId), ":", Strings.toChecksumHexString(dataRoomDidSigner)
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            _validOclId(1052), crossChainAccountDid, crossChainDataRoomDid, bytes32(uint256(7812)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);

        bytes32 accountHash = keccak256(bytes(crossChainAccountDid));
        assertEq(
            registry.activeDidHash(req.oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            accountHash,
            "cross-chain DID should be accepted"
        );
    }

    function test_RevertWhen_SignatureDoesNotMatchDid() public {
        (address wrongSigner,) = makeAddrAndKey("wrong-signer");
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            _validOclId(106),
            _didFromAddress(wrongSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(782)),
            1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.expectRevert();
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
    }

    function test_Link_FirstWriteSetsActiveHashesAndVersion() public {
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            _validOclId(107),
            _didFromAddress(accountDidSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(783)),
            1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);

        bytes32 accountHash = keccak256(bytes(req.info.accountDid));
        bytes32 dataRoomHash = keccak256(bytes(req.info.dataRoomDid));
        assertEq(
            registry.activeDidHash(req.oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            accountHash,
            "account did hash mismatch"
        );
        assertEq(
            registry.activeDidHash(req.oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM),
            dataRoomHash,
            "data room did hash mismatch"
        );

        (bool accountActive, uint64 accountVersion,) =
            registry.didRecord(req.oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, accountHash);
        assertTrue(accountActive, "account record not active");
        assertEq(accountVersion, 1, "account version mismatch");
    }

    function test_Link_RelinkMarksOldInactiveAndIncrementsVersion() public {
        bytes32 oclId = _validOclId(108);
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req1 = _buildRequest(
            oclId, _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(784)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs1 = _signRequest(req1);
        vm.prank(relayer);
        registry.linkOdfDataRoom(req1, sigs1);

        (address newAccountSigner, uint256 newAccountKey) = makeAddrAndKey("account-did-signer-v2");
        string memory rotatedAccountDid = _didFromAddress(newAccountSigner);
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req2 =
            _buildRequest(oclId, rotatedAccountDid, _didFromAddress(dataRoomDidSigner), bytes32(uint256(785)), 1 days);
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs2 =
            _signRequestWithKeys(req2, newAccountKey, dataRoomDidKey);
        vm.prank(relayer);
        registry.linkOdfDataRoom(req2, sigs2);

        bytes32 oldHash = keccak256(bytes(req1.info.accountDid));
        bytes32 newHash = keccak256(bytes(rotatedAccountDid));
        assertEq(
            registry.activeDidHash(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            newHash,
            "active account hash mismatch"
        );

        (bool oldActive, uint64 oldVersion,) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, oldHash);
        (bool newActive, uint64 newVersion,) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, newHash);
        assertFalse(oldActive, "old account hash should be inactive");
        assertEq(oldVersion, 1, "old account version mismatch");
        assertTrue(newActive, "new account hash should be active");
        assertEq(newVersion, 2, "new account version mismatch");
    }

    /// @notice Re-linking identical DIDs for both subjects reverts to avoid burning request IDs.
    function test_RevertWhen_RelinkWithSameDidsBothNoOp() public {
        bytes32 oclId = _validOclId(1081);
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req1 = _buildRequest(
            oclId, _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(7841)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs1 = _signRequest(req1);
        vm.prank(relayer);
        registry.linkOdfDataRoom(req1, sigs1);

        vm.warp(block.timestamp + 100);
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req2 = _buildRequest(
            oclId, _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(7842)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs2 = _signRequest(req2);

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.LinkNoOp.selector, oclId, req2.requestId));
        vm.prank(relayer);
        registry.linkOdfDataRoom(req2, sigs2);
    }

    /// @notice Partial mutation succeeds: same account DID but rotated data room DID is not a no-op.
    function test_Link_PartialRotation_OnlyDataRoomChanged() public {
        bytes32 oclId = _validOclId(1082);
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req1 = _buildRequest(
            oclId, _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(7843)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs1 = _signRequest(req1);
        vm.prank(relayer);
        registry.linkOdfDataRoom(req1, sigs1);

        // Rotate data room DID only, keep account DID the same.
        (address newDataRoomSigner, uint256 newDataRoomKey) = makeAddrAndKey("dataroom-did-signer-v2");
        string memory rotatedDataRoomDid = _didFromAddress(newDataRoomSigner);
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req2 =
            _buildRequest(oclId, _didFromAddress(accountDidSigner), rotatedDataRoomDid, bytes32(uint256(7844)), 1 days);
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs2 =
            _signRequestWithKeys(req2, accountDidKey, newDataRoomKey);

        // Should succeed because data room DID changed (partial mutation is not a no-op).
        vm.prank(relayer);
        registry.linkOdfDataRoom(req2, sigs2);

        bytes32 newDataRoomHash = keccak256(bytes(rotatedDataRoomDid));
        assertEq(
            registry.activeDidHash(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM),
            newDataRoomHash,
            "data room DID should be rotated"
        );
    }

    function test_RevertWhen_UnauthorizedRelayer() public {
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            _validOclId(109),
            _didFromAddress(accountDidSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(786)),
            1 days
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
            _validOclId(201),
            _didFromAddress(accountDidSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(9001)),
            1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.startSnapshotGas("MoleculeOclDidRegistry_FirstLink");
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
        uint256 gasUsed = vm.stopSnapshotGas("MoleculeOclDidRegistry_FirstLink");
        gasUsed;
    }

    function test_Gas_LinkOdfDataRoom_RotationRelink() public {
        bytes32 oclId = _validOclId(202);
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req1 = _buildRequest(
            oclId, _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(9002)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs1 = _signRequest(req1);

        vm.prank(relayer);
        registry.linkOdfDataRoom(req1, sigs1);

        (address accountDidSignerV2, uint256 accountDidKeyV2) = makeAddrAndKey("account-did-signer-gas-v2");
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req2 = _buildRequest(
            oclId,
            _didFromAddress(accountDidSignerV2),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(9003)),
            1 days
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
            _validOclId(203),
            _didFromAddress(accountDidSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(9004)),
            1 days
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

    // ============================================================================
    // OCL ID STRUCTURAL VALIDATION BOUNDARY TESTS
    // ============================================================================

    /// @notice Zero oclId must be rejected at the DID registry boundary.
    function test_RevertWhen_ZeroOclId() public {
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            bytes32(0),
            _didFromAddress(accountDidSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(8001)),
            1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidOclId.selector, bytes32(0)));
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
    }

    /// @notice Non-zero padding bytes in oclId must be rejected.
    function test_RevertWhen_OclIdHasNonZeroPadding() public {
        // Valid version + namespace but dirty padding byte at position 2.
        bytes32 dirtyPadding = bytes32(
            uint256(0x01) << 248 | uint256(0x01) << 240 | uint256(0xFF) << 232
                | uint256(uint160(0x1111111111111111111111111111111111111111))
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            dirtyPadding,
            _didFromAddress(accountDidSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(8002)),
            1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidOclId.selector, dirtyPadding));
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
    }

    /// @notice Zero version byte in oclId must be rejected (lenient validation).
    function test_RevertWhen_OclIdHasZeroVersion() public {
        // version=0x00, namespace=0x01 (EVM), zero padding, valid address
        bytes32 zeroVersion =
            bytes32(uint256(0x01) << 240 | uint256(uint160(0x1111111111111111111111111111111111111111)));
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            zeroVersion,
            _didFromAddress(accountDidSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(8003)),
            1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidOclId.selector, zeroVersion));
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
    }

    /// @notice Zero namespace byte in oclId must be rejected (lenient validation).
    function test_RevertWhen_OclIdHasZeroNamespace() public {
        // version=0x01, namespace=0x00, zero padding, valid address
        bytes32 zeroNamespace =
            bytes32(uint256(0x01) << 248 | uint256(uint160(0x1111111111111111111111111111111111111111)));
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            zeroNamespace,
            _didFromAddress(accountDidSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(8004)),
            1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidOclId.selector, zeroNamespace));
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
    }

    /// @notice Unknown-but-nonzero version byte is accepted (forward-compatible lenient validation).
    function test_Link_AcceptsUnknownNonZeroVersion() public {
        // version=0xFF, namespace=0x01 (EVM), zero padding, valid address
        bytes32 futureVersion = bytes32(
            uint256(0xFF) << 248 | uint256(0x01) << 240 | uint256(uint160(0x1111111111111111111111111111111111111111))
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            futureVersion,
            _didFromAddress(accountDidSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(8006)),
            1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);

        bytes32 accountHash = keccak256(bytes(req.info.accountDid));
        assertEq(
            registry.activeDidHash(futureVersion, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            accountHash,
            "future version oclId should be accepted"
        );
    }

    /// @notice Unknown-but-nonzero namespace byte is accepted (forward-compatible lenient validation).
    function test_Link_AcceptsUnknownNonZeroNamespace() public {
        // version=0x01, namespace=0xFF (unknown), zero padding, valid address
        bytes32 futureNamespace = bytes32(
            uint256(0x01) << 248 | uint256(0xFF) << 240 | uint256(uint160(0x1111111111111111111111111111111111111111))
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            futureNamespace,
            _didFromAddress(accountDidSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(8007)),
            1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);

        bytes32 accountHash = keccak256(bytes(req.info.accountDid));
        assertEq(
            registry.activeDidHash(futureNamespace, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            accountHash,
            "future namespace oclId should be accepted"
        );
    }

    /// @notice Happy path with a valid packed EVM oclId from OclIdLib.deriveEvmOclId.
    function test_Link_AcceptsValidPackedEvmOclId() public {
        bytes32 validId = OclIdLib.deriveEvmOclId(address(uint160(42)));
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            validId,
            _didFromAddress(accountDidSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(8005)),
            1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);

        bytes32 accountHash = keccak256(bytes(req.info.accountDid));
        assertEq(
            registry.activeDidHash(validId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            accountHash,
            "valid packed oclId should persist"
        );
    }

    // ============================================================================
    // SVM NAMESPACE ACCEPTANCE
    // ============================================================================

    /// @notice Valid SVM-namespace oclId is accepted by the registry (lenient validation).
    function test_Link_AcceptsValidPackedSvmOclId() public {
        // version=0x01, namespace=0x02 (SVM), zero padding, hash-derived accountId
        bytes32 svmId = bytes32(
            uint256(0x01) << 248 | uint256(0x02) << 240 | uint256(uint160(0xABCDabcdABcDabcDaBCDAbcdABcdAbCdABcDABCd))
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            svmId, _didFromAddress(accountDidSigner), _didFromAddress(dataRoomDidSigner), bytes32(uint256(8010)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);

        bytes32 accountHash = keccak256(bytes(req.info.accountDid));
        assertEq(
            registry.activeDidHash(svmId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            accountHash,
            "SVM namespace oclId should be accepted"
        );
    }

    // ============================================================================
    // PAUSE / UNPAUSE CIRCUIT BREAKER
    // ============================================================================

    /// @notice Linking reverts with EnforcedPause when the registry is paused.
    function test_RevertWhen_LinkWhilePaused() public {
        vm.prank(admin);
        registry.pause();

        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            _validOclId(301),
            _didFromAddress(accountDidSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(9101)),
            1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.expectRevert(Pausable.EnforcedPause.selector);
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
    }

    /// @notice Linking succeeds after admin unpauses.
    function test_Link_SucceedsAfterUnpause() public {
        vm.startPrank(admin);
        registry.pause();
        registry.unpause();
        vm.stopPrank();

        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            _validOclId(302),
            _didFromAddress(accountDidSigner),
            _didFromAddress(dataRoomDidSigner),
            bytes32(uint256(9102)),
            1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);

        bytes32 accountHash = keccak256(bytes(req.info.accountDid));
        assertEq(
            registry.activeDidHash(req.oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            accountHash,
            "link should succeed after unpause"
        );
    }

    /// @notice Only admin can pause.
    function test_RevertWhen_NonAdminPauses() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, registry.DEFAULT_ADMIN_ROLE()
            )
        );
        vm.prank(randomUser);
        registry.pause();
    }

    /// @notice Only admin can unpause.
    function test_RevertWhen_NonAdminUnpauses() public {
        vm.prank(admin);
        registry.pause();

        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, registry.DEFAULT_ADMIN_ROLE()
            )
        );
        vm.prank(randomUser);
        registry.unpause();
    }

    // ============================================================================
    // DID CHAIN ID FORMAT VALIDATION
    // ============================================================================

    /// @notice Leading zeros in DID chain ID must be rejected.
    function test_RevertWhen_DidChainIdHasLeadingZeros() public {
        string memory leadingZeroDid =
            string.concat("did:pkh:eip155:01:", Strings.toChecksumHexString(accountDidSigner));
        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = _buildRequest(
            _validOclId(1053), leadingZeroDid, _didFromAddress(dataRoomDidSigner), bytes32(uint256(7813)), 1 days
        );
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidDidChainId.selector, req.info.accountDid));
        vm.prank(relayer);
        registry.linkOdfDataRoom(req, sigs);
    }
}
