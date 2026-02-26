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
import {MockUpgradedOnChainLab} from "./mock/MockUpgradedOnChainLab.sol";
import {MockCallContract} from "./mock/MockCallContract.sol";
import {UpgradeableBeacon} from "@openzeppelin-contracts-5.5.0/proxy/beacon/UpgradeableBeacon.sol";
import {IEntryPoint} from "src/interfaces/IEntryPoint.sol";
import {PackedUserOperation} from "src/interfaces/PackedUserOperation.sol";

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
            address(modularOnChainLabImplementation),
            "Beacon should still point to original implementation after failed upgrade attempt"
        );
    }

    function test_RouterDelegatesToBeaconImplementation() public {
        address routerImpl = onChainLabRouter.implementation();
        address beaconImpl = UpgradeableBeacon(address(onChainLabBeacon)).implementation();
        assertEq(routerImpl, beaconImpl, "Router should return beacon's implementation");
        assertEq(
            routerImpl,
            address(modularOnChainLabImplementation),
            "Router should return original implementation initially"
        );

        vm.startPrank(deployer);
        IEntryPoint entryPointInterface = IEntryPoint(address(entryPoint));
        MockUpgradedOnChainLab upgradedImplementation =
            new MockUpgradedOnChainLab(entryPointInterface, address(rootValidator));
        UpgradeableBeacon(address(onChainLabBeacon)).upgradeTo(address(upgradedImplementation));
        vm.stopPrank();

        address routerImplAfterUpgrade = onChainLabRouter.implementation();
        address beaconImplAfterUpgrade = UpgradeableBeacon(address(onChainLabBeacon)).implementation();
        assertEq(
            routerImplAfterUpgrade, beaconImplAfterUpgrade, "Router should return beacon's upgraded implementation"
        );
        assertEq(
            routerImplAfterUpgrade,
            address(upgradedImplementation),
            "Router should return upgraded implementation after beacon upgrade"
        );
    }

    function test_FactoryCreateAccountIsIdempotent() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        uint256 tokenId = 0;

        vm.startPrank(deployer);
        address account1 = onChainLabFactory.createAccount(address(labNft), tokenId, salt);
        vm.stopPrank();

        vm.startPrank(deployer);
        address account2 = onChainLabFactory.createAccount(address(labNft), tokenId, salt);
        vm.stopPrank();

        vm.startPrank(deployer);
        address account3 = onChainLabFactory.createAccount(address(labNft), tokenId, salt);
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

    function test_RouterReturnsCorrectImplementation() public {
        address routerImpl = onChainLabRouter.implementation();
        address beaconImpl = UpgradeableBeacon(address(onChainLabBeacon)).implementation();
        assertEq(routerImpl, beaconImpl, "Router implementation should match beacon implementation");
        assertEq(routerImpl, address(modularOnChainLabImplementation), "Router should return original implementation");

        vm.startPrank(deployer);
        IEntryPoint entryPointInterface = IEntryPoint(address(entryPoint));
        MockUpgradedOnChainLab upgradedImplementation =
            new MockUpgradedOnChainLab(entryPointInterface, address(rootValidator));
        UpgradeableBeacon(address(onChainLabBeacon)).upgradeTo(address(upgradedImplementation));
        vm.stopPrank();

        address routerImplAfter = onChainLabRouter.implementation();
        address beaconImplAfter = UpgradeableBeacon(address(onChainLabBeacon)).implementation();
        assertEq(
            routerImplAfter, beaconImplAfter, "Router implementation should match beacon implementation after upgrade"
        );
        assertEq(routerImplAfter, address(upgradedImplementation), "Router should return upgraded implementation");
    }

    function test_RouterReturnsCorrectBeacon() public {
        address routerBeacon = onChainLabRouter.beacon();
        assertEq(routerBeacon, address(onChainLabBeacon), "Router should return the correct beacon address");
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
        _initializeAccount(account);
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

    function test_Gas_RouterOverhead() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        address account = _createAccount(salt, 0);
        OnChainLab accountContract = OnChainLab(payable(account));

        vm.startSnapshotGas("RouterOwnerCall");
        address owner = accountContract.owner();
        uint256 routerGas = vm.stopSnapshotGas("RouterOwnerCall");
        assertEq(owner, user1, "Owner should be user1");
    }
}
