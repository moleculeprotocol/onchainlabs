// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {ExecMode, CallType, ExecType, ExecModeSelector, ExecModePayload} from "../types/Types.sol";
import {CALLTYPE_SINGLE, EXECTYPE_DEFAULT, EXECTYPE_TRY} from "../types/Constants.sol";
import {LibERC7579} from "solady-0.1.26/src/accounts/LibERC7579.sol";

/**
 * @dev ExecLib is a helper library for execution
 */
library ExecLib {
    // ============================================================================
    // EVENTS
    // ============================================================================

    event TryExecuteUnsuccessful(uint256 batchExecutionindex, bytes result);

    // ============================================================================
    // ERRORS
    // ============================================================================

    error ExecutionFailed();
    error UnsupportedCallType();
    error UnsupportedExecType();

    // ============================================================================
    // INTERNAL FUNCTIONS
    // ============================================================================

    function execute(ExecMode execMode, bytes calldata executionCalldata) internal returns (bytes[] memory returnData) {
        (CallType callType, ExecType execType,,) = decode(execMode);
        if (callType == CALLTYPE_SINGLE) {
            // destructure executionCallData according to single exec
            (address target, uint256 value, bytes calldata callData) = LibERC7579.decodeSingle(executionCalldata);
            returnData = new bytes[](1);
            bool success;
            // check if execType is revert or try
            if (execType == EXECTYPE_DEFAULT) {
                returnData[0] = execute(target, value, callData);
            } else if (execType == EXECTYPE_TRY) {
                (success, returnData[0]) = tryExecute(target, value, callData);
                if (!success) emit TryExecuteUnsuccessful(0, returnData[0]);
            } else {
                revert UnsupportedExecType();
            }
        } else {
            revert UnsupportedCallType();
        }
        return returnData;
    }

    /// @dev Execute a single call with `target`, `value`, and `callData`.
    function execute(address target, uint256 value, bytes calldata callData) internal returns (bytes memory result) {
        /// @solidity memory-safe-assembly
        assembly {
            result := mload(0x40)
            calldatacopy(result, callData.offset, callData.length)
            if iszero(call(gas(), target, value, result, callData.length, codesize(), 0x00)) {
                // Bubble up the revert if the call reverts.
                returndatacopy(result, 0x00, returndatasize())
                revert(result, returndatasize())
            }
            mstore(result, returndatasize()) // Store the length.
            let o := add(result, 0x20)
            returndatacopy(o, 0x00, returndatasize()) // Copy the returndata.
            mstore(0x40, add(o, returndatasize())) // Allocate the memory.
        }
    }

    function tryExecute(address target, uint256 value, bytes calldata callData)
        internal
        returns (bool success, bytes memory result)
    {
        /// @solidity memory-safe-assembly
        assembly {
            result := mload(0x40)
            calldatacopy(result, callData.offset, callData.length)
            success := call(gas(), target, value, result, callData.length, codesize(), 0x00)
            mstore(result, returndatasize()) // Store the length.
            let o := add(result, 0x20)
            returndatacopy(o, 0x00, returndatasize()) // Copy the returndata.
            mstore(0x40, add(o, returndatasize())) // Allocate the memory.
        }
    }

    /// @dev ERC-2771 fallback call: copies the full calldata, appends msg.sender (20 bytes)
    ///      immediately after, then calls `module` with the combined payload.
    ///      The module can extract the original caller via `msg.data[msg.data.length - 20:]`.
    function doFallback2771Call(address module) internal returns (bool success, bytes memory result) {
        assembly {
            // Copy all calldata into memory starting at the free memory pointer.
            let calldataPtr := mload(0x40)
            calldatacopy(calldataPtr, 0, calldatasize())

            // Append msg.sender (left-aligned to 20 bytes) immediately after the calldata.
            // shl(96, caller()) moves the 20-byte address to the high-order bytes of the 32-byte word.
            // mstore writes 32 bytes, but the call input size (calldatasize() + 20) limits what is sent,
            // so the trailing 12 zero bytes are never included in the call.
            mstore(add(calldataPtr, calldatasize()), shl(96, caller()))

            // Advance the free memory pointer past calldata + 20-byte sender.
            mstore(0x40, add(add(calldataPtr, calldatasize()), 20))

            // Call the fallback module with the extended payload.
            success := call(gas(), module, 0, calldataPtr, add(calldatasize(), 20), 0, 0)

            // Store return data.
            result := mload(0x40)
            mstore(result, returndatasize())
            let outputPtr := add(result, 0x20)
            returndatacopy(outputPtr, 0, returndatasize())
            mstore(0x40, add(outputPtr, returndatasize()))
        }
    }

    function encodeSingle(address target, uint256 value, bytes memory callData)
        internal
        pure
        returns (bytes memory userOpCalldata)
    {
        userOpCalldata = abi.encodePacked(target, value, callData);
    }

    function decode(ExecMode mode)
        internal
        pure
        returns (CallType _calltype, ExecType _execType, ExecModeSelector _modeSelector, ExecModePayload _modePayload)
    {
        assembly {
            _calltype := mode
            _execType := shl(8, mode)
            _modeSelector := shl(48, mode)
            _modePayload := shl(80, mode)
        }
    }
}
