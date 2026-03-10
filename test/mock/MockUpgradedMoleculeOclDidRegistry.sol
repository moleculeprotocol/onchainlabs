// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";

contract MockUpgradedMoleculeOclDidRegistry is MoleculeOclDidRegistry {
    uint256 public upgradeVersion;

    function getVersion() external pure returns (string memory) {
        return "v2.0.0-registry";
    }

    function bumpUpgradeVersion() external {
        upgradeVersion++;
    }
}
