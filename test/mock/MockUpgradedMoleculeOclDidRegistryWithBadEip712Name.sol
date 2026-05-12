// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";

/// @notice Test-only upgrade target whose EIP-712 domain `name` differs from the canonical
///         registry constant. Overrides `eip712Domain()` to spoof the name field while
///         leaving every other domain field intact, exercising the upgrade-time domain
///         assertion in `_authorizeUpgrade`.
contract MockUpgradedMoleculeOclDidRegistryWithBadEip712Name is MoleculeOclDidRegistry {
    function eip712Domain()
        public
        view
        override
        returns (
            bytes1 fields,
            string memory name,
            string memory version,
            uint256 chainId,
            address verifyingContract,
            bytes32 salt,
            uint256[] memory extensions
        )
    {
        (fields,, version, chainId, verifyingContract, salt, extensions) = super.eip712Domain();
        name = "MismatchedName";
    }
}
