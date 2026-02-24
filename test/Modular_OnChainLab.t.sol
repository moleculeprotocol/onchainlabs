// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {OnChainLabTestBase} from "test/base/OnChainLabTestBase.sol";
import {Modular_OnChainLab} from "src/Modular_OnChainLab.sol";
import {MockCallContract} from "./mock/MockCallContract.sol";
import {PackedUserOperation} from "src/interfaces/PackedUserOperation.sol";

/// @title Modular_OnChainLabTest
/// @notice This test suite tests the Modular_OnChainLab contract WITHOUT the upgradable Beacon Router pattern.
/// This is present so that gas cost comparissons can be made between the two patterns.
contract Modular_OnChainLabTest is OnChainLabTestBase {
    function setUp() public override {
        super.setUp();
    }

    // ============================================
    // Gas Comparison Tests - Standard Pattern
    // ============================================
    // These tests measure gas costs for the standard (non-upgradable) pattern.
    // They are designed to be compared with equivalent tests in Modular_Upgradable_OnChainLab.t.sol
    // to quantify the gas overhead of the upgradable beacon proxy pattern.

    /// @notice Measures gas cost for account creation (deployment) in the standard pattern
    /// @dev Uses Foundry's snapshot gas functionality to accurately measure gas consumption.
    ///      This measures the cost of deploying a minimal proxy via ERC6551Registry.
    ///      Expected to be lower than the upgradable pattern since it doesn't involve factory overhead.
    function test_Gas_AccountCreation() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        uint256 tokenId = 0;

        // Start gas snapshot for account creation
        vm.startSnapshotGas("Standard_AccountCreation");

        // Create account via direct registry call (standard pattern)
        address account = _createAccount(salt, tokenId);

        // Stop gas snapshot and capture gas used
        uint256 gasUsed = vm.stopSnapshotGas("Standard_AccountCreation");

        // Verify account was created successfully
        assertTrue(account != address(0), "Account should be created");

        // Log gas usage for comparison (visible in forge test output with -vv)
        // The upgradable pattern test will measure the same operation for comparison
    }

    /// @notice Measures gas cost for account initialization in the standard pattern
    /// @dev Initialization includes setting up the root validator and installing validation modules.
    ///      This is a separate operation from account creation in the standard pattern.
    function test_Gas_AccountInitialization() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        uint256 tokenId = 0;

        // Create account first (not measured)
        address account = _createAccount(salt, tokenId);

        // Start gas snapshot for initialization
        vm.startSnapshotGas("Standard_AccountInitialization");

        // Initialize account (standard pattern - factory-gated initialization)
        _initializeAccount(account);

        // Stop gas snapshot and capture gas used
        uint256 gasUsed = vm.stopSnapshotGas("Standard_AccountInitialization");

        // Verify initialization succeeded
        assertTrue(rootValidator.isInitialized(account), "Account should be initialized");
    }

    /// @notice Measures gas cost for account creation + initialization combined in standard pattern
    /// @dev This measures the total cost of creating and initializing an account in one operation.
    ///      Useful for comparing against factory pattern which does both atomically.
    function test_Gas_AccountCreationAndInitialization() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        uint256 tokenId = 0;

        // Start gas snapshot for combined operation
        vm.startSnapshotGas("Standard_AccountCreationAndInit");

        // Create and initialize account (initialization routed through factory)
        address account = _createAndInitializeAccount(salt, tokenId, true);

        // Stop gas snapshot and capture gas used
        uint256 gasUsed = vm.stopSnapshotGas("Standard_AccountCreationAndInit");

        // Verify account is created and initialized
        assertTrue(account != address(0), "Account should be created");
        assertTrue(rootValidator.isInitialized(account), "Account should be initialized");
    }

    /// @notice Measures gas cost for simple view function calls (owner, state) in standard pattern
    /// @dev View functions should have minimal overhead. This test helps identify any proxy overhead.
    ///      Multiple calls are made to get average gas cost per call.
    function test_Gas_ViewFunctionCalls() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        address account = _createAndInitializeAccount(salt, 0, true);
        Modular_OnChainLab accountContract = Modular_OnChainLab(payable(account));

        // Measure gas for owner() call
        vm.startSnapshotGas("Standard_OwnerCall");
        address owner = accountContract.owner();
        uint256 ownerGas = vm.stopSnapshotGas("Standard_OwnerCall");

        assertEq(owner, user1, "Owner should be user1");

        // Measure gas for state() call
        vm.startSnapshotGas("Standard_StateCall");
        uint256 state = accountContract.state();
        uint256 stateGas = vm.stopSnapshotGas("Standard_StateCall");

        assertEq(state, 0, "Initial state should be 0");

        // Measure gas for rootValidator() call
        vm.startSnapshotGas("Standard_RootValidatorCall");
        accountContract.rootValidator();
        uint256 rootValidatorGas = vm.stopSnapshotGas("Standard_RootValidatorCall");
    }

    /// @notice Measures gas cost for direct execute() call in standard pattern
    /// @dev This measures the cost of executing a simple external call through the account.
    ///      Does not include UserOperation overhead (signature verification, EntryPoint, etc.)
    function test_Gas_DirectExecute() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        address account = _createAndInitializeAccount(salt, 0, true);
        Modular_OnChainLab accountContract = Modular_OnChainLab(payable(account));

        // Fund account for execution
        vm.deal(account, 1 ether);

        // Prepare call data
        bytes memory callData = abi.encodeWithSelector(MockCallContract.flipSwitch.selector);

        // Measure gas for execute call
        vm.startSnapshotGas("Standard_DirectExecute");

        vm.prank(user1);
        accountContract.execute(address(mockCallContract), 1 wei, callData, 0);

        uint256 executeGas = vm.stopSnapshotGas("Standard_DirectExecute");

        // Verify execution succeeded
        assertTrue(mockCallContract.switchIsOn(), "Switch should be flipped");
        assertEq(accountContract.state(), 1, "State should be incremented");
    }

    /// @notice Measures gas cost for UserOperation execution in standard pattern
    /// @dev This measures the full ERC-4337 UserOperation flow including signature verification,
    ///      EntryPoint handling, and execution. This is the most realistic gas measurement for
    ///      typical account usage patterns.
    function test_Gas_UserOperationExecution() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        bytes32 salt = bytes32(0);
        address account = _createAndInitializeAccount(salt, 0, true);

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
        vm.startSnapshotGas("Standard_UserOpExecution");

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        entryPoint.handleOps(ops, payable(deployer));

        uint256 userOpGas = vm.stopSnapshotGas("Standard_UserOpExecution");
        vm.stopPrank();

        // Verify execution succeeded
        assertTrue(mockCallContract.switchIsOn(), "Switch should be flipped");
    }
}
