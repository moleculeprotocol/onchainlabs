// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {RootValidator} from "src/modules/validator/RootValidator.sol";
import {IModule} from "src/interfaces/IERC7579Modules.sol";

/// @title RootValidatorTest
/// @notice Isolated unit tests for `RootValidator` lifecycle behavior — set-once install
///         and permanent (non-removable) binding.
/// @dev Extends `Test` directly: these tests do not need the full account stack
///      from `OnChainLabTestBase`, so no fork or factory deployment is required.
contract RootValidatorTest is Test {
    RootValidator internal validator;

    /// @notice Mirrors `RootValidator.RootValidatorRegistered` for emit assertions.
    event RootValidatorRegistered(address indexed onchainlab);

    function setUp() public {
        validator = new RootValidator();
    }

    // ============================================================================
    // HAPPY PATH
    // ============================================================================

    /// @notice First-install path stores the bound address and emits the lifecycle event.
    /// @dev Pranks as the bound account so `msg.sender == bytes20(_data[0:20])`,
    ///      matching the production install path where the account itself drives
    ///      the call into the validator.
    function test_OnInstall_StoresAccountAndEmitsEvent() public {
        address account = makeAddr("Account");

        vm.expectEmit(true, false, false, false, address(validator));
        emit RootValidatorRegistered(account);

        vm.prank(account);
        validator.onInstall(abi.encodePacked(account));

        (address bound) = validator.ecdsaValidatorStorage(account);
        assertEq(bound, account, "Bound address must match msg.sender");
        assertTrue(validator.isInitialized(account), "Validator must report initialized");
    }

    // ============================================================================
    // REVERT PATHS
    // ============================================================================

    /// @notice Empty install data reverts with the explicit length error rather than panicking.
    function test_RevertWhen_OnInstall_DataEmpty() public {
        address account = makeAddr("Account");

        vm.prank(account);
        vm.expectRevert(abi.encodeWithSelector(RootValidator.InvalidInstallData.selector, uint256(0)));
        validator.onInstall(bytes(""));
    }

    /// @notice Install data shorter than the 20-byte address payload reverts with the length error.
    /// @dev Boundary check: 19 bytes is one short of the address payload.
    function test_RevertWhen_OnInstall_DataTooShort() public {
        address account = makeAddr("Account");
        bytes memory shortData = new bytes(19);

        vm.prank(account);
        vm.expectRevert(abi.encodeWithSelector(RootValidator.InvalidInstallData.selector, uint256(19)));
        validator.onInstall(shortData);
    }

    /// @notice Install data must encode `msg.sender`; any other address reverts.
    /// @dev Models the rebinding-hijack: an attacker tries to bind the
    ///      validator entry under an account address they do not control.
    function test_RevertWhen_OnInstall_SenderMismatch() public {
        address attacker = makeAddr("Attacker");
        address victim = makeAddr("Victim");

        vm.prank(attacker);
        vm.expectRevert(abi.encodeWithSelector(RootValidator.InstallSenderMismatch.selector, attacker, victim));
        validator.onInstall(abi.encodePacked(victim));
    }

    /// @notice A second install for the same account reverts; the binding is set-once.
    /// @dev Locks the documented "root validator is permanent" property at the
    ///      validator level so a previously installed account cannot be silently
    ///      rebound via a re-install path.
    function test_RevertWhen_OnInstall_AlreadyInitialized() public {
        address account = makeAddr("Account");

        vm.prank(account);
        validator.onInstall(abi.encodePacked(account));

        vm.prank(account);
        vm.expectRevert(abi.encodeWithSelector(IModule.AlreadyInitialized.selector, account));
        validator.onInstall(abi.encodePacked(account));
    }

    // ============================================================================
    // UNINSTALL — PERMANENT BINDING
    // ============================================================================

    /// @notice Uninstall is unconditionally rejected before any install has occurred.
    /// @dev The binding is permanent for the lifetime of the account; there is no
    ///      caller path authorized to remove it, so the function reverts regardless
    ///      of prior state.
    function test_RevertWhen_OnUninstall_AlwaysReverts_BeforeInstall() public {
        address account = makeAddr("Account");

        vm.prank(account);
        vm.expectRevert(RootValidator.RootValidatorIsPermanent.selector);
        validator.onUninstall(bytes(""));
    }

    /// @notice Uninstall is unconditionally rejected after a legitimate install,
    ///         and the stored binding remains intact.
    /// @dev Defends the documented permanent-validator property against any caller
    ///      that reaches `onUninstall` from the bound account itself.
    function test_RevertWhen_OnUninstall_AlwaysReverts_AfterInstall() public {
        address account = makeAddr("Account");

        vm.prank(account);
        validator.onInstall(abi.encodePacked(account));

        vm.prank(account);
        vm.expectRevert(RootValidator.RootValidatorIsPermanent.selector);
        validator.onUninstall(bytes(""));

        (address bound) = validator.ecdsaValidatorStorage(account);
        assertEq(bound, account, "Binding must remain after rejected uninstall");
        assertTrue(validator.isInitialized(account), "Validator must still report initialized");
    }
}
