// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {OnChainLabTestSetup} from "test/base/OnChainLabTestSetup.sol";
import {Vm} from "forge-std-1.12.0/src/Vm.sol";
import {OnChainLab} from "src/OnChainLab.sol";
import {OnChainLabFactory} from "src/factory/OnChainLabFactory.sol";
import {IOnChainLabFactory} from "src/interfaces/IOnChainLabFactory.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";
import {LabNFT} from "src/NFT/LabNFT.sol";
import {ILabNFT} from "src/interfaces/ILabNFT.sol";
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";
import {IOclDerivationConfig} from "src/interfaces/IOclDerivationConfig.sol";

/// @notice Thin wrapper exposing internal OclIdLib functions for revert testing.
contract OclIdLibHarness {
    function deriveEvmOclId(address tba, uint256 tokenId) external pure returns (bytes32) {
        return OclIdLib.deriveEvmOclId(tba, tokenId);
    }
}

/// @notice Lightweight mock used to simulate structurally invalid derivation config wiring.
contract MockDerivationConfig is IOclDerivationConfig {
    address internal _registry;
    address internal _router;
    address internal _labNft;
    uint256 internal _canonicalChainId;
    address public factory;
    address internal _account;

    constructor(
        address registry_,
        address router_,
        address labNft_,
        uint256 canonicalChainId_,
        address factory_,
        address account_
    ) {
        _registry = registry_;
        _router = router_;
        _labNft = labNft_;
        _canonicalChainId = canonicalChainId_;
        factory = factory_;
        _account = account_;
    }

    function REGISTRY() external view returns (address) {
        return _registry;
    }

    function ROUTER() external view returns (address) {
        return _router;
    }

    function LAB_NFT() external view returns (address) {
        return _labNft;
    }

    function CANONICAL_CHAIN_ID() external view returns (uint256) {
        return _canonicalChainId;
    }

    function accountOf(uint256) external view returns (address account) {
        return _account;
    }

    function setFactory(address newFactory) external {
        factory = newFactory;
    }
}

contract OclIdentityTest is OnChainLabTestSetup {
    /// @notice Mirror of the factory event to assert canonical identity emissions.
    /// @dev Declared locally so `expectEmit` can match fields without importing the factory type.
    event OclIdentityCreated(
        address indexed account, bytes32 indexed oclId, uint256 indexed tokenId, bytes32 salt, uint256 canonicalChainId
    );

    /// @notice Verifies EVM OCL derivation matches the spec's reproducible vector.
    /// @dev Guards against accidental preimage/encoding drift in the derivation library.
    function test_DeriveOclIdFromTba_MatchesSpecVector() public pure {
        // Use the address fixture defined in the spec for cross-language reproducibility.
        bytes32 actual = OclIdLib.deriveEvmOclId(0x1111111111111111111111111111111111111111, 42);
        bytes32 expected = 0x01010000000000000000002A1111111111111111111111111111111111111111;
        assertEq(actual, expected, "spec vector mismatch");
    }

    /// @notice A freshly derived EVM oclId must pass structural validation.
    function test_DeriveEvmOclId_IsStructurallyValid() public pure {
        bytes32 id = OclIdLib.deriveEvmOclId(0x1111111111111111111111111111111111111111, 1);
        assertTrue(OclIdLib.isStructurallyValid(id), "derived id must be structurally valid");
    }

    /// @notice Zero value must not be considered structurally valid.
    function test_IsStructurallyValid_RejectsZeroValue() public pure {
        assertFalse(OclIdLib.isStructurallyValid(bytes32(0)), "zero must be invalid");
    }

    /// @notice A bytes32 with zero version byte must be rejected.
    function test_IsStructurallyValid_RejectsZeroVersion() public pure {
        // namespace=0x01, version=0x00, valid address in low 20 bytes
        bytes32 bad = bytes32(uint256(0x01) << 240 | uint256(uint160(0x1111111111111111111111111111111111111111)));
        assertFalse(OclIdLib.isStructurallyValid(bad), "zero version must be invalid");
    }

    /// @notice A bytes32 with zero namespace byte must be rejected.
    function test_IsStructurallyValid_RejectsZeroNamespace() public pure {
        // version=0x01, namespace=0x00, valid address in low 20 bytes
        bytes32 bad = bytes32(uint256(0x01) << 248 | uint256(uint160(0x1111111111111111111111111111111111111111)));
        assertFalse(OclIdLib.isStructurallyValid(bad), "zero namespace must be invalid");
    }

    /// @notice Non-zero tokenId field (bytes 2-11) must be structurally valid.
    function test_IsStructurallyValid_AcceptsNonZeroTokenIdField() public pure {
        bytes32 withTokenId = bytes32(
            uint256(0x01) << 248 | uint256(0x01) << 240 | uint256(0xFF) << 232
                | uint256(uint160(0x1111111111111111111111111111111111111111))
        );
        assertTrue(OclIdLib.isStructurallyValid(withTokenId), "non-zero token field must be valid");
    }

    /// @notice extractAddress must recover the original TBA used during derivation.
    function test_ExtractAddress_RecoversOriginalTba() public pure {
        address tba = 0x1111111111111111111111111111111111111111;
        bytes32 id = OclIdLib.deriveEvmOclId(tba, 7);
        assertEq(OclIdLib.extractAddress(id), tba, "extracted address must match original");
    }

    /// @notice extractTokenId must recover the original tokenId used during derivation.
    function test_ExtractTokenId_RecoversOriginalTokenId() public pure {
        uint256 tokenId = 987654321;
        bytes32 id = OclIdLib.deriveEvmOclId(0x1111111111111111111111111111111111111111, tokenId);
        assertEq(uint256(OclIdLib.extractTokenId(id)), tokenId, "extracted tokenId must match original");
    }

    /// @notice version accessor must return 1 for a derived EVM oclId.
    function test_Version_ReturnsOne() public pure {
        bytes32 id = OclIdLib.deriveEvmOclId(0x1111111111111111111111111111111111111111, 1);
        assertEq(OclIdLib.version(id), 1, "version must be 1");
    }

    /// @notice namespace accessor must return the EVM namespace byte (0x01).
    function test_Namespace_ReturnsEvmByte() public pure {
        bytes32 id = OclIdLib.deriveEvmOclId(0x1111111111111111111111111111111111111111, 1);
        assertEq(OclIdLib.namespace(id), 0x01, "namespace must be 0x01 (EVM)");
    }

    /// @notice Ensures mint+create initializes and persists identity in the account.
    /// @dev Also checks the factory lookup helpers return the same canonical account/oclId.
    function test_MintAndCreateAccount_SetsOnchainOclId() public {
        // Execute the one-transaction canonical flow.
        vm.prank(user1);
        (address account, uint256 tokenId) = onChainLabFactory.mintAndCreateAccount(user1);

        // oclId must be derived from the canonical account primitive (account address).
        bytes32 expectedOclId = OclIdLib.deriveEvmOclId(account, tokenId);
        assertEq(OnChainLab(payable(account)).oclId(), expectedOclId, "account oclId mismatch");
        assertEq(onChainLabFactory.accountOfToken(tokenId), account, "factory account lookup mismatch");
        assertEq(onChainLabFactory.oclIdOfToken(tokenId), expectedOclId, "factory oclId lookup mismatch");
    }

    /// @notice Validates one canonical account per token under deterministic derivation.
    /// @dev The NFT's compute-only `accountOf` must match factory and derivation config outputs.
    function test_LabNft_AccountOf_ComputedFromConfig() public {
        // Mint first, then create via canonical token-based path.
        vm.prank(user1);
        uint256 tokenId = labNft.mint(user1);

        address expectedAccount = onChainLabFactory.accountOfToken(tokenId);
        assertEq(labNft.accountOf(tokenId), expectedAccount, "lab nft account derivation mismatch");
        assertEq(oclDerivationConfig.accountOf(tokenId), expectedAccount, "config account derivation mismatch");
    }

    /// @notice Validates NFT compute-only oclId output matches spec derivation over canonical account.
    function test_LabNft_OclIdOf_ComputedFromDerivedAccount() public {
        vm.prank(user1);
        uint256 tokenId = labNft.mint(user1);

        address account = onChainLabFactory.accountOfToken(tokenId);
        bytes32 expectedOclId = OclIdLib.deriveEvmOclId(account, tokenId);
        assertEq(labNft.oclIdOf(tokenId), expectedOclId, "lab nft oclId derivation mismatch");
    }

    /// @notice Asserts canonical identity is emitted by LabNFT (single source for indexers).
    /// @dev The event should be emitted on mint+create and the emitter must be the LabNFT contract.
    function test_MintAndCreateAccount_EmitsIdentityEvent_FromLabNftOnly() public {
        vm.recordLogs();
        vm.prank(user1);
        onChainLabFactory.mintAndCreateAccount(user1);

        bytes32 eventSig = keccak256("OclIdentityCreated(address,bytes32,uint256,bytes32,uint256)");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool foundFromLabNft = false;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length == 0 || logs[i].topics[0] != eventSig) continue;
            if (logs[i].emitter == address(labNft)) {
                foundFromLabNft = true;
                break;
            }
        }
        assertTrue(foundFromLabNft, "expected identity event emitted by LabNFT");
    }

    /// @notice Validates full canonical identity event payload emitted by LabNFT.
    /// @dev Asserts account, oclId, tokenId, salt, and canonical chain id are all exact.
    function test_MintAndCreateAccount_EmitsIdentityEvent_WithCanonicalPayload() public {
        vm.recordLogs();
        vm.prank(user1);
        (address account, uint256 tokenId) = onChainLabFactory.mintAndCreateAccount(user1);

        bytes32 expectedSig = keccak256("OclIdentityCreated(address,bytes32,uint256,bytes32,uint256)");
        bytes32 expectedOclId = OclIdLib.deriveEvmOclId(account, tokenId);
        bytes32 expectedSalt = OclIdLib.deriveCanonicalSalt(address(labNft), tokenId);
        uint256 expectedCanonicalChainId = oclDerivationConfig.CANONICAL_CHAIN_ID();

        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool found = false;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(labNft) || logs[i].topics.length != 4 || logs[i].topics[0] != expectedSig) {
                continue;
            }

            address loggedAccount = address(uint160(uint256(logs[i].topics[1])));
            bytes32 loggedOclId = logs[i].topics[2];
            uint256 loggedTokenId = uint256(logs[i].topics[3]);
            (bytes32 loggedSalt, uint256 loggedCanonicalChainId) = abi.decode(logs[i].data, (bytes32, uint256));

            assertEq(loggedAccount, account, "identity event account mismatch");
            assertEq(loggedOclId, expectedOclId, "identity event oclId mismatch");
            assertEq(loggedTokenId, tokenId, "identity event tokenId mismatch");
            assertEq(loggedSalt, expectedSalt, "identity event salt mismatch");
            assertEq(loggedCanonicalChainId, expectedCanonicalChainId, "identity event canonical chain id mismatch");
            found = true;
            break;
        }

        assertTrue(found, "expected canonical identity event from LabNFT");
    }

    /// @notice Repeated createAccount calls should not duplicate identity events.
    function test_CreateAccount_Idempotent_NoDuplicateIdentityEvent() public {
        vm.prank(user1);
        uint256 tokenId = labNft.mint(user1);

        vm.recordLogs();
        vm.prank(user1);
        onChainLabFactory.createAccount(tokenId);
        vm.prank(user1);
        onChainLabFactory.createAccount(tokenId);

        bytes32 eventSig = keccak256("OclIdentityCreated(address,bytes32,uint256,bytes32,uint256)");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 eventCount = 0;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length == 0 || logs[i].topics[0] != eventSig) continue;
            if (logs[i].emitter == address(labNft)) {
                eventCount++;
            }
        }
        assertEq(eventCount, 1, "identity event must be emitted once");
    }

    /// @notice Ensures only the currently authorized factory can notify identity creation.
    function test_RevertWhen_UnauthorizedFactoryCallsIdentityNotification() public {
        vm.prank(user1);
        uint256 tokenId = labNft.mint(user1);

        vm.expectRevert(ILabNFT.InvalidFactory.selector);
        vm.prank(user1);
        labNft.notifyIdentityCreated(tokenId);
    }

    /// @notice LabNFT derivation config is set-once to prevent identity-surface drift.
    function test_RevertWhen_SetDerivationConfigTwice() public {
        vm.expectRevert(ILabNFT.DerivationConfigAlreadySet.selector);
        vm.prank(deployer);
        labNft.setDerivationConfig(address(oclDerivationConfig));
    }

    /// @notice Factory createAccount is owner-gated for the bound LabNFT token.
    function test_RevertWhen_NonOwnerCallsCreateAccount() public {
        vm.prank(user1);
        uint256 tokenId = labNft.mint(user1);
        address user2 = makeAddr("user2");

        vm.expectRevert(
            abi.encodeWithSelector(IOnChainLabFactory.UnauthorizedCreateAccountCaller.selector, user1, user2)
        );
        vm.prank(user2);
        onChainLabFactory.createAccount(tokenId);
    }

    /// @notice Factory createAccount must revert for non-existent token ids.
    function test_RevertWhen_CreateAccountBeforeMint() public {
        vm.expectRevert();
        vm.prank(user1);
        onChainLabFactory.createAccount(0);
    }

    /// @notice Rotating authorized factory must not alter deterministic account/oclId derivation.
    function test_FactoryRotation_UpdatesCanonicalCreatorWithoutIdentityDrift() public {
        vm.prank(user1);
        uint256 tokenId = labNft.mint(user1);

        address accountBefore = labNft.accountOf(tokenId);
        bytes32 oclIdBefore = labNft.oclIdOf(tokenId);

        // Rotate the currently authorized factory away from the deployed factory.
        vm.prank(deployer);
        oclDerivationConfig.setFactory(deployer);

        // Deterministic identity views must remain unchanged.
        assertEq(labNft.accountOf(tokenId), accountBefore, "account drift after factory rotation");
        assertEq(labNft.oclIdOf(tokenId), oclIdBefore, "oclId drift after factory rotation");

        // Old factory can no longer notify identity creation.
        vm.expectRevert(ILabNFT.InvalidFactory.selector);
        vm.prank(address(onChainLabFactory));
        labNft.notifyIdentityCreated(tokenId);

        // Newly authorized factory actor can notify once.
        vm.prank(deployer);
        labNft.notifyIdentityCreated(tokenId);
    }

    /// @notice Factory must fail fast if LabNFT derivation config is not wired.
    function test_RevertWhen_CreateAccountWithMissingDerivationConfig() public {
        // Deploy an isolated LabNFT + factory pair but intentionally do not wire derivationConfig.
        vm.startPrank(deployer);
        LabNFT unconfiguredLabNftImpl = new LabNFT();
        LabNFT unconfiguredLabNft = LabNFT(
            address(new ERC1967Proxy(address(unconfiguredLabNftImpl), abi.encodeCall(LabNFT.initialize, (deployer))))
        );
        unconfiguredLabNft.setMintFee(0);
        OnChainLabFactory unconfiguredFactory = new OnChainLabFactory(
            address(erc6551Registry),
            address(erc7484registry),
            address(unconfiguredLabNft),
            moleculeRegistryAttestor,
            address(entryPoint),
            address(rootValidator),
            deployer,
            deployer
        );
        vm.stopPrank();

        // Mint a token so createAccount reaches the explicit DerivationConfigNotSet check.
        vm.prank(user1);
        uint256 tokenId = unconfiguredLabNft.mint(user1);

        vm.expectRevert(IOnChainLabFactory.DerivationConfigNotSet.selector);
        vm.prank(user1);
        unconfiguredFactory.createAccount(tokenId);
    }

    /// @notice Mint+create should also fail fast when derivation config is not wired.
    function test_RevertWhen_MintAndCreateAccountWithMissingDerivationConfig() public {
        // Deploy an isolated LabNFT + factory pair but intentionally do not wire derivationConfig.
        vm.startPrank(deployer);
        LabNFT unconfiguredLabNftImpl = new LabNFT();
        LabNFT unconfiguredLabNft = LabNFT(
            address(new ERC1967Proxy(address(unconfiguredLabNftImpl), abi.encodeCall(LabNFT.initialize, (deployer))))
        );
        OnChainLabFactory unconfiguredFactory = new OnChainLabFactory(
            address(erc6551Registry),
            address(erc7484registry),
            address(unconfiguredLabNft),
            moleculeRegistryAttestor,
            address(entryPoint),
            address(rootValidator),
            deployer,
            deployer
        );
        vm.stopPrank();

        vm.expectRevert(IOnChainLabFactory.DerivationConfigNotSet.selector);
        vm.prank(user1);
        unconfiguredFactory.mintAndCreateAccount(user1);
    }

    /// @notice Factory rejects derivation configs whose router does not match this factory's router.
    function test_RevertWhen_DerivationConfigRouterMismatch() public {
        vm.startPrank(deployer);
        LabNFT isolatedLabNftImpl = new LabNFT();
        LabNFT isolatedLabNft = LabNFT(
            address(new ERC1967Proxy(address(isolatedLabNftImpl), abi.encodeCall(LabNFT.initialize, (deployer))))
        );
        OnChainLabFactory isolatedFactory = new OnChainLabFactory(
            address(erc6551Registry),
            address(erc7484registry),
            address(isolatedLabNft),
            moleculeRegistryAttestor,
            address(entryPoint),
            address(rootValidator),
            deployer,
            deployer
        );
        MockDerivationConfig badConfig = new MockDerivationConfig(
            address(0xBEEF), // intentionally wrong registry
            address(0xCAFE), // intentionally wrong router
            address(isolatedLabNft),
            1,
            address(isolatedFactory),
            address(0)
        );
        isolatedLabNft.setDerivationConfig(address(badConfig));

        vm.expectRevert(
            abi.encodeWithSelector(
                IOnChainLabFactory.DerivationConfigRouterMismatch.selector, isolatedFactory.ROUTER(), address(0xCAFE)
            )
        );
        isolatedFactory.setDerivationConfig(address(badConfig));
        vm.stopPrank();
    }

    /// @notice Fuzz-checks that canonical salt derivation is deterministic for identical inputs.
    function testFuzz_CanonicalSaltDeterministic(uint256 tokenId) public view {
        bytes32 saltA = OclIdLib.deriveCanonicalSalt(address(labNft), tokenId);
        bytes32 saltB = OclIdLib.deriveCanonicalSalt(address(labNft), tokenId);
        assertEq(saltA, saltB, "canonical salt must be deterministic");
    }

    /// @notice Fuzz-checks that OCL ID derivation is deterministic for (address, tokenId).
    /// @dev Excludes zero address to keep fixtures realistic for deployed account primitives.
    function testFuzz_OclIdDeterministicForAddressAndTokenId(address tba, uint80 tokenId) public pure {
        vm.assume(tba != address(0));
        bytes32 oclIdA = OclIdLib.deriveEvmOclId(tba, tokenId);
        bytes32 oclIdB = OclIdLib.deriveEvmOclId(tba, tokenId);
        assertEq(oclIdA, oclIdB, "oclId must be deterministic for address and tokenId");
    }

    /// @notice Fuzz-checks that LabNFT account view matches config-derived account for any tokenId.
    function testFuzz_AccountOf_EqualsRegistryDerivation(uint256 tokenId) public view {
        assertEq(labNft.accountOf(tokenId), oclDerivationConfig.accountOf(tokenId), "accountOf derivation mismatch");
    }

    /// @notice Fuzz-checks that LabNFT oclId view matches spec derivation over accountOf(tokenId).
    function testFuzz_OclIdOf_EqualsPackedDerivedAddress(uint256 tokenId) public view {
        vm.assume(tokenId <= type(uint80).max);
        address account = oclDerivationConfig.accountOf(tokenId);
        assertEq(labNft.oclIdOf(tokenId), OclIdLib.deriveEvmOclId(account, tokenId), "oclIdOf derivation mismatch");
    }

    /// @notice Fuzz-checks that any derived EVM oclId is always structurally valid.
    function testFuzz_DeriveEvmOclId_AlwaysStructurallyValid(address tba, uint80 tokenId) public pure {
        vm.assume(tba != address(0));
        assertTrue(
            OclIdLib.isStructurallyValid(OclIdLib.deriveEvmOclId(tba, tokenId)), "derived id must always be valid"
        );
    }

    /// @notice Fuzz-checks that extractAddress round-trips through deriveEvmOclId.
    function testFuzz_ExtractAddress_RoundTrips(address tba, uint80 tokenId) public pure {
        vm.assume(tba != address(0));
        assertEq(OclIdLib.extractAddress(OclIdLib.deriveEvmOclId(tba, tokenId)), tba, "extract must round-trip");
    }

    /// @notice Fuzz-checks that tokenId bytes round-trip from derived EVM oclIds.
    function testFuzz_DeriveEvmOclId_TokenIdFieldRoundTrip(address tba, uint80 tokenId) public pure {
        vm.assume(tba != address(0));
        bytes32 id = OclIdLib.deriveEvmOclId(tba, tokenId);
        assertEq(uint256(OclIdLib.extractTokenId(id)), tokenId, "tokenId must round-trip");
    }

    // ============================================================================
    // ZERO ADDRESS GUARD
    // ============================================================================

    /// @notice deriveEvmOclId must revert for address(0).
    function test_RevertWhen_DeriveEvmOclId_ZeroAddress() public {
        OclIdLibHarness harness = new OclIdLibHarness();
        vm.expectRevert(OclIdLib.ZeroAddressOclId.selector);
        harness.deriveEvmOclId(address(0), 0);
    }

    /// @notice deriveEvmOclId must revert when tokenId exceeds uint80.
    function test_RevertWhen_DeriveEvmOclId_TokenIdTooLarge() public {
        OclIdLibHarness harness = new OclIdLibHarness();
        uint256 tokenId = uint256(type(uint80).max) + 1;
        vm.expectRevert(abi.encodeWithSelector(OclIdLib.TokenIdTooLarge.selector, tokenId));
        harness.deriveEvmOclId(address(1), tokenId);
    }

    // ============================================================================
    // SVM NAMESPACE STRUCTURAL VALIDATION
    // ============================================================================

    /// @notice A manually packed SVM-namespace oclId must pass structural validation.
    function test_IsStructurallyValid_AcceptsSvmNamespace() public pure {
        bytes32 svmId = bytes32(
            uint256(0x01) << 248 | uint256(0x02) << 240 | uint256(uint160(0x1111111111111111111111111111111111111111))
        );
        assertTrue(OclIdLib.isStructurallyValid(svmId), "SVM namespace must be valid");
    }

    /// @notice Unknown-but-nonzero version/namespace passes lenient validation.
    function test_IsStructurallyValid_AcceptsUnknownNonZeroVersionAndNamespace() public pure {
        bytes32 futureId = bytes32(
            uint256(0xFF) << 248 | uint256(0x03) << 240 | uint256(uint160(0x1111111111111111111111111111111111111111))
        );
        assertTrue(OclIdLib.isStructurallyValid(futureId), "future version/namespace must be valid");
    }
}
