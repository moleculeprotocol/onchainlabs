// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {DETERMINISTIC_CREATE2_DEPLOYER} from "src/types/Constants.sol";

/// @title Create2Lib
/// @notice Library wrapping the deterministic CREATE2 deployer (Nick's factory) for
///         cross-chain deployments that must produce identical addresses on every EVM chain.
/// @dev All deployment calls in production scripts MUST use `deployIfNotExists` for strict
///      idempotency. The raw `deploy` function is exposed for testing and single-use paths.
library Create2Lib {
    // ============================================================================
    // ERRORS
    // ============================================================================

    /// @notice Reverts when the deterministic CREATE2 deployer has no code on the target chain.
    error Create2DeployerNotFound();

    /// @notice Reverts when the CREATE2 deployment returns the zero address (deployment failed).
    error Create2DeploymentFailed(bytes32 salt);

    /// @notice Reverts when the deployed address does not match the predicted address.
    error Create2AddressMismatch(address predicted, address deployed);

    // ============================================================================
    // FUNCTIONS
    // ============================================================================

    /// @notice Deploys a contract via the deterministic CREATE2 deployer.
    /// @param salt The CREATE2 salt.
    /// @param creationCode The full creation code (bytecode + constructor args).
    /// @return deployed The address of the deployed contract.
    function deploy(bytes32 salt, bytes memory creationCode) internal returns (address deployed) {
        if (DETERMINISTIC_CREATE2_DEPLOYER.code.length == 0) revert Create2DeployerNotFound();

        bytes memory payload = abi.encodePacked(salt, creationCode);
        // solhint-disable-next-line avoid-low-level-calls
        (bool success, bytes memory returnData) = DETERMINISTIC_CREATE2_DEPLOYER.call(payload);

        // The deployer returns the 20-byte address on success.
        // A failed deployment (e.g. address collision) returns empty data.
        if (!success || returnData.length < 20) revert Create2DeploymentFailed(salt);

        assembly {
            deployed := mload(add(returnData, 20))
        }

        if (deployed == address(0) || deployed.code.length == 0) revert Create2DeploymentFailed(salt);
    }

    /// @notice Computes the CREATE2 address without deploying.
    /// @param salt The CREATE2 salt.
    /// @param creationCode The full creation code (bytecode + constructor args).
    /// @return The predicted deployment address.
    function computeAddress(bytes32 salt, bytes memory creationCode) internal pure returns (address) {
        return address(
            uint160(
                uint256(
                    keccak256(
                        abi.encodePacked(bytes1(0xff), DETERMINISTIC_CREATE2_DEPLOYER, salt, keccak256(creationCode))
                    )
                )
            )
        );
    }

    /// @notice Deploys a contract via CREATE2 only if it does not already exist at the predicted address.
    /// @dev This is the primary entrypoint for production deployments. It guarantees idempotency:
    ///      - If the contract already exists at the predicted address, it returns the address (no-op).
    ///      - If the contract does not exist, it deploys and asserts the address matches the prediction.
    /// @param salt The CREATE2 salt.
    /// @param creationCode The full creation code (bytecode + constructor args).
    /// @return The address of the (existing or newly deployed) contract.
    function deployIfNotExists(bytes32 salt, bytes memory creationCode) internal returns (address) {
        address predicted = computeAddress(salt, creationCode);

        // Skip deployment if the contract already exists.
        if (predicted.code.length > 0) return predicted;

        address deployed = deploy(salt, creationCode);
        if (deployed != predicted) revert Create2AddressMismatch(predicted, deployed);
        return deployed;
    }
}
