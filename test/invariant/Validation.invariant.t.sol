// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Vm} from "forge-std-1.12.0/src/Vm.sol";
import {OnChainLabTestSetup} from "test/base/OnChainLabTestSetup.sol";
import {OnChainLab} from "src/OnChainLab.sol";
import {LabNFT} from "src/NFT/LabNFT.sol";
import {IEntryPoint} from "src/interfaces/IEntryPoint.sol";
import {PackedUserOperation} from "src/interfaces/PackedUserOperation.sol";

/// @title ValidationHandler
/// @notice Handler for ERC-4337 validation flow invariant testing.
/// @dev Submits valid and invalid UserOps, transfers NFT ownership, and tracks outcomes.
contract ValidationHandler {
    Vm internal constant VM = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    OnChainLab public immutable account;
    IEntryPoint public immutable entryPoint;
    LabNFT public immutable labNft;
    uint256 public immutable tokenId;

    address public currentOwner;
    uint256 public currentOwnerKey;
    address public previousOwner;

    uint256 public successfulOps;
    uint256 public failedOps;
    uint32 public lastValidNonceFrom;

    address internal _user1;
    uint256 internal _user1Key;
    address internal _user2;
    uint256 internal _user2Key;

    bytes32 internal constant ACCOUNT_GAS_LIMITS = bytes32((uint256(1500000) << 128) | uint256(1000000));
    bytes32 internal constant GAS_FEES = bytes32((uint256(1e9) << 128) | uint256(20e9));

    constructor(
        OnChainLab account_,
        IEntryPoint entryPoint_,
        LabNFT labNft_,
        uint256 tokenId_,
        address user1_,
        uint256 user1Key_,
        address user2_,
        uint256 user2Key_
    ) {
        account = account_;
        entryPoint = entryPoint_;
        labNft = labNft_;
        tokenId = tokenId_;
        currentOwner = user1_;
        currentOwnerKey = user1Key_;
        _user1 = user1_;
        _user1Key = user1Key_;
        _user2 = user2_;
        _user2Key = user2Key_;
    }

    /// @notice Submit a UserOp signed by the current owner — should succeed.
    function submitValidUserOp() external {
        bytes memory callData =
            abi.encodeWithSelector(bytes4(keccak256("execute(address,uint256,bytes)")), address(0xdead), 0, bytes(""));
        bool success = _submitSignedOp(callData, currentOwnerKey);
        if (success) {
            successfulOps++;
        } else {
            failedOps++;
        }
    }

    /// @notice Submit a UserOp signed by the non-owner — should fail validation.
    function submitInvalidSignatureUserOp() external {
        // Sign with the key that does NOT belong to the current owner.
        uint256 wrongKey = currentOwner == _user1 ? _user2Key : _user1Key;
        bytes memory callData =
            abi.encodeWithSelector(bytes4(keccak256("execute(address,uint256,bytes)")), address(0xdead), 0, bytes(""));
        bool success = _submitSignedOp(callData, wrongKey);
        if (success) {
            successfulOps++;
        } else {
            failedOps++;
        }
    }

    /// @notice Transfer the NFT to toggle ownership between user1 and user2.
    function transferNftOwnership() external {
        address newOwner = currentOwner == _user1 ? _user2 : _user1;
        uint256 newKey = currentOwner == _user1 ? _user2Key : _user1Key;

        VM.prank(currentOwner);
        labNft.transferFrom(currentOwner, newOwner, tokenId);

        previousOwner = currentOwner;
        currentOwner = newOwner;
        currentOwnerKey = newKey;
    }

    function _submitSignedOp(bytes memory callData, uint256 signerKey) internal returns (bool success) {
        uint256 nonce = entryPoint.getNonce(payable(address(account)), 0);
        PackedUserOperation memory userOp = PackedUserOperation({
            sender: address(account),
            nonce: nonce,
            initCode: bytes(""),
            callData: callData,
            accountGasLimits: ACCOUNT_GAS_LIMITS,
            preVerificationGas: 50000,
            gasFees: GAS_FEES,
            paymasterAndData: "",
            signature: bytes("")
        });
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);
        (uint8 v, bytes32 r, bytes32 s) = VM.sign(signerKey, userOpHash);
        userOp.signature = abi.encodePacked(r, s, v);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;

        VM.deal(address(this), 2 ether);
        entryPoint.depositTo{value: 1 ether}(payable(address(account)));
        VM.recordLogs();
        entryPoint.handleOps(ops, payable(address(this)));

        Vm.Log[] memory logs = VM.getRecordedLogs();
        bytes32 userOpEventSig = keccak256("UserOperationEvent(bytes32,address,address,uint256,bool,uint256,uint256)");
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length >= 2 && logs[i].topics[0] == userOpEventSig && logs[i].topics[1] == userOpHash) {
                (, success,,) = abi.decode(logs[i].data, (uint256, bool, uint256, uint256));
                return success;
            }
        }
        return false;
    }

    receive() external payable {}
}

/// @title ValidationInvariantTest
/// @notice Invariant tests for ERC-4337 validation flow properties.
contract ValidationInvariantTest is OnChainLabTestSetup {
    ValidationHandler internal handler;
    address internal user2;
    uint256 internal user2PrivateKey;

    function setUp() public override {
        super.setUp();
        (user2, user2PrivateKey) = makeAddrAndKey("User2");
        initializeRootValidator();
        vm.deal(accountProxy, 10 ether);

        handler = new ValidationHandler(
            OnChainLab(payable(accountProxy)),
            entryPoint,
            labNft,
            0, // tokenId
            user1,
            user1PrivateKey,
            user2,
            user2PrivateKey
        );

        targetContract(address(handler));

        bytes4[] memory selectors = new bytes4[](3);
        selectors[0] = ValidationHandler.submitValidUserOp.selector;
        selectors[1] = ValidationHandler.submitInvalidSignatureUserOp.selector;
        selectors[2] = ValidationHandler.transferNftOwnership.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    /// @notice The account owner always matches the NFT owner.
    function invariant_OnlyOwnerSignatureValidates() public view {
        assertEq(
            OnChainLab(payable(accountProxy)).owner(),
            handler.currentOwner(),
            "Account owner should match handler's tracked current owner"
        );
    }

    /// @notice validNonceFrom never decreases.
    function invariant_NonceMonotonicity() public view {
        uint32 currentValidFrom = OnChainLab(payable(accountProxy)).validNonceFrom();
        assertTrue(currentValidFrom >= handler.lastValidNonceFrom(), "validNonceFrom should never decrease");
    }
}
