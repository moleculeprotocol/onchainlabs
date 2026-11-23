// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

// -----------------------------------------------------------------------------
// Baseline gas snapshots: what the same operations cost on two widely deployed
// account systems, measured in the same forked environment as the OnChainLab
// gas tests in `test/OnChainLab.t.sol`.
// -----------------------------------------------------------------------------
//
// Baselines (bytecode already deployed on the fork, called as is):
//   - Tokenbound AccountV3, the production ERC-6551 account from Tokenbound, created through the
//     canonical ERC-6551 registry and initialized through its AccountProxy.
//   - Safe v1.4.1, one owner, threshold one, created through SafeProxyFactory.
//
// Method, mirroring `test_Gas_AccountCreationAndInitialization` and
// `test_Gas_DirectExecute`:
//   - The NFT mint is outside the measured region for the token-bound baseline,
//     as it is for the OnChainLab measurement.
//   - The executed call is the same: `MockCallContract.flipSwitch()` with 1 wei.
//   - The Safe call is authorized by the owner as `msg.sender` (signature type 1,
//     pre-approved by caller), which is the closest equivalent of an owner calling
//     `execute` directly. No `ecrecover` is involved on either side.
//
// The same limits as the other gas tests apply: these are region measurements in
// one test execution and exclude per-transaction base gas and rollup data fees.
// -----------------------------------------------------------------------------

import {OnChainLabTestSetup} from "test/base/OnChainLabTestSetup.sol";
import {MockCallContract} from "test/mock/MockCallContract.sol";

interface IBaselineERC6551Registry {
    function createAccount(
        address implementation,
        bytes32 salt,
        uint256 chainId,
        address tokenContract,
        uint256 tokenId
    ) external returns (address);
}

interface ITokenboundAccountProxy {
    function initialize(address implementation) external;
}

interface ITokenboundAccountV3 {
    function execute(address to, uint256 value, bytes calldata data, uint8 operation)
        external
        payable
        returns (bytes memory);
    function owner() external view returns (address);
    function state() external view returns (uint256);
}

interface ISafeProxyFactory {
    function createProxyWithNonce(address singleton, bytes memory initializer, uint256 saltNonce)
        external
        returns (address proxy);
}

interface ISafe {
    function setup(
        address[] calldata owners,
        uint256 threshold,
        address to,
        bytes calldata data,
        address fallbackHandler,
        address paymentToken,
        uint256 payment,
        address payable paymentReceiver
    ) external;
    function execTransaction(
        address to,
        uint256 value,
        bytes calldata data,
        uint8 operation,
        uint256 safeTxGas,
        uint256 baseGas,
        uint256 gasPrice,
        address gasToken,
        address payable refundReceiver,
        bytes memory signatures
    ) external payable returns (bool success);
    function getOwners() external view returns (address[] memory);
    function nonce() external view returns (uint256);
}

/// @title BaselineGasTest
/// @notice Gas for account creation and a single owner-authorized call on Tokenbound AccountV3 and Safe v1.4.1.
contract BaselineGasTest is OnChainLabTestSetup {
    // Canonical deployments, same address on every supported chain.
    address internal constant CANONICAL_ERC6551_REGISTRY = 0x000000006551c19487814612e58FE06813775758;
    address internal constant TOKENBOUND_ACCOUNT_PROXY = 0x55266d75D1a14E4572138116aF39863Ed6596E7F;
    address internal constant TOKENBOUND_ACCOUNT_V3 = 0x41C8f39463A868d3A88af00cd0fe7102F30E44eC;
    address internal constant SAFE_PROXY_FACTORY_1_4_1 = 0x4e1DCf7AD4e460CfD30791CCC4F9c8a4f820ec67;
    address internal constant SAFE_SINGLETON_1_4_1 = 0x41675C099F32341bf84BFc5382aF534df5C7461a;
    address internal constant SAFE_FALLBACK_HANDLER_1_4_1 = 0xfd0732Dc9E303f09fCEf3a7388Ad10A83459Ec99;

    /// @dev Fails loudly if the fork lacks a baseline deployment. Called outside every measured region.
    function _assertBaselinesDeployed() internal view {
        assertGt(CANONICAL_ERC6551_REGISTRY.code.length, 0, "ERC-6551 registry missing on fork");
        assertGt(TOKENBOUND_ACCOUNT_PROXY.code.length, 0, "Tokenbound AccountProxy missing on fork");
        assertGt(TOKENBOUND_ACCOUNT_V3.code.length, 0, "Tokenbound AccountV3 missing on fork");
        assertGt(SAFE_PROXY_FACTORY_1_4_1.code.length, 0, "SafeProxyFactory missing on fork");
        assertGt(SAFE_SINGLETON_1_4_1.code.length, 0, "Safe singleton missing on fork");
        assertGt(SAFE_FALLBACK_HANDLER_1_4_1.code.length, 0, "Safe fallback handler missing on fork");
    }

    // ------------------------------------------------------------------
    // Tokenbound AccountV3 (reference ERC-6551 account)
    // ------------------------------------------------------------------

    function _createTokenboundAccount(uint256 tokenId) internal returns (address account) {
        account = IBaselineERC6551Registry(CANONICAL_ERC6551_REGISTRY)
            .createAccount(TOKENBOUND_ACCOUNT_PROXY, bytes32(0), block.chainid, address(labNft), tokenId);
        ITokenboundAccountProxy(account).initialize(TOKENBOUND_ACCOUNT_V3);
    }

    function test_Gas_Baseline_Tokenbound_AccountCreationAndInitialization() public {
        vm.prank(user1);
        labNft.mint(user1);

        vm.startSnapshotGas("Baseline_Tokenbound_AccountCreationAndInit");
        address account = _createTokenboundAccount(0);
        vm.stopSnapshotGas("Baseline_Tokenbound_AccountCreationAndInit");

        assertGt(account.code.length, 0, "account not deployed");
        assertEq(ITokenboundAccountV3(account).owner(), user1, "owner should be the NFT holder");
        _assertBaselinesDeployed();
    }

    function test_Gas_Baseline_Tokenbound_DirectExecute() public {
        vm.prank(user1);
        labNft.mint(user1);
        address account = _createTokenboundAccount(0);
        vm.deal(account, 1 ether);
        bytes memory callData = abi.encodeWithSelector(MockCallContract.flipSwitch.selector);
        uint256 stateBefore = ITokenboundAccountV3(account).state();

        vm.startSnapshotGas("Baseline_Tokenbound_DirectExecute");
        vm.prank(user1);
        ITokenboundAccountV3(account).execute(address(mockCallContract), 1 wei, callData, 0);
        vm.stopSnapshotGas("Baseline_Tokenbound_DirectExecute");

        assertTrue(mockCallContract.switchIsOn(), "switch should be flipped");
        assertTrue(ITokenboundAccountV3(account).state() != stateBefore, "state should change");
        _assertBaselinesDeployed();
    }

    // ------------------------------------------------------------------
    // Safe v1.4.1, one owner, threshold one
    // ------------------------------------------------------------------

    function _createSafe() internal returns (address safe) {
        address[] memory owners = new address[](1);
        owners[0] = user1;
        bytes memory initializer = abi.encodeCall(
            ISafe.setup,
            (owners, 1, address(0), bytes(""), SAFE_FALLBACK_HANDLER_1_4_1, address(0), 0, payable(address(0)))
        );
        safe = ISafeProxyFactory(SAFE_PROXY_FACTORY_1_4_1)
            .createProxyWithNonce(SAFE_SINGLETON_1_4_1, initializer, uint256(keccak256("BaselineGasTest")));
    }

    function test_Gas_Baseline_Safe_AccountCreationAndSetup() public {
        vm.startSnapshotGas("Baseline_Safe_AccountCreationAndSetup");
        address safe = _createSafe();
        vm.stopSnapshotGas("Baseline_Safe_AccountCreationAndSetup");

        address[] memory owners = ISafe(safe).getOwners();
        assertEq(owners.length, 1, "one owner expected");
        assertEq(owners[0], user1, "owner should be user1");
        _assertBaselinesDeployed();
    }

    function test_Gas_Baseline_Safe_OwnerExecTransaction() public {
        address safe = _createSafe();
        vm.deal(safe, 1 ether);
        bytes memory callData = abi.encodeWithSelector(MockCallContract.flipSwitch.selector);
        // Signature type 1: hash approved by the owner because the owner is msg.sender.
        bytes memory signature = abi.encodePacked(bytes32(uint256(uint160(user1))), bytes32(0), uint8(1));

        vm.startSnapshotGas("Baseline_Safe_OwnerExecTransaction");
        vm.prank(user1);
        bool success = ISafe(safe)
            .execTransaction(
                address(mockCallContract), 1 wei, callData, 0, 0, 0, 0, address(0), payable(address(0)), signature
            );
        vm.stopSnapshotGas("Baseline_Safe_OwnerExecTransaction");

        assertTrue(success, "Safe transaction should succeed");
        assertTrue(mockCallContract.switchIsOn(), "switch should be flipped");
        assertEq(ISafe(safe).nonce(), 1, "Safe nonce should be incremented");
        _assertBaselinesDeployed();
    }
}
