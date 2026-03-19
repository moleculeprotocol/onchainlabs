// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Vm} from "forge-std-1.12.0/src/Vm.sol";
import {OnChainLabTestSetup} from "test/base/OnChainLabTestSetup.sol";
import {OnChainLab} from "src/OnChainLab.sol";

contract InvalidateNonceHandler {
    Vm internal constant VM = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    OnChainLab public immutable account;
    address public immutable owner;
    uint32 public ghostCurrentNonce;
    uint32 public ghostValidNonceFrom;

    constructor(OnChainLab _account, address _owner) {
        account = _account;
        owner = _owner;
        ghostCurrentNonce = _account.currentNonce();
        ghostValidNonceFrom = _account.validNonceFrom();
    }

    function invalidateAsOwner(uint32 newNonce) external {
        if (newNonce <= ghostValidNonceFrom) return;
        VM.prank(owner);
        try account.invalidateNonce(newNonce) {
            ghostValidNonceFrom = newNonce;
            if (ghostCurrentNonce < newNonce) {
                ghostCurrentNonce = newNonce;
            }
        } catch {}
    }
}

contract InvalidateNonceInvariantTest is OnChainLabTestSetup {
    InvalidateNonceHandler internal handler;

    function setUp() public override {
        super.setUp();
        initializeRootValidator();
        handler = new InvalidateNonceHandler(OnChainLab(payable(accountProxy)), user1);
        targetContract(address(handler));
    }

    function invariant_CurrentAndValidNonceMonotonic() external view {
        OnChainLab account = OnChainLab(payable(accountProxy));
        assertGe(account.currentNonce(), 1, "Current nonce should never move below initialized value");
        assertGe(account.validNonceFrom(), 0, "Valid nonce floor should never underflow");
        assertGe(account.currentNonce(), account.validNonceFrom(), "Current nonce should stay >= valid nonce floor");
        assertGe(account.currentNonce(), handler.ghostCurrentNonce(), "Current nonce should be monotonic");
        assertGe(account.validNonceFrom(), handler.ghostValidNonceFrom(), "Valid nonce floor should be monotonic");
    }

    function invariant_CurrentNonceAtLeastValidFrom() external view {
        OnChainLab account = OnChainLab(payable(accountProxy));
        assertGe(
            account.currentNonce(), account.validNonceFrom(), "Current nonce should always be >= valid nonce floor"
        );
    }
}
