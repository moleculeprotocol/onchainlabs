// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {ValidationId, ValidationType} from "src/types/Types.sol";
import {IValidator} from "src/interfaces/IERC7579Modules.sol";

library ValidatorLib {
    // ============================================================================
    // INTERNAL FUNCTIONS
    // ============================================================================

    /// @notice Extracts the type of a validator from its ValidationId
    /// @dev The validatorId is a 21-byte value that contains the type of the validator and the address of the validator
    ///      The type is the first byte of the validatorId
    ///      The address is the last 20 bytes of the validatorId
    /// @param validator The validatorId to extract the type from
    /// @return vType The type of the validator
    function getType(ValidationId validator) internal pure returns (ValidationType vType) {
        // This works because vType is ValidationType, which is a 1-byte value.
        // By assigning the validator (which is a 21-byte value) to vType, the first byte is extracted and the remaining 20 bytes are discarded.
        assembly {
            vType := validator
        }
    }

    /// @notice Extracts the validator address from a ValidationId
    /// @dev ValidationId is 21bytes
    function getValidator(ValidationId validator) internal pure returns (IValidator v) {
        assembly {
            // ValidationId is 21bytes packed into a 32byte slot.
            // Shift right by 88 bits, which is 11 bytes.
            // This shifts the validator address from byte[1] to byte[12] (since byte[0] is the validator type so moves to byte[11])
            // Since it is in position 12 and is 20 bytes long, it occupies the last 20 bytes of the 32byte slot.
            // Now with the validator address in the correct position, we can cast it to the IValidator interface by assigning it to the v return value.
            v := shr(88, validator)
        }
    }
}
