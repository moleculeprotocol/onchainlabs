// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {ERC7484Registry} from "src/ERC7484Registry/ERC7484Registry.sol";
import {IERC7484Registry} from "src/interfaces/IERC7484Registry.sol";
import {MODULE_TYPE_EXECUTOR, MODULE_TYPE_FALLBACK} from "src/types/Constants.sol";

/// @notice Minimal contract to provide non-zero code length for module tests.
contract DummyModule {}

/// @notice Unit tests for ERC7484Registry behavior and validation rules.
contract ERC7484RegistryTest is Test {
    ERC7484Registry internal registry; // Registry under test.
    DummyModule internal module; // Dummy module used as attestation target.
    address internal attester1; // First attester address.
    address internal attester2; // Second attester address.
    address internal account; // Simulated account that trusts attesters.

    function setUp() public {
        // Deploy the registry contract.
        registry = new ERC7484Registry();
        // Deploy a dummy module so module.code.length > 0.
        module = new DummyModule();
        // Create deterministic attester addresses.
        attester1 = makeAddr("attester1");
        // Create a second deterministic attester address.
        attester2 = makeAddr("attester2");
        // Create a deterministic account address.
        account = makeAddr("account");
    }

    /// @notice Tests that a valid attestation passes check with trusted attesters.
    function test_AttestAndCheck_Succeeds() public {
        // Build a sorted attester list for the account.
        address[] memory attesters = new address[](1); // Allocate a single-element list.
        // Set the only trusted attester.
        attesters[0] = attester1; // Use attester1 as the trusted attester.

        // Set the account's trusted attesters and threshold.
        vm.prank(account); // Make the registry read msg.sender as the account.
        registry.trustAttesters(1, attesters); // Require one attester for approval.

        // Create an attestation from attester1 for the executor module type.
        vm.prank(attester1); // Make the registry read msg.sender as the attester.
        registry.attest(address(module), MODULE_TYPE_EXECUTOR, 0, bytes("")); // Attest without expiry.

        // Check approval using the account's internal attester set.
        vm.prank(account); // Make the registry read msg.sender as the account.
        registry.check(address(module)); // Should succeed for a valid attestation.

        // Check approval and module type using the account's internal attester set.
        vm.prank(account); // Make the registry read msg.sender as the account.
        registry.check(address(module), MODULE_TYPE_EXECUTOR); // Should succeed for the correct type.
    }

    /// @notice Tests that revocation removes approval and causes ThresholdNotMet.
    function test_Revoke_RemovesApproval() public {
        // Build a sorted attester list for the account.
        address[] memory attesters = new address[](1); // Allocate a single-element list.
        // Set the only trusted attester.
        attesters[0] = attester1; // Use attester1 as the trusted attester.

        // Set the account's trusted attesters and threshold.
        vm.prank(account); // Make the registry read msg.sender as the account.
        registry.trustAttesters(1, attesters); // Require one attester for approval.

        // Attest the module as an executor.
        vm.prank(attester1); // Make the registry read msg.sender as the attester.
        registry.attest(address(module), MODULE_TYPE_EXECUTOR, 0, bytes("")); // Attest without expiry.

        // Revoke the attestation.
        vm.prank(attester1); // Make the registry read msg.sender as the attester.
        registry.revoke(address(module)); // Mark the attestation as revoked.

        // Expect the check to fail because the valid count is now zero.
        vm.prank(account); // Make the registry read msg.sender as the account.
        vm.expectRevert(IERC7484Registry.ThresholdNotMet.selector); // Expect threshold failure.
        registry.check(address(module)); // Should revert since revocation is ignored in counts.
    }

    /// @notice Tests that revoking an already-revoked attestation reverts.
    function test_RevertWhen_RevokeAlreadyRevoked() public {
        // Attest the module as an executor.
        vm.prank(attester1); // Make the registry read msg.sender as the attester.
        registry.attest(address(module), MODULE_TYPE_EXECUTOR, 0, bytes("")); // Attest without expiry.

        // First revoke marks the record as revoked.
        vm.prank(attester1); // Make the registry read msg.sender as the attester.
        registry.revoke(address(module)); // First revoke succeeds.

        // Second revoke must revert because the record is already revoked.
        vm.prank(attester1); // Make the registry read msg.sender as the attester.
        vm.expectRevert(IERC7484Registry.AttestationAlreadyRevoked.selector); // Expect terminal-revoke guard.
        registry.revoke(address(module)); // Second call should revert.
    }

    /// @notice Tests that the original revocation timestamp is preserved across revoke attempts.
    function test_Revoke_PreservesOriginalRevocationTime() public {
        // Attest the module as an executor.
        vm.prank(attester1); // Make the registry read msg.sender as the attester.
        registry.attest(address(module), MODULE_TYPE_EXECUTOR, 0, bytes("")); // Attest without expiry.

        // Capture the timestamp at which the first revoke is performed.
        uint48 firstRevokeTime = uint48(block.timestamp); // Snapshot the current block time.

        // First revoke records the original revocation timestamp.
        vm.prank(attester1); // Make the registry read msg.sender as the attester.
        registry.revoke(address(module)); // First revoke succeeds and writes revocationTime.

        // Move time forward so any second-write would be observable.
        vm.warp(block.timestamp + 1 days); // Advance the block timestamp by one day.

        // Second revoke must revert and must NOT update revocationTime.
        vm.prank(attester1); // Make the registry read msg.sender as the attester.
        vm.expectRevert(IERC7484Registry.AttestationAlreadyRevoked.selector); // Expect terminal-revoke guard.
        registry.revoke(address(module)); // Second call should revert.

        // Read back the attestation record to confirm the original timestamp is preserved.
        IERC7484Registry.AttestationRecord memory record = registry.getAttestation(address(module), attester1);
        assertEq(
            uint256(record.revocationTime),
            uint256(firstRevokeTime),
            "revocationTime must remain at the first-revoke timestamp"
        );
    }

    /// @notice Tests that ModuleRevoked is emitted exactly once across multiple revoke attempts.
    function test_Revoke_OnlyEmitsEventOnce() public {
        // Attest the module as an executor.
        vm.prank(attester1); // Make the registry read msg.sender as the attester.
        registry.attest(address(module), MODULE_TYPE_EXECUTOR, 0, bytes("")); // Attest without expiry.

        // Capture the timestamp at which the first revoke is performed.
        uint48 firstRevokeTime = uint48(block.timestamp); // Snapshot the current block time.

        // Expect a single ModuleRevoked emission for the first revoke.
        vm.expectEmit(true, true, false, true, address(registry)); // Match indexed module/attester and data.
        emit IERC7484Registry.ModuleRevoked(address(module), attester1, firstRevokeTime); // Expected event payload.

        // First revoke succeeds and emits the event.
        vm.prank(attester1); // Make the registry read msg.sender as the attester.
        registry.revoke(address(module)); // Emits ModuleRevoked.

        // Move time forward so any second emission would carry a different timestamp.
        vm.warp(block.timestamp + 1 days); // Advance the block timestamp by one day.

        // Second revoke must revert before reaching the emit; the revert proves no second event fires.
        vm.prank(attester1); // Make the registry read msg.sender as the attester.
        vm.expectRevert(IERC7484Registry.AttestationAlreadyRevoked.selector); // Expect terminal-revoke guard.
        registry.revoke(address(module)); // Second call should revert without emitting.
    }

    /// @notice Tests that expired attestations do not count toward the threshold.
    function test_Expiry_RemovesApproval() public {
        // Build a sorted attester list for the account.
        address[] memory attesters = new address[](1); // Allocate a single-element list.
        // Set the only trusted attester.
        attesters[0] = attester1; // Use attester1 as the trusted attester.

        // Set the account's trusted attesters and threshold.
        vm.prank(account); // Make the registry read msg.sender as the account.
        registry.trustAttesters(1, attesters); // Require one attester for approval.

        // Compute an expiration time one block in the future.
        uint48 expirationTime = uint48(block.timestamp + 1); // Set a short expiry.

        // Attest the module with an expiry.
        vm.prank(attester1); // Make the registry read msg.sender as the attester.
        registry.attest(address(module), MODULE_TYPE_EXECUTOR, expirationTime, bytes("")); // Attest with expiry.

        // Warp beyond the expiration time.
        vm.warp(block.timestamp + 2); // Move time past the expiry.

        // Expect the check to fail because the attestation is expired.
        vm.prank(account); // Make the registry read msg.sender as the account.
        vm.expectRevert(IERC7484Registry.ThresholdNotMet.selector); // Expect threshold failure.
        registry.check(address(module)); // Should revert since expired is ignored in counts.
    }

    /// @notice Tests that a 2-of-2 threshold only passes when both attesters attest.
    function test_Threshold_RequiresAllAttesters() public {
        // Build a sorted attester list for the account.
        address[] memory attesters = new address[](2); // Allocate a two-element list.
        // Sort attesters to satisfy registry validation.
        if (attester1 < attester2) {
            // Check ordering of the addresses.
            attesters[0] = attester1; // Place the lower address first.
            attesters[1] = attester2; // Place the higher address second.
        } else {
            attesters[0] = attester2; // Place the lower address first.
            attesters[1] = attester1; // Place the higher address second.
        }

        // Set the account's trusted attesters and threshold to 2-of-2.
        vm.prank(account); // Make the registry read msg.sender as the account.
        registry.trustAttesters(2, attesters); // Require both attesters for approval.

        // Attest only once with attester1.
        vm.prank(attester1); // Make the registry read msg.sender as the attester.
        registry.attest(address(module), MODULE_TYPE_EXECUTOR, 0, bytes("")); // Attest without expiry.

        // Expect failure because only 1 of 2 attestations exist.
        vm.prank(account); // Make the registry read msg.sender as the account.
        vm.expectRevert(IERC7484Registry.ThresholdNotMet.selector); // Expect threshold failure.
        registry.check(address(module)); // Should revert due to insufficient attestations.

        // Attest again with attester2 to reach the threshold.
        vm.prank(attester2); // Make the registry read msg.sender as the attester.
        registry.attest(address(module), MODULE_TYPE_EXECUTOR, 0, bytes("")); // Attest without expiry.

        // Now the threshold should be met.
        vm.prank(account); // Make the registry read msg.sender as the account.
        registry.check(address(module)); // Should succeed with 2 valid attestations.
    }

    /// @notice Tests that unsorted attester arrays revert on external checks.
    function test_InvalidAttesters_Reverts() public {
        // Build an intentionally unsorted list of attesters.
        address[] memory attesters = new address[](2); // Allocate a two-element list.
        // Insert attesters in reverse order to make it unsorted.
        attesters[0] = attester2; // Put the higher address first.
        attesters[1] = attester1; // Put the lower address second.

        // Expect the check call to revert due to InvalidAttesters.
        vm.expectRevert(IERC7484Registry.InvalidAttesters.selector); // Expect invalid attester ordering.
        registry.check(address(module), attesters, 1); // Call external check with unsorted list.
    }

    /// @notice Tests that invalid thresholds revert on external checks.
    function test_InvalidThreshold_Reverts() public {
        // Build a single-element attester list.
        address[] memory attesters = new address[](1); // Allocate a single-element list.
        // Set the only attester entry.
        attesters[0] = attester1; // Use attester1 as the only entry.

        // Expect failure when threshold is zero.
        vm.expectRevert(IERC7484Registry.ThresholdNotMet.selector); // Expect threshold validation failure.
        registry.check(address(module), attesters, 0); // Pass an invalid zero threshold.

        // Expect failure when threshold is greater than list length.
        vm.expectRevert(IERC7484Registry.ThresholdNotMet.selector); // Expect threshold validation failure.
        registry.check(address(module), attesters, 2); // Pass a threshold larger than attesters length.
    }

    /// @notice Tests that module type mismatch does not count toward approval.
    function test_ModuleTypeMismatch_FailsThreshold() public {
        // Build a sorted attester list for the account.
        address[] memory attesters = new address[](1); // Allocate a single-element list.
        // Set the only trusted attester.
        attesters[0] = attester1; // Use attester1 as the trusted attester.

        // Set the account's trusted attesters and threshold.
        vm.prank(account); // Make the registry read msg.sender as the account.
        registry.trustAttesters(1, attesters); // Require one attester for approval.

        // Attest the module as an executor.
        vm.prank(attester1); // Make the registry read msg.sender as the attester.
        registry.attest(address(module), MODULE_TYPE_EXECUTOR, 0, bytes("")); // Attest as executor.

        // Expect failure when checking as fallback.
        vm.prank(account); // Make the registry read msg.sender as the account.
        vm.expectRevert(IERC7484Registry.ThresholdNotMet.selector); // Expect threshold failure.
        registry.check(address(module), MODULE_TYPE_FALLBACK); // Mismatched type should not count.
    }

    /// @notice Tests that invalid modules are rejected by attest.
    function test_InvalidModule_Reverts() public {
        // Create an EOA-like address with no code.
        address eoa = makeAddr("eoa"); // Use a deterministic address with no code.

        // Expect failure for the zero address.
        vm.expectRevert(IERC7484Registry.InvalidModule.selector); // Expect invalid module error.
        registry.attest(address(0), MODULE_TYPE_EXECUTOR, 0, bytes("")); // Attest zero address.

        // Expect failure for an address with no code.
        vm.expectRevert(IERC7484Registry.InvalidModule.selector); // Expect invalid module error.
        registry.attest(eoa, MODULE_TYPE_EXECUTOR, 0, bytes("")); // Attest EOA with no code.
    }

    // ============================================================================
    // REGISTRY ADAPTER BRANCH COVERAGE
    // ============================================================================

    /// @notice Tests that check() reverts with AttestationNotFound when no trust config exists.
    /// @dev A fresh account that never called trustAttesters has an empty attester list.
    function test_RevertWhen_CheckCalledWithNoTrustConfig() public {
        // Create a fresh account that has never called trustAttesters.
        address freshAccount = makeAddr("freshAccount");

        // Attest the module from attester1 so we know the issue isn't missing attestation.
        vm.prank(attester1);
        registry.attest(address(module), MODULE_TYPE_EXECUTOR, 0, bytes(""));

        // check(module) from freshAccount should revert because it has no trust config.
        vm.prank(freshAccount);
        vm.expectRevert(IERC7484Registry.AttestationNotFound.selector);
        registry.check(address(module));
    }

    /// @notice Tests that external check succeeds when threshold equals attesters.length and all attest.
    function test_Check_WithExternalAttesters_ThresholdEqualsAttestersLength() public {
        // Sort attesters.
        address[] memory attesters = new address[](2);
        if (attester1 < attester2) {
            attesters[0] = attester1;
            attesters[1] = attester2;
        } else {
            attesters[0] = attester2;
            attesters[1] = attester1;
        }

        // Both attesters attest the module.
        vm.prank(attester1);
        registry.attest(address(module), MODULE_TYPE_EXECUTOR, 0, bytes(""));
        vm.prank(attester2);
        registry.attest(address(module), MODULE_TYPE_EXECUTOR, 0, bytes(""));

        // Check with threshold == attesters.length (2-of-2). Should succeed.
        registry.check(address(module), attesters, 2);
    }

    /// @notice Tests that external check reverts when threshold exceeds attesters.length.
    function test_RevertWhen_Check_WithExternalAttesters_ThresholdExceedsAttestersLength() public {
        address[] memory attesters = new address[](1);
        attesters[0] = attester1;

        vm.prank(attester1);
        registry.attest(address(module), MODULE_TYPE_EXECUTOR, 0, bytes(""));

        // Threshold 2 > attesters.length 1 — impossible to meet, should revert.
        vm.expectRevert(IERC7484Registry.ThresholdNotMet.selector);
        registry.check(address(module), attesters, 2);
    }
}
