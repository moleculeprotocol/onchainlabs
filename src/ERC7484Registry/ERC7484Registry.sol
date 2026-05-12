// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IERC7484Registry} from "src/interfaces/IERC7484Registry.sol";
import {MODULE_TYPE_EXECUTOR, MODULE_TYPE_FALLBACK} from "src/types/Constants.sol";

/// @title ERC7484Registry
contract ERC7484Registry is IERC7484Registry {
    // ============================================================================
    // TYPE DECLARATIONS
    // ============================================================================

    struct AttesterConfig {
        address[] attesters; // List of trusted attesters
        uint256 threshold; // Minimum number of attesters required to pass the check
    }

    // ============================================================================
    // STATE VARIABLES
    // ============================================================================

    mapping(address module => mapping(address attester => AttestationRecord)) private _attestations;

    mapping(address account => AttesterConfig) private _attesterConfigs;

    // ============================================================================
    // EXTERNAL FUNCTIONS (trust related)
    // ============================================================================

    function attest(address module, uint256 moduleType, uint48 expirationTime, bytes calldata attestationData)
        external
    {
        if (moduleType != MODULE_TYPE_EXECUTOR && moduleType != MODULE_TYPE_FALLBACK) revert InvalidModule();
        if (module == address(0)) revert InvalidModule();
        if (module.code.length == 0) revert InvalidModule();

        _attestations[module][msg.sender] = AttestationRecord({
            createdAt: uint48(block.timestamp),
            expirationTime: expirationTime,
            revocationTime: 0,
            attester: msg.sender,
            moduleType: moduleType,
            attestationData: attestationData
        });

        emit ModuleAttested(module, msg.sender, moduleType, expirationTime);
    }

    /// @notice Revokes an existing attestation for a module.
    /// @dev Only the original attester can revoke — the storage mapping is keyed by `msg.sender`.
    ///      Revocation is terminal: a second call on an already-revoked record reverts so the
    ///      original `revocationTime` stays immutable and `ModuleRevoked` fires exactly once
    ///      per attestation lifetime. Off-chain indexers can therefore treat the event as
    ///      single-fire and the recorded timestamp as the canonical revocation moment.
    /// @param module The module address whose attestation by `msg.sender` is being revoked.
    function revoke(address module) external {
        AttestationRecord storage attestation = _attestations[module][msg.sender];
        if (attestation.createdAt == 0) revert AttestationNotFound();
        // Terminal: do not overwrite the recorded revocation time or re-emit the event.
        if (attestation.revocationTime != 0) revert AttestationAlreadyRevoked();

        attestation.revocationTime = uint48(block.timestamp);

        emit ModuleRevoked(module, msg.sender, uint48(block.timestamp));
    }

    /// @notice Store which attesters msg.sender trusts
    function trustAttesters(uint8 threshold, address[] calldata attesters) external {
        if (!_isSortedAndUnique(attesters)) revert InvalidAttesters();
        if (threshold > attesters.length || threshold == 0) revert ThresholdNotMet();

        _attesterConfigs[msg.sender] = AttesterConfig({attesters: attesters, threshold: threshold});

        emit AttesterTrustConfigured(msg.sender, threshold, attesters);
    }

    // ============================================================================
    // EXTERNAL FUNCTIONS (Internal Attesters)
    // ============================================================================

    /// @notice Check module using msg.sender's stored attesters
    function check(address module) external view {
        AttesterConfig memory config = _attesterConfigs[msg.sender];
        if (config.attesters.length == 0) revert AttestationNotFound();

        _checkWithAttesters(module, config.attesters, config.threshold);
    }

    /// @notice Check module using specific account's stored attesters
    function checkForAccount(address smartAccount, address module) external view {
        AttesterConfig memory config = _attesterConfigs[smartAccount];
        if (config.attesters.length == 0) revert AttestationNotFound();

        _checkWithAttesters(module, config.attesters, config.threshold);
    }

    /// @notice Check module AND verify it's the right type using msg.sender's attesters
    function check(address module, uint256 moduleType) external view {
        AttesterConfig memory config = _attesterConfigs[msg.sender];
        if (config.attesters.length == 0) revert AttestationNotFound();

        _checkWithAttestersAndType(module, moduleType, config.attesters, config.threshold);
    }

    /// @notice Check module AND type using specific account's attesters
    function checkForAccount(address smartAccount, address module, uint256 moduleType) external view {
        AttesterConfig memory config = _attesterConfigs[smartAccount];
        if (config.attesters.length == 0) revert AttestationNotFound();

        _checkWithAttestersAndType(module, moduleType, config.attesters, config.threshold);
    }

    // ============================================================================
    // EXTERNAL FUNCTIONS (External Attesters)
    // ============================================================================

    function check(address module, address[] calldata attesters, uint256 threshold) external view {
        if (attesters.length == 0) revert InvalidAttesters();
        if (threshold == 0 || threshold > attesters.length) revert ThresholdNotMet();
        if (!_isSortedAndUnique(attesters)) revert InvalidAttesters();
        _checkWithAttesters(module, attesters, threshold);
    }

    /// @notice Check module AND type with specific attesters
    function check(address module, uint256 moduleType, address[] calldata attesters, uint256 threshold) external view {
        if (attesters.length == 0) revert InvalidAttesters();
        if (threshold == 0 || threshold > attesters.length) revert ThresholdNotMet();
        if (!_isSortedAndUnique(attesters)) revert InvalidAttesters();
        _checkWithAttestersAndType(module, moduleType, attesters, threshold);
    }

    // ============================================================================
    // EXTERNAL FUNCTIONS (getters)
    // ============================================================================

    /// @notice Returns the full attestation record for a module by a specific attester.
    /// @param module The module address.
    /// @param attester The attester address.
    /// @return The attestation record. All fields are zero if no attestation exists.
    function getAttestation(address module, address attester) external view returns (AttestationRecord memory) {
        return _attestations[module][attester];
    }

    /// @notice Returns the trusted attester configuration for an account.
    /// @param account The account address.
    /// @return attesters The ordered list of trusted attester addresses.
    /// @return threshold The minimum number of valid attestations required.
    function getAttesterConfig(address account) external view returns (address[] memory attesters, uint256 threshold) {
        AttesterConfig memory config = _attesterConfigs[account];
        return (config.attesters, config.threshold);
    }

    /// @notice Returns whether a module passes attestation checks without reverting.
    /// @param module The module address to check.
    /// @param attesters The ordered list of attester addresses to check against.
    /// @param threshold The minimum number of valid attestations required.
    /// @return True if the module meets the attestation threshold, false otherwise.
    function isAttested(address module, address[] calldata attesters, uint256 threshold) external view returns (bool) {
        if (attesters.length == 0 || threshold == 0 || threshold > attesters.length) return false;
        if (!_isSortedAndUnique(attesters)) return false;

        uint256 validCount = 0;
        for (uint256 i = 0; i < attesters.length; i++) {
            AttestationRecord memory attestation = _attestations[module][attesters[i]];
            if (attestation.createdAt == 0) continue;
            if (attestation.revocationTime != 0) continue;
            if (attestation.expirationTime != 0 && attestation.expirationTime < block.timestamp) continue;
            validCount++;
        }
        return validCount >= threshold;
    }

    // ============================================================================
    // INTERNAL FUNCTIONS
    // ============================================================================

    function _checkWithAttesters(address module, address[] memory attesters, uint256 threshold) internal view {
        uint256 validCount = 0;

        for (uint256 i = 0; i < attesters.length; i++) {
            AttestationRecord memory attestation = _attestations[module][attesters[i]];

            // Skip if not attested
            if (attestation.createdAt == 0) continue;

            // Don't increment count if revoked
            if (attestation.revocationTime != 0) continue;

            // Don't increment count if expired
            if (attestation.expirationTime != 0 && attestation.expirationTime < block.timestamp) continue;

            validCount++;
        }

        if (validCount < threshold) revert ThresholdNotMet();
    }

    function _checkWithAttestersAndType(
        address module,
        uint256 moduleType,
        address[] memory attesters,
        uint256 threshold
    ) internal view {
        uint256 validCount = 0;

        for (uint256 i = 0; i < attesters.length; i++) {
            AttestationRecord memory attestation = _attestations[module][attesters[i]];

            // Skip if not attested
            if (attestation.createdAt == 0) continue;

            // Don't increment count if revoked
            if (attestation.revocationTime != 0) continue;

            // Don't increment count if expired
            if (attestation.expirationTime != 0 && attestation.expirationTime < block.timestamp) {
                continue;
            }

            // Don't increment count if module type does not match
            if (attestation.moduleType != moduleType) continue;

            validCount++;
        }

        if (validCount < threshold) revert ThresholdNotMet();
    }

    /**
     * @notice Checks that the array of attester addresses is strictly sorted in ascending order and contains no duplicates.
     * @dev Returns false if the array is empty, out of order, or has duplicate addresses. Accepts an array of `address`.
     * @param attesters The array of attester addresses to validate.
     * @return True if the array is strictly ascending and contains no duplicates, false otherwise.
     */
    function _isSortedAndUnique(address[] memory attesters) internal pure returns (bool) {
        // Iterate through the attesters array starting from the second element
        for (uint256 i = 1; i < attesters.length; i++) {
            // If the current address is less than or equal to the previous one, array is not sorted or has duplicates
            if (attesters[i] <= attesters[i - 1]) {
                return false; // Not sorted or has duplicates
            }
        }
        // All addresses are in strictly ascending order and are unique
        return true;
    }
}
