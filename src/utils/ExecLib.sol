// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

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

    // ERC2771 provides a standard to append `msg.sender` to the calldata before calling the target. This enables the target to know the original caller even when called through a proxy or relayer.
    // This lets the module (target) confirm that the caller is the EntryPoint contract
    // So the last 20 bytes of the calldata are the msg.sender address.
    function doFallback2771Call(address module) internal returns (bool success, bytes memory result) {
        assembly {
            // Memory allocation helper function
            // Used to update the free memory pointer to the next available memory location, which prevents overwriting other data in memory.
            function allocate(length) -> pos {
                // Get the current free memory pointer
                pos := mload(0x40)
                // Update the free memory pointer to the next available memory location
                mstore(0x40, add(pos, length))
            }

            // Allocate space in memory for the current calldata
            let calldataPtr := allocate(20)
            // Copies all calldata to the new memory location
            // `calldatacopy (memOffset, dataOffset, length)`
            // memOffset is where in memory to copy the data to
            // dataOffset is where in the calldata to copy from
            // length is the number of bytes to copy
            calldatacopy(calldataPtr, 0, calldatasize())

            // Allocate space in memory for the msg.sender address
            let senderPtr := allocate(20)
            // `shl(96, caller())` shifts left by 96 bits (12 bytes) to remove padding, leaving a 20-byte address (32 bytes - 12 bytes = 20 bytes)
            // The address is stored right aligned in a 32 byte word, with 12 bytes of padding to the left (12 bytes = 96 bits).
            // By shifting to the left by 12 bytes, we remove the padding by making the address left-aligned in the 32 byte word (effectively moving the zeros to the right of the address).
            // On the line above, we allocated 20 bytes of space immediately after the calldata we just copied.
            // So now when we store the 32 byte word containing the address, it will be placed adjacent to the end of the calldata.
            // mstore (offset, value)
            // offset is where in memory to store the value
            // value is the value to store
            mstore(senderPtr, shl(96, caller()))

            // Make the call to the target (module)
            // `call(gas, to, value, inMemPtr, inSize, outMemPtr, outSize)`
            // gas is the amount of gas to use for the call
            // to is the address of the target
            // value is the value to send with the call
            // inMemPtr is the pointer to the input data
            // inSize is the size of the input data
            // outMemPtr is the pointer to the output data (unused)
            // outSize is the size of the output data (unused)
            success := call(gas(), module, 0, calldataPtr, add(calldatasize(), 20), 0, 0)

            // Get the pointer to the next free memory location
            result := mload(0x40)
            // Write the length of the return data at offset 0
            mstore(result, returndatasize())
            // Create a pointer to the start of the return data
            let outputPtr := add(result, 0x20)
            // Copy the return data from the EVM return buffer to the output pointer
            returndatacopy(outputPtr, 0, returndatasize())
            // Update the free memory pointer to the next available memory location to prevent overwriting the data in memory.
            mstore(0x40, add(outputPtr, returndatasize()))
        }
    }

    function executeDelegatecall(address module, bytes calldata callData)
        internal
        returns (bool success, bytes memory result)
    {
        assembly {
            // Set `result` to the next free memory location
            // Notice that we are reusing this variable - firstly we use it to hold the calldata, then later on we will use it to hold the return data. This saves gas.
            result := mload(0x40)
            // `calldatacopy(dest, src, len)`
            // Copy the call data to the result memory location
            calldatacopy(result, callData.offset, callData.length)
            // Make the delegatecall to the target (module)
            // `delegatecall(gas, to, inMemPtr, inSize, outMemPtr, outSize)`
            // gas is the amount of gas to use for the call
            // to is the address of the target
            // inMemPtr is the pointer to the input data
            // inSize is the size of the input data
            // outMemPtr is the pointer to the output data (unused)
            // outSize is the size of the output data (unused)
            success := delegatecall(gas(), module, result, callData.length, codesize(), 0x00)
            // Write the length of the return data at offset 0 in the result memory location
            mstore(result, returndatasize())
            // Create a pointer to the start of the return data
            let outputPtr := add(result, 0x20)
            // Copy the return data from the EVM return buffer to the output pointer
            returndatacopy(outputPtr, 0, returndatasize())
            // Update the free memory pointer to the next available memory location to prevent overwriting the data in memory.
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
