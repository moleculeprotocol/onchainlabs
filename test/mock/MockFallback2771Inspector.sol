// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IFallback} from "src/interfaces/IERC7579Modules.sol";

/// @title MockFallback2771Inspector
/// @notice Fallback module that records the ERC-2771 appended sender (last 20 bytes of calldata)
///         and the full calldata for assertion in tests.
contract MockFallback2771Inspector is IFallback {
    mapping(address => bytes) public data;

    /// @notice The last 20 bytes of calldata received (the appended msg.sender per ERC-2771).
    address public lastRecordedSender;

    /// @notice The full calldata received by the function.
    bytes public lastRecordedCalldata;

    /// @notice The uint256 argument received by inspectWithArg.
    uint256 public lastRecordedArg;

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

    /// @notice Zero-arg fallback. Records appended sender and full calldata.
    function inspect() external {
        lastRecordedCalldata = msg.data;
        // ERC-2771: last 20 bytes of msg.data is the appended sender
        lastRecordedSender = address(bytes20(msg.data[msg.data.length - 20:]));
    }

    /// @notice One-arg fallback. Records the uint256 argument, appended sender, and full calldata.
    /// @dev Verifies that arguments survive the 2771 append without corruption.
    function inspectWithArg(uint256 value) external {
        lastRecordedCalldata = msg.data;
        lastRecordedSender = address(bytes20(msg.data[msg.data.length - 20:]));
        lastRecordedArg = value;
    }
}
