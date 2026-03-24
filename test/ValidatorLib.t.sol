// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";

import {ValidatorLib} from "src/utils/ValidationTypeLib.sol";
import {ValidationId, ValidationType} from "src/types/Types.sol";
import {IValidator} from "src/interfaces/IERC7579Modules.sol";
import {VALIDATION_TYPE_ROOT, VALIDATION_TYPE_VALIDATOR, VALIDATION_TYPE_PERMISSION} from "src/types/Constants.sol";

/// @title ValidatorLibTest
/// @notice Standalone unit tests for ValidatorLib.getType() and ValidatorLib.getValidator().
contract ValidatorLibTest is Test {
    // ============================================================================
    // HELPERS
    // ============================================================================

    /// @dev Constructs a ValidationId from a type byte and an address.
    function _makeValidationId(bytes1 typeByte, address addr) internal pure returns (ValidationId) {
        return ValidationId.wrap(bytes21(abi.encodePacked(typeByte, addr)));
    }

    // ============================================================================
    // getType TESTS
    // ============================================================================

    /// @notice getType extracts ROOT (0x00), VALIDATOR (0x01), and PERMISSION (0x02) type bytes.
    function test_GetType_ExtractsFirstByte() public pure {
        // ROOT = 0x00
        ValidationId rootId = _makeValidationId(bytes1(0x00), address(0xdead));
        ValidationType rootType = ValidatorLib.getType(rootId);
        assertEq(
            ValidationType.unwrap(rootType), ValidationType.unwrap(VALIDATION_TYPE_ROOT), "Should extract ROOT type"
        );

        // VALIDATOR = 0x01
        ValidationId validatorId = _makeValidationId(bytes1(0x01), address(0xbeef));
        ValidationType validatorType = ValidatorLib.getType(validatorId);
        assertEq(
            ValidationType.unwrap(validatorType),
            ValidationType.unwrap(VALIDATION_TYPE_VALIDATOR),
            "Should extract VALIDATOR type"
        );

        // PERMISSION = 0x02
        ValidationId permId = _makeValidationId(bytes1(0x02), address(0xcafe));
        ValidationType permType = ValidatorLib.getType(permId);
        assertEq(
            ValidationType.unwrap(permType),
            ValidationType.unwrap(VALIDATION_TYPE_PERMISSION),
            "Should extract PERMISSION type"
        );
    }

    /// @notice getValidator extracts the correct address for each type.
    function test_GetValidator_ExtractsAddress() public pure {
        address expected = address(0x1234567890AbcdEF1234567890aBcdef12345678);

        // Test with ROOT type.
        ValidationId id = _makeValidationId(bytes1(0x00), expected);
        IValidator v = ValidatorLib.getValidator(id);
        assertEq(address(v), expected, "Should extract correct address for ROOT");

        // Test with VALIDATOR type.
        ValidationId id2 = _makeValidationId(bytes1(0x01), expected);
        IValidator v2 = ValidatorLib.getValidator(id2);
        assertEq(address(v2), expected, "Should extract correct address for VALIDATOR");
    }

    /// @notice getType returns ROOT (0x00) for an all-zeros ValidationId.
    function test_GetType_AllZeros() public pure {
        ValidationId zeroId = ValidationId.wrap(bytes21(0));
        ValidationType vType = ValidatorLib.getType(zeroId);
        assertEq(
            ValidationType.unwrap(vType),
            ValidationType.unwrap(VALIDATION_TYPE_ROOT),
            "All-zeros should return ROOT type (0x00)"
        );
    }

    /// @notice getValidator returns address(0) for an all-zeros ValidationId.
    function test_GetValidator_AllZeros() public pure {
        ValidationId zeroId = ValidationId.wrap(bytes21(0));
        IValidator v = ValidatorLib.getValidator(zeroId);
        assertEq(address(v), address(0), "All-zeros should return address(0)");
    }

    /// @notice getType returns 0xFF for a max-value ValidationId.
    function test_GetType_MaxValue() public pure {
        // bytes21 max = all 0xFF bytes
        ValidationId maxId = ValidationId.wrap(bytes21(type(uint168).max));
        ValidationType vType = ValidatorLib.getType(maxId);
        assertEq(ValidationType.unwrap(vType), bytes1(0xFF), "Max value should return type 0xFF");
    }

    /// @notice getValidator returns the max address for a max-value ValidationId.
    function test_GetValidator_MaxValue() public pure {
        ValidationId maxId = ValidationId.wrap(bytes21(type(uint168).max));
        IValidator v = ValidatorLib.getValidator(maxId);
        assertEq(
            address(v),
            address(type(uint160).max),
            "Max value should return address 0xFFfFfFffFFfffFFfFFfFFFFFffFFFffffFfFFFfF"
        );
    }
}
