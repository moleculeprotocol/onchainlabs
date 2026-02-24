// Basic test NFT contract using ERC721A.

// SPDX-License-Identifier: MIT

pragma solidity ^0.8.33;

import {ERC721A} from "erc721a-4.3.0/contracts/ERC721A.sol";

contract LabNFT is ERC721A {
    // ============================================================================
    // EVENTS
    // ============================================================================

    event Mint(address indexed to, uint256 indexed tokenId);

    // ============================================================================
    // CONSTRUCTOR
    // ============================================================================

    constructor() ERC721A("LabNFT", "LAB") {}

    // ============================================================================
    // EXTERNAL FUNCTIONS
    // ============================================================================

    /// @notice Mints a new LabNFT to the provided recipient and returns the minted tokenId.
    /// @param to The recipient address that will receive the newly minted NFT.
    /// @return tokenId The tokenId that was minted for the recipient.
    function mint(address to) external payable returns (uint256 tokenId) {
        // Capture the next tokenId before minting (ERC721A increments after mint).
        tokenId = ERC721A._nextTokenId();
        // Mint exactly one token to the requested recipient.
        ERC721A._mint(to, 1);
        // Emit the mint event with the tokenId that was just minted.
        emit Mint(to, tokenId);
    }

    // function withdraw() external {
    //     (bool success,) = payable(msg.sender).call{value: address(this).balance}("");
    //     require(success, "Withdraw failed");
    // }
}
