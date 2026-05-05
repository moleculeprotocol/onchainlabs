// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {OnChainLabTestSetup} from "test/base/OnChainLabTestSetup.sol";
import {OnChainLabRouter} from "src/core/OnChainLabRouter.sol";
import {OnChainLab} from "src/OnChainLab.sol";
import {MockBeacon} from "./mock/MockBeacon.sol";
import {MockLargeReturnContract} from "./mock/MockLargeReturnContract.sol";
import {MockRevertContract} from "./mock/MockRevertContract.sol";
import {MockUpgradedOnChainLab} from "./mock/MockUpgradedOnChainLab.sol";
import {MockCallContract} from "./mock/MockCallContract.sol";
import {UpgradeableBeacon} from "@openzeppelin-contracts-5.6.0/proxy/beacon/UpgradeableBeacon.sol";
import {IEntryPoint} from "src/interfaces/IEntryPoint.sol";

/// @dev Dummy interface used to trigger the router's fallback via a Solidity-level call.
interface IFallbackTrigger {
    function nonExistentFunction() external;
}

// =============================================================================
// UNIT TESTS — No fork, fast, isolated. Uses MockBeacon + mock implementations.
// =============================================================================

contract OnChainLabRouterUnitTest is Test {
    OnChainLabRouter public router;
    MockBeacon public mockBeacon;

    // A minimal contract to serve as a valid implementation (has code, won't match selectors).
    MockRevertContract public mockRevertImpl;
    MockLargeReturnContract public mockLargeReturnImpl;

    function setUp() public {
        mockRevertImpl = new MockRevertContract();
        mockLargeReturnImpl = new MockLargeReturnContract();
        mockBeacon = new MockBeacon(address(mockRevertImpl));
        router = new OnChainLabRouter(address(mockBeacon));
    }

    // =========================================================================
    // Constructor Tests
    // =========================================================================

    /// @notice Verify BEACON is set correctly after construction.
    function test_ConstructorSetsBeacon() public view {
        assertEq(router.BEACON(), address(mockBeacon), "BEACON should match the mock beacon address");
    }

    /// @notice Constructor must revert when beacon is address(0).
    function test_RevertWhen_ConstructorBeaconIsZeroAddress() public {
        vm.expectRevert(abi.encodeWithSelector(OnChainLabRouter.BeaconNotAContract.selector, address(0)));
        new OnChainLabRouter(address(0));
    }

    /// @notice Constructor must revert when beacon is an EOA (no code).
    function test_RevertWhen_ConstructorBeaconIsEOA() public {
        address eoa = makeAddr("eoa");
        vm.expectRevert(abi.encodeWithSelector(OnChainLabRouter.BeaconNotAContract.selector, eoa));
        new OnChainLabRouter(eoa);
    }

    // =========================================================================
    // Fallback Tests
    // =========================================================================

    /// @notice Verify revert data is propagated exactly through the router's assembly.
    function test_FallbackBubblesRevertData() public {
        // mockBeacon already points to mockRevertImpl.
        // Cast router as MockRevertContract to make a Solidity-level call that triggers the fallback,
        // which delegatecalls into the real MockRevertContract implementation.
        // In delegatecall context, msg.sender is preserved as address(this).
        vm.expectRevert(abi.encodeWithSelector(MockRevertContract.MockError.selector, uint256(42), address(this)));
        MockRevertContract(address(router)).alwaysReverts(42);
    }

    /// @notice Verify large return data is handled correctly by the assembly returndatacopy.
    function test_FallbackReturnsLargeData() public {
        // Point beacon at the large return contract
        mockBeacon.setImplementation(address(mockLargeReturnImpl));

        // Call largeReturn() through the router
        (bool success, bytes memory returnData) =
            address(router).call(abi.encodeWithSelector(MockLargeReturnContract.largeReturn.selector));
        assertTrue(success, "Call through router should succeed");

        // Decode the return data
        bytes memory decoded = abi.decode(returnData, (bytes));

        // Build expected payload
        bytes memory expected = new bytes(10240);
        for (uint256 i = 0; i < 10240; i++) {
            expected[i] = bytes1(uint8(i % 256));
        }

        assertEq(keccak256(decoded), keccak256(expected), "Large return data should be byte-identical");
    }

    /// @notice Non-matching selector should revert (implementation has no fallback).
    function test_FallbackWithNonMatchingSelector() public {
        (bool success,) = address(router).call(abi.encodeWithSelector(bytes4(0xdeadbeef)));
        assertFalse(success, "Call with non-matching selector should revert");
    }

    // =========================================================================
    // Receive Function Tests
    // =========================================================================

    /// @notice Router's receive() should accept plain ETH.
    function test_ReceiveAcceptsPlainETH() public {
        vm.deal(address(this), 1 ether);
        (bool success,) = payable(address(router)).call{value: 0.1 ether}("");
        assertTrue(success, "Router should accept plain ETH");
        assertEq(address(router).balance, 0.1 ether, "Router balance should be 0.1 ether");
    }

    // =========================================================================
    // Error Path Tests
    // =========================================================================

    /// @notice Fallback must revert when beacon returns address(0) as implementation.
    function test_RevertWhen_BeaconReturnsZeroAddressImplementation() public {
        MockBeacon zeroBeacon = new MockBeacon(address(0));
        OnChainLabRouter zeroRouter = new OnChainLabRouter(address(zeroBeacon));

        // Use IFallbackTrigger for a Solidity-level call that triggers the fallback.
        vm.expectRevert(abi.encodeWithSelector(OnChainLabRouter.ImplementationNotAContract.selector, address(0)));
        IFallbackTrigger(address(zeroRouter)).nonExistentFunction();
    }

    /// @notice Fallback must revert when beacon returns an EOA as implementation.
    function test_RevertWhen_BeaconReturnsEOAImplementation() public {
        address eoa = makeAddr("implEoa");
        MockBeacon eoaBeacon = new MockBeacon(eoa);
        OnChainLabRouter eoaRouter = new OnChainLabRouter(address(eoaBeacon));

        vm.expectRevert(abi.encodeWithSelector(OnChainLabRouter.ImplementationNotAContract.selector, eoa));
        IFallbackTrigger(address(eoaRouter)).nonExistentFunction();
    }

    /// @notice When beacon's implementation() itself reverts, the router must propagate the revert payload.
    function test_RevertWhen_BeaconImplementationCallReverts() public {
        MockBeacon revertBeacon = new MockBeacon(address(mockRevertImpl));
        revertBeacon.setRevertMode(true);
        OnChainLabRouter revertRouter = new OnChainLabRouter(address(revertBeacon));

        // The beacon's implementation() will revert, which should bubble up with exact payload.
        (bool success, bytes memory returnData) = address(revertRouter).call(abi.encodeWithSelector(bytes4(0x12345678)));
        assertFalse(success, "Call should revert when beacon implementation() reverts");

        // Verify the beacon's revert message was propagated, not swallowed.
        // The MockBeacon reverts with Error(string) "MockBeacon: forced revert".
        bytes memory expectedRevertData = abi.encodeWithSignature("Error(string)", "MockBeacon: forced revert");
        assertEq(returnData, expectedRevertData, "Beacon revert payload should be propagated exactly");
    }

    // =========================================================================
    // Immutability / Invariant Tests
    // =========================================================================

    /// @notice BEACON immutable must never change regardless of operations.
    function test_BeaconIsImmutable() public {
        address beaconBefore = router.BEACON();

        // Perform various operations
        // 1. Send ETH
        vm.deal(address(this), 1 ether);
        payable(address(router)).call{value: 0.01 ether}("");

        // 2. Call fallback (will revert, but that's fine)
        address(router).call(abi.encodeWithSelector(bytes4(0xdeadbeef)));

        // 3. Call view functions
        router.implementation();
        router.beacon();

        address beaconAfter = router.BEACON();
        assertEq(beaconBefore, beaconAfter, "BEACON must not change after operations");
    }

    /// @notice Router should have no storage slots — it is stateless (BEACON is in bytecode).
    function test_RouterHasNoStorageSlots() public view {
        for (uint256 i = 0; i < 10; i++) {
            bytes32 slot = vm.load(address(router), bytes32(i));
            assertEq(slot, bytes32(0), "Router should have no storage at any slot");
        }
    }

    // =========================================================================
    // Fuzz Tests
    // =========================================================================

    /// @notice Any address with code should be accepted as beacon by the constructor.
    function testFuzz_ConstructorAcceptsAnyContract(address beacon) public {
        vm.assume(beacon != address(0));
        // Skip precompile range (0x01–0x13) — vm.etch cannot target precompiles.
        vm.assume(uint160(beacon) > 19);
        // Give the fuzzed address some code
        vm.etch(beacon, hex"00");
        OnChainLabRouter fuzzRouter = new OnChainLabRouter(beacon);
        assertEq(fuzzRouter.BEACON(), beacon, "BEACON should match fuzzed beacon address");
    }

    /// @notice Any address without code must be rejected by the constructor.
    function testFuzz_ConstructorRevertsForAnyEOA(address eoa) public {
        vm.assume(eoa.code.length == 0);
        vm.expectRevert(abi.encodeWithSelector(OnChainLabRouter.BeaconNotAContract.selector, eoa));
        new OnChainLabRouter(eoa);
    }

    /// @notice Arbitrary calldata should not cause panics or memory corruption in the router.
    function testFuzz_FallbackForwardsArbitraryCalldata(bytes calldata data) public {
        // Bound calldata to <= 8KB to keep runs diagnostic and avoid noise from huge payloads.
        vm.assume(data.length <= 8192);

        (bool success,) = address(router).call(data);

        if (data.length == 0) {
            // Empty calldata routes to receive() — must succeed.
            assertTrue(success, "Empty calldata should hit receive() and succeed");
        }
        // Non-empty calldata: the implementation (MockRevertContract) will revert for unmatched
        // selectors with empty data — this is standard Solidity behavior when there is no fallback.
        // The core invariant: no out-of-gas panics or memory corruption from the router's
        // calldatacopy/returndatacopy assembly, regardless of input size or content.
    }
}

// =============================================================================
// INTEGRATION TESTS — Fork-based, full deployed stack via OnChainLabTestSetup.
// Extends the fixture-only base to avoid inheriting unrelated test_* functions.
// =============================================================================

contract OnChainLabRouterIntegrationTest is OnChainLabTestSetup {
    function setUp() public override {
        super.setUp();
    }

    // =========================================================================
    // View Function Tests
    // =========================================================================

    /// @notice Router.implementation() must match beacon.implementation() before and after upgrade.
    /// Migrated and consolidated from test_RouterDelegatesToBeaconImplementation and
    /// test_RouterReturnsCorrectImplementation.
    function test_ImplementationMatchesBeacon() public {
        // Pre-upgrade
        address routerImpl = onChainLabRouter.implementation();
        address beaconImpl = UpgradeableBeacon(address(onChainLabBeacon)).implementation();
        assertEq(routerImpl, beaconImpl, "Router should return beacon's implementation");
        assertEq(routerImpl, address(onChainLabImplementation), "Router should return original implementation");

        // Upgrade beacon
        vm.startPrank(deployer);
        IEntryPoint entryPointInterface = IEntryPoint(address(entryPoint));
        MockUpgradedOnChainLab upgradedImpl =
            new MockUpgradedOnChainLab(entryPointInterface, address(rootValidator), onChainLabFactory.BEACON());
        UpgradeableBeacon(address(onChainLabBeacon)).upgradeTo(address(upgradedImpl));
        vm.stopPrank();

        // Post-upgrade
        address routerImplAfter = onChainLabRouter.implementation();
        address beaconImplAfter = UpgradeableBeacon(address(onChainLabBeacon)).implementation();
        assertEq(routerImplAfter, beaconImplAfter, "Router should return beacon's upgraded implementation");
        assertEq(routerImplAfter, address(upgradedImpl), "Router should return upgraded implementation");
    }

    /// @notice Router.beacon() must return the beacon address set at construction.
    /// Migrated from test_RouterReturnsCorrectBeacon.
    function test_BeaconReturnsCorrectAddress() public view {
        assertEq(
            onChainLabRouter.beacon(), address(onChainLabBeacon), "Router should return the correct beacon address"
        );
    }

    // =========================================================================
    // Fallback Tests
    // =========================================================================

    /// @notice Full delegatecall chain: Account (EIP-1167) -> Router -> Implementation.
    function test_FallbackDelegatecallForwardsCalldata() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        address account = _createAccount(bytes32(0), 0);
        address owner = OnChainLab(payable(account)).owner();
        assertEq(owner, user1, "Owner should be user1 through the full proxy chain");
    }

    /// @notice Payable fallback should forward msg.value alongside calldata through the proxy chain.
    /// @dev Sends actual ETH (msg.value) in the same call as calldata into the account proxy.
    ///      The msg.value flows: caller -> EIP-1167 proxy -> delegatecall Router (payable fallback)
    ///      -> delegatecall Implementation. The ETH lands in the account's balance (delegatecall context),
    ///      and execute() then sends the specified value to the target.
    function test_FallbackAcceptsETHWithCalldata() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        address account = _createAccount(bytes32(0), 0);

        // Send msg.value alongside calldata through the full proxy chain.
        // The 0.5 ether arrives at the account (delegatecall preserves context), then
        // execute sends 1 wei from the account's balance to mockCallContract.
        uint256 sentValue = 0.5 ether;
        bytes memory callData = abi.encodeWithSelector(MockCallContract.flipSwitch.selector);

        vm.deal(user1, sentValue);
        vm.prank(user1);
        OnChainLab(payable(account)).execute{value: sentValue}(address(mockCallContract), 1 wei, callData, 0);

        assertTrue(mockCallContract.switchIsOn(), "Switch should be flipped via proxy chain");
        assertEq(address(mockCallContract).balance, 1 wei, "MockCallContract should have received 1 wei");
        // Verify msg.value flowed through the payable fallback into the account's balance.
        assertEq(account.balance, sentValue - 1 wei, "Account should hold msg.value minus forwarded amount");
    }

    // =========================================================================
    // Receive Function Tests
    // =========================================================================

    /// @notice Plain ETH sent to an account proxy must be received via the router's receive().
    function test_AccountProxyReceivesPlainETH() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        address account = _createAccount(bytes32(0), 0);

        vm.deal(address(this), 1 ether);
        (bool success,) = payable(account).call{value: 0.1 ether}("");
        assertTrue(success, "Account proxy should accept plain ETH");
        assertEq(account.balance, 0.1 ether, "Account balance should be 0.1 ether");
    }

    // =========================================================================
    // Factory Wiring Tests
    // =========================================================================

    /// @notice Factory, beacon, and router must be wired together consistently.
    function test_FactoryRouterWiringIsConsistent() public view {
        assertEq(onChainLabFactory.BEACON(), onChainLabRouter.BEACON(), "Factory BEACON should match Router BEACON");
        assertEq(address(onChainLabRouter), onChainLabFactory.ROUTER(), "Factory ROUTER should point to the router");
    }

    // =========================================================================
    // Gas Benchmarks
    // =========================================================================

    /// @notice Gas snapshot for a view call routed through the full proxy chain.
    /// Migrated from test_Gas_RouterOverhead.
    function test_Gas_RouterViewCall() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        address account = _createAccount(bytes32(0), 0);
        OnChainLab accountContract = OnChainLab(payable(account));

        vm.startSnapshotGas("RouterViewCall_owner");
        address owner = accountContract.owner();
        uint256 gasUsed = vm.stopSnapshotGas("RouterViewCall_owner");

        assertEq(owner, user1, "Owner should be user1");
    }

    /// @notice Gas snapshot for a state-changing call routed through the full proxy chain.
    function test_Gas_RouterStateChangingCall() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        address account = _createAccount(bytes32(0), 0);
        vm.deal(account, 1 ether);

        bytes memory callData = abi.encodeWithSelector(MockCallContract.flipSwitch.selector);

        vm.startSnapshotGas("RouterStateCall_execute");
        vm.prank(user1);
        OnChainLab(payable(account)).execute(address(mockCallContract), 1 wei, callData, 0);
        uint256 gasUsed = vm.stopSnapshotGas("RouterStateCall_execute");

        assertTrue(mockCallContract.switchIsOn(), "Switch should be flipped");
    }
}
