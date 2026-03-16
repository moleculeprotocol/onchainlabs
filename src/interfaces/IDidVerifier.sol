// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";

interface IDidVerifier {
    function verify(
        bytes32 requestHash,
        bytes calldata proof,
        IMoleculeOclDidRegistry.LinkDidAttestation[] calldata attestations
    ) external returns (IMoleculeOclDidRegistry.VerificationTier tier);
}
