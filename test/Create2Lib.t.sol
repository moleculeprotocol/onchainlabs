// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {Create2Lib} from "src/utils/Create2Lib.sol";
import {DETERMINISTIC_CREATE2_DEPLOYER} from "src/types/Constants.sol";

/// @notice Minimal contract used as a deployment target for CREATE2 tests.
contract SimpleContract {
    uint256 public immutable VALUE;

    constructor(uint256 _value) {
        VALUE = _value;
    }
}

/// @notice Wrapper to expose Create2Lib internal functions via external calls for revert testing.
contract Create2LibCaller {
    function deploy(bytes32 salt, bytes memory creationCode) external returns (address) {
        return Create2Lib.deploy(salt, creationCode);
    }

    function deployIfNotExists(bytes32 salt, bytes memory creationCode) external returns (address) {
        return Create2Lib.deployIfNotExists(salt, creationCode);
    }
}

/// @title Create2LibTest
/// @notice Unit tests for the Create2Lib deterministic deployment helper.
contract Create2LibTest is Test {
    bytes32 constant SALT_A = keccak256("test:create2:salt-a");
    bytes32 constant SALT_B = keccak256("test:create2:salt-b");

    function setUp() public {
        // Etch the deterministic CREATE2 deployer at its canonical address.
        // The deployer's runtime code is the minimal proxy that:
        //   1. Reads the first 32 bytes of calldata as salt
        //   2. Uses the remainder as creation code
        //   3. Deploys via CREATE2 and returns the address
        //
        // Runtime bytecode of Nick's factory (from the deterministic-deployment-proxy repo).
        bytes memory deployerCode =
            hex"7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffe03601600081602082378035828234f58015156039578182fd5b8082525050506014600cf3";
        vm.etch(DETERMINISTIC_CREATE2_DEPLOYER, deployerCode);
    }

    /// @notice computeAddress matches the address returned by deploy.
    function test_ComputeAddress_MatchesDeploy() public {
        bytes memory creationCode = abi.encodePacked(type(SimpleContract).creationCode, abi.encode(uint256(42)));

        address predicted = Create2Lib.computeAddress(SALT_A, creationCode);
        address deployed = Create2Lib.deploy(SALT_A, creationCode);

        assertEq(deployed, predicted, "deployed address must match computed address");
        assertTrue(deployed.code.length > 0, "deployed contract must have code");
    }

    /// @notice Two different salts produce two different addresses.
    function test_Deploy_DifferentSalts_DifferentAddresses() public {
        bytes memory creationCode = abi.encodePacked(type(SimpleContract).creationCode, abi.encode(uint256(1)));

        address addrA = Create2Lib.deploy(SALT_A, creationCode);
        // Need different creation code for SALT_B since same salt+code would collide
        bytes memory creationCodeB = abi.encodePacked(type(SimpleContract).creationCode, abi.encode(uint256(2)));
        address addrB = Create2Lib.deploy(SALT_B, creationCodeB);

        assertTrue(addrA != addrB, "different salts/code must produce different addresses");
    }

    /// @notice Deployed address has code (contract was actually deployed).
    function test_Deploy_ReturnsDeployedContract() public {
        bytes memory creationCode = abi.encodePacked(type(SimpleContract).creationCode, abi.encode(uint256(99)));

        address deployed = Create2Lib.deploy(SALT_A, creationCode);
        assertTrue(deployed.code.length > 0, "deployed address must have code");

        // Verify the contract is functional.
        assertEq(SimpleContract(deployed).VALUE(), 99, "deployed contract must be functional");
    }

    /// @notice Reverts with Create2DeployerNotFound when the deployer has no code.
    function test_RevertWhen_DeployerHasNoCode() public {
        // Use wrapper for external call so vm.expectRevert works correctly.
        Create2LibCaller caller = new Create2LibCaller();

        // Clear the deployer code to simulate a chain where it doesn't exist.
        vm.etch(DETERMINISTIC_CREATE2_DEPLOYER, "");

        bytes memory creationCode = abi.encodePacked(type(SimpleContract).creationCode, abi.encode(uint256(1)));

        vm.expectRevert(Create2Lib.Create2DeployerNotFound.selector);
        caller.deploy(SALT_A, creationCode);
    }

    /// @notice deployIfNotExists skips deployment when contract already exists.
    function test_DeployIfNotExists_SkipsExisting() public {
        bytes memory creationCode = abi.encodePacked(type(SimpleContract).creationCode, abi.encode(uint256(77)));

        // Deploy the first time.
        address first = Create2Lib.deployIfNotExists(SALT_A, creationCode);
        assertTrue(first.code.length > 0, "first deployment must succeed");

        // Call again — should return the same address without reverting.
        address second = Create2Lib.deployIfNotExists(SALT_A, creationCode);
        assertEq(first, second, "deployIfNotExists must return same address on repeat call");
    }

    /// @notice deployIfNotExists returns the same address as computeAddress.
    function test_DeployIfNotExists_VerifiesAddressMatch() public {
        bytes memory creationCode = abi.encodePacked(type(SimpleContract).creationCode, abi.encode(uint256(55)));

        address predicted = Create2Lib.computeAddress(SALT_A, creationCode);
        address deployed = Create2Lib.deployIfNotExists(SALT_A, creationCode);

        assertEq(deployed, predicted, "deployIfNotExists must match computeAddress");
    }
}
