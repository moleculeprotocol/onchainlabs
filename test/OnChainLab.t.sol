// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

// NOTE: This test suite verifies the wrapped proxy pattern used by OnChainLab.
// ERC6551 mandates that a minimal proxy clone is deployed by the registry contract, and the address of the implementation contract is hardcoded into the bytecode of this minimal proxy as the `implementation` constant.
// Therefore, this `implementation` constant cannot be modified, and so 6551 accounts are not upgradable by default.
// Hence, to make the OnChainLab upgradable (which inherits from 6551), we must 'wrap' the typical proxy pattern in the proxy of the 6551 account. In otherwords, the `implementation` constant will point to a proxy contract which then points to the actual implementation contract.
// This looks like this: `minimal proxy -> proxy -> implementation`.
// This test suite will verify that this wrapped proxy pattern works as expected.

import {OnChainLabTestBase} from "test/base/OnChainLabTestBase.sol";
import {OnChainLab} from "src/OnChainLab.sol";
import {IOnChainLab} from "src/interfaces/IOnChainLab.sol";
import {IERC6551Account} from "src/interfaces/IERC6551Account.sol";
import {IERC6551Executable} from "src/interfaces/IERC6551Executable.sol";
import {IERC7579Account} from "src/interfaces/IERC7579Account.sol";
import {IAccount as ERC4337Account} from "src/interfaces/IERC4337Account.sol";
import {IERC165} from "@openzeppelin-contracts-5.6.0/interfaces/IERC165.sol";
import {IERC1271} from "@openzeppelin-contracts-5.6.0/interfaces/IERC1271.sol";
import {MessageHashUtils} from "@openzeppelin-contracts-5.6.0/utils/cryptography/MessageHashUtils.sol";
import {MockUpgradedOnChainLab} from "./mock/MockUpgradedOnChainLab.sol";
import {MockCallContract} from "./mock/MockCallContract.sol";
import {MockRevertingExecutor} from "./mock/MockRevertingExecutor.sol";
import {MockERC1155} from "./mock/MockERC1155.sol";
import {UpgradeableBeacon} from "@openzeppelin-contracts-5.6.0/proxy/beacon/UpgradeableBeacon.sol";
import {IEntryPoint} from "src/interfaces/IEntryPoint.sol";
import {PackedUserOperation} from "src/interfaces/PackedUserOperation.sol";
import {ExecMode, CallType} from "src/types/Types.sol";
import {ExecLib} from "src/utils/ExecLib.sol";
import {
    CANONICAL_CHAIN_ID,
    ERC1271_MAGICVALUE,
    ERC1271_INVALID,
    MODULE_TYPE_EXECUTOR,
    MODULE_TYPE_FALLBACK,
    MODULE_TYPE_VALIDATOR
} from "src/types/Constants.sol";
import {InstallExecutorData} from "src/types/Structs.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";

contract OnChainLabTest is OnChainLabTestBase {
    function setUp() public override {
        // Call parent setUp to initialize common infrastructure
        super.setUp();
    }

    /// @notice Test that the wrapped proxy pattern works correctly
    /// @dev Verifies that accounts created via factory have correct ownership
    function test_WrappedProxyPattern() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        accountProxy = _createAccount(salt, 0);

        address onChainLabOwner = OnChainLab(payable(accountProxy)).owner();
        assertEq(onChainLabOwner, user1, "OnChainLab owner should be user1");
    }

    /// @notice Ensures the factory can mint an NFT and create an account in one transaction.
    /// @dev Validates the one-tx flow: mint to target -> create account.
    function test_MintAndCreateAccount() public {
        bytes32 salt = bytes32(0);

        vm.startPrank(user1);
        // Mint and create the account in a single factory call.
        (address account, uint256 tokenId) = _mintAndCreateAccount(user1, salt);
        vm.stopPrank();

        // Verify the NFT was minted to the target address.
        assertEq(labNft.ownerOf(tokenId), user1, "NFT owner should be user1 after mint+create");
        // Verify the account ownership tracks the NFT owner.
        assertEq(OnChainLab(payable(account)).owner(), user1, "Account owner should be user1");
        // Verify the account was initialized as part of creation.
        assertTrue(rootValidator.isInitialized(account), "Account should be initialized");
    }

    // ============================================================================
    // BEACON UPGRADE TESTS
    // ============================================================================

    function test_BeaconUpgradeAffectsAllAccounts() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        labNft.mint(user1);
        labNft.mint(user1);
        vm.stopPrank();

        address account1 = _createAccount(bytes32(0), 0);
        address account2 = _createAccount(bytes32(0), 1);
        address account3 = _createAccount(bytes32(0), 2);

        assertEq(OnChainLab(payable(account1)).owner(), user1);
        assertEq(OnChainLab(payable(account2)).owner(), user1);
        assertEq(OnChainLab(payable(account3)).owner(), user1);

        vm.startPrank(deployer);
        IEntryPoint entryPointInterface = IEntryPoint(address(entryPoint));
        MockUpgradedOnChainLab upgradedImplementation =
            new MockUpgradedOnChainLab(entryPointInterface, address(rootValidator));
        UpgradeableBeacon(address(onChainLabBeacon)).upgradeTo(address(upgradedImplementation));
        vm.stopPrank();

        string memory version1 = MockUpgradedOnChainLab(payable(account1)).getVersion();
        string memory version2 = MockUpgradedOnChainLab(payable(account2)).getVersion();
        string memory version3 = MockUpgradedOnChainLab(payable(account3)).getVersion();

        assertEq(version1, "v2.0.0-upgraded", "Account1 should use upgraded implementation");
        assertEq(version2, "v2.0.0-upgraded", "Account2 should use upgraded implementation");
        assertEq(version3, "v2.0.0-upgraded", "Account3 should use upgraded implementation");
        assertEq(OnChainLab(payable(account1)).owner(), user1, "Ownership should be preserved after upgrade");
        assertEq(OnChainLab(payable(account1)).state(), 0, "State should be preserved after upgrade");

        vm.startPrank(user1);
        vm.deal(account1, 1 ether);
        uint256 initialUpgradeVersion = MockUpgradedOnChainLab(payable(account1)).upgradeVersion();
        assertEq(initialUpgradeVersion, 0, "Upgrade version should start at 0 (uninitialized)");

        bytes memory data = abi.encodeWithSelector(MockCallContract.flipSwitch.selector);
        OnChainLab(payable(account1)).execute(address(mockCallContract), 1 wei, data, 0);
        vm.stopPrank();

        uint256 upgradeVersion = MockUpgradedOnChainLab(payable(account1)).upgradeVersion();
        assertEq(upgradeVersion, 1, "Upgrade version should be incremented from 0 to 1 by upgraded execute()");
    }

    function test_OnlyBeaconOwnerCanUpgrade() public {
        vm.startPrank(deployer);
        IEntryPoint entryPointInterface = IEntryPoint(address(entryPoint));
        MockUpgradedOnChainLab upgradedImplementation =
            new MockUpgradedOnChainLab(entryPointInterface, address(rootValidator));
        vm.stopPrank();

        vm.startPrank(user1);
        vm.expectRevert();
        UpgradeableBeacon(address(onChainLabBeacon)).upgradeTo(address(upgradedImplementation));
        vm.stopPrank();

        address currentImplementation = UpgradeableBeacon(address(onChainLabBeacon)).implementation();
        assertEq(
            currentImplementation,
            address(onChainLabImplementation),
            "Beacon should still point to original implementation after failed upgrade attempt"
        );
    }

    function test_FactoryCreateAccountIsIdempotent() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        uint256 tokenId = 0;

        vm.startPrank(user1);
        address account1 = onChainLabFactory.createAccount(tokenId);
        vm.stopPrank();

        vm.startPrank(user1);
        address account2 = onChainLabFactory.createAccount(tokenId);
        vm.stopPrank();

        vm.startPrank(user1);
        address account3 = onChainLabFactory.createAccount(tokenId);
        vm.stopPrank();

        assertEq(account1, account2, "Second call should return same address as first");
        assertEq(account2, account3, "Third call should return same address as second");
        assertEq(account1, account3, "All calls should return the same address");
        assertEq(
            OnChainLab(payable(account1)).owner(),
            user1,
            "Account should still be functional after multiple createAccount calls"
        );
    }

    function test_BeaconOwnershipCanBeTransferred() public {
        address newOwner = makeAddr("NewOwner");
        address currentOwner = UpgradeableBeacon(address(onChainLabBeacon)).owner();
        assertEq(currentOwner, deployer, "Deployer should be the initial beacon owner");

        vm.startPrank(deployer);
        UpgradeableBeacon(address(onChainLabBeacon)).transferOwnership(newOwner);
        vm.stopPrank();

        address updatedOwner = UpgradeableBeacon(address(onChainLabBeacon)).owner();
        assertEq(updatedOwner, newOwner, "Beacon ownership should be transferred to new owner");

        vm.startPrank(newOwner);
        IEntryPoint entryPointInterface = IEntryPoint(address(entryPoint));
        MockUpgradedOnChainLab upgradedImplementation =
            new MockUpgradedOnChainLab(entryPointInterface, address(rootValidator));
        UpgradeableBeacon(address(onChainLabBeacon)).upgradeTo(address(upgradedImplementation));
        vm.stopPrank();

        address finalImpl = UpgradeableBeacon(address(onChainLabBeacon)).implementation();
        assertEq(finalImpl, address(upgradedImplementation), "New owner should be able to upgrade the beacon");

        vm.startPrank(deployer);
        MockUpgradedOnChainLab anotherUpgrade = new MockUpgradedOnChainLab(entryPointInterface, address(rootValidator));
        vm.expectRevert();
        UpgradeableBeacon(address(onChainLabBeacon)).upgradeTo(address(anotherUpgrade));
        vm.stopPrank();
    }

    // ============================================
    // Gas Snapshot Tests
    // ============================================

    function test_Gas_AccountCreation() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        uint256 tokenId = 0;

        vm.startSnapshotGas("AccountCreation");
        address account = _createAccount(salt, tokenId);
        uint256 gasUsed = vm.stopSnapshotGas("AccountCreation");

        assertTrue(account != address(0), "Account should be created");
        assertTrue(rootValidator.isInitialized(account), "Account should be initialized");
    }

    function test_Gas_AccountInitialization() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        uint256 tokenId = 0;

        address account = _createAccount(salt, tokenId);
        assertTrue(rootValidator.isInitialized(account), "Account should already be initialized");

        vm.startSnapshotGas("AccountInitialization");
        _initializeAccount(tokenId);
        uint256 gasUsed = vm.stopSnapshotGas("AccountInitialization");
    }

    function test_Gas_AccountCreationAndInitialization() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        uint256 tokenId = 0;

        vm.startSnapshotGas("AccountCreationAndInit");
        address account = _createAccount(salt, tokenId);
        uint256 gasUsed = vm.stopSnapshotGas("AccountCreationAndInit");

        assertTrue(account != address(0), "Account should be created");
        assertTrue(rootValidator.isInitialized(account), "Account should be initialized");
    }

    function test_Gas_ViewFunctionCalls() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        address account = _createAccount(salt, 0);
        OnChainLab accountContract = OnChainLab(payable(account));

        vm.startSnapshotGas("OwnerCall");
        address owner = accountContract.owner();
        uint256 ownerGas = vm.stopSnapshotGas("OwnerCall");
        assertEq(owner, user1, "Owner should be user1");

        vm.startSnapshotGas("StateCall");
        uint256 state = accountContract.state();
        uint256 stateGas = vm.stopSnapshotGas("StateCall");
        assertEq(state, 0, "Initial state should be 0");

        vm.startSnapshotGas("RootValidatorCall");
        accountContract.rootValidator();
        uint256 rootValidatorGas = vm.stopSnapshotGas("RootValidatorCall");
    }

    function test_Gas_DirectExecute() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        address account = _createAccount(salt, 0);
        OnChainLab accountContract = OnChainLab(payable(account));

        vm.deal(account, 1 ether);
        bytes memory callData = abi.encodeWithSelector(MockCallContract.flipSwitch.selector);

        vm.startSnapshotGas("DirectExecute");
        vm.prank(user1);
        accountContract.execute(address(mockCallContract), 1 wei, callData, 0);
        uint256 executeGas = vm.stopSnapshotGas("DirectExecute");

        assertTrue(mockCallContract.switchIsOn(), "Switch should be flipped");
        assertEq(accountContract.state(), 1, "State should be incremented");
    }

    function test_Gas_UserOperationExecution() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        address account = _createAccount(salt, 0);
        vm.deal(account, 1 ether);

        bytes memory callData = abi.encodeWithSelector(
            bytes4(keccak256("execute(address,uint256,bytes)")),
            address(mockCallContract),
            1 wei,
            abi.encodeWithSelector(MockCallContract.flipSwitch.selector)
        );

        bytes32 accountGasLimits = bytes32((uint256(150000) << 128) | uint256(100000));
        PackedUserOperation memory userOp = PackedUserOperation({
            sender: account,
            nonce: entryPoint.getNonce(payable(account), 0),
            initCode: bytes(""),
            callData: callData,
            accountGasLimits: accountGasLimits,
            preVerificationGas: 50000,
            gasFees: bytes32((uint256(1e9) << 128) | uint256(20e9)),
            paymasterAndData: bytes(""),
            signature: bytes("")
        });

        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash);
        userOp.signature = abi.encodePacked(r, s, v);

        vm.deal(bundler, 1 ether);
        vm.startPrank(bundler);
        entryPoint.depositTo{value: 1 ether}(payable(account));

        vm.startSnapshotGas("UserOpExecution");
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        entryPoint.handleOps(ops, payable(deployer));
        uint256 userOpGas = vm.stopSnapshotGas("UserOpExecution");
        vm.stopPrank();

        assertTrue(mockCallContract.switchIsOn(), "Switch should be flipped");
    }

    // ============================================================================
    // UNSUPPORTED CALLTYPE REVERT TESTS
    // ============================================================================

    /// @notice Executing via the EntryPoint-facing execute(ExecMode, bytes) with an unsupported CallType must revert.
    /// @dev Prevents a silent no-op: otherwise the UserOp would succeed (gas paid, nonce consumed) while doing nothing.
    ///      We prank as the EntryPoint to bypass the onlyEntryPoint modifier and test the ExecLib guard directly.
    function test_RevertWhen_ExecuteWithUnsupportedCallType() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        address account = _createAccount(salt, 0);
        vm.deal(account, 1 ether);

        // Build an ExecMode with an unsupported CallType (0x01 = CALLTYPE_BATCH).
        // Byte 0 encodes the CallType; all other bytes are zero (defaults).
        ExecMode unsupportedMode = ExecMode.wrap(bytes32(uint256(0x01) << 248));

        // Encode a valid single-call payload — the revert should happen before decoding it.
        bytes memory data = ExecLib.encodeSingle(
            address(mockCallContract), 1 wei, abi.encodeWithSelector(MockCallContract.flipSwitch.selector)
        );

        // Prank as the EntryPoint so onlyEntryPoint passes.
        vm.prank(address(entryPoint));
        vm.expectRevert(ExecLib.UnsupportedCallType.selector);
        OnChainLab(payable(account)).execute(unsupportedMode, data);
    }

    // ============================================================================
    // ERC-1271 SIGNATURE VALIDATION
    // ============================================================================

    /// @notice ERC-1271 isValidSignature accepts an ECDSA signature over the account-bound EIP-712 digest
    /// @dev The ECDSA-fallback path verifies a signature recovered from
    ///      `MessageHashUtils.toTypedDataHash(_domainSeparatorV4(), hash)`, scoping the
    ///      signature to this verifying contract on this chain.
    function test_IsValidSignature_AcceptsAccountBoundDigest() public {
        createOclAccount();

        bytes32 messageHash = keccak256("coverage test message");
        bytes32 digest = _accountBoundDigest(accountProxy, messageHash);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, digest);
        bytes memory signature = abi.encodePacked(r, s, v);

        bytes4 result = OnChainLab(payable(accountProxy)).isValidSignature(messageHash, signature);
        assertEq(result, IERC1271.isValidSignature.selector, "Account-bound digest must validate against this OCL");
    }

    /// @notice ERC-1271 isValidSignature with an invalid signature returns the canonical EIP-1271 invalid sentinel
    function test_IsValidSignature_InvalidSignatureReturnsErc1271Invalid() public {
        createOclAccount();

        bytes32 messageHash = keccak256("coverage test message");
        (, uint256 wrongKey) = makeAddrAndKey("wrongSigner");
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(wrongKey, messageHash);
        bytes memory signature = abi.encodePacked(r, s, v);

        bytes4 result = OnChainLab(payable(accountProxy)).isValidSignature(messageHash, signature);
        assertEq(result, ERC1271_INVALID, "Invalid signature should return ERC1271_INVALID (0xffffffff)");
    }

    /// @notice Post-fix mirror of the audit PoC `test_PoC_SameChainCrossAccountReplay`. One EOA
    ///         owning two OCLs must not have a single raw-hash ECDSA signature validate against
    ///         either: the fallback binds the verified digest to this account's EIP-712 domain.
    function test_PoC_SameChainCrossAccountReplay_Mitigated() public {
        vm.startPrank(user1);
        (address oclA,) = _mintAndCreateAccount(user1, bytes32(0));
        (address oclB,) = _mintAndCreateAccount(user1, bytes32(0));
        vm.stopPrank();

        assertTrue(oclA != oclB, "sibling OCLs must have distinct addresses");
        assertEq(OnChainLab(payable(oclA)).owner(), user1, "OCL_A.owner() = user1");
        assertEq(OnChainLab(payable(oclB)).owner(), user1, "OCL_B.owner() = user1");

        bytes32 messageHash = keccak256("authorize action on this OCL");
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, messageHash);
        bytes memory signature = abi.encodePacked(r, s, v);

        assertEq(
            OnChainLab(payable(oclA)).isValidSignature(messageHash, signature),
            ERC1271_INVALID,
            "raw-hash signature must not validate against OCL_A"
        );
        assertEq(
            OnChainLab(payable(oclB)).isValidSignature(messageHash, signature),
            ERC1271_INVALID,
            "raw-hash signature must not validate against OCL_B"
        );
    }

    /// @notice The account-bound digest for OCL_A validates against OCL_A on a two-OCL sibling layout.
    function test_IsValidSignature_AcceptsAccountBoundDigest_OnSibling() public {
        vm.startPrank(user1);
        (address oclA,) = _mintAndCreateAccount(user1, bytes32(0));
        (address oclB,) = _mintAndCreateAccount(user1, bytes32(0));
        vm.stopPrank();
        assertTrue(oclA != oclB, "sibling OCLs must have distinct addresses");

        bytes32 messageHash = keccak256("authorize action on this OCL");
        bytes32 digestForA = _accountBoundDigest(oclA, messageHash);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, digestForA);
        bytes memory signature = abi.encodePacked(r, s, v);

        assertEq(
            OnChainLab(payable(oclA)).isValidSignature(messageHash, signature),
            IERC1271.isValidSignature.selector,
            "account-bound digest must validate against the intended OCL"
        );
    }

    /// @notice A signature over OCL_A's account-bound digest must not validate against OCL_B.
    /// @dev    Direct post-fix assertion for the cross-account isolation property: signatures are
    ///         scoped to the verifyingContract baked into the EIP-712 domain.
    function test_RevertWhen_AccountBoundDigestForA_ReplayedAgainstB() public {
        vm.startPrank(user1);
        (address oclA,) = _mintAndCreateAccount(user1, bytes32(0));
        (address oclB,) = _mintAndCreateAccount(user1, bytes32(0));
        vm.stopPrank();
        assertTrue(oclA != oclB, "sibling OCLs must have distinct addresses");

        bytes32 messageHash = keccak256("authorize action on this OCL");
        bytes32 digestForA = _accountBoundDigest(oclA, messageHash);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, digestForA);
        bytes memory signature = abi.encodePacked(r, s, v);

        assertEq(
            OnChainLab(payable(oclB)).isValidSignature(messageHash, signature),
            ERC1271_INVALID,
            "OCL_A's account-bound signature must not validate against OCL_B"
        );
    }

    /// @notice Symmetry: account-bound digest for OCL_B validates against OCL_B.
    function test_IsValidSignature_AcceptsAccountBoundDigest_ForOclB() public {
        vm.startPrank(user1);
        (address oclA,) = _mintAndCreateAccount(user1, bytes32(0));
        (address oclB,) = _mintAndCreateAccount(user1, bytes32(0));
        vm.stopPrank();
        assertTrue(oclA != oclB, "sibling OCLs must have distinct addresses");

        bytes32 messageHash = keccak256("authorize action on this OCL");
        bytes32 digestForB = _accountBoundDigest(oclB, messageHash);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, digestForB);
        bytes memory signature = abi.encodePacked(r, s, v);

        assertEq(
            OnChainLab(payable(oclB)).isValidSignature(messageHash, signature),
            IERC1271.isValidSignature.selector,
            "OCL_B accepts a signature over its own account-bound digest"
        );
    }

    /// @notice Produces the digest that an off-chain signer must sign to validate against `oclAddr`.
    /// @dev    Reads the canonical separator from the OCL itself so the test is pinned to the
    ///         source-of-truth value rather than mirroring OZ EIP712 internals.
    function _accountBoundDigest(address oclAddr, bytes32 hash) internal view returns (bytes32) {
        return MessageHashUtils.toTypedDataHash(OnChainLab(payable(oclAddr)).DOMAIN_SEPARATOR(), hash);
    }

    // ============================================================================
    // ERC-6551 SIGNER VALIDATION
    // ============================================================================

    /// @notice isValidSigner returns selector for the NFT owner
    function test_IsValidSigner_OwnerReturnsSelector() public {
        createOclAccount();

        bytes4 result = OnChainLab(payable(accountProxy)).isValidSigner(user1, "");
        assertEq(result, IERC6551Account.isValidSigner.selector, "Owner should be valid signer");
    }

    /// @notice isValidSigner returns bytes4(0) for non-owner
    function test_IsValidSigner_NonOwnerReturnsZero() public {
        createOclAccount();
        address notOwner = makeAddr("notOwner");

        bytes4 result = OnChainLab(payable(accountProxy)).isValidSigner(notOwner, "");
        assertEq(result, bytes4(0), "Non-owner should not be valid signer");
    }

    // ============================================================================
    // EXECUTOR REVERT PROPAGATION
    // ============================================================================

    /// @notice Installing an executor whose onInstall reverts should cause the UserOp to fail
    function test_RevertWhen_ExecutorOnInstallReverts() public {
        createOclAccount();

        MockRevertingExecutor revertingExecutor = new MockRevertingExecutor();
        _attestModule(address(revertingExecutor), MODULE_TYPE_EXECUTOR);

        bytes memory initData = abi.encode(InstallExecutorData({executorData: abi.encodePacked("trigger revert")}));
        bytes memory installCallData = abi.encodeWithSelector(
            IERC7579Account.installModule.selector, MODULE_TYPE_EXECUTOR, address(revertingExecutor), initData
        );

        bytes32 accountGasLimits = bytes32((uint256(1500000) << 128) | uint256(1000000));
        bytes32 gasFees = bytes32((uint256(1e9) << 128) | uint256(20e9));
        uint256 nonce = entryPoint.getNonce(payable(accountProxy), 0);
        PackedUserOperation memory userOp =
            _createUserOp(accountProxy, nonce, installCallData, accountGasLimits, gasFees);
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash);
        userOp.signature = abi.encodePacked(r, s, v);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;

        vm.recordLogs();
        vm.startPrank(bundler);
        vm.deal(bundler, 1 ether);
        entryPoint.depositTo{value: 1 ether}(payable(accountProxy));
        entryPoint.handleOps(ops, payable(deployer));
        vm.stopPrank();

        _assertUserOpFailed(userOpHash);
    }

    // ============================================================================
    // ERC-165 INTERFACE SUPPORT
    // ============================================================================

    /// @notice Verifies all expected interface IDs are supported
    function test_SupportsInterface_AllExpected() public {
        createOclAccount();
        OnChainLab account = OnChainLab(payable(accountProxy));

        assertTrue(account.supportsInterface(type(IERC165).interfaceId), "Should support IERC165");
        assertTrue(account.supportsInterface(type(IERC6551Account).interfaceId), "Should support IERC6551Account");
        assertTrue(account.supportsInterface(type(IERC6551Executable).interfaceId), "Should support IERC6551Executable");
        assertTrue(account.supportsInterface(type(IERC7579Account).interfaceId), "Should support IERC7579Account");
        assertTrue(account.supportsInterface(type(ERC4337Account).interfaceId), "Should support ERC4337Account");
        assertTrue(account.supportsInterface(type(IERC1271).interfaceId), "Should support IERC1271");
    }

    /// @notice Verifies unsupported interface IDs return false
    function test_SupportsInterface_UnsupportedReturnsFalse() public {
        createOclAccount();

        assertFalse(
            OnChainLab(payable(accountProxy)).supportsInterface(bytes4(0xdeadbeef)),
            "Random interface should not be supported"
        );
    }

    // ============================================================================
    // ERC-1155 RECEIVER HOOKS
    // ============================================================================

    /// @notice onERC1155Received returns correct selector
    function test_OnERC1155Received_ReturnsSelector() public {
        createOclAccount();
        OnChainLab account = OnChainLab(payable(accountProxy));

        bytes4 result = account.onERC1155Received(address(this), user1, 1, 100, "");
        assertEq(result, account.onERC1155Received.selector, "Should return onERC1155Received selector");
    }

    /// @notice onERC1155BatchReceived returns correct selector
    function test_OnERC1155BatchReceived_ReturnsSelector() public {
        createOclAccount();
        OnChainLab account = OnChainLab(payable(accountProxy));

        uint256[] memory ids = new uint256[](2);
        ids[0] = 1;
        ids[1] = 2;
        uint256[] memory amounts = new uint256[](2);
        amounts[0] = 10;
        amounts[1] = 20;

        bytes4 result = account.onERC1155BatchReceived(address(this), user1, ids, amounts, "");
        assertEq(result, account.onERC1155BatchReceived.selector, "Should return onERC1155BatchReceived selector");
    }

    /// @notice safeTransferFrom with ERC-1155 to account succeeds via receiver hook
    function test_OnERC1155Received_SafeTransferFromSucceeds() public {
        createOclAccount();

        MockERC1155 erc1155 = new MockERC1155();
        erc1155.mint(user1, 1, 100);

        vm.prank(user1);
        erc1155.safeTransferFrom(user1, accountProxy, 1, 50, "");

        assertEq(erc1155.balanceOf(accountProxy, 1), 50, "Account should hold ERC-1155 tokens");
    }

    /// @notice safeBatchTransferFrom with ERC-1155 to account succeeds via batch receiver hook
    function test_OnERC1155BatchReceived_SafeBatchTransferFromSucceeds() public {
        createOclAccount();

        MockERC1155 erc1155 = new MockERC1155();
        uint256[] memory ids = new uint256[](2);
        ids[0] = 1;
        ids[1] = 2;
        uint256[] memory amounts = new uint256[](2);
        amounts[0] = 10;
        amounts[1] = 20;
        erc1155.mintBatch(user1, ids, amounts);

        vm.prank(user1);
        erc1155.safeBatchTransferFrom(user1, accountProxy, ids, amounts, "");

        assertEq(erc1155.balanceOf(accountProxy, 1), 10, "Account should hold token id 1");
        assertEq(erc1155.balanceOf(accountProxy, 2), 20, "Account should hold token id 2");
    }

    // ============================================================================
    // ERC-721 RECEIVER — HAPPY PATH
    // ============================================================================

    /// @notice onERC721Received returns selector for a non-bound NFT
    function test_OnERC721Received_NonBoundNFT_ReturnsSelector() public {
        createOclAccount();
        OnChainLab account = OnChainLab(payable(accountProxy));

        // Call with a different token contract address (not the bound LabNFT)
        bytes4 result = account.onERC721Received(address(this), user1, 999, "");
        assertEq(result, account.onERC721Received.selector, "Should return onERC721Received selector for non-bound NFT");
    }

    // ============================================================================
    // ERC-7579 supportsExecutionMode
    // ============================================================================

    /// @notice Valid default execution mode returns true
    function test_SupportsExecutionMode_ValidDefaultMode() public {
        createOclAccount();

        ExecMode mode = ExecMode.wrap(bytes32(0));
        assertTrue(
            OnChainLab(payable(accountProxy)).supportsExecutionMode(mode),
            "Default single exec mode should be supported"
        );
    }

    /// @notice Valid try execution mode returns true
    function test_SupportsExecutionMode_ValidTryMode() public {
        createOclAccount();

        // CALLTYPE_SINGLE (0x00) at byte 0, EXECTYPE_TRY (0x01) at byte 1
        ExecMode mode = ExecMode.wrap(bytes32(uint256(0x01) << 240));
        assertTrue(
            OnChainLab(payable(accountProxy)).supportsExecutionMode(mode), "Single try exec mode should be supported"
        );
    }

    /// @notice Batch call type is not supported
    function test_SupportsExecutionMode_BatchUnsupported() public {
        createOclAccount();

        // CALLTYPE_BATCH (0x01) at byte 0 (most significant byte)
        ExecMode mode = ExecMode.wrap(bytes32(uint256(0x01) << 248));
        assertFalse(
            OnChainLab(payable(accountProxy)).supportsExecutionMode(mode), "Batch call type should not be supported"
        );
    }

    /// @notice Unsupported exec type returns false
    function test_SupportsExecutionMode_UnsupportedExecType() public {
        createOclAccount();

        // CALLTYPE_SINGLE (0x00) at byte 0, unsupported ExecType (0x02) at byte 1
        ExecMode mode = ExecMode.wrap(bytes32(uint256(0x02) << 240));
        assertFalse(
            OnChainLab(payable(accountProxy)).supportsExecutionMode(mode), "Unsupported exec type should return false"
        );
    }

    /// @notice Non-default mode selector returns false
    function test_SupportsExecutionMode_NonDefaultSelector() public {
        createOclAccount();

        // Non-zero ExecModeSelector at bytes 6-9 (shift left by (32-10)*8 = 176 bits)
        ExecMode mode = ExecMode.wrap(bytes32(uint256(0xdeadbeef) << 176));
        assertFalse(
            OnChainLab(payable(accountProxy)).supportsExecutionMode(mode),
            "Non-default mode selector should return false"
        );
    }

    /// @notice Non-zero payload returns false
    function test_SupportsExecutionMode_NonZeroPayload() public {
        createOclAccount();

        // Non-zero payload in the last 22 bytes
        ExecMode mode = ExecMode.wrap(bytes32(uint256(1)));
        assertFalse(
            OnChainLab(payable(accountProxy)).supportsExecutionMode(mode), "Non-zero payload should return false"
        );
    }

    // ============================================================================
    // ERC-7579 supportsModule
    // ============================================================================

    /// @notice supportsModule returns true for executor and fallback
    function test_SupportsModule_ExecutorAndFallback() public {
        createOclAccount();
        OnChainLab account = OnChainLab(payable(accountProxy));

        assertTrue(account.supportsModule(MODULE_TYPE_EXECUTOR), "Should support executor module type");
        assertTrue(account.supportsModule(MODULE_TYPE_FALLBACK), "Should support fallback module type");
    }

    /// @notice supportsModule returns false for validator and unknown types
    function test_SupportsModule_UnsupportedTypes() public {
        createOclAccount();
        OnChainLab account = OnChainLab(payable(accountProxy));

        assertFalse(account.supportsModule(MODULE_TYPE_VALIDATOR), "Should not support validator module type");
        assertFalse(account.supportsModule(99), "Should not support unknown module type");
    }

    // ============================================================================
    // accountId
    // ============================================================================

    /// @notice accountId returns the expected implementation ID
    function test_AccountId_ReturnsExpectedValue() public {
        createOclAccount();

        string memory id = OnChainLab(payable(accountProxy)).accountId();
        assertEq(id, "onchainlab.v0.0.1", "Account ID should match expected value");
    }

    // ============================================================================
    // DEFENSIVE ERROR BRANCHES
    // ============================================================================

    /// @notice installModule with unsupported module type reverts
    function test_RevertWhen_InstallModule_InvalidModuleType() public {
        createOclAccount();

        bytes memory installCallData = abi.encodeWithSelector(
            IERC7579Account.installModule.selector,
            MODULE_TYPE_VALIDATOR, // Validator type is not supported for installModule
            address(mockExecutor),
            abi.encode(InstallExecutorData({executorData: abi.encodePacked("data")}))
        );

        bytes32 accountGasLimits = bytes32((uint256(1500000) << 128) | uint256(1000000));
        bytes32 gasFees = bytes32((uint256(1e9) << 128) | uint256(20e9));
        uint256 nonce = entryPoint.getNonce(payable(accountProxy), 0);
        PackedUserOperation memory userOp =
            _createUserOp(accountProxy, nonce, installCallData, accountGasLimits, gasFees);
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash);
        userOp.signature = abi.encodePacked(r, s, v);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;

        vm.recordLogs();
        vm.startPrank(bundler);
        vm.deal(bundler, 1 ether);
        entryPoint.depositTo{value: 1 ether}(payable(accountProxy));
        entryPoint.handleOps(ops, payable(deployer));
        vm.stopPrank();

        _assertUserOpFailed(userOpHash);
    }

    /// @notice executeFromExecutor with non-single call type reverts
    function test_RevertWhen_ExecuteFromExecutor_UnsupportedCallType() public {
        createOclAccount();
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);
        _installExecutor(accountProxy);

        // CALLTYPE_BATCH (0x01) at byte 0 (most significant byte)
        ExecMode batchMode = ExecMode.wrap(bytes32(uint256(0x01) << 248));
        bytes memory execCalldata = ExecLib.encodeSingle(address(0), 0, "");

        vm.prank(address(mockExecutor));
        vm.expectRevert(IOnChainLab.UnsupportedCallType.selector);
        OnChainLab(payable(accountProxy)).executeFromExecutor(batchMode, execCalldata);
    }

    /// @notice isModuleInstalled returns false for unknown module type
    function test_IsModuleInstalled_UnknownTypeReturnsFalse() public {
        createOclAccount();

        bool result = OnChainLab(payable(accountProxy)).isModuleInstalled(99, address(mockExecutor), "");
        assertFalse(result, "Unknown module type should return false");
    }

    /// @notice Calling initialize from non-factory address reverts
    function test_RevertWhen_Initialize_NonFactory() public {
        createOclAccount();

        address[] memory attesters = new address[](1);
        attesters[0] = moleculeRegistryAttestor;

        vm.prank(user1);
        vm.expectRevert(IOnChainLab.InvalidFactory.selector);
        OnChainLab(payable(accountProxy)).initialize(address(erc7484registry), attesters, 1, "");
    }

    // ========================================================================
    // Implementation Direct-Call Rejection
    // ========================================================================

    /// @notice Plain ETH transfers sent directly to the implementation contract revert.
    /// @dev The implementation is only meant to execute under delegatecall via an account proxy;
    ///      direct invocation is rejected by the SELF guard so ETH cannot get stuck.
    function test_RevertWhen_DirectETHTransferToOnChainLabImpl() public {
        vm.deal(address(this), 1 ether);
        vm.expectRevert(IOnChainLab.DirectCallNotAllowed.selector);
        (bool ok,) = payable(address(onChainLabImplementation)).call{value: 0.1 ether}("");
        ok; // expectRevert above is the assertion
    }

    /// @notice Direct calls to the implementation with non-matching selectors revert.
    function test_RevertWhen_DirectCallToOnChainLabImpl_NonMatchingSelector() public {
        (bool success, bytes memory returnData) =
            address(onChainLabImplementation).call(abi.encodeWithSelector(bytes4(0xdeadbeef)));
        assertFalse(success, "direct call must revert");
        assertEq(bytes4(returnData), IOnChainLab.DirectCallNotAllowed.selector, "expected DirectCallNotAllowed");
    }
    // ============================================================================
    // WRONG-CHAIN SEMANTICS
    // ============================================================================

    /// @notice Mints a LabNFT to user1 and creates an OnChainLab proxy whose bytecode
    ///         footer encodes a non-canonical chainId. The factory always passes the
    ///         canonical chainId, so this helper bypasses the factory and calls the
    ///         ERC-6551 Registry directly with the same router address but a
    ///         caller-supplied chainId. The proxy is left uninitialized; it is only
    ///         used to exercise surfaces that read bytecode and external NFT state.
    function _setupWrongChainAccount(uint256 wrongChainId) internal returns (address) {
        vm.prank(user1);
        labNft.mint(user1);

        bytes32 salt = OclIdLib.deriveCanonicalSalt(address(labNft), 0);
        return erc6551Registry.createAccount(onChainLabFactory.ROUTER(), salt, wrongChainId, address(labNft), 0);
    }

    /// @notice Direct call to owner() on a non-canonical-chain proxy reverts.
    function test_RevertWhen_OwnerCalledOnWrongChain() public {
        uint256 wrongChainId = 1;
        address wrongChainAccount = _setupWrongChainAccount(wrongChainId);

        vm.expectRevert(abi.encodeWithSelector(IOnChainLab.WrongChain.selector, wrongChainId, CANONICAL_CHAIN_ID));
        OnChainLab(payable(wrongChainAccount)).owner();
    }

    /// @notice signer() reverts transitively because it returns owner().
    function test_RevertWhen_SignerCalledOnWrongChain() public {
        uint256 wrongChainId = 1;
        address wrongChainAccount = _setupWrongChainAccount(wrongChainId);

        vm.expectRevert(abi.encodeWithSelector(IOnChainLab.WrongChain.selector, wrongChainId, CANONICAL_CHAIN_ID));
        OnChainLab(payable(wrongChainAccount)).signer();
    }

    /// @notice The ERC-6551 isValidSigner surface reverts via _isValidSigner -> owner().
    function test_RevertWhen_IsValidSignerCalledOnWrongChain() public {
        uint256 wrongChainId = 1;
        address wrongChainAccount = _setupWrongChainAccount(wrongChainId);
        address candidate = makeAddr("candidate");

        vm.expectRevert(abi.encodeWithSelector(IOnChainLab.WrongChain.selector, wrongChainId, CANONICAL_CHAIN_ID));
        OnChainLab(payable(wrongChainAccount)).isValidSigner(candidate, "");
    }

    /// @notice The ERC-1271 isValidSignature surface reverts via the ERC-7739 path,
    ///         which feeds owner()/signer() into the raw signature comparator.
    function test_RevertWhen_IsValidSignatureCalledOnWrongChain() public {
        uint256 wrongChainId = 1;
        address wrongChainAccount = _setupWrongChainAccount(wrongChainId);

        bytes32 messageHash = keccak256("wrong chain message");
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, messageHash);
        bytes memory signature = abi.encodePacked(r, s, v);

        vm.expectRevert(abi.encodeWithSelector(IOnChainLab.WrongChain.selector, wrongChainId, CANONICAL_CHAIN_ID));
        OnChainLab(payable(wrongChainAccount)).isValidSignature(messageHash, signature);
    }

    /// @notice Functions guarded by onlyEntryPointOrOwner revert with WrongChain
    ///         (not InvalidCaller) when the modifier evaluates signer() on a
    ///         non-canonical-chain proxy.
    function test_RevertWhen_ExecuteCalledOnWrongChain() public {
        uint256 wrongChainId = 1;
        address wrongChainAccount = _setupWrongChainAccount(wrongChainId);

        vm.prank(user1);
        vm.expectRevert(abi.encodeWithSelector(IOnChainLab.WrongChain.selector, wrongChainId, CANONICAL_CHAIN_ID));
        OnChainLab(payable(wrongChainAccount)).execute(address(0), 0, "");
    }
}
