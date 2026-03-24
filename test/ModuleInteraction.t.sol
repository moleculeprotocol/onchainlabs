// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {OnChainLabTestSetup} from "test/base/OnChainLabTestSetup.sol";
import {Vm} from "forge-std-1.12.0/src/Vm.sol";

import {OnChainLab} from "src/OnChainLab.sol";
import {ExecLib} from "src/utils/ExecLib.sol";
import {ExecMode, CallType, CallerPolicy} from "src/types/Types.sol";
import {CALLTYPE_SINGLE, MODULE_TYPE_EXECUTOR, MODULE_TYPE_FALLBACK} from "src/types/Constants.sol";
import {InstallExecutorData, InstallFallbackData} from "src/types/Structs.sol";
import {PackedUserOperation} from "src/interfaces/PackedUserOperation.sol";
import {IERC7579Account} from "src/interfaces/IERC7579Account.sol";
import {MockCallContract} from "test/mock/MockCallContract.sol";
import {MockExecutor} from "test/mock/MockExecutor.sol";
import {MockFallback} from "test/mock/MockFallback.sol";

/// @title ModuleInteractionTest
/// @notice executor + fallback interaction tests.
///         Uses its own install helpers to avoid balance assertion conflicts in OnChainLabTestBase.
contract ModuleInteractionTest is OnChainLabTestSetup {
    bytes32 internal constant ACCOUNT_GAS_LIMITS = bytes32((uint256(1500000) << 128) | uint256(1000000));
    bytes32 internal constant GAS_FEES = bytes32((uint256(1e9) << 128) | uint256(20e9));

    // ============================================================================
    // HELPERS
    // ============================================================================

    /// @dev Submits a signed UserOp. Deposits ETH to EntryPoint for the account.
    function _submitUserOp(address account, bytes memory callData) internal returns (bytes32 userOpHash) {
        uint256 nonce = entryPoint.getNonce(payable(account), 0);
        PackedUserOperation memory userOp = _createUserOp(account, nonce, callData, ACCOUNT_GAS_LIMITS, GAS_FEES);

        userOpHash = entryPoint.getUserOpHash(userOp);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash);
        userOp.signature = abi.encodePacked(r, s, v);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;

        vm.startPrank(bundler);
        vm.deal(bundler, 2 ether);
        entryPoint.depositTo{value: 1 ether}(payable(account));
        vm.recordLogs();
        entryPoint.handleOps(ops, payable(deployer));
        vm.stopPrank();
    }

    function _installExecutorModule(address account) internal {
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);
        bytes memory initData = abi.encode(InstallExecutorData({executorData: abi.encodePacked("executorData")}));
        bytes memory callData = abi.encodeWithSelector(
            bytes4(keccak256("installModule(uint256,address,bytes)")),
            MODULE_TYPE_EXECUTOR,
            address(mockExecutor),
            initData
        );
        bytes32 userOpHash = _submitUserOp(account, callData);
        _assertUserOpSucceeded(userOpHash);
    }

    function _installFallbackModule(address account) internal {
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);
        bytes memory initData = abi.encode(
            InstallFallbackData({
                selector: MockFallback.fallbackFunction.selector,
                callType: CALLTYPE_SINGLE,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                overwrite: false,
                selectorData: abi.encodePacked("fallbackData")
            })
        );
        bytes memory callData = abi.encodeWithSelector(
            bytes4(keccak256("installModule(uint256,address,bytes)")),
            MODULE_TYPE_FALLBACK,
            address(mockFallback),
            initData
        );
        bytes32 userOpHash = _submitUserOp(account, callData);
        _assertUserOpSucceeded(userOpHash);
    }

    // ============================================================================
    // EXECUTOR + FALLBACK INTERACTION TESTS
    // ============================================================================

    /// @notice Tests that both executor and fallback modules work independently when installed simultaneously.
    /// @dev Installs both, exercises the executor path (call external target) and verifies
    ///      the fallback path (via EntryPoint UserOp) both work on the same account.
    function test_ExecutorAndFallback_BothWorkWhenInstalled() public {
        initializeRootValidator();
        vm.deal(accountProxy, 1 ether);

        _installExecutorModule(accountProxy);
        _installFallbackModule(accountProxy);

        // Exercise executor path: executor calls executeFromExecutor targeting an external contract.
        ExecMode mode = ExecMode.wrap(bytes32(0));
        bytes memory data = ExecLib.encodeSingle(
            address(mockCallContract), 1 wei, abi.encodeWithSelector(MockCallContract.flipSwitch.selector)
        );
        address user2 = makeAddr("user2");
        vm.prank(user2);
        mockExecutor.sudoDoExec(IERC7579Account(accountProxy), mode, data);
        assertTrue(mockCallContract.switchIsOn(), "Executor path should work");

        // Exercise fallback path: call the fallback selector via EntryPoint UserOp.
        bytes memory fallbackCallData = abi.encodeWithSelector(MockFallback.fallbackFunction.selector, uint256(5));
        bytes32 userOpHash = _submitUserOp(accountProxy, fallbackCallData);
        _assertUserOpSucceeded(userOpHash);

        // Both paths exercised on the same account without interference.
    }

    /// @notice Tests that executor and fallback modules can be independently uninstalled.
    function test_ExecutorAndFallback_IndependentUninstall() public {
        initializeRootValidator();
        vm.deal(accountProxy, 1 ether);

        _installExecutorModule(accountProxy);
        _installFallbackModule(accountProxy);

        // Verify both are installed.
        assertTrue(
            OnChainLab(payable(accountProxy)).isModuleInstalled(MODULE_TYPE_EXECUTOR, address(mockExecutor), ""),
            "Executor should be installed"
        );
        assertTrue(
            OnChainLab(payable(accountProxy))
                .isModuleInstalled(
                    MODULE_TYPE_FALLBACK,
                    address(mockFallback),
                    abi.encodePacked(MockFallback.fallbackFunction.selector)
                ),
            "Fallback should be installed"
        );

        // Uninstall executor via UserOp.
        bytes memory uninstallCallData = abi.encodeWithSelector(
            bytes4(keccak256("uninstallModule(uint256,address,bytes)")),
            MODULE_TYPE_EXECUTOR,
            address(mockExecutor),
            bytes("")
        );
        bytes32 uninstallHash = _submitUserOp(accountProxy, uninstallCallData);
        _assertUserOpSucceeded(uninstallHash);

        // Executor should be uninstalled.
        assertFalse(
            OnChainLab(payable(accountProxy)).isModuleInstalled(MODULE_TYPE_EXECUTOR, address(mockExecutor), ""),
            "Executor should be uninstalled"
        );

        // Fallback should still be installed.
        assertTrue(
            OnChainLab(payable(accountProxy))
                .isModuleInstalled(
                    MODULE_TYPE_FALLBACK,
                    address(mockFallback),
                    abi.encodePacked(MockFallback.fallbackFunction.selector)
                ),
            "Fallback should still be installed after executor uninstall"
        );

        // Executor call should now revert (executor is no longer installed).
        ExecMode mode = ExecMode.wrap(bytes32(0));
        bytes memory data = ExecLib.encodeSingle(
            address(mockCallContract), 1 wei, abi.encodeWithSelector(MockCallContract.flipSwitch.selector)
        );
        vm.expectRevert();
        mockExecutor.sudoDoExec(IERC7579Account(accountProxy), mode, data);
    }
}
