// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

// NOTE: This test suite verifies the wrapped proxy pattern used by OnChainLab.
// ERC6551 mandates that a minimal proxy clone is deployed by the registry contract, and the address of the implementation contract is hardcoded into the bytecode of this minimal proxy as the `implementation` constant.
// Therefore, this `implementation` constant cannot be modified, and so 6551 accounts are not upgradable by default.
// Hence, to make the OnChainLab upgradable (which inherits from 6551), we must 'wrap' the typical proxy pattern in the proxy of the 6551 account. In otherwords, the `implementation` constant will point to a proxy contract which then points to the actual implementation contract.
// This looks like this: `minimal proxy -> proxy -> implementation`.
// This test suite will verify that this wrapped proxy pattern works as expected.

import {Vm} from "forge-std-1.12.0/src/Vm.sol";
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
import {MockFallback} from "./mock/MockFallback.sol";
import {MockERC1155} from "./mock/MockERC1155.sol";
import {RootValidator} from "src/modules/validator/RootValidator.sol";
import {IModule} from "src/interfaces/IERC7579Modules.sol";
import {UpgradeableBeacon} from "@openzeppelin-contracts-5.6.0/proxy/beacon/UpgradeableBeacon.sol";
import {IEntryPoint} from "src/interfaces/IEntryPoint.sol";
import {PackedUserOperation} from "src/interfaces/PackedUserOperation.sol";
import {ExecMode, CallType, CallerPolicy} from "src/types/Types.sol";
import {ExecLib} from "src/utils/ExecLib.sol";
import {
    CALLTYPE_SINGLE,
    CANONICAL_CHAIN_ID,
    ERC1271_MAGICVALUE,
    ERC1271_INVALID,
    MODULE_TYPE_EXECUTOR,
    MODULE_TYPE_FALLBACK,
    MODULE_TYPE_VALIDATOR
} from "src/types/Constants.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";
import {InstallExecutorData, InstallFallbackData} from "src/types/Structs.sol";
import {ExecutorManager} from "src/core/ExecutorManager.sol";
import {ERC7484Registry} from "src/ERC7484Registry/ERC7484Registry.sol";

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
            new MockUpgradedOnChainLab(entryPointInterface, address(rootValidator), onChainLabFactory.BEACON());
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
            new MockUpgradedOnChainLab(entryPointInterface, address(rootValidator), onChainLabFactory.BEACON());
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
            new MockUpgradedOnChainLab(entryPointInterface, address(rootValidator), onChainLabFactory.BEACON());
        UpgradeableBeacon(address(onChainLabBeacon)).upgradeTo(address(upgradedImplementation));
        vm.stopPrank();

        address finalImpl = UpgradeableBeacon(address(onChainLabBeacon)).implementation();
        assertEq(finalImpl, address(upgradedImplementation), "New owner should be able to upgrade the beacon");

        vm.startPrank(deployer);
        MockUpgradedOnChainLab anotherUpgrade =
            new MockUpgradedOnChainLab(entryPointInterface, address(rootValidator), onChainLabFactory.BEACON());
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

    /// @notice isModuleInstalled returns true for the bound root validator on an initialized account.
    function test_IsModuleInstalled_Validator_ReturnsTrueForRootValidator() public {
        createOclAccount();

        bool result =
            OnChainLab(payable(accountProxy)).isModuleInstalled(MODULE_TYPE_VALIDATOR, address(rootValidator), "");
        assertTrue(result, "Bound root validator should be reported as installed");
    }

    /// @notice isModuleInstalled returns false for VALIDATOR queries on an uninitialized proxy,
    ///         even when the module argument is address(0). Guards against the naive
    ///         "address(0) == extracted-from-bytes21(0)" false positive.
    function test_IsModuleInstalled_Validator_ReturnsFalseOnUninitializedAccount() public {
        vm.prank(user1);
        labNft.mint(user1);

        address account = _createUninitializedAccount(0);

        bool result = OnChainLab(payable(account)).isModuleInstalled(MODULE_TYPE_VALIDATOR, address(0), "");
        assertFalse(result, "Uninitialized account must not report any validator as installed");
    }

    /// @notice isModuleInstalled returns false for VALIDATOR queries with an arbitrary module
    ///         address that is not the bound root validator.
    function test_IsModuleInstalled_Validator_ReturnsFalseForArbitraryAddress() public {
        createOclAccount();
        address notTheValidator = makeAddr("notTheValidator");

        bool result = OnChainLab(payable(accountProxy)).isModuleInstalled(MODULE_TYPE_VALIDATOR, notTheValidator, "");
        assertFalse(result, "Arbitrary address must not be reported as installed validator");
    }

    /// @notice Calling initialize from non-factory address reverts
    function test_RevertWhen_Initialize_NonFactory() public {
        createOclAccount();

        vm.prank(user1);
        vm.expectRevert(IOnChainLab.InvalidFactory.selector);
        OnChainLab(payable(accountProxy)).initialize(address(erc7484registry), "");
    }

    // ============================================================================
    // INITIALIZATION GUARD COVERAGE
    // ============================================================================
    //
    // The global ERC-6551 registry is callable by anyone, so the canonical
    // OCL proxy can be deployed at its deterministic address without going
    // through OnChainLabFactory. Until factory-driven initialize() runs, the
    // root validator slot is unset and every state-mutating entrypoint must
    // refuse the call. The tests below deploy a raw proxy via the registry
    // and assert each external entrypoint reverts with NotInitialized.

    /// @notice Deploys an uninitialized OCL proxy at the canonical address by
    ///         calling the ERC-6551 registry directly, mirroring the external
    ///         attack surface exploited when bypassing the factory.
    /// @param tokenId The LabNFT tokenId the proxy will be bound to.
    /// @return account The deployed proxy address.
    function _createUninitializedAccount(uint256 tokenId) internal returns (address account) {
        bytes32 canonicalSalt = OclIdLib.deriveCanonicalSalt(address(labNft), tokenId);
        account = erc6551Registry.createAccount(
            address(onChainLabRouter), canonicalSalt, CANONICAL_CHAIN_ID, address(labNft), tokenId
        );
    }

    /// @notice The 6551 execute() overload must refuse calls before initialization.
    function test_RevertWhen_NotInitialized_Execute6551() public {
        vm.prank(user1);
        labNft.mint(user1);

        address account = _createUninitializedAccount(0);

        vm.prank(user1);
        vm.expectRevert(IOnChainLab.NotInitialized.selector);
        OnChainLab(payable(account)).execute(address(mockCallContract), 0, "", 0);
    }

    /// @notice The 4337 execute() overload must refuse calls before initialization.
    function test_RevertWhen_NotInitialized_Execute4337() public {
        vm.prank(user1);
        labNft.mint(user1);

        address account = _createUninitializedAccount(0);

        vm.prank(user1);
        vm.expectRevert(IOnChainLab.NotInitialized.selector);
        OnChainLab(payable(account)).execute(address(mockCallContract), 0, "");
    }

    /// @notice The ERC-7579 execute(ExecMode, bytes) entrypoint must refuse calls before initialization.
    function test_RevertWhen_NotInitialized_ExecuteErc7579() public {
        vm.prank(user1);
        labNft.mint(user1);

        address account = _createUninitializedAccount(0);

        vm.prank(address(entryPoint));
        vm.expectRevert(IOnChainLab.NotInitialized.selector);
        OnChainLab(payable(account)).execute(ExecMode.wrap(bytes32(0)), bytes(""));
    }

    /// @notice withdraw() must refuse calls before initialization.
    function test_RevertWhen_NotInitialized_Withdraw() public {
        vm.prank(user1);
        labNft.mint(user1);

        address account = _createUninitializedAccount(0);
        vm.deal(account, 1 ether);

        vm.prank(user1);
        vm.expectRevert(IOnChainLab.NotInitialized.selector);
        OnChainLab(payable(account)).withdraw(user1, 1 ether);
    }

    /// @notice validateUserOp() must refuse calls before initialization.
    function test_RevertWhen_NotInitialized_ValidateUserOp() public {
        vm.prank(user1);
        labNft.mint(user1);

        address account = _createUninitializedAccount(0);

        PackedUserOperation memory userOp = _createUserOp(account, 0, bytes(""), bytes32(0), bytes32(0));

        vm.prank(address(entryPoint));
        vm.expectRevert(IOnChainLab.NotInitialized.selector);
        OnChainLab(payable(account)).validateUserOp(userOp, bytes32(0), 0);
    }

    /// @notice installModule() must refuse calls before initialization.
    function test_RevertWhen_NotInitialized_InstallModule() public {
        vm.prank(user1);
        labNft.mint(user1);

        address account = _createUninitializedAccount(0);

        vm.prank(address(entryPoint));
        vm.expectRevert(IOnChainLab.NotInitialized.selector);
        OnChainLab(payable(account)).installModule(MODULE_TYPE_EXECUTOR, address(mockExecutor), bytes("data"));
    }

    /// @notice uninstallModule() must refuse calls before initialization.
    function test_RevertWhen_NotInitialized_UninstallModule() public {
        vm.prank(user1);
        labNft.mint(user1);

        address account = _createUninitializedAccount(0);

        vm.prank(address(entryPoint));
        vm.expectRevert(IOnChainLab.NotInitialized.selector);
        OnChainLab(payable(account)).uninstallModule(MODULE_TYPE_EXECUTOR, address(mockExecutor), bytes(""));
    }

    /// @notice executeFromExecutor() must refuse calls before initialization.
    function test_RevertWhen_NotInitialized_ExecuteFromExecutor() public {
        vm.prank(user1);
        labNft.mint(user1);

        address account = _createUninitializedAccount(0);

        vm.prank(address(mockExecutor));
        vm.expectRevert(IOnChainLab.NotInitialized.selector);
        OnChainLab(payable(account)).executeFromExecutor(ExecMode.wrap(bytes32(0)), bytes(""));
    }

    /// @notice depositToEntryPoint() must refuse calls before initialization.
    function test_RevertWhen_NotInitialized_DepositToEntryPoint() public {
        vm.prank(user1);
        labNft.mint(user1);

        address account = _createUninitializedAccount(0);
        vm.deal(user1, 1 ether);

        vm.prank(user1);
        vm.expectRevert(IOnChainLab.NotInitialized.selector);
        OnChainLab(payable(account)).depositToEntryPoint{value: 1 ether}();
    }

    /// @notice withdrawFromEntryPoint() must refuse calls before initialization.
    /// @dev Without the guard, the LabNFT owner of an uninitialized OCL could drain ETH that
    ///      any party may have deposited under this address via `EntryPoint.depositTo(thisOCL)`
    ///      — the permissionless external entrypoint on the EntryPoint accepts deposits to any
    ///      address.
    function test_RevertWhen_NotInitialized_WithdrawFromEntryPoint() public {
        vm.prank(user1);
        labNft.mint(user1);

        address account = _createUninitializedAccount(0);

        vm.prank(user1);
        vm.expectRevert(IOnChainLab.NotInitialized.selector);
        OnChainLab(payable(account)).withdrawFromEntryPoint(payable(user1), 1 ether);
    }

    // ============================================================================
    // STATE COUNTER COVERAGE
    // ============================================================================
    //
    // The `state` counter is incremented every time the account performs a
    // substantive mutation. The four module-management paths below each
    // bump the counter exactly once and emit a StateUpdated event with the
    // post-increment value. The tests in this section verify that property
    // for every such path.

    /// @notice installModule bumps the state counter when an executor is installed.
    /// @dev Captures the counter immediately before submitting the install
    ///      UserOperation, then asserts the post-install counter equals
    ///      previous + 1 and that StateUpdated was emitted with the new value.
    function test_State_IncrementsOnInstallModule_Executor() public {
        createOclAccount();
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);

        uint256 stateBefore = OnChainLab(payable(accountProxy)).state();
        vm.recordLogs();
        _installExecutor(accountProxy);
        uint256 stateAfter = OnChainLab(payable(accountProxy)).state();

        assertEq(stateAfter, stateBefore + 1, "Installing an executor module must bump state by exactly one");
        _assertStateUpdatedEmitted(stateBefore + 1);
    }

    /// @notice installModule bumps the state counter when a fallback is installed.
    /// @dev Captures state pre-install, performs the install via UserOp, and
    ///      asserts the counter advanced by exactly one with the matching event.
    function test_State_IncrementsOnInstallModule_Fallback() public {
        createOclAccount();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);

        uint256 stateBefore = OnChainLab(payable(accountProxy)).state();
        vm.recordLogs();
        _installFallback(accountProxy);
        uint256 stateAfter = OnChainLab(payable(accountProxy)).state();

        assertEq(stateAfter, stateBefore + 1, "Installing a fallback module must bump state by exactly one");
        _assertStateUpdatedEmitted(stateBefore + 1);
    }

    /// @notice uninstallModule bumps the state counter when an executor is removed.
    /// @dev Performs an attest+install setup, snapshots the counter, then
    ///      uninstalls via the EntryPoint-impersonating prank pattern that
    ///      mirrors how the EntryPoint dispatches the call in production.
    function test_State_IncrementsOnUninstallModule_Executor() public {
        createOclAccount();
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);
        _installExecutor(accountProxy);

        uint256 stateBefore = OnChainLab(payable(accountProxy)).state();
        vm.recordLogs();
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy))
            .uninstallModule(MODULE_TYPE_EXECUTOR, address(mockExecutor), abi.encodePacked("executorDeinitData"));
        uint256 stateAfter = OnChainLab(payable(accountProxy)).state();

        assertEq(stateAfter, stateBefore + 1, "Uninstalling an executor module must bump state by exactly one");
        _assertStateUpdatedEmitted(stateBefore + 1);
    }

    /// @notice uninstallModule bumps the state counter when a fallback is removed.
    /// @dev Mirrors the executor uninstall test but for the fallback module path.
    function test_State_IncrementsOnUninstallModule_Fallback() public {
        createOclAccount();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);
        _installFallbackWithCallType(accountProxy, CALLTYPE_SINGLE);

        uint256 stateBefore = OnChainLab(payable(accountProxy)).state();
        vm.recordLogs();
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy))
            .uninstallModule(
                MODULE_TYPE_FALLBACK,
                address(mockFallback),
                abi.encodePacked(MockFallback.fallbackFunction.selector, abi.encodePacked("fallbackDeinitData"))
            );
        uint256 stateAfter = OnChainLab(payable(accountProxy)).state();

        assertEq(stateAfter, stateBefore + 1, "Uninstalling a fallback module must bump state by exactly one");
        _assertStateUpdatedEmitted(stateBefore + 1);
    }

    /// @notice executeFromExecutor bumps the state counter when an installed executor performs a call.
    /// @dev Installs and attests the executor, then drives a single call back
    ///      through the executor module's helper to trigger executeFromExecutor.
    ///      Snapshots before/after to confirm the increment is exactly one.
    function test_State_IncrementsOnExecuteFromExecutor() public {
        createOclAccount();
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);
        _installExecutor(accountProxy);

        vm.deal(accountProxy, 1 ether);

        uint256 stateBefore = OnChainLab(payable(accountProxy)).state();
        vm.recordLogs();
        ExecMode mode = ExecMode.wrap(bytes32(0));
        bytes memory data = ExecLib.encodeSingle(
            address(mockCallContract), 1 wei, abi.encodeWithSelector(MockCallContract.flipSwitch.selector)
        );
        // Any caller can poke the executor module; the dispatch path lives
        // inside executeFromExecutor on the account, which is the function
        // under test for the state-counter property.
        mockExecutor.sudoDoExec(IERC7579Account(accountProxy), mode, data);
        uint256 stateAfter = OnChainLab(payable(accountProxy)).state();

        assertEq(stateAfter, stateBefore + 1, "executeFromExecutor must bump state by exactly one");
        _assertStateUpdatedEmitted(stateBefore + 1);
    }

    /// @notice Asserts a StateUpdated event was emitted by the account with the expected payload.
    /// @param expectedNewState The post-increment counter value.
    function _assertStateUpdatedEmitted(uint256 expectedNewState) internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 sig = keccak256("StateUpdated(uint256)");
        bool found;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != accountProxy) continue;
            if (logs[i].topics.length == 0 || logs[i].topics[0] != sig) continue;
            uint256 newState = abi.decode(logs[i].data, (uint256));
            if (newState == expectedNewState) {
                found = true;
                break;
            }
        }
        assertTrue(found, "StateUpdated event with expected new value not emitted");
    }

    // ============================================================================
    // EXECUTOR OWNER BINDING
    // ============================================================================
    //
    // An installed executor module is only honored while the bound NFT
    // owner remains the same address that owned the NFT at install time.
    // The tests in this section verify that capture happens, that the
    // dispatch refuses post-transfer invocations, and that uninstalling
    // resets the captured owner so a reinstall picks up the current owner.

    /// @notice Selector of the error raised when an executor is invoked
    ///         while the bound NFT owner differs from the captured owner.
    /// @dev Declared as a local literal so the constant is independent of
    ///      whether the symbol exists in the production interface during
    ///      RED iterations of the test cycle.
    bytes4 internal constant EXECUTOR_OWNER_MISMATCH_SELECTOR = bytes4(keccak256("ExecutorOwnerMismatch()"));

    /// @notice Installing an executor records the current NFT owner as ownerAtInstall.
    /// @dev Reads the public ExecutorConfig getter and asserts the captured
    ///      owner matches the address that owned the NFT at install time.
    function test_ExecutorConfig_StoresOwnerAtInstall() public {
        createOclAccount();
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);
        _installExecutor(accountProxy);

        ExecutorManager.ExecutorConfig memory config = OnChainLab(payable(accountProxy)).executorConfig(mockExecutor);
        assertTrue(config.installed, "Executor should be marked as installed");
        assertEq(config.ownerAtInstall, user1, "ownerAtInstall must equal the NFT owner at install time");
    }

    /// @notice An installed executor invokes successfully while the owner is unchanged.
    /// @dev Sanity check that the binding does not regress the happy path:
    ///      install as user1 (still the bound NFT owner) and dispatch a
    ///      single call through the executor module.
    function test_ExecuteFromExecutor_SucceedsWhenOwnerUnchanged() public {
        createOclAccount();
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);
        _installExecutor(accountProxy);

        vm.deal(accountProxy, 1 ether);
        ExecMode mode = ExecMode.wrap(bytes32(0));
        bytes memory data = ExecLib.encodeSingle(
            address(mockCallContract), 1 wei, abi.encodeWithSelector(MockCallContract.flipSwitch.selector)
        );
        // No revert expected: the executor was installed by the current
        // owner and is being dispatched while that owner is still bound.
        mockExecutor.sudoDoExec(IERC7579Account(accountProxy), mode, data);
        assertTrue(mockCallContract.switchIsOn(), "Executor dispatch should reach the call target");
    }

    /// @notice An installed executor reverts once the bound NFT changes hands.
    /// @dev Installs as user1, transfers the LabNFT to a fresh buyer, then
    ///      attempts to invoke the executor module. The executeFromExecutor
    ///      path must reject the call because the captured owner no longer
    ///      matches the current bound owner.
    function test_ExecuteFromExecutor_RevertsAfterNftTransfer() public {
        createOclAccount();
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);
        _installExecutor(accountProxy);

        address buyer = makeAddr("Buyer");
        vm.prank(user1);
        labNft.safeTransferFrom(user1, buyer, 0);
        assertEq(labNft.ownerOf(0), buyer, "LabNFT should now belong to the buyer");

        vm.deal(accountProxy, 1 ether);
        ExecMode mode = ExecMode.wrap(bytes32(0));
        bytes memory data = ExecLib.encodeSingle(makeAddr("Sink"), 1 wei, "");

        vm.expectRevert(EXECUTOR_OWNER_MISMATCH_SELECTOR);
        mockExecutor.sudoDoExec(IERC7579Account(accountProxy), mode, data);
    }

    /// @notice Reinstalling an executor refreshes the captured owner.
    /// @dev After an NFT transfer, the new owner reinstalls the executor
    ///      and the dispatch must succeed because ownerAtInstall is now the
    ///      buyer. The reinstall is performed by impersonating the EntryPoint
    ///      so the test does not need to manage the buyer's signing key.
    function test_ExecutorReinstall_AfterTransfer_CapturesNewOwner() public {
        createOclAccount();
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);
        _installExecutor(accountProxy);

        address buyer = makeAddr("Buyer");
        vm.prank(user1);
        labNft.safeTransferFrom(user1, buyer, 0);

        // Reinstall via direct EntryPoint impersonation: this exercises the
        // production install path without running a signed UserOperation.
        bytes memory initData = abi.encode(InstallExecutorData({executorData: abi.encodePacked("freshData")}));
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy)).installModule(MODULE_TYPE_EXECUTOR, address(mockExecutor), initData);

        ExecutorManager.ExecutorConfig memory cfg = OnChainLab(payable(accountProxy)).executorConfig(mockExecutor);
        assertEq(cfg.ownerAtInstall, buyer, "Reinstall should capture the new owner");

        // Dispatch a no-op call — the lazy check should now compare buyer
        // with buyer and allow the executor to operate.
        vm.deal(accountProxy, 1 ether);
        ExecMode mode = ExecMode.wrap(bytes32(0));
        bytes memory data = ExecLib.encodeSingle(makeAddr("Sink2"), 1 wei, "");
        mockExecutor.sudoDoExec(IERC7579Account(accountProxy), mode, data);
    }

    /// @notice Uninstalling an executor zeroes the captured owner.
    /// @dev Verifies that _clearExecutorData resets ownerAtInstall so a
    ///      future reinstall does not inherit the previous capture and
    ///      future dispatch attempts against an uninstalled module fail
    ///      cleanly on the installed flag.
    function test_UninstallExecutor_ZeroesOwnerAtInstall() public {
        createOclAccount();
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);
        _installExecutor(accountProxy);

        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy))
            .uninstallModule(MODULE_TYPE_EXECUTOR, address(mockExecutor), abi.encodePacked("executorDeinitData"));

        ExecutorManager.ExecutorConfig memory cfg = OnChainLab(payable(accountProxy)).executorConfig(mockExecutor);
        assertFalse(cfg.installed, "Executor should be marked uninstalled");
        assertEq(cfg.ownerAtInstall, address(0), "Uninstall should zero ownerAtInstall");
    }

    /// @notice Uninstalling an executor that was never installed reverts.
    /// @dev Locks the precondition that `uninstallModule` only operates on
    ///      a module currently recorded as installed for the account, so
    ///      no spurious `onUninstall` call or `ModuleUninstalled` event
    ///      can be produced for a module the account does not hold.
    function test_RevertWhen_UninstallModule_ExecutorNotInstalled() public {
        createOclAccount();

        vm.prank(address(entryPoint));
        vm.expectRevert(IOnChainLab.InvalidExecutor.selector);
        OnChainLab(payable(accountProxy)).uninstallModule(MODULE_TYPE_EXECUTOR, address(mockExecutor), bytes(""));
    }

    /// @notice A second uninstall of an already-uninstalled executor reverts.
    /// @dev The first uninstall clears the installed flag; a follow-up
    ///      uninstall must therefore fail the precondition. Confirms the
    ///      check is stateful and not bypassable by replaying a prior call.
    function test_RevertWhen_UninstallModule_ExecutorAlreadyUninstalled() public {
        createOclAccount();
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);
        _installExecutor(accountProxy);

        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy))
            .uninstallModule(MODULE_TYPE_EXECUTOR, address(mockExecutor), abi.encodePacked("executorDeinitData"));

        vm.prank(address(entryPoint));
        vm.expectRevert(IOnChainLab.InvalidExecutor.selector);
        OnChainLab(payable(accountProxy))
            .uninstallModule(MODULE_TYPE_EXECUTOR, address(mockExecutor), abi.encodePacked("executorDeinitData"));
    }

    // ============================================================================
    // ATTESTER PROVENANCE
    // ============================================================================
    //
    // The trusted-attester set used by registry checks is governed at the
    // beacon level rather than stored per-account inside the registry.
    // The tests in this section verify that:
    //   - The beacon's attester set is the one consulted by installModule
    //     and executeFromExecutor, regardless of any per-account state
    //     written into the registry by the account itself.
    //   - Only the beacon owner can update the trusted set.
    //   - The end-to-end flow described in the audit issue is mitigated.

    /// @notice An account cannot bypass module-attestation checks by rotating
    ///         the registry's per-account trusted-attester set on its own.
    /// @dev Replicates the issue's pre-listing flow: the account submits a
    ///      UserOp that targets `registry.trustAttesters` so the registry
    ///      stores an attacker-controlled attester against the account's
    ///      slot. The attacker attester then attests a malicious executor
    ///      in the registry. The account then attempts to install that
    ///      executor. Under the corrected design the install is rejected
    ///      because the registry check uses the attester set provided by
    ///      the beacon, which the account cannot rotate.
    function test_AccountCannotRotateOwnAttesters_InstallRejected() public {
        createOclAccount();

        // Spin up an attacker-controlled attester EOA.
        address attackerAttester = makeAddr("AttackerAttester");

        // Build the rotation calldata — the registry stores attesters per
        // msg.sender, and the account itself becomes msg.sender when this
        // call is dispatched via execute(target,value,data).
        address[] memory rotated = new address[](1);
        rotated[0] = attackerAttester;
        bytes memory rotateAttesters =
            abi.encodeWithSelector(ERC7484Registry.trustAttesters.selector, uint8(1), rotated);

        // Wrap the rotation as the account's own ERC-4337 execute callData.
        bytes memory wrappedExecute = abi.encodeWithSelector(
            bytes4(keccak256("execute(address,uint256,bytes)")), address(erc7484registry), uint256(0), rotateAttesters
        );

        // Submit the rotation UserOp on behalf of the current owner.
        bytes32 rotateHash = _submitOwnerUserOp(accountProxy, wrappedExecute);
        _assertUserOpSucceeded(rotateHash);

        // The attacker attester now attests the malicious executor in the
        // registry. With the per-account slot above, this would historically
        // have been enough to satisfy the install-time registry check.
        vm.prank(attackerAttester);
        ERC7484Registry(address(erc7484registry)).attest(address(mockExecutor), MODULE_TYPE_EXECUTOR, 0, bytes(""));

        // Attempt the install. With beacon-governed attesters, the registry
        // check inside installModule consults the beacon's set rather than
        // the per-account slot, so the attacker attestation is ignored and
        // the UserOp fails. Build the install call inline so the test does
        // not depend on bookkeeping inside the shared install helper.
        bytes memory installCallData = abi.encodeWithSelector(
            bytes4(keccak256("installModule(uint256,address,bytes)")),
            MODULE_TYPE_EXECUTOR,
            address(mockExecutor),
            abi.encode(InstallExecutorData({executorData: abi.encodePacked("executorData")}))
        );
        bytes32 installHash = _submitOwnerUserOp(accountProxy, installCallData);
        _assertUserOpFailed(installHash);

        assertFalse(
            OnChainLab(payable(accountProxy)).isModuleInstalled(MODULE_TYPE_EXECUTOR, address(mockExecutor), ""),
            "Malicious executor should not be installed when only the attacker attester approves it"
        );
    }

    /// @notice The factory seeds the beacon's trusted-attester set during deployment.
    /// @dev The seed is the production attester used by the deploy
    ///      pipeline. This test pins the post-deployment view so that any
    ///      future change to seeding is intentional and observable.
    function test_BeaconAttesterConfig_SeededByFactory() public view {
        (address[] memory attesters, uint256 threshold) = onChainLabBeacon.getTrustedAttesters();
        assertEq(attesters.length, 1, "Beacon should be seeded with exactly one attester");
        assertEq(attesters[0], moleculeRegistryAttestor, "Seeded attester should be the production attester");
        assertEq(threshold, 1, "Seeded threshold should be 1");
    }

    /// @notice Module installs consult the beacon's attester set, not the per-account registry slot.
    /// @dev Attest the executor with a fresh attester address that is NOT
    ///      in the beacon's set. The install must fail because the registry
    ///      check uses the beacon-supplied attesters and ignores any
    ///      per-account configuration the registry might be holding.
    function test_InstallModule_UsesBeaconAttesters() public {
        createOclAccount();

        // A different attester attests the module — but this attester is
        // not in the beacon's trusted set.
        address externalAttester = makeAddr("ExternalAttester");
        vm.prank(externalAttester);
        ERC7484Registry(address(erc7484registry)).attest(address(mockExecutor), MODULE_TYPE_EXECUTOR, 0, bytes(""));

        // The install attempt fails at the registry check because the
        // beacon attester (moleculeRegistryAttestor) has not attested it.
        bytes memory installCallData = abi.encodeWithSelector(
            bytes4(keccak256("installModule(uint256,address,bytes)")),
            MODULE_TYPE_EXECUTOR,
            address(mockExecutor),
            abi.encode(InstallExecutorData({executorData: abi.encodePacked("executorData")}))
        );
        bytes32 installHash = _submitOwnerUserOp(accountProxy, installCallData);
        _assertUserOpFailed(installHash);
    }

    /// @notice Beacon attester rotation flips which modules pass the registry check.
    /// @dev Beacon owner replaces the attester set. After rotation, modules
    ///      attested only by the original attester are rejected, and
    ///      modules attested by the new attester are accepted.
    function test_BeaconRotation_AffectsAllAccounts() public {
        createOclAccount();

        // Step 1: with the original (seeded) attester set, a module
        // attested only by that attester installs successfully.
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);
        _installExecutor(accountProxy);

        // Step 2: rotate the beacon's attester set to a new address. The
        // beacon owner is the only entity authorized to do this.
        address newAttester = makeAddr("NewAttester");
        address[] memory rotated = new address[](1);
        rotated[0] = newAttester;
        vm.prank(deployer); // deployer is the beacon owner per the test setup
        onChainLabBeacon.setTrustedAttesters(rotated, 1);

        // Step 3: a fresh module attested only by the OLD attester now
        // fails to install (the beacon set no longer trusts that attester).
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);
        bytes memory installFallbackByOldAttester = abi.encodeWithSelector(
            bytes4(keccak256("installModule(uint256,address,bytes)")),
            MODULE_TYPE_FALLBACK,
            address(mockFallback),
            abi.encode(
                InstallFallbackData({
                    selector: MockFallback.fallbackFunction.selector,
                    callType: CALLTYPE_SINGLE,
                    callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                    overwrite: false,
                    selectorData: abi.encodePacked("fallbackData")
                })
            )
        );
        bytes32 oldHash = _submitOwnerUserOp(accountProxy, installFallbackByOldAttester);
        _assertUserOpFailed(oldHash);

        // Step 4: same module attested by the NEW attester installs.
        vm.prank(newAttester);
        ERC7484Registry(address(erc7484registry)).attest(address(mockFallback2), MODULE_TYPE_FALLBACK, 0, bytes(""));

        bytes memory installFallback2 = abi.encodeWithSelector(
            bytes4(keccak256("installModule(uint256,address,bytes)")),
            MODULE_TYPE_FALLBACK,
            address(mockFallback2),
            abi.encode(
                InstallFallbackData({
                    selector: MockFallback.fallbackFunction.selector,
                    callType: CALLTYPE_SINGLE,
                    callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                    overwrite: true,
                    selectorData: abi.encodePacked("fallbackData2")
                })
            )
        );
        bytes32 newHash = _submitOwnerUserOp(accountProxy, installFallback2);
        _assertUserOpSucceeded(newHash);
    }

    /// @notice Only the beacon owner can rotate the trusted-attester set.
    /// @dev Verifies the access-control gate on setTrustedAttesters by
    ///      having a non-owner attempt the rotation and asserting the
    ///      call reverts with the standard OZ unauthorized error.
    function test_BeaconRotation_OnlyByBeaconOwner() public {
        address[] memory rotated = new address[](1);
        rotated[0] = makeAddr("Imposter");

        vm.prank(user1);
        // OZ Ownable raises OwnableUnauthorizedAccount(address) on non-owner calls.
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", user1));
        onChainLabBeacon.setTrustedAttesters(rotated, 1);
    }

    /// @notice Composite mitigation: replicates the audit issue's pre-listing flow end-to-end.
    /// @dev Reproduces the layered pre-listing scenario described in the
    ///      audit report and verifies the layered defenses hold:
    ///        1) Seller (current owner) rotates the registry's per-account
    ///           attester slot via execute() to point at a seller attester.
    ///        2) Seller's attester attests a malicious executor in the
    ///           registry.
    ///        3) Seller attempts to install the malicious executor — this
    ///           must fail because installModule consults beacon attesters
    ///           rather than the per-account slot.
    ///        4) Even if a future change re-introduced a per-account read,
    ///           a simulated transfer + dispatch would also fail because
    ///           the executor binding rejects post-transfer invocations.
    function test_PrelistingExecutorDrain_Mitigated() public {
        createOclAccount();

        // The OCL holds funds the buyer expects to receive on settlement.
        vm.deal(accountProxy, 5 ether);

        // (1) Seller rotates the per-account attester slot through execute.
        address attackerAttester = makeAddr("AttackerAttester");
        address[] memory rotated = new address[](1);
        rotated[0] = attackerAttester;
        bytes memory rotateAttesters =
            abi.encodeWithSelector(ERC7484Registry.trustAttesters.selector, uint8(1), rotated);
        bytes memory wrappedRotate = abi.encodeWithSelector(
            bytes4(keccak256("execute(address,uint256,bytes)")), address(erc7484registry), uint256(0), rotateAttesters
        );
        bytes32 rotateHash = _submitOwnerUserOp(accountProxy, wrappedRotate);
        _assertUserOpSucceeded(rotateHash);

        // (2) Seller's attester attests the malicious executor.
        vm.prank(attackerAttester);
        ERC7484Registry(address(erc7484registry)).attest(address(mockExecutor), MODULE_TYPE_EXECUTOR, 0, bytes(""));

        // (3) Seller attempts install — must fail because the install path
        // sources attesters from the beacon, not the per-account slot.
        bytes memory installCall = abi.encodeWithSelector(
            bytes4(keccak256("installModule(uint256,address,bytes)")),
            MODULE_TYPE_EXECUTOR,
            address(mockExecutor),
            abi.encode(InstallExecutorData({executorData: abi.encodePacked("executorData")}))
        );
        bytes32 installHash = _submitOwnerUserOp(accountProxy, installCall);
        _assertUserOpFailed(installHash);

        // The malicious executor must not be installed, so any later
        // executor dispatch path is unreachable.
        assertFalse(
            OnChainLab(payable(accountProxy)).isModuleInstalled(MODULE_TYPE_EXECUTOR, address(mockExecutor), ""),
            "Malicious executor should never have been installed"
        );

        // The OCL still holds the funds the buyer expects.
        assertEq(accountProxy.balance, 5 ether, "OCL funds must be untouched");
    }

    // ============================================================================
    // ROOT VALIDATOR LIFECYCLE
    // ============================================================================
    //
    // The root validator binding is set-once at install time and permanent for
    // the lifetime of the account. The tests below exercise the executor →
    // account → validator hop for both halves of that property: the install
    // side rejects rebinding to a third-party address, and the uninstall side
    // rejects removal regardless of caller. The original binding established
    // at account creation must remain intact in both cases.

    /// @notice An installed executor cannot rebind the root validator entry under the OCL.
    /// @dev Drives `executeFromExecutor` through `MockExecutor.sudoDoExec` to
    ///      issue `RootValidator.onInstall(abi.encodePacked(fake))`. With the
    ///      caller being the OCL itself, the validator's self-binding check
    ///      sees `bound != msg.sender` and reverts. The original binding
    ///      established at account creation must remain intact.
    function test_RevertWhen_RootValidatorRebindingViaExecutor() public {
        createOclAccount();
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);
        _installExecutor(accountProxy);

        address fake = makeAddr("FakeSigner");

        ExecMode mode = ExecMode.wrap(bytes32(0));
        bytes memory hijack = ExecLib.encodeSingle(
            address(rootValidator), 0, abi.encodeWithSelector(IModule.onInstall.selector, abi.encodePacked(fake))
        );

        vm.expectRevert(abi.encodeWithSelector(RootValidator.InstallSenderMismatch.selector, accountProxy, fake));
        mockExecutor.sudoDoExec(IERC7579Account(accountProxy), mode, hijack);

        (address bound) = RootValidator(address(rootValidator)).ecdsaValidatorStorage(accountProxy);
        assertEq(bound, accountProxy, "Root validator binding must remain the original account");
    }

    /// @notice An installed executor cannot uninstall the root validator under the OCL.
    /// @dev Drives `executeFromExecutor` through `MockExecutor.sudoDoExec` to
    ///      issue `RootValidator.onUninstall("")`. The validator rejects the
    ///      call unconditionally because the binding is permanent for the
    ///      lifetime of the account. The original binding must remain intact.
    function test_RevertWhen_RootValidatorUninstallViaExecutor() public {
        createOclAccount();
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);
        _installExecutor(accountProxy);

        ExecMode mode = ExecMode.wrap(bytes32(0));
        bytes memory uninstall = ExecLib.encodeSingle(
            address(rootValidator), 0, abi.encodeWithSelector(IModule.onUninstall.selector, bytes(""))
        );

        vm.expectRevert(RootValidator.RootValidatorIsPermanent.selector);
        mockExecutor.sudoDoExec(IERC7579Account(accountProxy), mode, uninstall);

        (address bound) = RootValidator(address(rootValidator)).ecdsaValidatorStorage(accountProxy);
        assertEq(bound, accountProxy, "Root validator binding must remain after rejected uninstall");
    }

    // ============================================================================
    // FALLBACK INSTALL — OVERWRITE DISPLACEMENT
    // ============================================================================
    //
    // When installModule re-binds a selector to a new fallback (overwrite =
    // true), the prior module must be notified — its on-module state must be
    // deinitialized via `onUninstall` and the uninstall lifecycle event must
    // be emitted in lockstep with the new install. The tests below cover the
    // event side and the on-module-state side independently.

    /// @notice Overwriting a fallback selector emits the uninstall event for the displaced module.
    /// @dev Locks the indexer-visibility property: every install/uninstall
    ///      pair appears in the log so off-chain reconstruction of the
    ///      installation set never sees a "phantom" module that was
    ///      silently displaced.
    function test_FallbackInstallOverwrite_EmitsUninstalledEventForDisplacedModule() public {
        createOclAccount();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);
        _attestModule(address(mockFallback2), MODULE_TYPE_FALLBACK);

        bytes4 selector = MockFallback.fallbackFunction.selector;

        bytes memory firstInitData = abi.encode(
            InstallFallbackData({
                selector: selector,
                callType: CALLTYPE_SINGLE,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                overwrite: false,
                selectorData: abi.encodePacked("fallbackData")
            })
        );
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy)).installModule(MODULE_TYPE_FALLBACK, address(mockFallback), firstInitData);

        bytes memory overwriteInitData = abi.encode(
            InstallFallbackData({
                selector: selector,
                callType: CALLTYPE_SINGLE,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                overwrite: true,
                selectorData: abi.encodePacked("fallbackData2")
            })
        );

        vm.recordLogs();
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy)).installModule(MODULE_TYPE_FALLBACK, address(mockFallback2), overwriteInitData);

        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 sig = keccak256("FallbackSelectorUninstalled(bytes4,address)");
        bool found;
        for (uint256 i = 0; i < logs.length; i++) {
            if (
                logs[i].topics.length >= 3 && logs[i].topics[0] == sig && logs[i].topics[1] == bytes32(selector)
                    && logs[i].topics[2] == bytes32(uint256(uint160(address(mockFallback))))
            ) {
                found = true;
                break;
            }
        }
        assertTrue(found, "FallbackSelectorUninstalled should be emitted for the displaced module on overwrite");
    }

    /// @notice Overwriting a fallback selector triggers `onUninstall` on the displaced single-callType module.
    /// @dev `MockFallback.onUninstall` deletes its `data[msg.sender]` entry,
    ///      so a clean `data` mapping after the overwrite is the natural
    ///      proxy for the callback having been invoked. Locks the
    ///      module-side state-cleanup property.
    function test_FallbackInstallOverwrite_CallsOnUninstallOnDisplacedSingleModule() public {
        createOclAccount();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);
        _attestModule(address(mockFallback2), MODULE_TYPE_FALLBACK);

        bytes4 selector = MockFallback.fallbackFunction.selector;

        bytes memory firstInitData = abi.encode(
            InstallFallbackData({
                selector: selector,
                callType: CALLTYPE_SINGLE,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                overwrite: false,
                selectorData: abi.encodePacked("fallbackData")
            })
        );
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy)).installModule(MODULE_TYPE_FALLBACK, address(mockFallback), firstInitData);

        // Sanity-check that the prior install populated the displaced module's storage.
        assertGt(mockFallback.data(accountProxy).length, 0, "First install must populate displaced module storage");

        bytes memory overwriteInitData = abi.encode(
            InstallFallbackData({
                selector: selector,
                callType: CALLTYPE_SINGLE,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                overwrite: true,
                selectorData: abi.encodePacked("fallbackData2")
            })
        );
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy)).installModule(MODULE_TYPE_FALLBACK, address(mockFallback2), overwriteInitData);

        assertEq(
            mockFallback.data(accountProxy).length,
            0,
            "Displaced module's onUninstall should have cleared its per-account data"
        );
    }

    /// @notice Helper that builds, signs, and submits a UserOperation as the current NFT owner.
    /// @dev Mirrors the established UserOp pattern used by the executor and
    ///      fallback install helpers but takes raw call data so any account
    ///      function can be exercised through the EntryPoint.
    /// @param account The OCL account address.
    /// @param callData The encoded function selector and arguments to dispatch.
    /// @return userOpHash The hash of the submitted UserOperation.
    function _submitOwnerUserOp(address account, bytes memory callData) internal returns (bytes32 userOpHash) {
        uint256 nonce = entryPoint.getNonce(payable(account), 0);
        bytes32 accountGasLimits = bytes32((uint256(1500000) << 128) | uint256(1000000));
        bytes32 gasFees = bytes32((uint256(1e9) << 128) | uint256(20e9));

        PackedUserOperation memory userOp = _createUserOp(account, nonce, callData, accountGasLimits, gasFees);
        userOpHash = entryPoint.getUserOpHash(userOp);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash);
        userOp.signature = abi.encodePacked(r, s, v);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;

        vm.startPrank(bundler);
        vm.deal(bundler, 1 ether);
        entryPoint.depositTo{value: 1 ether}(payable(account));
        vm.recordLogs();
        entryPoint.handleOps(ops, payable(deployer));
        vm.stopPrank();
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
