// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

// NOTE: The purposes of this test suite is to verify that the wrapped proxy pattern works as expected (described below).
// ERC6551 mandates that a minimal proxy clone is deployed by the registry contract, and the address of the implementation contract is hardcoded into the bytecode of this minimal proxy as the `implementation` constant.
// Therefore, this `implementation` constant cannot be modified, and so 6551 accounts are not upgradable by default.
// Hence, to make the OnChainLab upgradable (which inherits from 6551), we must 'wrap' the typical proxy pattern in the proxy of the 6551 account. In otherwords, the `implementation` constant will point to a proxy contract which then points to the actual implementation contract.
// This looks like this: minimal `proxy -> proxy -> implementation`.
// This test suite will verify that this wrapped proxy pattern works as expected.

import {OnChainLabTestBase} from "test/base/OnChainLabTestBase.sol";
import {OnChainLabRouter} from "src/core/OnChainLabRouter.sol";
import {OnChainLabBeacon} from "src/core/OnChainLabBeacon.sol";
import {OnChainLabFactory} from "src/factory/OnChainLabFactory.sol";
import {Modular_OnChainLab} from "src/Modular_OnChainLab.sol";
import {MockUpgradedOnChainLab} from "./mock/MockUpgradedOnChainLab.sol";
import {MockCallContract} from "./mock/MockCallContract.sol";
import {UpgradeableBeacon} from "@openzeppelin-contracts-5.5.0/proxy/beacon/UpgradeableBeacon.sol";
import {IEntryPoint} from "src/interfaces/IEntryPoint.sol";
import {PackedUserOperation} from "src/interfaces/PackedUserOperation.sol";

contract Modular_Upgradable_OnChainLabTest is OnChainLabTestBase {
    function setUp() public override {
        // Call parent setUp to initialize common infrastructure
        super.setUp();
    }

    /// @notice Override account creation to use factory pattern instead of direct registry
    /// @dev Factory pattern uses router as implementation and automatically initializes
    function _createAccount(bytes32 salt, uint256 tokenId) internal override returns (address) {
        return onChainLabFactory.createAccount(address(labNft), tokenId, salt);
    }

    /// @notice Override initialization - factory pattern initializes automatically
    /// @dev Factory calls initialize internally, so this is a no-op for upgradable pattern
    function _initializeAccount(address) internal override {
        // Factory pattern initializes automatically during account creation
        // No additional initialization needed
    }

    /// @notice Deploys the factory with beacon/router wiring for the upgradable pattern.
    /// @dev The factory must deploy the implementation so it can initialize accounts.
    function _deployFactory() internal override {
        onChainLabFactory = new OnChainLabFactory(
            address(erc6551Registry),
            address(erc7484registry),
            address(labNft),
            moleculeRegistryAttestor,
            address(entryPoint),
            address(rootValidator),
            true,
            deployer
        );
        onChainLabBeacon = OnChainLabBeacon(onChainLabFactory.BEACON());
        onChainLabRouter = OnChainLabRouter(payable(onChainLabFactory.ROUTER()));
        modularOnChainLabImplementation = Modular_OnChainLab(payable(onChainLabFactory.IMPLEMENTATION()));
    }

    /// @notice Test that the wrapped proxy pattern works correctly
    /// @dev Verifies that accounts created via factory have correct ownership
    function test_WrappedProxyPattern() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        accountProxy = _createAccount(salt, 0);

        address onChainLabOwner = Modular_OnChainLab(payable(accountProxy)).owner();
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
        assertEq(Modular_OnChainLab(payable(account)).owner(), user1, "Account owner should be user1");
        // Verify the account was initialized as part of creation.
        assertTrue(rootValidator.isInitialized(account), "Account should be initialized");
    }

    /// @notice Override address computation test for factory/router pattern
    /// @dev Tests that factory-created accounts use router as implementation in address computation
    function test_checkDeploymentAddressIsCorrect() public override {
        bytes32 salt = bytes32(0);
        uint256 tokenId = 1;

        // Mint NFT first
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        // Create account via factory (factory can be called by anyone)
        vm.startPrank(deployer);
        accountProxy = onChainLabFactory.createAccount(address(labNft), tokenId, salt);
        vm.stopPrank();

        // Use the registry's account function with router as implementation
        address expectedAddress =
            erc6551Registry.account(address(onChainLabRouter), salt, block.chainid, address(labNft), tokenId);

        // Verify the returned address matches the deployed address
        assertEq(accountProxy, expectedAddress, "Registry account() should match deployed address for router pattern");
    }

    // ============================================================================
    // BEACON UPGRADE TESTS
    // ============================================================================

    /// @notice Tests that upgrading the beacon affects all accounts simultaneously
    /// @dev This is the core functionality of the beacon proxy pattern:
    ///      1. Create multiple accounts using the factory
    ///      2. Verify they all use the original implementation
    ///      3. Deploy a new upgraded implementation
    ///      4. Upgrade the beacon to point to the new implementation
    ///      5. Verify all existing accounts now use the upgraded implementation
    /// @dev This test ensures that upgrades are atomic and affect all accounts at once,
    ///      which is critical for maintaining consistency across the protocol
    function test_BeaconUpgradeAffectsAllAccounts() public {
        // Step 1: Create multiple accounts with different token IDs
        vm.startPrank(user1);
        labNft.mint(user1); // tokenId 0
        labNft.mint(user1); // tokenId 1
        labNft.mint(user1); // tokenId 2
        vm.stopPrank();

        address account1 = _createAccount(bytes32(0), 0);
        address account2 = _createAccount(bytes32(0), 1);
        address account3 = _createAccount(bytes32(0), 2);

        // Step 2: Verify all accounts use the original implementation
        // We can verify this by checking that the original implementation's functions work
        assertEq(Modular_OnChainLab(payable(account1)).owner(), user1);
        assertEq(Modular_OnChainLab(payable(account2)).owner(), user1);
        assertEq(Modular_OnChainLab(payable(account3)).owner(), user1);

        // Step 3: Deploy the upgraded implementation
        vm.startPrank(deployer);
        address entryPointAddress = address(entryPoint);
        IEntryPoint entryPointInterface = IEntryPoint(entryPointAddress);
        MockUpgradedOnChainLab upgradedImplementation =
            new MockUpgradedOnChainLab(entryPointInterface, address(rootValidator));

        // Step 4: Upgrade the beacon to point to the new implementation
        // Only the beacon owner (deployer) can perform this upgrade
        UpgradeableBeacon(address(onChainLabBeacon)).upgradeTo(address(upgradedImplementation));
        vm.stopPrank();

        // Step 5: Verify all accounts now use the upgraded implementation
        // The upgraded implementation has a new function getVersion() that doesn't exist in the original
        // We can call it via the accounts to verify they're using the upgraded code
        string memory version1 = MockUpgradedOnChainLab(payable(account1)).getVersion();
        string memory version2 = MockUpgradedOnChainLab(payable(account2)).getVersion();
        string memory version3 = MockUpgradedOnChainLab(payable(account3)).getVersion();

        assertEq(version1, "v2.0.0-upgraded", "Account1 should use upgraded implementation");
        assertEq(version2, "v2.0.0-upgraded", "Account2 should use upgraded implementation");
        assertEq(version3, "v2.0.0-upgraded", "Account3 should use upgraded implementation");

        // Step 6: Verify that existing functionality still works (backward compatibility)
        // The upgraded implementation should maintain all original functionality
        assertEq(Modular_OnChainLab(payable(account1)).owner(), user1, "Ownership should be preserved after upgrade");
        assertEq(Modular_OnChainLab(payable(account1)).state(), 0, "State should be preserved after upgrade");

        // Step 7: Verify new functionality works
        // Execute a function to trigger the upgraded execute() which increments upgradeVersion
        // Note: upgradeVersion is a new storage variable, so it starts at 0 (uninitialized) in the account proxy's storage.
        // The constructor sets it to 2 in the upgraded implementation's own storage, but that doesn't affect
        // the account proxy's storage when delegatecalling. So after one execute(), it goes from 0 to 1.
        vm.startPrank(user1);
        vm.deal(account1, 1 ether);

        // Verify upgradeVersion starts at 0 (uninitialized new storage variable)
        uint256 initialUpgradeVersion = MockUpgradedOnChainLab(payable(account1)).upgradeVersion();
        assertEq(initialUpgradeVersion, 0, "Upgrade version should start at 0 (uninitialized)");

        bytes memory data = abi.encodeWithSelector(MockCallContract.flipSwitch.selector);
        Modular_OnChainLab(payable(account1)).execute(address(mockCallContract), 1 wei, data, 0);
        vm.stopPrank();

        // Check that upgradeVersion was incremented (new functionality)
        // After execute(), upgradeVersion should be 1 (0 + 1)
        uint256 upgradeVersion = MockUpgradedOnChainLab(payable(account1)).upgradeVersion();
        assertEq(upgradeVersion, 1, "Upgrade version should be incremented from 0 to 1 by upgraded execute()");
    }

    /// @notice Tests that only the beacon owner can upgrade the implementation
    /// @dev This is a critical security test to ensure unauthorized upgrades are prevented
    ///      The beacon uses OpenZeppelin's Ownable pattern, so only the owner can call upgradeTo()
    function test_OnlyBeaconOwnerCanUpgrade() public {
        // Deploy upgraded implementation
        vm.startPrank(deployer);
        address entryPointAddress = address(entryPoint);
        IEntryPoint entryPointInterface = IEntryPoint(entryPointAddress);
        MockUpgradedOnChainLab upgradedImplementation =
            new MockUpgradedOnChainLab(entryPointInterface, address(rootValidator));
        vm.stopPrank();

        // Try to upgrade as a non-owner (user1) - should revert
        vm.startPrank(user1);
        vm.expectRevert(); // OpenZeppelin's Ownable will revert with "Ownable: caller is not the owner"
        UpgradeableBeacon(address(onChainLabBeacon)).upgradeTo(address(upgradedImplementation));
        vm.stopPrank();

        // Verify the upgrade didn't happen - beacon should still point to original implementation
        address currentImplementation = UpgradeableBeacon(address(onChainLabBeacon)).implementation();
        assertEq(
            currentImplementation,
            address(modularOnChainLabImplementation),
            "Beacon should still point to original implementation after failed upgrade attempt"
        );
    }

    /// @notice Tests that the router correctly delegates to the beacon's implementation
    /// @dev This verifies the routing mechanism works correctly:
    ///      Router -> Beacon -> Implementation
    ///      The router should always return the current implementation from the beacon
    function test_RouterDelegatesToBeaconImplementation() public {
        // Step 1: Verify router returns the original implementation
        address routerImpl = onChainLabRouter.implementation();
        address beaconImpl = UpgradeableBeacon(address(onChainLabBeacon)).implementation();
        assertEq(routerImpl, beaconImpl, "Router should return beacon's implementation");
        assertEq(
            routerImpl,
            address(modularOnChainLabImplementation),
            "Router should return original implementation initially"
        );

        // Step 2: Upgrade the beacon
        vm.startPrank(deployer);
        address entryPointAddress = address(entryPoint);
        IEntryPoint entryPointInterface = IEntryPoint(entryPointAddress);
        MockUpgradedOnChainLab upgradedImplementation =
            new MockUpgradedOnChainLab(entryPointInterface, address(rootValidator));
        UpgradeableBeacon(address(onChainLabBeacon)).upgradeTo(address(upgradedImplementation));
        vm.stopPrank();

        // Step 3: Verify router now returns the upgraded implementation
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

    // ============================================================================
    // FACTORY IDEMPOTENCY TESTS
    // ============================================================================

    /// @notice Tests that calling createAccount multiple times with the same parameters returns the same address
    /// @dev This is critical for idempotency - users should be able to safely call createAccount multiple times
    ///      without creating duplicate accounts. The factory should return the existing account address if it already exists.
    /// @dev This test verifies that the ERC6551Registry's createAccount is idempotent (which it should be)
    function test_FactoryCreateAccountIsIdempotent() public {
        vm.startPrank(user1);
        labNft.mint(user1); // tokenId 0
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        uint256 tokenId = 0;

        // First call to createAccount
        vm.startPrank(deployer);
        address account1 = onChainLabFactory.createAccount(address(labNft), tokenId, salt);
        vm.stopPrank();

        // Second call with identical parameters
        vm.startPrank(deployer);
        address account2 = onChainLabFactory.createAccount(address(labNft), tokenId, salt);
        vm.stopPrank();

        // Third call with identical parameters
        vm.startPrank(deployer);
        address account3 = onChainLabFactory.createAccount(address(labNft), tokenId, salt);
        vm.stopPrank();

        // All calls should return the same address
        assertEq(account1, account2, "Second call should return same address as first");
        assertEq(account2, account3, "Third call should return same address as second");
        assertEq(account1, account3, "All calls should return the same address");

        // Verify the account is still functional
        assertEq(
            Modular_OnChainLab(payable(account1)).owner(),
            user1,
            "Account should still be functional after multiple createAccount calls"
        );
    }

    // ============================================================================
    // ROUTER INTROSPECTION TESTS
    // ============================================================================

    /// @notice Tests that router.implementation() returns the correct implementation address
    /// @dev This is an introspection function that allows off-chain tools to query which implementation is active
    ///      It should always return the current implementation from the beacon
    function test_RouterReturnsCorrectImplementation() public {
        // Test with original implementation
        address routerImpl = onChainLabRouter.implementation();
        address beaconImpl = UpgradeableBeacon(address(onChainLabBeacon)).implementation();
        assertEq(routerImpl, beaconImpl, "Router implementation should match beacon implementation");
        assertEq(routerImpl, address(modularOnChainLabImplementation), "Router should return original implementation");

        // Test after upgrade
        vm.startPrank(deployer);
        address entryPointAddress = address(entryPoint);
        IEntryPoint entryPointInterface = IEntryPoint(entryPointAddress);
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

    /// @notice Tests that router.beacon() returns the correct beacon address
    /// @dev This is an introspection function that allows off-chain tools to query which beacon is being used
    function test_RouterReturnsCorrectBeacon() public {
        address routerBeacon = onChainLabRouter.beacon();
        assertEq(routerBeacon, address(onChainLabBeacon), "Router should return the correct beacon address");
    }

    // ============================================================================
    // BEACON OWNERSHIP TRANSFER TESTS
    // ============================================================================

    /// @notice Tests that beacon ownership can be transferred
    /// @dev This is important for governance scenarios where ownership needs to be transferred to a multisig/timelock
    ///      The beacon uses OpenZeppelin's Ownable which supports ownership transfer
    function test_BeaconOwnershipCanBeTransferred() public {
        address newOwner = makeAddr("NewOwner");

        // Verify deployer is the current owner
        address currentOwner = UpgradeableBeacon(address(onChainLabBeacon)).owner();
        assertEq(currentOwner, deployer, "Deployer should be the initial beacon owner");

        // Transfer ownership to new owner
        vm.startPrank(deployer);
        UpgradeableBeacon(address(onChainLabBeacon)).transferOwnership(newOwner);
        vm.stopPrank();

        // Verify ownership was transferred
        address updatedOwner = UpgradeableBeacon(address(onChainLabBeacon)).owner();
        assertEq(updatedOwner, newOwner, "Beacon ownership should be transferred to new owner");

        // Verify new owner can upgrade
        vm.startPrank(newOwner);
        address entryPointAddress = address(entryPoint);
        IEntryPoint entryPointInterface = IEntryPoint(entryPointAddress);
        MockUpgradedOnChainLab upgradedImplementation =
            new MockUpgradedOnChainLab(entryPointInterface, address(rootValidator));
        UpgradeableBeacon(address(onChainLabBeacon)).upgradeTo(address(upgradedImplementation));
        vm.stopPrank();

        // Verify upgrade succeeded
        address finalImpl = UpgradeableBeacon(address(onChainLabBeacon)).implementation();
        assertEq(finalImpl, address(upgradedImplementation), "New owner should be able to upgrade the beacon");

        // Verify old owner can no longer upgrade
        vm.startPrank(deployer);
        MockUpgradedOnChainLab anotherUpgrade = new MockUpgradedOnChainLab(entryPointInterface, address(rootValidator));
        vm.expectRevert(); // Should revert because deployer is no longer owner
        UpgradeableBeacon(address(onChainLabBeacon)).upgradeTo(address(anotherUpgrade));
        vm.stopPrank();
    }

    // ============================================
    // Gas Comparison Tests - Upgradable Pattern
    // ============================================
    // These tests measure gas costs for the upgradable beacon proxy pattern.
    // They mirror the tests in Modular_OnChainLab.t.sol to enable direct comparison.
    // The upgradable pattern adds overhead due to:
    // 1. Factory contract calls (additional external call)
    // 2. Router delegatecall overhead (extra indirection layer)
    // 3. Beacon implementation lookup (storage read for upgradeability)

    /// @notice Measures gas cost for account creation (deployment) in the upgradable pattern
    /// @dev Uses Foundry's snapshot gas functionality to accurately measure gas consumption.
    ///      This measures the cost of deploying via OnChainLabFactory, which includes:
    ///      - Factory contract call overhead
    ///      - Registry.createAccount() call
    ///      - Automatic initialization (combined with creation)
    ///      Expected to be higher than standard pattern due to factory and router overhead.
    function test_Gas_AccountCreation() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        uint256 tokenId = 0;

        // Start gas snapshot for account creation
        vm.startSnapshotGas("Upgradable_AccountCreation");

        // Create account via factory (upgradable pattern - includes initialization)
        address account = _createAccount(salt, tokenId);

        // Stop gas snapshot and capture gas used
        uint256 gasUsed = vm.stopSnapshotGas("Upgradable_AccountCreation");

        // Verify account was created successfully
        assertTrue(account != address(0), "Account should be created");
        assertTrue(rootValidator.isInitialized(account), "Account should be initialized");

        // Log gas usage for comparison (visible in forge test output with -vv)
        // Compare with Standard_AccountCreation from Modular_OnChainLab.t.sol
    }

    /// @notice Measures gas cost for account initialization in the upgradable pattern
    /// @dev In the upgradable pattern, initialization happens automatically during account creation
    ///      via the factory. This test measures the cost of a second initialization attempt
    ///      (which should be idempotent and skip actual initialization).
    ///      Note: This is primarily for comparison completeness - in practice, initialization
    ///      is always combined with creation in the factory pattern.
    function test_Gas_AccountInitialization() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        uint256 tokenId = 0;

        // Create account first (factory automatically initializes)
        address account = _createAccount(salt, tokenId);
        assertTrue(rootValidator.isInitialized(account), "Account should already be initialized");

        // Start gas snapshot for idempotent initialization check
        vm.startSnapshotGas("Upgradable_AccountInitialization");

        // Attempt to initialize (should be idempotent - factory checks and skips)
        // Note: In factory pattern, this would be a no-op, but we measure the check overhead
        _initializeAccount(account);

        // Stop gas snapshot and capture gas used
        uint256 gasUsed = vm.stopSnapshotGas("Upgradable_AccountInitialization");
    }

    /// @notice Measures gas cost for account creation + initialization combined in upgradable pattern
    /// @dev This measures the total cost of creating and initializing an account via factory.
    ///      In the upgradable pattern, these are always combined (factory handles both atomically).
    ///      This is the most accurate comparison point with the standard pattern's combined operation.
    function test_Gas_AccountCreationAndInitialization() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        uint256 tokenId = 0;

        // Start gas snapshot for combined operation
        vm.startSnapshotGas("Upgradable_AccountCreationAndInit");

        // Create account via factory (automatically initializes)
        address account = _createAccount(salt, tokenId);

        // Stop gas snapshot and capture gas used
        uint256 gasUsed = vm.stopSnapshotGas("Upgradable_AccountCreationAndInit");

        // Verify account is created and initialized
        assertTrue(account != address(0), "Account should be created");
        assertTrue(rootValidator.isInitialized(account), "Account should be initialized");
    }

    /// @notice Measures gas cost for simple view function calls (owner, state) in upgradable pattern
    /// @dev View functions go through the router delegatecall, adding one layer of indirection.
    ///      This test helps quantify the overhead of the router pattern for read operations.
    ///      Multiple calls are made to get average gas cost per call.
    function test_Gas_ViewFunctionCalls() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        address account = _createAccount(salt, 0);
        Modular_OnChainLab accountContract = Modular_OnChainLab(payable(account));

        // Measure gas for owner() call (goes through router -> beacon -> implementation)
        vm.startSnapshotGas("Upgradable_OwnerCall");
        address owner = accountContract.owner();
        uint256 ownerGas = vm.stopSnapshotGas("Upgradable_OwnerCall");

        assertEq(owner, user1, "Owner should be user1");

        // Measure gas for state() call
        vm.startSnapshotGas("Upgradable_StateCall");
        uint256 state = accountContract.state();
        uint256 stateGas = vm.stopSnapshotGas("Upgradable_StateCall");

        assertEq(state, 0, "Initial state should be 0");

        // Measure gas for rootValidator() call
        vm.startSnapshotGas("Upgradable_RootValidatorCall");
        accountContract.rootValidator();
        uint256 rootValidatorGas = vm.stopSnapshotGas("Upgradable_RootValidatorCall");
    }

    /// @notice Measures gas cost for direct execute() call in upgradable pattern
    /// @dev This measures the cost of executing a simple external call through the account.
    ///      The call goes through: Account -> Router (delegatecall) -> Beacon (implementation lookup) -> Implementation
    ///      This adds overhead compared to standard pattern due to router and beacon indirection.
    function test_Gas_DirectExecute() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        address account = _createAccount(salt, 0);
        Modular_OnChainLab accountContract = Modular_OnChainLab(payable(account));

        // Fund account for execution
        vm.deal(account, 1 ether);

        // Prepare call data
        bytes memory callData = abi.encodeWithSelector(MockCallContract.flipSwitch.selector);

        // Measure gas for execute call (goes through router -> beacon -> implementation)
        vm.startSnapshotGas("Upgradable_DirectExecute");

        vm.prank(user1);
        accountContract.execute(address(mockCallContract), 1 wei, callData, 0);

        uint256 executeGas = vm.stopSnapshotGas("Upgradable_DirectExecute");

        // Verify execution succeeded
        assertTrue(mockCallContract.switchIsOn(), "Switch should be flipped");
        assertEq(accountContract.state(), 1, "State should be incremented");
    }

    /// @notice Measures gas cost for UserOperation execution in upgradable pattern
    /// @dev This measures the full ERC-4337 UserOperation flow including signature verification,
    ///      EntryPoint handling, and execution. The upgradable pattern adds router/beacon overhead
    ///      to each call, which accumulates in the full UserOperation flow.
    ///      This is the most realistic gas measurement for typical account usage patterns.
    function test_Gas_UserOperationExecution() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        address account = _createAccount(salt, 0);

        // Fund account
        vm.deal(account, 1 ether);

        // Prepare UserOperation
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

        // Sign UserOperation
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash);
        userOp.signature = abi.encodePacked(r, s, v);

        // Fund bundler and deposit to EntryPoint
        vm.deal(bundler, 1 ether);
        vm.startPrank(bundler);
        entryPoint.depositTo{value: 1 ether}(payable(account));

        // Measure gas for UserOperation execution
        vm.startSnapshotGas("Upgradable_UserOpExecution");

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        entryPoint.handleOps(ops, payable(deployer));

        uint256 userOpGas = vm.stopSnapshotGas("Upgradable_UserOpExecution");
        vm.stopPrank();

        // Verify execution succeeded
        assertTrue(mockCallContract.switchIsOn(), "Switch should be flipped");
    }

    /// @notice Measures gas cost for router delegatecall overhead specifically
    /// @dev This test isolates the overhead of the router pattern by measuring the difference
    ///      between a direct call and a call through the router. Useful for understanding
    ///      the cost of upgradeability indirection.
    function test_Gas_RouterOverhead() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        address account = _createAccount(salt, 0);
        Modular_OnChainLab accountContract = Modular_OnChainLab(payable(account));

        // Measure gas for owner() call through router
        vm.startSnapshotGas("Upgradable_RouterOwnerCall");
        address owner = accountContract.owner();
        uint256 routerGas = vm.stopSnapshotGas("Upgradable_RouterOwnerCall");

        assertEq(owner, user1, "Owner should be user1");

        // Note: Direct comparison would require access to implementation contract,
        // but the router overhead is captured in the difference between upgradable
        // and standard pattern tests.
    }
}
