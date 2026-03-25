// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {ERC1155} from "@openzeppelin-contracts-5.6.0/token/ERC1155/ERC1155.sol";

/// @title MockERC1155
/// @notice Minimal ERC-1155 for testing token receiver hooks on OnChainLab accounts.
contract MockERC1155 is ERC1155 {
    constructor() ERC1155("") {}

    function mint(address to, uint256 id, uint256 amount) external {
        _mint(to, id, amount, "");
    }

    function mintBatch(address to, uint256[] memory ids, uint256[] memory amounts) external {
        _mintBatch(to, ids, amounts, "");
    }
}
