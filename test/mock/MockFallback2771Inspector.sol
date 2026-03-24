// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IFallback} from "src/interfaces/IERC7579Modules.sol";

/// @title MockFallback2771Inspector
/// @notice Fallback module that records the last 20 bytes of calldata (the ERC-2771 appended sender)
///         and the full calldata for assertion in tests.
contract MockFallback2771Inspector is IFallback {
    mapping(address => bytes) public data;

    /// @notice The last 20 bytes of calldata received (the appended msg.sender per ERC-2771).
    address public lastRecordedSender;

    /// @notice The full calldata received by the inspect function.
    bytes public lastRecordedCalldata;

    function onInstall(bytes calldata _data) external payable override {
        data[msg.sender] = _data;
    }

    function onUninstall(bytes calldata) external payable override {
        delete data[msg.sender];
    }

    function isModuleType(uint256 moduleTypeId) external pure override returns (bool) {
        return moduleTypeId == 3;
    }

    function isInitialized(address smartAccount) external view override returns (bool) {
        return data[smartAccount].length > 0;
    }

    /// @notice Inspectable no-arg fallback function. Records the appended sender and full calldata.
    /// @dev Uses a zero-arg signature so the 4-byte selector fits within the 2771 assembly's
    ///      20-byte calldata allocation, avoiding memory overlap with the appended sender.
    function inspect() external {
        lastRecordedCalldata = msg.data;
        // ERC-2771: last 20 bytes of msg.data is the appended sender
        lastRecordedSender = address(bytes20(msg.data[msg.data.length - 20:]));
    }
}
