// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

// --- Types ---
// Custom types for improved developer experience

/// @dev ExecMode is a packed bytes32 value that encodes execution parameters according to ERC-7579.
///      It contains four components packed into a single bytes32:
///      - CallType (1 byte): Specifies how to execute (SINGLE, BATCH, DELEGATECALL, STATIC)
///      - ExecType (1 byte): Specifies error handling (DEFAULT=revert on failure, TRY=allow failure)
///      - ExecModeSelector (4 bytes): Mode-specific selector for custom execution modes
///      - ExecModePayload (22 bytes): Additional mode-specific data
///     It is packed like so (notice the bytes4(0) in the middle):
///     bytes32(abi.encodePacked(callType, execType, bytes4(0), ExecModeSelector.unwrap(mode), payload))
type ExecMode is bytes32;

/// @dev CallType specifies how an execution should be performed.
///      Part of ERC-7579 execution mode encoding.
///      Values: SINGLE (0x00), BATCH (0x01), STATIC (0xFE), DELEGATECALL (0xFF)
type CallType is bytes1;

/// @dev ExecType specifies how execution failures should be handled.
///      Part of ERC-7579 execution mode encoding.
///      Values: DEFAULT (0x00 = revert on failure), TRY (0x01 = allow failure and continue)
type ExecType is bytes1;

/// @dev ExecModeSelector is a 4-byte selector for custom execution modes.
///      Part of ERC-7579 execution mode encoding.
///      Currently only EXEC_MODE_DEFAULT (0x00000000) is supported.
///      Reserved for future extensions to support custom execution behaviors.
type ExecModeSelector is bytes4;

/// @dev ExecModePayload contains additional mode-specific data (22 bytes).
///      Part of ERC-7579 execution mode encoding.
///      Currently unused (must be zero) but reserved for future execution mode extensions.
type ExecModePayload is bytes22;

/// @dev CallerPolicy defines which caller classes are allowed to trigger a fallback selector.
///      The current policy is strict EntryPoint-only execution.
enum CallerPolicy {
    ENTRYPOINT_ONLY
}

using {eqModeSelector as ==} for ExecModeSelector global;
using {eqCallType as ==} for CallType global;
using {notEqCallType as !=} for CallType global;
using {eqExecType as ==} for ExecType global;

function eqCallType(CallType a, CallType b) pure returns (bool) {
    return CallType.unwrap(a) == CallType.unwrap(b);
}

function notEqCallType(CallType a, CallType b) pure returns (bool) {
    return CallType.unwrap(a) != CallType.unwrap(b);
}

function eqExecType(ExecType a, ExecType b) pure returns (bool) {
    return ExecType.unwrap(a) == ExecType.unwrap(b);
}

function eqModeSelector(ExecModeSelector a, ExecModeSelector b) pure returns (bool) {
    return ExecModeSelector.unwrap(a) == ExecModeSelector.unwrap(b);
}

// 0x01: VALIDATION_MODE_DEFAULT
// 0x02: VALIDATION_MODE_ENABLE (NOT IMPLEMENTED)
// 0x03: VALIDATION_MODE_INSTALL (NOT IMPLEMENTED)
type ValidationMode is bytes1;

// | ValidationType (1byte) | ValidatorAddress (20bytes) |
type ValidationId is bytes21;
// ValidationType can be:
// 0x00 : ROOT (default validator)
// 0x01 : VALIDATOR (any additional validators that might be installed)
// 0x02 : PERMISSION  (TODO:)
type ValidationType is bytes1;

using {vTypeEqual as ==} for ValidationType global;
using {vTypeNotEqual as !=} for ValidationType global;

function vTypeEqual(ValidationType a, ValidationType b) pure returns (bool) {
    return ValidationType.unwrap(a) == ValidationType.unwrap(b);
}

function vTypeNotEqual(ValidationType a, ValidationType b) pure returns (bool) {
    return ValidationType.unwrap(a) != ValidationType.unwrap(b);
}

// @notice ValidationData is defined as the return type of `validateUserOp` function in the 4337 standard
// ValidationData MUST be a packed uint256 of `aggregator`/`authorizer`, `validUntil` and `validAfter` timestamps.
//	    - `aggregator`/`authorizer` - 0 for valid signature, 1 to mark signature failure. Otherwise, an address of an `aggregator`/`authorizer` contract.
//	    - `validUntil` is 6-byte timestamp value, or zero for "infinite". The `UserOperation` is valid only up to this time.
//	    - `validAfter` is 6-byte timestamp. The `UserOperation` is valid only after this time.
//	    - In order to specify a validity range using block numbers, both the `validUntil` and `validAfter` need to set their highest bit to 1.
//	    - **Note:** The validity range can be expressed by two block timestamps or two block numbers, but one timestamp and one block number cannot be mixed in the same UserOperation's validity range.
type ValidationData is uint256;
