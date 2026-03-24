// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {OnChainLab} from "src/OnChainLab.sol";

/// @title MockReentrantReceiver
/// @notice On receive(), calls back into the OnChainLab account's withdraw() or execute().
/// @dev Used exclusively for reentrancy behavior tests.
contract MockReentrantReceiver {
    enum AttackType {
        WITHDRAW,
        EXECUTE
    }

    address public target;
    AttackType public attackType;
    bool public attackTriggered;
    bool public attackSucceeded;
    bytes public attackRevertData;

    constructor(address _target, AttackType _attackType) {
        target = _target;
        attackType = _attackType;
    }

    receive() external payable {
        if (!attackTriggered) {
            attackTriggered = true;
            if (attackType == AttackType.WITHDRAW) {
                try OnChainLab(payable(target)).withdraw(address(this), 1 wei) {
                    attackSucceeded = true;
                } catch (bytes memory reason) {
                    attackRevertData = reason;
                }
            } else {
                try OnChainLab(payable(target)).execute(address(this), 1 wei, "", 0) {
                    attackSucceeded = true;
                } catch (bytes memory reason) {
                    attackRevertData = reason;
                }
            }
        }
    }
}
