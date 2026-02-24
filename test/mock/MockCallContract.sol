// Basic mock contract for testing the `execute` function of the ERC6551Account.

// SPDX-License-Identifier: MIT

pragma solidity ^0.8.33;

contract MockCallContract {
    bool public switchIsOn = false;

    function flipSwitch() external payable {
        require(msg.value > 0, "No value sent");

        switchIsOn = !switchIsOn;
    }

    function balance() external view returns (uint256) {
        return address(this).balance;
    }
}
