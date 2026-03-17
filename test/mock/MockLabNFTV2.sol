// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {LabNFT} from "src/NFT/LabNFT.sol";

/// @notice Minimal V2 mock for upgrade tests. Adds a version() function.
contract MockLabNFTV2 is LabNFT {
    function version() external pure returns (uint256) {
        return 2;
    }
}
