// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {OnChainLabTestSetup} from "test/base/OnChainLabTestSetup.sol";
import {Vm} from "forge-std-1.12.0/src/Vm.sol";

import {OnChainLab} from "src/OnChainLab.sol";
import {ExecLib} from "src/utils/ExecLib.sol";
import {PackedUserOperation} from "src/interfaces/PackedUserOperation.sol";
import {MockPaymaster} from "test/mock/MockPaymaster.sol";
import {MockCallContract} from "test/mock/MockCallContract.sol";

import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";
import {IDidVerifier} from "src/interfaces/IDidVerifier.sol";
import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {MockDidVerifier} from "test/mock/MockDidVerifier.sol";
import {MockOclDerivationConfig} from "test/mock/MockOclDerivationConfig.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";
import {DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT} from "src/types/Constants.sol";

/// @title SponsoredFlowsTest
/// @notice Verifies end-to-end sponsored (paymaster) flows
///         for account creation and DID linking.
contract SponsoredFlowsTest is OnChainLabTestSetup {
    MockPaymaster internal mockPaymaster;
    MoleculeOclDidRegistry internal didRegistry;
    MockDidVerifier internal mockDidVerifier;
    MockOclDerivationConfig internal mockDerivConfig;

    bytes32 internal constant ACCOUNT_GAS_LIMITS = bytes32((uint256(1500000) << 128) | uint256(1000000));
    bytes32 internal constant GAS_FEES = bytes32((uint256(1e9) << 128) | uint256(20e9));

    function setUp() public override {
        super.setUp();

        vm.startPrank(deployer);
        mockPaymaster = new MockPaymaster(entryPoint);
        vm.stopPrank();

        // Fund the paymaster's EntryPoint deposit.
        vm.deal(address(this), 5 ether);
        mockPaymaster.deposit{value: 5 ether}();

        vm.startPrank(deployer);

        // Deploy DID registry for the linkDid integration test.
        MoleculeOclDidRegistry didImpl = new MoleculeOclDidRegistry();
        ERC1967Proxy didProxy =
            new ERC1967Proxy(address(didImpl), abi.encodeCall(MoleculeOclDidRegistry.initialize, (deployer, deployer)));
        didRegistry = MoleculeOclDidRegistry(address(didProxy));

        mockDidVerifier = new MockDidVerifier();
        mockDerivConfig = new MockOclDerivationConfig();

        didRegistry.setDerivationConfig(address(mockDerivConfig));
        didRegistry.setVerifier(
            DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, IDidVerifier(address(mockDidVerifier))
        );
        // Grant RELAYER_ROLE to the deployer address (used as a relayer) — we'll grant to the account in the test.
        vm.stopPrank();
    }

    /// @dev Encodes paymasterAndData: paymaster(20) || verificationGasLimit(16) || postOpGasLimit(16).
    function _encodePaymasterAndData(address paymaster, uint128 verificationGas, uint128 postOpGas)
        internal
        pure
        returns (bytes memory)
    {
        return abi.encodePacked(paymaster, verificationGas, postOpGas);
    }

    /// @dev Builds and signs a UserOp with paymaster.
    function _buildSignedPaymasterOp(address account, bytes memory callData)
        internal
        view
        returns (PackedUserOperation memory userOp, bytes32 userOpHash)
    {
        uint256 nonce = entryPoint.getNonce(payable(account), 0);
        bytes memory paymasterAndData = _encodePaymasterAndData(address(mockPaymaster), 200000, 50000);

        userOp = PackedUserOperation({
            sender: account,
            nonce: nonce,
            initCode: bytes(""),
            callData: callData,
            accountGasLimits: ACCOUNT_GAS_LIMITS,
            preVerificationGas: 50000,
            gasFees: GAS_FEES,
            paymasterAndData: paymasterAndData,
            signature: bytes("")
        });
        userOpHash = entryPoint.getUserOpHash(userOp);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash);
        userOp.signature = abi.encodePacked(r, s, v);
    }

    // ============================================================================
    // SPONSORED FLOWS
    // ============================================================================

    /// @notice Sponsored account creation via paymaster.
    /// @dev Mints an NFT for user1, creates the account, then executes a sponsored UserOp.
    ///      Account has zero ETH — paymaster covers all gas.
    function test_SponsoredCreateAccount_ViaPaymaster() public {
        // Create account with zero ETH.
        initializeRootValidator();
        // Account has no ETH and no EntryPoint deposit.
        assertEq(accountProxy.balance, 0, "Account should have zero ETH");
        assertEq(entryPoint.balanceOf(payable(accountProxy)), 0, "Account should have zero EP deposit");

        // Execute a no-op call — paymaster sponsors gas.
        bytes memory callData =
            abi.encodeWithSelector(bytes4(keccak256("execute(address,uint256,bytes)")), deployer, 0, bytes(""));
        (PackedUserOperation memory userOp, bytes32 userOpHash) = _buildSignedPaymasterOp(accountProxy, callData);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;

        vm.startPrank(bundler);
        vm.deal(bundler, 1 ether);
        vm.recordLogs();
        entryPoint.handleOps(ops, payable(deployer));
        vm.stopPrank();

        _assertUserOpSucceeded(userOpHash);
    }

    /// @notice Sponsored DID linking via paymaster — account calls didRegistry.linkDid through execute.
    /// @dev Account has zero ETH. Paymaster sponsors gas. The DID is linked via the account's execute.
    function test_SponsoredLinkDid_ViaPaymaster() public {
        initializeRootValidator();

        // Grant RELAYER_ROLE to the account so it can call linkDid.
        bytes32 relayerRole = didRegistry.RELAYER_ROLE();
        vm.prank(deployer);
        didRegistry.grantRole(relayerRole, accountProxy);

        // Register the correct account address for tokenId 0 in the mock derivation config,
        // so the OCL ID semantic binding validation passes.
        mockDerivConfig.setAccount(0, accountProxy);

        // Build the OCL ID for this account.
        (,, uint256 tokenId) = OnChainLab(payable(accountProxy)).token();
        bytes32 oclId = OclIdLib.deriveEvmOclId(accountProxy, tokenId);

        // Build the linkDid request.
        IMoleculeOclDidRegistry.LinkDidRequest memory req = IMoleculeOclDidRegistry.LinkDidRequest({
            oclId: oclId,
            provider: DID_REGISTRY_PROVIDER_ODF,
            subject: DID_REGISTRY_SUBJECT_ACCOUNT,
            did: "did:pkh:eip155:1:0x1234567890abcdef1234567890abcdef12345678",
            requestId: keccak256("sponsored-link-req-1"),
            deadline: block.timestamp + 1 hours
        });

        bytes memory proof = hex"deadbeef";
        IMoleculeOclDidRegistry.LinkDidAttestation[] memory attestations =
            new IMoleculeOclDidRegistry.LinkDidAttestation[](0);

        // Encode the linkDid call to be executed by the account.
        bytes memory linkDidCallData =
            abi.encodeWithSelector(MoleculeOclDidRegistry.linkDid.selector, req, proof, attestations);

        // Wrap in execute(address,uint256,bytes) targeting the DID registry.
        bytes memory execCallData = abi.encodeWithSelector(
            bytes4(keccak256("execute(address,uint256,bytes)")), address(didRegistry), 0, linkDidCallData
        );

        (PackedUserOperation memory userOp, bytes32 userOpHash) = _buildSignedPaymasterOp(accountProxy, execCallData);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;

        vm.startPrank(bundler);
        vm.deal(bundler, 1 ether);
        vm.recordLogs();
        entryPoint.handleOps(ops, payable(deployer));
        vm.stopPrank();

        _assertUserOpSucceeded(userOpHash);

        // Verify the DID was actually linked.
        string memory activeDid =
            didRegistry.getActiveDid(oclId, DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT);
        assertEq(
            keccak256(bytes(activeDid)),
            keccak256(bytes("did:pkh:eip155:1:0x1234567890abcdef1234567890abcdef12345678")),
            "DID should be linked after sponsored flow"
        );
    }
}
