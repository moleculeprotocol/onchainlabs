// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IPaymaster} from "eth-infinitism-account-abstraction-0.9.0/contracts/interfaces/IPaymaster.sol";
import {
    PackedUserOperation
} from "eth-infinitism-account-abstraction-0.9.0/contracts/interfaces/PackedUserOperation.sol";
import {IEntryPoint} from "src/interfaces/IEntryPoint.sol";

/// @title MockPaymaster
/// @notice Minimal IPaymaster implementation that accepts all UserOps and deposits ETH to EntryPoint.
/// @dev Returns empty context (skips postOp). Used for sponsored transaction testing only.
contract MockPaymaster is IPaymaster {
    IEntryPoint public immutable ENTRYPOINT;

    constructor(IEntryPoint _entryPoint) {
        ENTRYPOINT = _entryPoint;
    }

    /// @notice Accepts all UserOps without additional validation.
    /// @return context Empty bytes (no postOp needed).
    /// @return validationData 0 (signature valid, no time range).
    function validatePaymasterUserOp(PackedUserOperation calldata, bytes32, uint256)
        external
        view
        override
        returns (bytes memory context, uint256 validationData)
    {
        require(msg.sender == address(ENTRYPOINT), "MockPaymaster: not from EntryPoint");
        return ("", 0);
    }

    /// @notice No-op postOp — only called if context is non-empty (which it never is for this mock).
    function postOp(PostOpMode, bytes calldata, uint256, uint256) external view override {
        require(msg.sender == address(ENTRYPOINT), "MockPaymaster: not from EntryPoint");
    }

    /// @notice Deposits ETH to EntryPoint on behalf of this paymaster.
    function deposit() external payable {
        ENTRYPOINT.depositTo{value: msg.value}(payable(address(this)));
    }

    /// @notice Accept ETH transfers.
    receive() external payable {}
}
