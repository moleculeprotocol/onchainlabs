// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

/// @title IERC7484Registry
/// @notice Interface for the ERC-7484 module attestation registry.
interface IERC7484Registry {
    // ============================================================================
    // TYPE DECLARATIONS
    // ============================================================================

    /// @notice Full attestation record for a module by a specific attester.
    struct AttestationRecord {
        uint48 createdAt;
        uint48 expirationTime;
        uint48 revocationTime;
        address attester;
        uint256 moduleType;
        bytes attestationData;
    }

    // ============================================================================
    // EVENTS
    // ============================================================================

    /// @notice Emitted when a module is attested by an attester.
    event ModuleAttested(
        address indexed module, address indexed attester, uint256 indexed moduleType, uint48 expirationTime
    );

    /// @notice Emitted when a module attestation is revoked.
    event ModuleRevoked(address indexed module, address indexed attester, uint48 revocationTime);

    /// @notice Emitted when an account configures its trusted attester set.
    event AttesterTrustConfigured(address indexed account, uint8 threshold, address[] attesters);

    // ============================================================================
    // ERRORS
    // ============================================================================

    /// @notice Thrown when no attestation record exists for the module/attester pair.
    error AttestationNotFound();

    /// @notice Thrown when the attestation has been revoked.
    error AttestationRevoked();

    /// @notice Thrown when revoke is called on an attestation that is already revoked.
    error AttestationAlreadyRevoked();

    /// @notice Thrown when the attestation has expired.
    error AttestationExpired();

    /// @notice Thrown when the number of valid attestations does not meet the threshold.
    error ThresholdNotMet();

    /// @notice Thrown when the attester array is not sorted or has duplicates.
    error InvalidAttesters();

    /// @notice Thrown when the module address is invalid (zero or no code).
    error InvalidModule();

    /// @notice Thrown when the attested module type does not match the expected type.
    error ModuleTypeMismatch();

    // ============================================================================
    // EXTERNAL FUNCTIONS — State-changing
    // ============================================================================

    /// @notice Creates an attestation for a module.
    /// @param module The module address to attest.
    /// @param moduleType The module type identifier.
    /// @param expirationTime Timestamp when the attestation expires (0 for no expiry).
    /// @param attestationData Custom attestation data.
    function attest(address module, uint256 moduleType, uint48 expirationTime, bytes calldata attestationData) external;

    /// @notice Revokes an existing attestation for a module.
    /// @param module The module address to revoke.
    function revoke(address module) external;

    /// @notice Store which attesters msg.sender trusts.
    /// @param threshold Minimum number of attesters required.
    /// @param attesters Sorted array of trusted attester addresses.
    function trustAttesters(uint8 threshold, address[] calldata attesters) external;

    // ============================================================================
    // EXTERNAL FUNCTIONS — View (check with internal attesters)
    // ============================================================================

    /// @notice Check module using msg.sender's stored attesters.
    function check(address module) external view;

    /// @notice Check module using specific account's stored attesters.
    function checkForAccount(address smartAccount, address module) external view;

    /// @notice Check module AND verify it's the right type using msg.sender's attesters.
    function check(address module, uint256 moduleType) external view;

    /// @notice Check module AND type using specific account's attesters.
    function checkForAccount(address smartAccount, address module, uint256 moduleType) external view;

    // ============================================================================
    // EXTERNAL FUNCTIONS — View (check with external attesters)
    // ============================================================================

    /// @notice Check module with specific attesters.
    function check(address module, address[] calldata attesters, uint256 threshold) external view;

    /// @notice Check module AND type with specific attesters.
    function check(address module, uint256 moduleType, address[] calldata attesters, uint256 threshold) external view;

    // ============================================================================
    // EXTERNAL FUNCTIONS — View (getters)
    // ============================================================================

    /// @notice Returns the full attestation record for a module by a specific attester.
    /// @param module The module address.
    /// @param attester The attester address.
    /// @return The attestation record. All fields are zero if no attestation exists.
    function getAttestation(address module, address attester) external view returns (AttestationRecord memory);

    /// @notice Returns the trusted attester configuration for an account.
    /// @param account The account address.
    /// @return attesters The ordered list of trusted attester addresses.
    /// @return threshold The minimum number of valid attestations required.
    function getAttesterConfig(address account) external view returns (address[] memory attesters, uint256 threshold);

    /// @notice Returns whether a module passes attestation checks without reverting.
    /// @param module The module address to check.
    /// @param attesters The ordered list of attester addresses to check against.
    /// @param threshold The minimum number of valid attestations required.
    /// @return True if the module meets the attestation threshold, false otherwise.
    function isAttested(address module, address[] calldata attesters, uint256 threshold) external view returns (bool);
}
