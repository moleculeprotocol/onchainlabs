// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

/// @notice Minimal beacon interface expected by this router.
/// @dev Compatible with OpenZeppelin's UpgradeableBeacon / IBeacon.
interface IBeacon {
    // ============================================================================
    // EXTERNAL FUNCTIONS
    // ============================================================================

    function implementation() external view returns (address);
}

/// @title OnChainLabRouter
/// @notice A minimal delegatecall router intended to be used as the "implementation"
///         target of many EIP-1167 minimal proxies (e.g., ERC-6551 accounts).
///
///         Call flow:
///           Caller -> (call) Account (EIP-1167) -> (DELEGATECALL) OnChainLabRouter
///                  -> (DELEGATECALL) Beacon.implementation()
///
///         The implementation logic executes in the Account's context, so storage,
///         address(this), and balance are those of the Account proxy.
///
/// @dev Security model:
///      - OnChainLabRouter code is immutable and should never need upgrading.
///      - Upgradeability is achieved by upgrading the Beacon's implementation pointer.
///      - The Beacon (not this Router) must be owned / governed securely (multisig, timelock, etc.).
contract OnChainLabRouter {
    // ============================================================================
    // STATE VARIABLES
    // ============================================================================

    /// @notice The beacon that supplies the active implementation address.
    /// @dev Immutable to minimize attack surface; all accounts routed here share this beacon.
    address public immutable BEACON;

    /// @dev Set to address(this) at construction. Used to distinguish direct calls (where
    ///      address(this) == SELF) from delegatecall via a proxy (where address(this) is the
    ///      caller proxy's address). This contract is only ever meant to be the delegatecall
    ///      target of EIP-1167 account proxies; any direct invocation is rejected so ETH or
    ///      calldata cannot get permanently stuck on the router's deployed address.
    address private immutable SELF;

    // ============================================================================
    // ERRORS
    // ============================================================================

    error BeaconNotAContract(address beacon);
    error ImplementationNotAContract(address implementation);
    error DirectCallNotAllowed();

    // ============================================================================
    // CONSTRUCTOR
    // ============================================================================

    /// @param _beacon The beacon contract address (e.g., OZ UpgradeableBeacon).
    constructor(address _beacon) {
        // Ensure beacon is a deployed contract at construction time.
        if (_beacon.code.length == 0) revert BeaconNotAContract(_beacon);
        BEACON = _beacon;
        SELF = address(this);
    }

    // ============================================================================
    // FALLBACK
    // ============================================================================

    /// @notice Routes all calls to the beacon's implementation via delegatecall.
    /// @dev This is the hot path; keep it minimal for security and gas. The payable fallback
    ///      also handles plain ETH transfers in delegatecall context (no separate receive needed).
    ///      Direct invocation is rejected by the SELF guard.
    fallback() external payable {
        if (address(this) == SELF) revert DirectCallNotAllowed();

        address impl = IBeacon(BEACON).implementation();

        // Defensive: ensure the beacon returned a contract address.
        if (impl.code.length == 0) revert ImplementationNotAContract(impl);

        // Delegatecall into the implementation, preserving msg.sender and msg.value.
        // The storage context is the caller (the Account proxy).
        assembly {
            // Copy calldata to memory starting at 0
            calldatacopy(0x00, 0x00, calldatasize())

            // delegatecall(gas, implementation, inMemPtr, inSize, outMemPtr, outSize)
            // We don't know outSize yet, so set to 0 and use returndatacopy after.
            let ok := delegatecall(gas(), impl, 0x00, calldatasize(), 0x00, 0x00)

            // Copy returndata to memory
            returndatacopy(0x00, 0x00, returndatasize())

            // Bubble revert or return data exactly as received
            switch ok
            case 0 {
                revert(0x00, returndatasize())
            }
            default {
                return(0x00, returndatasize())
            }
        }
    }

    // ============================================================================
    // EXTERNAL FUNCTIONS
    // ============================================================================

    /// @notice Returns the current implementation address according to the beacon.
    /// @dev Useful for off-chain observability and debugging.
    function implementation() external view returns (address) {
        return IBeacon(BEACON).implementation();
    }

    /// @notice Returns the beacon address.
    /// @dev Useful for off-chain observability and debugging.
    function beacon() external view returns (address) {
        return BEACON;
    }
}
