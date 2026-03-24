// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {OnChainLabTestSetup} from "test/base/OnChainLabTestSetup.sol";
import {Vm} from "forge-std-1.12.0/src/Vm.sol";

import {OnChainLab} from "src/OnChainLab.sol";
import {ExecLib} from "src/utils/ExecLib.sol";
import {ExecMode} from "src/types/Types.sol";
import {CALLTYPE_SINGLE, EXECTYPE_DEFAULT} from "src/types/Constants.sol";
import {PackedUserOperation} from "src/interfaces/PackedUserOperation.sol";
import {MockCallContract} from "test/mock/MockCallContract.sol";
import {MockPaymaster} from "test/mock/MockPaymaster.sol";

/// @title PaymasterTest
/// @notice Validates the UserOp flow with a paymaster present,
///         including signature validity, execution, and underfunded paymaster rejection.
contract PaymasterTest is OnChainLabTestSetup {
    MockPaymaster internal mockPaymaster;

    // Common gas parameters.
    bytes32 internal constant ACCOUNT_GAS_LIMITS = bytes32((uint256(1500000) << 128) | uint256(1000000));
    bytes32 internal constant GAS_FEES = bytes32((uint256(1e9) << 128) | uint256(20e9));

    function setUp() public override {
        super.setUp();
        vm.startPrank(deployer);
        mockPaymaster = new MockPaymaster(entryPoint);
        vm.stopPrank();
    }

    // ============================================================================
    // HELPERS
    // ============================================================================

    /// @dev Encodes paymasterAndData: paymaster(20) || verificationGasLimit(16) || postOpGasLimit(16).
    function _encodePaymasterAndData(address paymaster, uint128 verificationGas, uint128 postOpGas)
        internal
        pure
        returns (bytes memory)
    {
        return abi.encodePacked(paymaster, verificationGas, postOpGas);
    }

    /// @dev Builds a UserOp with the given callData and paymasterAndData. Signs with user1.
    function _buildSignedUserOp(address account, bytes memory callData, bytes memory paymasterAndData)
        internal
        view
        returns (PackedUserOperation memory userOp, bytes32 userOpHash)
    {
        uint256 nonce = entryPoint.getNonce(payable(account), 0);
        userOp = PackedUserOperation({
            sender: account,
            nonce: nonce,
            initCode: bytes(""),
            callData: callData,
            accountGasLimits: ACCOUNT_GAS_LIMITS,
            preVerificationGas: 50000,
            gasFees: GAS_FEES,
            paymasterAndData: paymasterAndData,
            signature: bytes("")
        });
        userOpHash = entryPoint.getUserOpHash(userOp);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash);
        userOp.signature = abi.encodePacked(r, s, v);
    }

    /// @dev Submit a UserOp via EntryPoint and return userOpHash. Does NOT deposit for the account.
    function _submitUserOp(PackedUserOperation memory userOp) internal returns (bytes32 userOpHash) {
        userOpHash = entryPoint.getUserOpHash(userOp);
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;

        vm.startPrank(bundler);
        vm.deal(bundler, 1 ether);
        vm.recordLogs();
        entryPoint.handleOps(ops, payable(deployer));
        vm.stopPrank();
    }

    // ============================================================================
    // PAYMASTER TESTS
    // ============================================================================

    /// @notice Validates that a UserOp with a funded paymaster succeeds.
    /// @dev The account has NO EntryPoint deposit — the paymaster sponsors all gas.
    function test_ValidateUserOp_WithPaymaster_Succeeds() public {
        initializeRootValidator();
        // Do NOT deposit for the account — paymaster pays.

        // Fund the paymaster's EntryPoint deposit.
        vm.deal(address(mockPaymaster), 2 ether);
        mockPaymaster.deposit{value: 2 ether}();

        // Build a no-op execute callData (send 0 ETH to deployer with empty data).
        bytes memory callData =
            abi.encodeWithSelector(bytes4(keccak256("execute(address,uint256,bytes)")), deployer, 0, bytes(""));
        bytes memory paymasterAndData = _encodePaymasterAndData(address(mockPaymaster), 200000, 50000);

        (PackedUserOperation memory userOp, bytes32 userOpHash) =
            _buildSignedUserOp(accountProxy, callData, paymasterAndData);
        _submitUserOp(userOp);

        // Check UserOp succeeded and paymaster was recorded in the event.
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 userOpEventSig = keccak256("UserOperationEvent(bytes32,address,address,uint256,bool,uint256,uint256)");
        bool foundEvent;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length >= 4 && logs[i].topics[0] == userOpEventSig && logs[i].topics[1] == userOpHash) {
                address emittedPaymaster = address(uint160(uint256(logs[i].topics[3])));
                assertEq(emittedPaymaster, address(mockPaymaster), "Paymaster should be recorded in event");
                (, bool success,,) = abi.decode(logs[i].data, (uint256, bool, uint256, uint256));
                assertTrue(success, "UserOp should succeed with paymaster");
                foundEvent = true;
                break;
            }
        }
        assertTrue(foundEvent, "UserOperationEvent not found");
    }

    /// @notice Verifies signature validation works correctly when paymasterAndData changes the userOpHash.
    /// @dev The userOpHash from EntryPoint includes paymasterAndData. Signing that hash must succeed.
    function test_ValidateUserOp_WithPaymaster_SignatureStillValid() public {
        initializeRootValidator();

        vm.deal(address(mockPaymaster), 2 ether);
        mockPaymaster.deposit{value: 2 ether}();

        bytes memory callData =
            abi.encodeWithSelector(bytes4(keccak256("execute(address,uint256,bytes)")), deployer, 0, bytes(""));
        bytes memory paymasterAndData = _encodePaymasterAndData(address(mockPaymaster), 200000, 50000);

        // Build and sign the UserOp — the signature covers the full hash including paymasterAndData.
        (PackedUserOperation memory userOp, bytes32 userOpHash) =
            _buildSignedUserOp(accountProxy, callData, paymasterAndData);

        // Verify the hash includes paymasterAndData by computing a no-paymaster hash separately.
        // Note: We must NOT mutate the userOp struct — Solidity memory structs are reference types.
        PackedUserOperation memory noPaymasterOp = PackedUserOperation({
            sender: userOp.sender,
            nonce: userOp.nonce,
            initCode: userOp.initCode,
            callData: userOp.callData,
            accountGasLimits: userOp.accountGasLimits,
            preVerificationGas: userOp.preVerificationGas,
            gasFees: userOp.gasFees,
            paymasterAndData: bytes(""),
            signature: userOp.signature
        });
        bytes32 noPaymasterHash = entryPoint.getUserOpHash(noPaymasterOp);
        assertTrue(userOpHash != noPaymasterHash, "Hash should differ with/without paymaster");

        // Submit the paymaster-signed UserOp — should succeed because we signed the correct hash.
        _submitUserOp(userOp);
        _assertUserOpSucceeded(userOpHash);
    }

    /// @notice Verifies that a paymaster-sponsored UserOp can execute state-changing calls.
    function test_ValidateUserOp_WithPaymaster_ExecuteSucceeds() public {
        initializeRootValidator();
        vm.deal(accountProxy, 1 ether); // Account needs ETH for the flipSwitch value transfer.

        vm.deal(address(mockPaymaster), 2 ether);
        mockPaymaster.deposit{value: 2 ether}();

        bytes memory callData = abi.encodeWithSelector(
            bytes4(keccak256("execute(address,uint256,bytes)")),
            address(mockCallContract),
            1 wei,
            abi.encodeWithSelector(MockCallContract.flipSwitch.selector)
        );
        bytes memory paymasterAndData = _encodePaymasterAndData(address(mockPaymaster), 200000, 50000);

        (PackedUserOperation memory userOp, bytes32 userOpHash) =
            _buildSignedUserOp(accountProxy, callData, paymasterAndData);
        _submitUserOp(userOp);
        _assertUserOpSucceeded(userOpHash);

        assertTrue(mockCallContract.switchIsOn(), "flipSwitch should have been called");
    }

    /// @notice Verifies that handleOps reverts when the paymaster has insufficient EntryPoint deposit.
    function test_RevertWhen_PaymasterUnderfunded() public {
        initializeRootValidator();

        // Do NOT deposit ETH for the paymaster.
        bytes memory callData =
            abi.encodeWithSelector(bytes4(keccak256("execute(address,uint256,bytes)")), deployer, 0, bytes(""));
        bytes memory paymasterAndData = _encodePaymasterAndData(address(mockPaymaster), 200000, 50000);

        (PackedUserOperation memory userOp,) = _buildSignedUserOp(accountProxy, callData, paymasterAndData);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;

        // handleOps should revert because the paymaster can't cover the gas.
        vm.startPrank(bundler);
        vm.deal(bundler, 1 ether);
        vm.expectRevert();
        entryPoint.handleOps(ops, payable(deployer));
        vm.stopPrank();
    }

    /// @notice Verifies that when a paymaster is present, the account receives missingAccountFunds == 0.
    /// @dev When a paymaster sponsors gas, the EntryPoint does not request funds from the account.
    ///      We verify this implicitly: the account has zero EntryPoint deposit, yet the UserOp succeeds.
    function test_ValidateUserOp_WithPaymaster_MissingAccountFundsIsZero() public {
        initializeRootValidator();
        // Account has NO EntryPoint deposit.

        vm.deal(address(mockPaymaster), 2 ether);
        mockPaymaster.deposit{value: 2 ether}();

        // Verify account has zero EntryPoint deposit.
        assertEq(entryPoint.balanceOf(payable(accountProxy)), 0, "Account should have zero EP deposit");

        bytes memory callData =
            abi.encodeWithSelector(bytes4(keccak256("execute(address,uint256,bytes)")), deployer, 0, bytes(""));
        bytes memory paymasterAndData = _encodePaymasterAndData(address(mockPaymaster), 200000, 50000);

        (PackedUserOperation memory userOp, bytes32 userOpHash) =
            _buildSignedUserOp(accountProxy, callData, paymasterAndData);
        _submitUserOp(userOp);
        _assertUserOpSucceeded(userOpHash);

        // If missingAccountFunds were non-zero and the account had no funds, the UserOp would fail.
        // The fact that it succeeds proves missingAccountFunds == 0 when a paymaster is present.
    }
}
