// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IDidVerifier} from "src/interfaces/IDidVerifier.sol";
import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";

/// @notice Configurable mock verifier for registry unit tests.
/// @dev Returns a configurable tier by default. Can be set to revert on verify calls.
contract MockDidVerifier is IDidVerifier {
    IMoleculeOclDidRegistry.VerificationTier public tierToReturn;
    bool public shouldRevert;
    string public revertMessage;

    constructor() {
        tierToReturn = IMoleculeOclDidRegistry.VerificationTier.CO_ATTESTED;
    }

    function setTierToReturn(IMoleculeOclDidRegistry.VerificationTier _tier) external {
        tierToReturn = _tier;
    }

    function setShouldRevert(bool _shouldRevert, string calldata _message) external {
        shouldRevert = _shouldRevert;
        revertMessage = _message;
    }

    function verify(bytes32, bytes calldata, IMoleculeOclDidRegistry.LinkDidAttestation[] calldata)
        external
        view
        returns (IMoleculeOclDidRegistry.VerificationTier)
    {
        if (shouldRevert) revert(revertMessage);
        return tierToReturn;
    }
}
