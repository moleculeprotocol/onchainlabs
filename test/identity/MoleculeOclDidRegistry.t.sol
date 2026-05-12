// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";

import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";
import {IAccessControl} from "@openzeppelin-contracts-5.6.0/access/IAccessControl.sol";
import {Initializable} from "@openzeppelin-contracts-5.6.0/proxy/utils/Initializable.sol";
import {Pausable} from "@openzeppelin-contracts-5.6.0/utils/Pausable.sol";

import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {IDidVerifier} from "src/interfaces/IDidVerifier.sol";
import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {MockUpgradedMoleculeOclDidRegistry} from "test/mock/MockUpgradedMoleculeOclDidRegistry.sol";
import {
    MockUpgradedMoleculeOclDidRegistryWithBadEip712Name
} from "test/mock/MockUpgradedMoleculeOclDidRegistryWithBadEip712Name.sol";
import {
    MockUpgradedMoleculeOclDidRegistryWithBadEip712Version
} from "test/mock/MockUpgradedMoleculeOclDidRegistryWithBadEip712Version.sol";
import {MockDidVerifier} from "test/mock/MockDidVerifier.sol";
import {MockOclDerivationConfig} from "test/mock/MockOclDerivationConfig.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";
import {
    DID_REGISTRY_LINK_DID_REQUEST_TYPEHASH,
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
    address internal randomUser;

    MoleculeOclDidRegistry internal implementation;
    MoleculeOclDidRegistry internal registry;
    MockDidVerifier internal mockVerifier;
    MockOclDerivationConfig internal mockDerivationConfig;

    function setUp() public {
        admin = makeAddr("admin");
        relayer = makeAddr("relayer");
        randomUser = makeAddr("random-user");

        implementation = new MoleculeOclDidRegistry();
        bytes memory initData = abi.encodeCall(MoleculeOclDidRegistry.initialize, (admin, relayer));
        ERC1967Proxy proxy = new ERC1967Proxy(address(implementation), initData);
        registry = MoleculeOclDidRegistry(address(proxy));

        mockVerifier = new MockDidVerifier();
        mockDerivationConfig = new MockOclDerivationConfig();

        // Register mock verifier and canonical derivation source.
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

    // ============================================================================
    // HELPERS
    // ============================================================================

    function _buildRequest(
        bytes32 oclId,
        string memory did,
        bytes32 provider,
        bytes32 subject,
        bytes32 requestId,
        uint256 ttl
    ) internal view returns (IMoleculeOclDidRegistry.LinkDidRequest memory req) {
        req.oclId = oclId;
        req.provider = provider;
        req.subject = subject;
        req.did = did;
        req.requestId = requestId;
        req.deadline = block.timestamp + ttl;
    }

    function _buildAccountRequest(bytes32 oclId, string memory did, bytes32 requestId, uint256 ttl)
        internal
        view
        returns (IMoleculeOclDidRegistry.LinkDidRequest memory)
    {
        return _buildRequest(oclId, did, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, requestId, ttl);
    }

    function _emptyProof() internal pure returns (bytes memory) {
        return hex"deadbeef";
    }

    function _emptyAttestations() internal pure returns (IMoleculeOclDidRegistry.LinkDidAttestation[] memory) {
        return new IMoleculeOclDidRegistry.LinkDidAttestation[](0);
    }

    function _validOclId(uint256 n) internal pure returns (bytes32) {
        // forge-lint: disable-next-line(unsafe-typecast) // Helper intentionally truncates fuzz seed to address space.
        return OclIdLib.deriveEvmOclId(address(uint160(n)), n);
    }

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

    function _domainBoundHash(bytes32 structHash) internal view returns (bytes32) {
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

    // ============================================================================
    // INITIALIZATION TESTS
    // ============================================================================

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

    // ============================================================================
    // UPGRADE TESTS
    // ============================================================================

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
        bytes32 oclId = _validOclId(101);
        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(oclId, "did:example:123", bytes32(uint256(777)), 1 days);

        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        bytes32 activeBefore = registry.activeDidHash(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT);
        assertTrue(activeBefore != bytes32(0), "pre-upgrade state not written");

        string memory didBefore = registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT);
        assertEq(didBefore, "did:example:123", "getActiveDid mismatch before upgrade");

        MockUpgradedMoleculeOclDidRegistry upgraded = new MockUpgradedMoleculeOclDidRegistry();
        vm.prank(admin);
        registry.upgradeToAndCall(address(upgraded), "");

        MockUpgradedMoleculeOclDidRegistry proxiedUpgraded = MockUpgradedMoleculeOclDidRegistry(address(registry));
        assertEq(proxiedUpgraded.getVersion(), "v2.0.0-registry", "upgrade did not take effect");
        assertEq(
            proxiedUpgraded.activeDidHash(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            activeBefore,
            "state drift after upgrade"
        );
        assertEq(
            proxiedUpgraded.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            "did:example:123",
            "getActiveDid mismatch after upgrade"
        );
    }

    /// @notice Asserts that an upgrade target whose EIP-712 domain `name` differs from the
    ///         current implementation's is rejected. Off-chain signers depend on a stable
    ///         domain across upgrades; without this check a name swap silently invalidates
    ///         every in-flight signed request.
    function test_RevertWhen_UpgradeChangesEip712Name() public {
        address badImpl = address(new MockUpgradedMoleculeOclDidRegistryWithBadEip712Name());
        vm.expectRevert(MoleculeOclDidRegistry.EIP712NameChanged.selector);
        vm.prank(admin);
        registry.upgradeToAndCall(badImpl, "");
    }

    /// @notice Asserts that an upgrade target whose EIP-712 domain `version` differs from
    ///         the current implementation's is rejected. Same rationale as the name check.
    function test_RevertWhen_UpgradeChangesEip712Version() public {
        address badImpl = address(new MockUpgradedMoleculeOclDidRegistryWithBadEip712Version());
        vm.expectRevert(MoleculeOclDidRegistry.EIP712VersionChanged.selector);
        vm.prank(admin);
        registry.upgradeToAndCall(badImpl, "");
    }

    // ============================================================================
    // STATIC CONSTANTS
    // ============================================================================

    /// @notice Guards the EIP-712 constants against future drift past OZ's `ShortString`
    ///         limit. Above 31 bytes the constructor falls back to writing storage on the
    ///         implementation (not the proxy), and `eip712Domain()` reads back empty
    ///         strings forever. This test fails CI if a maintainer ever crosses the limit.
    function test_StaticConstants_Eip712NameAndVersionWithinShortStringLimit() public pure {
        assertLe(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_NAME).length, 31, "EIP-712 name must fit in ShortString");
        assertLe(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION).length, 31, "EIP-712 version must fit in ShortString");
    }

    // ============================================================================
    // SHARED CONTROLS (deadline, replay, oclId validation)
    // ============================================================================

    function test_RevertWhen_ExpiredRequest() public {
        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(_validOclId(102), "did:example:expired", bytes32(uint256(778)), 0);

        vm.warp(block.timestamp + 1);
        vm.expectRevert(
            abi.encodeWithSelector(MoleculeOclDidRegistry.RequestExpired.selector, req.deadline, block.timestamp)
        );
        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());
    }

    function test_RevertWhen_ReusedRequestId() public {
        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(_validOclId(103), "did:example:replay1", bytes32(uint256(779)), 1 days);

        vm.startPrank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.RequestAlreadyUsed.selector, req.requestId));
        registry.linkDid(req, _emptyProof(), _emptyAttestations());
        vm.stopPrank();
    }

    /// @notice A shared `requestId` is independently consumable across distinct binding tuples:
    ///         different `oclId` (same provider/subject), and different `subject` within the same
    ///         `oclId`. The replay nullifier is scoped to the full `(oclId, provider, subject)`
    ///         tuple, matching the EIP-712 binding scope.
    function test_LinkDid_SameRequestIdAcrossDifferentTuplesAllSucceed() public {
        bytes32 sharedRequestId = bytes32(uint256(909));
        bytes32 oclIdA = _validOclId(505);
        bytes32 oclIdB = _validOclId(506);

        IMoleculeOclDidRegistry.LinkDidRequest memory r1 =
            _buildAccountRequest(oclIdA, "did:odf:ed25519:tuple-a", sharedRequestId, 1 days);
        IMoleculeOclDidRegistry.LinkDidRequest memory r2 =
            _buildAccountRequest(oclIdB, "did:odf:ed25519:tuple-b", sharedRequestId, 1 days);
        IMoleculeOclDidRegistry.LinkDidRequest memory r3 = _buildRequest(
            oclIdA,
            "did:odf:ed25519:tuple-c",
            DID_REGISTRY_PROVIDER_ODF,
            DID_REGISTRY_SUBJECT_DATA_ROOM,
            sharedRequestId,
            1 days
        );

        vm.startPrank(relayer);
        registry.linkDid(r1, _emptyProof(), _emptyAttestations());
        registry.linkDid(r2, _emptyProof(), _emptyAttestations());
        registry.linkDid(r3, _emptyProof(), _emptyAttestations());
        vm.stopPrank();

        assertTrue(
            registry.usedRequestId(oclIdA, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, sharedRequestId),
            "tuple-a not consumed"
        );
        assertTrue(
            registry.usedRequestId(oclIdB, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, sharedRequestId),
            "tuple-b not consumed"
        );
        assertTrue(
            registry.usedRequestId(oclIdA, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM, sharedRequestId),
            "tuple-c not consumed"
        );
    }

    function test_RevertWhen_EmptyDidString() public {
        IMoleculeOclDidRegistry.LinkDidRequest memory req = _buildRequest(
            _validOclId(170),
            "",
            DID_REGISTRY_PROVIDER_ODF,
            DID_REGISTRY_SUBJECT_ACCOUNT,
            bytes32(uint256(8000)),
            1 days
        );

        vm.expectRevert(MoleculeOclDidRegistry.EmptyDid.selector);
        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());
    }

    function test_RevertWhen_ZeroOclId() public {
        IMoleculeOclDidRegistry.LinkDidRequest memory req = _buildRequest(
            bytes32(0),
            "did:example:zero",
            DID_REGISTRY_PROVIDER_ODF,
            DID_REGISTRY_SUBJECT_ACCOUNT,
            bytes32(uint256(8001)),
            1 days
        );

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidOclId.selector, bytes32(0)));
        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());
    }

    function test_Link_AcceptsNonZeroTokenIdField() public {
        bytes32 tokenizedId = bytes32(
            uint256(0x01) << 248 | uint256(0x01) << 240 | uint256(0xFF) << 232
                | uint256(uint160(0x1111111111111111111111111111111111111111))
        );
        mockDerivationConfig.setAccount(OclIdLib.extractTokenId(tokenizedId), OclIdLib.extractAddress(tokenizedId));
        IMoleculeOclDidRegistry.LinkDidRequest memory req = _buildRequest(
            tokenizedId,
            "did:example:tokenized",
            DID_REGISTRY_PROVIDER_ODF,
            DID_REGISTRY_SUBJECT_ACCOUNT,
            bytes32(uint256(8002)),
            1 days
        );

        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        bytes32 didHash = keccak256(bytes("did:example:tokenized"));
        assertEq(
            registry.activeDidHash(tokenizedId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            didHash,
            "tokenized oclId should be accepted"
        );
    }

    function test_RevertWhen_OclIdHasZeroVersion() public {
        bytes32 zeroVersion =
            bytes32(uint256(0x01) << 240 | uint256(uint160(0x1111111111111111111111111111111111111111)));
        IMoleculeOclDidRegistry.LinkDidRequest memory req = _buildRequest(
            zeroVersion,
            "did:example:zv",
            DID_REGISTRY_PROVIDER_ODF,
            DID_REGISTRY_SUBJECT_ACCOUNT,
            bytes32(uint256(8003)),
            1 days
        );

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidOclId.selector, zeroVersion));
        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());
    }

    function test_RevertWhen_OclIdHasZeroNamespace() public {
        bytes32 zeroNamespace =
            bytes32(uint256(0x01) << 248 | uint256(uint160(0x1111111111111111111111111111111111111111)));
        IMoleculeOclDidRegistry.LinkDidRequest memory req = _buildRequest(
            zeroNamespace,
            "did:example:zn",
            DID_REGISTRY_PROVIDER_ODF,
            DID_REGISTRY_SUBJECT_ACCOUNT,
            bytes32(uint256(8004)),
            1 days
        );

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidOclId.selector, zeroNamespace));
        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());
    }

    function test_RevertWhen_OclIdTokenAccountBindingMismatch() public {
        uint80 tokenId = 42;
        bytes32 mismatchedOclId = OclIdLib.deriveEvmOclId(makeAddr("wrong-account"), tokenId);
        address canonicalAccount = makeAddr("canonical-account");
        mockDerivationConfig.setAccount(tokenId, canonicalAccount);
        IMoleculeOclDidRegistry.LinkDidRequest memory req = _buildRequest(
            mismatchedOclId,
            "did:example:semantic-mismatch",
            DID_REGISTRY_PROVIDER_ODF,
            DID_REGISTRY_SUBJECT_ACCOUNT,
            bytes32(uint256(8101)),
            1 days
        );

        vm.expectRevert(
            abi.encodeWithSelector(
                MoleculeOclDidRegistry.OclIdTokenAccountBindingMismatch.selector,
                mismatchedOclId,
                uint256(tokenId),
                OclIdLib.extractAddress(mismatchedOclId),
                canonicalAccount
            )
        );
        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());
    }

    function test_Link_AcceptsSemanticallyValidTokenizedOclId() public {
        uint80 tokenId = 777;
        address canonicalAccount = makeAddr("canonical-account");
        mockDerivationConfig.setAccount(tokenId, canonicalAccount);
        bytes32 validId = OclIdLib.deriveEvmOclId(canonicalAccount, tokenId);

        IMoleculeOclDidRegistry.LinkDidRequest memory req = _buildRequest(
            validId,
            "did:example:semantic-valid",
            DID_REGISTRY_PROVIDER_ODF,
            DID_REGISTRY_SUBJECT_ACCOUNT,
            bytes32(uint256(8102)),
            1 days
        );

        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        bytes32 didHash = keccak256(bytes("did:example:semantic-valid"));
        assertEq(
            registry.activeDidHash(validId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            didHash,
            "semantically valid tokenized oclId should be accepted"
        );
    }

    function test_Link_AcceptsUnknownNonZeroVersion() public {
        bytes32 futureVersion = bytes32(
            uint256(0xFF) << 248 | uint256(0x01) << 240 | uint256(uint160(0x1111111111111111111111111111111111111111))
        );
        IMoleculeOclDidRegistry.LinkDidRequest memory req = _buildRequest(
            futureVersion,
            "did:example:fv",
            DID_REGISTRY_PROVIDER_ODF,
            DID_REGISTRY_SUBJECT_ACCOUNT,
            bytes32(uint256(8006)),
            1 days
        );

        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        bytes32 didHash = keccak256(bytes("did:example:fv"));
        assertEq(
            registry.activeDidHash(futureVersion, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            didHash,
            "future version oclId should be accepted"
        );
    }

    function test_Link_AcceptsUnknownNonZeroNamespace() public {
        bytes32 futureNamespace = bytes32(
            uint256(0x01) << 248 | uint256(0xFF) << 240 | uint256(uint160(0x1111111111111111111111111111111111111111))
        );
        IMoleculeOclDidRegistry.LinkDidRequest memory req = _buildRequest(
            futureNamespace,
            "did:example:fn",
            DID_REGISTRY_PROVIDER_ODF,
            DID_REGISTRY_SUBJECT_ACCOUNT,
            bytes32(uint256(8007)),
            1 days
        );

        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        bytes32 didHash = keccak256(bytes("did:example:fn"));
        assertEq(
            registry.activeDidHash(futureNamespace, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            didHash,
            "future namespace oclId should be accepted"
        );
    }

    function test_Link_AcceptsValidPackedEvmOclId() public {
        bytes32 validId = OclIdLib.deriveEvmOclId(address(uint160(42)), 42);
        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(validId, "did:example:evm", bytes32(uint256(8005)), 1 days);

        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        bytes32 didHash = keccak256(bytes("did:example:evm"));
        assertEq(
            registry.activeDidHash(validId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            didHash,
            "valid packed oclId should persist"
        );
    }

    function test_Link_AcceptsValidPackedSvmOclId() public {
        bytes32 svmId = bytes32(
            uint256(0x01) << 248 | uint256(0x02) << 240 | uint256(uint160(0xABCDabcdABcDabcDaBCDAbcdABcdAbCdABcDABCd))
        );
        IMoleculeOclDidRegistry.LinkDidRequest memory req = _buildRequest(
            svmId,
            "did:example:svm",
            DID_REGISTRY_PROVIDER_ODF,
            DID_REGISTRY_SUBJECT_ACCOUNT,
            bytes32(uint256(8010)),
            1 days
        );

        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        bytes32 didHash = keccak256(bytes("did:example:svm"));
        assertEq(
            registry.activeDidHash(svmId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            didHash,
            "SVM namespace oclId should be accepted"
        );
    }

    // ============================================================================
    // AUTHORIZATION
    // ============================================================================

    function test_RevertWhen_UnauthorizedRelayer() public {
        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(_validOclId(109), "did:example:unauth", bytes32(uint256(786)), 1 days);

        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, registry.RELAYER_ROLE()
            )
        );
        vm.prank(randomUser);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());
    }

    function test_SetRelayer_AdminCanRotate() public {
        address newRelayer = makeAddr("new-relayer");
        bytes32 oclId = _validOclId(170);
        IMoleculeOclDidRegistry.LinkDidRequest memory reqOld =
            _buildAccountRequest(oclId, "did:odf:ed25519:old-relayer", bytes32(uint256(870)), 1 days);
        IMoleculeOclDidRegistry.LinkDidRequest memory reqNew =
            _buildAccountRequest(oclId, "did:odf:ed25519:new-relayer", bytes32(uint256(871)), 1 days);

        vm.expectEmit(true, true, false, false, address(registry));
        emit IMoleculeOclDidRegistry.RelayerUpdated(relayer, newRelayer);

        vm.prank(admin);
        registry.setRelayer(relayer, newRelayer);

        assertFalse(registry.hasRole(registry.RELAYER_ROLE(), relayer), "old relayer should be revoked");
        assertTrue(registry.hasRole(registry.RELAYER_ROLE(), newRelayer), "new relayer should be granted");

        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, relayer, registry.RELAYER_ROLE()
            )
        );
        vm.prank(relayer);
        registry.linkDid(reqOld, _emptyProof(), _emptyAttestations());

        vm.prank(newRelayer);
        registry.linkDid(reqNew, _emptyProof(), _emptyAttestations());

        assertEq(
            registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            "did:odf:ed25519:new-relayer",
            "new relayer should be authorized"
        );
    }

    function test_RevertWhen_NonAdminSetsRelayer() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, registry.DEFAULT_ADMIN_ROLE()
            )
        );
        vm.prank(randomUser);
        registry.setRelayer(relayer, makeAddr("new-relayer"));
    }

    function test_RevertWhen_SetRelayerToZeroAddress() public {
        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidRelayer.selector, address(0)));
        vm.prank(admin);
        registry.setRelayer(relayer, address(0));
    }

    /// @notice Asserts admin cannot rotate "from" an address that does not hold `RELAYER_ROLE`.
    ///         Without the role check `_revokeRole` is a silent no-op and the original relayer
    ///         keeps the role while a new one is granted in parallel — the rotation event would
    ///         falsely advertise success.
    function test_RevertWhen_SetRelayer_OldRelayerDoesNotHoldRole() public {
        address notARelayer = makeAddr("not-a-relayer");
        address newRelayer = makeAddr("rotation-target");

        // Sanity: the impostor address must not already hold the role.
        assertFalse(
            registry.hasRole(registry.RELAYER_ROLE(), notARelayer), "fixture: notARelayer should not hold the role"
        );

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidRelayer.selector, notARelayer));
        vm.prank(admin);
        registry.setRelayer(notARelayer, newRelayer);

        // Confirm no side effects: original relayer keeps the role, target was never granted.
        assertTrue(registry.hasRole(registry.RELAYER_ROLE(), relayer), "original relayer must still hold the role");
        assertFalse(registry.hasRole(registry.RELAYER_ROLE(), newRelayer), "target must not have been granted");
    }

    function test_RevertWhen_SetDerivationConfigTwice() public {
        vm.expectRevert(MoleculeOclDidRegistry.DerivationConfigAlreadySet.selector);
        vm.prank(admin);
        registry.setDerivationConfig(address(mockDerivationConfig));
    }

    function test_RevertWhen_NonAdminSetsDerivationConfig() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, registry.DEFAULT_ADMIN_ROLE()
            )
        );
        vm.prank(randomUser);
        registry.setDerivationConfig(address(mockDerivationConfig));
    }

    // ============================================================================
    // VERIFIER ROUTING
    // ============================================================================

    function test_RevertWhen_NoVerifierConfigured() public {
        bytes32 unknownProvider = keccak256("unknown");
        IMoleculeOclDidRegistry.LinkDidRequest memory req = _buildRequest(
            _validOclId(110),
            "did:example:nover",
            unknownProvider,
            DID_REGISTRY_SUBJECT_ACCOUNT,
            bytes32(uint256(790)),
            1 days
        );

        vm.expectRevert(
            abi.encodeWithSelector(
                MoleculeOclDidRegistry.NoVerifierConfigured.selector, unknownProvider, DID_REGISTRY_SUBJECT_ACCOUNT
            )
        );
        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());
    }

    function test_RevertWhen_VerifierReverts() public {
        mockVerifier.setShouldRevert(true, "verifier-failed");

        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(_validOclId(111), "did:example:revert", bytes32(uint256(791)), 1 days);

        vm.expectRevert("verifier-failed");
        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        // Reset for other tests
        mockVerifier.setShouldRevert(false, "");
    }

    // ============================================================================
    // SET VERIFIER
    // ============================================================================

    function test_SetVerifier_AdminCanSet() public {
        MockDidVerifier newVerifier = new MockDidVerifier();

        vm.expectEmit(true, true, false, true, address(registry));
        emit IMoleculeOclDidRegistry.VerifierSet(
            keccak256("new-provider"), keccak256("new-subject"), address(newVerifier)
        );

        vm.prank(admin);
        registry.setVerifier(keccak256("new-provider"), keccak256("new-subject"), IDidVerifier(address(newVerifier)));

        assertEq(
            address(registry.verifier(keccak256("new-provider"), keccak256("new-subject"))),
            address(newVerifier),
            "verifier not set"
        );
    }

    function test_RevertWhen_NonAdminSetsVerifier() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, registry.DEFAULT_ADMIN_ROLE()
            )
        );
        vm.prank(randomUser);
        registry.setVerifier(
            DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, IDidVerifier(address(mockVerifier))
        );
    }

    function test_RevertWhen_SetVerifierZeroAddress() public {
        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.InvalidVerifier.selector, address(0)));
        vm.prank(admin);
        registry.setVerifier(DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, IDidVerifier(address(0)));
    }

    /// @notice Asserts `setVerifier` rejects a zero `provider` key. Both `provider` and
    ///         `subject` participate in EIP-712 binding scope; zero values are nonsensical
    ///         and would pollute the verifier registry under a key off-chain pipelines
    ///         never sign against.
    function test_RevertWhen_SetVerifier_ZeroProvider() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                MoleculeOclDidRegistry.InvalidProviderOrSubject.selector, bytes32(0), DID_REGISTRY_SUBJECT_ACCOUNT
            )
        );
        vm.prank(admin);
        registry.setVerifier(bytes32(0), DID_REGISTRY_SUBJECT_ACCOUNT, IDidVerifier(address(mockVerifier)));
    }

    /// @notice Asserts `setVerifier` rejects a zero `subject` key.
    function test_RevertWhen_SetVerifier_ZeroSubject() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                MoleculeOclDidRegistry.InvalidProviderOrSubject.selector, DID_REGISTRY_PROVIDER_ODF, bytes32(0)
            )
        );
        vm.prank(admin);
        registry.setVerifier(DID_REGISTRY_PROVIDER_ODF, bytes32(0), IDidVerifier(address(mockVerifier)));
    }

    function test_SetVerifier_CanReplaceExisting() public {
        MockDidVerifier newVerifier = new MockDidVerifier();
        vm.prank(admin);
        registry.setVerifier(
            DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, IDidVerifier(address(newVerifier))
        );

        assertEq(
            address(registry.verifier(DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT)),
            address(newVerifier),
            "verifier not replaced"
        );
    }

    // ============================================================================
    // LINK DID — STORAGE
    // ============================================================================

    function test_LinkDid_StoresDidStringInRecord() public {
        bytes32 oclId = _validOclId(120);
        string memory did = "did:odf:ed25519:z6MkhaXgBZDvot1Dummy";
        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(oclId, did, bytes32(uint256(800)), 1 days);

        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        bytes32 didHash = keccak256(bytes(did));
        (string memory storedDid,,,,,,) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, didHash);
        assertEq(storedDid, did, "did string mismatch in record");
    }

    function test_LinkDid_StoresTierInRecord() public {
        bytes32 oclId = _validOclId(121);
        string memory did = "did:odf:ed25519:tiertest";
        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(oclId, did, bytes32(uint256(801)), 1 days);

        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        bytes32 didHash = keccak256(bytes(did));
        (,,,, IMoleculeOclDidRegistry.VerificationTier tier,,) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, didHash);
        assertEq(uint8(tier), uint8(IMoleculeOclDidRegistry.VerificationTier.CO_ATTESTED), "tier mismatch");
    }

    function test_LinkDid_StoresProofHashInRecord() public {
        bytes32 oclId = _validOclId(122);
        string memory did = "did:odf:ed25519:proofhash";
        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(oclId, did, bytes32(uint256(802)), 1 days);

        bytes memory proof = hex"aabbccdd1122334455";
        vm.prank(relayer);
        registry.linkDid(req, proof, _emptyAttestations());

        bytes32 didHash = keccak256(bytes(did));
        (,,,,, bytes32 storedProofHash,) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, didHash);
        assertEq(storedProofHash, keccak256(proof), "proofHash mismatch");
    }

    function test_LinkDid_StoresProofBlockNumber() public {
        bytes32 oclId = _validOclId(123);
        string memory did = "did:odf:ed25519:blocknum";
        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(oclId, did, bytes32(uint256(803)), 1 days);

        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        bytes32 didHash = keccak256(bytes(did));
        (,,,,,, uint256 storedBlockNumber) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, didHash);
        assertEq(storedBlockNumber, block.number, "proofBlockNumber mismatch");
    }

    function test_Link_FirstWriteSetsActiveHashesAndVersion() public {
        bytes32 oclId = _validOclId(107);
        string memory did = "did:odf:ed25519:first";
        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(oclId, did, bytes32(uint256(783)), 1 days);

        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        bytes32 didHash = keccak256(bytes(did));
        assertEq(
            registry.activeDidHash(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            didHash,
            "account did hash mismatch"
        );

        (, bool active, uint64 version,,,,) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, didHash);
        assertTrue(active, "account record not active");
        assertEq(version, 1, "account version mismatch");
    }

    function test_Link_RelinkMarksOldInactiveAndIncrementsVersion() public {
        bytes32 oclId = _validOclId(108);
        string memory did1 = "did:odf:ed25519:link-v1";
        string memory did2 = "did:odf:ed25519:link-v2";

        IMoleculeOclDidRegistry.LinkDidRequest memory req1 =
            _buildAccountRequest(oclId, did1, bytes32(uint256(784)), 1 days);
        vm.prank(relayer);
        registry.linkDid(req1, _emptyProof(), _emptyAttestations());

        IMoleculeOclDidRegistry.LinkDidRequest memory req2 =
            _buildAccountRequest(oclId, did2, bytes32(uint256(785)), 1 days);
        vm.prank(relayer);
        registry.linkDid(req2, _emptyProof(), _emptyAttestations());

        bytes32 oldHash = keccak256(bytes(did1));
        bytes32 newHash = keccak256(bytes(did2));

        assertEq(
            registry.activeDidHash(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            newHash,
            "active hash mismatch"
        );

        (, bool oldActive, uint64 oldVersion,,,,) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, oldHash);
        (, bool newActive, uint64 newVersion,,,,) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, newHash);
        assertFalse(oldActive, "old should be inactive");
        assertEq(oldVersion, 1, "old version mismatch");
        assertTrue(newActive, "new should be active");
        assertEq(newVersion, 2, "new version mismatch");
    }

    // ============================================================================
    // GET ACTIVE DID
    // ============================================================================

    function test_GetActiveDid_ReturnsLinkedDid() public {
        bytes32 oclId = _validOclId(130);
        string memory did = "did:odf:ed25519:getactive";
        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(oclId, did, bytes32(uint256(810)), 1 days);

        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        string memory activeDid = registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT);
        assertEq(activeDid, did, "getActiveDid mismatch");
    }

    function test_GetActiveDid_ReturnsEmptyWhenNoLink() public view {
        bytes32 oclId = _validOclId(131);
        string memory activeDid = registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT);
        assertEq(bytes(activeDid).length, 0, "should return empty string for unlinked oclId");
    }

    function test_GetActiveDid_ReturnsLatestAfterRotation() public {
        bytes32 oclId = _validOclId(132);

        IMoleculeOclDidRegistry.LinkDidRequest memory req1 =
            _buildAccountRequest(oclId, "did:odf:ed25519:old", bytes32(uint256(811)), 1 days);
        vm.prank(relayer);
        registry.linkDid(req1, _emptyProof(), _emptyAttestations());

        IMoleculeOclDidRegistry.LinkDidRequest memory req2 =
            _buildAccountRequest(oclId, "did:odf:ed25519:new", bytes32(uint256(812)), 1 days);
        vm.prank(relayer);
        registry.linkDid(req2, _emptyProof(), _emptyAttestations());

        string memory activeDid = registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT);
        assertEq(activeDid, "did:odf:ed25519:new", "getActiveDid should return latest");
    }

    // ============================================================================
    // BATCH
    // ============================================================================

    function test_LinkDidBatch_TwoItems_BothLinked() public {
        bytes32 oclId = _validOclId(140);
        string memory accountDid = "did:odf:ed25519:batch-account";
        string memory dataRoomDid = "did:odf:ed25519:batch-dataroom";

        IMoleculeOclDidRegistry.LinkDidRequest[] memory reqs = new IMoleculeOclDidRegistry.LinkDidRequest[](2);
        reqs[0] = _buildAccountRequest(oclId, accountDid, bytes32(uint256(820)), 1 days);
        reqs[1] = _buildRequest(
            oclId, dataRoomDid, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM, bytes32(uint256(821)), 1 days
        );

        bytes[] memory proofs = new bytes[](2);
        proofs[0] = _emptyProof();
        proofs[1] = _emptyProof();

        IMoleculeOclDidRegistry.LinkDidAttestation[][] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[][](2);
        attestations[0] = _emptyAttestations();
        attestations[1] = _emptyAttestations();

        vm.prank(relayer);
        registry.linkDidBatch(reqs, proofs, attestations);

        assertEq(
            registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            accountDid,
            "batch account DID mismatch"
        );
        assertEq(
            registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM),
            dataRoomDid,
            "batch data room DID mismatch"
        );
    }

    /// @notice A `requestId` shared across distinct subjects within the same `oclId` is
    ///         independently consumable, since the replay nullifier is scoped to the full
    ///         `(oclId, provider, subject)` binding tuple.
    function test_LinkDidBatch_SameRequestIdAcrossSubjectsSucceeds() public {
        bytes32 oclId = _validOclId(141);
        bytes32 sharedRequestId = bytes32(uint256(822));
        string memory accountDid = "did:odf:ed25519:dup1";
        string memory dataRoomDid = "did:odf:ed25519:dup2";

        IMoleculeOclDidRegistry.LinkDidRequest[] memory reqs = new IMoleculeOclDidRegistry.LinkDidRequest[](2);
        reqs[0] = _buildAccountRequest(oclId, accountDid, sharedRequestId, 1 days);
        reqs[1] = _buildRequest(
            oclId, dataRoomDid, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM, sharedRequestId, 1 days
        );

        bytes[] memory proofs = new bytes[](2);
        proofs[0] = _emptyProof();
        proofs[1] = _emptyProof();

        IMoleculeOclDidRegistry.LinkDidAttestation[][] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[][](2);
        attestations[0] = _emptyAttestations();
        attestations[1] = _emptyAttestations();

        vm.prank(relayer);
        registry.linkDidBatch(reqs, proofs, attestations);

        assertEq(
            registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            accountDid,
            "account subject did not link"
        );
        assertEq(
            registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM),
            dataRoomDid,
            "data room subject did not link"
        );
        assertTrue(
            registry.usedRequestId(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, sharedRequestId),
            "account requestId not consumed"
        );
        assertTrue(
            registry.usedRequestId(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM, sharedRequestId),
            "data room requestId not consumed"
        );
    }

    function test_RevertWhen_BatchLengthMismatch() public {
        IMoleculeOclDidRegistry.LinkDidRequest[] memory reqs = new IMoleculeOclDidRegistry.LinkDidRequest[](2);
        reqs[0] = _buildAccountRequest(_validOclId(142), "did:odf:ed25519:mm1", bytes32(uint256(830)), 1 days);
        reqs[1] = _buildAccountRequest(_validOclId(143), "did:odf:ed25519:mm2", bytes32(uint256(831)), 1 days);

        bytes[] memory proofs = new bytes[](1);
        proofs[0] = _emptyProof();

        IMoleculeOclDidRegistry.LinkDidAttestation[][] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[][](2);
        attestations[0] = _emptyAttestations();
        attestations[1] = _emptyAttestations();

        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.BatchLengthMismatch.selector, 2, 1, 2));
        vm.prank(relayer);
        registry.linkDidBatch(reqs, proofs, attestations);
    }

    function test_RevertWhen_BatchEmpty() public {
        IMoleculeOclDidRegistry.LinkDidRequest[] memory reqs = new IMoleculeOclDidRegistry.LinkDidRequest[](0);
        bytes[] memory proofs = new bytes[](0);
        IMoleculeOclDidRegistry.LinkDidAttestation[][] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[][](0);

        vm.expectRevert(MoleculeOclDidRegistry.BatchEmpty.selector);
        vm.prank(relayer);
        registry.linkDidBatch(reqs, proofs, attestations);
    }

    function test_LinkDidBatch_Atomicity_RevertsIfAnyFails() public {
        bytes32 oclId = _validOclId(144);

        // First, consume a requestId
        IMoleculeOclDidRegistry.LinkDidRequest memory pre =
            _buildAccountRequest(oclId, "did:odf:ed25519:pre", bytes32(uint256(840)), 1 days);
        vm.prank(relayer);
        registry.linkDid(pre, _emptyProof(), _emptyAttestations());

        // Now batch where second item uses consumed requestId
        IMoleculeOclDidRegistry.LinkDidRequest[] memory reqs = new IMoleculeOclDidRegistry.LinkDidRequest[](2);
        reqs[0] = _buildRequest(
            oclId,
            "did:odf:ed25519:batch-ok",
            DID_REGISTRY_PROVIDER_ODF,
            DID_REGISTRY_SUBJECT_DATA_ROOM,
            bytes32(uint256(841)),
            1 days
        );
        reqs[1] = _buildAccountRequest(oclId, "did:odf:ed25519:batch-fail", bytes32(uint256(840)), 1 days); // consumed!

        bytes[] memory proofs = new bytes[](2);
        proofs[0] = _emptyProof();
        proofs[1] = _emptyProof();

        IMoleculeOclDidRegistry.LinkDidAttestation[][] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[][](2);
        attestations[0] = _emptyAttestations();
        attestations[1] = _emptyAttestations();

        vm.expectRevert(
            abi.encodeWithSelector(MoleculeOclDidRegistry.RequestAlreadyUsed.selector, bytes32(uint256(840)))
        );
        vm.prank(relayer);
        registry.linkDidBatch(reqs, proofs, attestations);
    }

    // ============================================================================
    // EVENTS
    // ============================================================================

    function test_LinkDid_EmitsDidLinkedEvent() public {
        bytes32 oclId = _validOclId(150);
        string memory did = "did:odf:ed25519:event-test";
        bytes memory proof = hex"cafebabe";

        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(oclId, did, bytes32(uint256(850)), 1 days);
        bytes32 requestHash = _domainBoundHash(_hashRequest(req));
        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations = _emptyAttestations();

        vm.expectEmit(true, true, false, true, address(registry));
        emit IMoleculeOclDidRegistry.DidLinked(
            oclId,
            DID_REGISTRY_PROVIDER_ODF,
            DID_REGISTRY_SUBJECT_ACCOUNT,
            did,
            keccak256(bytes(did)),
            1,
            IMoleculeOclDidRegistry.VerificationTier.CO_ATTESTED,
            requestHash,
            proof,
            attestations
        );

        vm.prank(relayer);
        registry.linkDid(req, proof, attestations);
    }

    // ============================================================================
    // NO-OP BEHAVIOR
    // ============================================================================

    function test_LinkDid_SingleDidNoOpDoesNotRevert() public {
        bytes32 oclId = _validOclId(160);
        string memory did = "did:odf:ed25519:noop";

        IMoleculeOclDidRegistry.LinkDidRequest memory req1 =
            _buildAccountRequest(oclId, did, bytes32(uint256(860)), 1 days);
        vm.prank(relayer);
        registry.linkDid(req1, _emptyProof(), _emptyAttestations());

        // Re-link with same DID — should NOT revert
        IMoleculeOclDidRegistry.LinkDidRequest memory req2 =
            _buildAccountRequest(oclId, did, bytes32(uint256(861)), 1 days);
        vm.prank(relayer);
        registry.linkDid(req2, _emptyProof(), _emptyAttestations());

        // Still active with same DID
        assertEq(
            registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            did,
            "DID should still be active after no-op"
        );
    }

    function test_LinkDid_SingleDidNoOpDoesConsumeRequestId() public {
        bytes32 oclId = _validOclId(161);
        string memory did = "did:odf:ed25519:noop-consume";

        IMoleculeOclDidRegistry.LinkDidRequest memory req1 =
            _buildAccountRequest(oclId, did, bytes32(uint256(862)), 1 days);
        vm.prank(relayer);
        registry.linkDid(req1, _emptyProof(), _emptyAttestations());

        bytes32 noopRequestId = bytes32(uint256(863));
        IMoleculeOclDidRegistry.LinkDidRequest memory req2 = _buildAccountRequest(oclId, did, noopRequestId, 1 days);
        vm.prank(relayer);
        registry.linkDid(req2, _emptyProof(), _emptyAttestations());

        assertTrue(
            registry.usedRequestId(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, noopRequestId),
            "no-op should consume requestId"
        );
    }

    // ============================================================================
    // PAUSE / UNPAUSE
    // ============================================================================

    function test_RevertWhen_LinkWhilePaused() public {
        vm.prank(admin);
        registry.pause();

        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(_validOclId(301), "did:odf:ed25519:paused", bytes32(uint256(9101)), 1 days);

        vm.expectRevert(Pausable.EnforcedPause.selector);
        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());
    }

    function test_RevertWhen_LinkDidBatchWhilePaused() public {
        vm.prank(admin);
        registry.pause();

        IMoleculeOclDidRegistry.LinkDidRequest[] memory reqs = new IMoleculeOclDidRegistry.LinkDidRequest[](1);
        reqs[0] = _buildAccountRequest(_validOclId(303), "did:odf:ed25519:paused-batch", bytes32(uint256(9103)), 1 days);

        bytes[] memory proofs = new bytes[](1);
        proofs[0] = _emptyProof();

        IMoleculeOclDidRegistry.LinkDidAttestation[][] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[][](1);
        attestations[0] = _emptyAttestations();

        vm.expectRevert(Pausable.EnforcedPause.selector);
        vm.prank(relayer);
        registry.linkDidBatch(reqs, proofs, attestations);
    }

    function test_Link_SucceedsAfterUnpause() public {
        vm.startPrank(admin);
        registry.pause();
        registry.unpause();
        vm.stopPrank();

        bytes32 oclId = _validOclId(302);
        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(oclId, "did:odf:ed25519:unpause", bytes32(uint256(9102)), 1 days);

        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        assertEq(
            registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            "did:odf:ed25519:unpause",
            "link should succeed after unpause"
        );
    }

    function test_RevertWhen_NonAdminPauses() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, randomUser, registry.DEFAULT_ADMIN_ROLE()
            )
        );
        vm.prank(randomUser);
        registry.pause();
    }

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
    // GAS SNAPSHOT TESTS
    // ============================================================================

    function test_Gas_LinkDid_FirstLink() public {
        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(_validOclId(201), "did:odf:ed25519:gas-first", bytes32(uint256(9001)), 1 days);

        vm.startSnapshotGas("MoleculeOclDidRegistry_FirstLink");
        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());
        uint256 gasUsed = vm.stopSnapshotGas("MoleculeOclDidRegistry_FirstLink");
        gasUsed;
    }

    function test_Gas_LinkDid_RotationRelink() public {
        bytes32 oclId = _validOclId(202);
        IMoleculeOclDidRegistry.LinkDidRequest memory req1 =
            _buildAccountRequest(oclId, "did:odf:ed25519:gas-v1", bytes32(uint256(9002)), 1 days);
        vm.prank(relayer);
        registry.linkDid(req1, _emptyProof(), _emptyAttestations());

        IMoleculeOclDidRegistry.LinkDidRequest memory req2 =
            _buildAccountRequest(oclId, "did:odf:ed25519:gas-v2", bytes32(uint256(9003)), 1 days);

        vm.startSnapshotGas("MoleculeOclDidRegistry_RotationRelink");
        vm.prank(relayer);
        registry.linkDid(req2, _emptyProof(), _emptyAttestations());
        uint256 gasUsed = vm.stopSnapshotGas("MoleculeOclDidRegistry_RotationRelink");
        gasUsed;
    }

    function test_Gas_LinkDid_RevertOnReusedRequestId() public {
        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(_validOclId(203), "did:odf:ed25519:gas-replay", bytes32(uint256(9004)), 1 days);
        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        vm.startSnapshotGas("MoleculeOclDidRegistry_ReusedRequestIdRevert");
        vm.expectRevert(abi.encodeWithSelector(MoleculeOclDidRegistry.RequestAlreadyUsed.selector, req.requestId));
        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());
        uint256 gasUsed = vm.stopSnapshotGas("MoleculeOclDidRegistry_ReusedRequestIdRevert");
        gasUsed;
    }

    // ============================================================================
    // TEMPORAL & ROTATION EDGE CASES
    // ============================================================================

    /// @notice Verifies that getActiveDid returns the linked DID even after the original deadline has passed.
    /// @dev Confirms the design: deadline only gates linking, not reads. Once linked, a DID is active indefinitely.
    function test_GetActiveDid_RemainsActive_AfterDeadlinePasses() public {
        bytes32 oclId = _validOclId(300);
        string memory did = "did:odf:ed25519:temporal-active-after-deadline";
        uint256 deadline = 1 hours;

        IMoleculeOclDidRegistry.LinkDidRequest memory req =
            _buildAccountRequest(oclId, did, keccak256("temporal-active-req-1"), deadline);

        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        // Warp forward 1 year — far past the original deadline.
        vm.warp(block.timestamp + 365 days);

        string memory activeDid = registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT);
        assertEq(keccak256(bytes(activeDid)), keccak256(bytes(did)), "DID should remain active after deadline passes");
    }

    /// @notice Verifies that linkDid succeeds at the exact deadline boundary (deadline == block.timestamp).
    /// @dev The check is `req.deadline < block.timestamp`, so equal should NOT revert.
    function test_LinkDid_SucceedsAtExactDeadline() public {
        bytes32 oclId = _validOclId(301);
        string memory did = "did:odf:ed25519:exact-deadline-boundary";

        // Set deadline to exactly block.timestamp.
        IMoleculeOclDidRegistry.LinkDidRequest memory req = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: did,
            requestId: keccak256("exact-deadline-req-1"),
            deadline: block.timestamp
        });

        // Should succeed because deadline == block.timestamp is NOT less than block.timestamp.
        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());

        string memory activeDid = registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT);
        assertEq(keccak256(bytes(activeDid)), keccak256(bytes(did)), "DID should be linked at exact deadline");
    }

    /// @notice Verifies that linkDid reverts when deadline is one second in the past.
    function test_RevertWhen_LinkDid_OneSecondPastDeadline() public {
        bytes32 oclId = _validOclId(302);
        string memory did = "did:odf:ed25519:past-deadline";

        // Set deadline to block.timestamp - 1 (expired).
        IMoleculeOclDidRegistry.LinkDidRequest memory req = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: did,
            requestId: keccak256("past-deadline-req-1"),
            deadline: block.timestamp - 1
        });

        vm.expectRevert(
            abi.encodeWithSelector(MoleculeOclDidRegistry.RequestExpired.selector, block.timestamp - 1, block.timestamp)
        );
        vm.prank(relayer);
        registry.linkDid(req, _emptyProof(), _emptyAttestations());
    }

    /// @notice Verifies that re-linking a previously active DID advances the lineage counter.
    /// @dev Links DID-A (v1) -> DID-B (v2) -> DID-A again (v3). The version assigned on
    ///      reactivation must not collide with any prior record in the same tuple.
    function test_LinkDid_ReactivatePreviousDid_IncrementsVersion() public {
        bytes32 oclId = _validOclId(303);
        string memory didA = "did:odf:ed25519:rotation-a";
        string memory didB = "did:odf:ed25519:rotation-b";

        // Link DID-A (v1)
        IMoleculeOclDidRegistry.LinkDidRequest memory req1 =
            _buildAccountRequest(oclId, didA, keccak256("rotation-req-1"), 1 days);
        vm.prank(relayer);
        registry.linkDid(req1, _emptyProof(), _emptyAttestations());

        bytes32 didAHash = keccak256(bytes(didA));
        (,, uint64 version1,,,,) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, didAHash);
        assertEq(version1, 1, "DID-A should be version 1");

        // Link DID-B (v2) — deactivates DID-A
        IMoleculeOclDidRegistry.LinkDidRequest memory req2 =
            _buildAccountRequest(oclId, didB, keccak256("rotation-req-2"), 1 days);
        vm.prank(relayer);
        registry.linkDid(req2, _emptyProof(), _emptyAttestations());

        bytes32 didBHash = keccak256(bytes(didB));
        (,, uint64 version2,,,,) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, didBHash);
        assertEq(version2, 2, "DID-B should be version 2");

        // Re-link DID-A (v3) — lineage counter advances; A's record version is overwritten.
        IMoleculeOclDidRegistry.LinkDidRequest memory req3 =
            _buildAccountRequest(oclId, didA, keccak256("rotation-req-3"), 1 days);
        vm.prank(relayer);
        registry.linkDid(req3, _emptyProof(), _emptyAttestations());

        (,, uint64 version3,,,,) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, didAHash);
        assertEq(version3, 3, "Re-linked DID-A should be version 3 (lineage counter advanced)");

        // DID-B should be deactivated and its prior version must remain untouched.
        (, bool bActive, uint64 bVersion,,,,) =
            registry.didRecord(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, didBHash);
        assertFalse(bActive, "DID-B should be deactivated after DID-A re-link");
        assertEq(bVersion, 2, "DID-B version must not collide with re-linked DID-A");

        // getActiveDid should return DID-A.
        string memory activeDid = registry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT);
        assertEq(keccak256(bytes(activeDid)), keccak256(bytes(didA)), "Active DID should be DID-A");
    }

    /// @notice Asserts that across a long rotation sequence every record carries a unique version
    ///         and the lineage counter is strictly monotonic.
    function test_LinkDid_VersionsAreUniqueAcrossRotations() public {
        bytes32 oclId = _validOclId(404);
        string[5] memory dids = [
            "did:odf:ed25519:lineage-a",
            "did:odf:ed25519:lineage-b",
            "did:odf:ed25519:lineage-a", // re-link
            "did:odf:ed25519:lineage-c",
            "did:odf:ed25519:lineage-b" // re-link
        ];

        uint64[5] memory observed;
        for (uint256 i = 0; i < dids.length; i++) {
            IMoleculeOclDidRegistry.LinkDidRequest memory req =
                _buildAccountRequest(oclId, dids[i], keccak256(abi.encode("lineage-req", i)), 1 days);
            vm.prank(relayer);
            registry.linkDid(req, _emptyProof(), _emptyAttestations());
            (,, uint64 v,,,,) = registry.didRecord(
                oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, keccak256(bytes(dids[i]))
            );
            observed[i] = v;
        }

        assertEq(observed[0], 1, "step 1");
        assertEq(observed[1], 2, "step 2");
        assertEq(observed[2], 3, "step 3 (A re-linked)");
        assertEq(observed[3], 4, "step 4");
        assertEq(observed[4], 5, "step 5 (B re-linked)");

        assertEq(
            registry.didVersionCounter(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT),
            5,
            "lineage counter should reflect total transitions"
        );
    }
}
