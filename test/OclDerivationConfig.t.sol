// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {Ownable} from "@openzeppelin-contracts-5.6.0/access/Ownable.sol";

import {OclDerivationConfig} from "src/core/OclDerivationConfig.sol";

contract OclDerivationConfigTest is Test {
    address internal owner;
    address internal nonOwner;
    address internal registry;
    address internal router;
    address internal labNft;

    OclDerivationConfig internal config;

    function setUp() public {
        owner = makeAddr("owner");
        nonOwner = makeAddr("non-owner");
        registry = makeAddr("registry");
        router = makeAddr("router");
        labNft = makeAddr("lab-nft");

        config = new OclDerivationConfig(registry, router, labNft, owner);
    }

    /// @notice Asserts the owner can bind the factory once and the bind emits `FactoryUpdated`.
    function test_SetFactory_FirstCallSucceedsAndEmitsEvent() public {
        address factory = makeAddr("factory");

        vm.expectEmit(true, false, false, false, address(config));
        emit OclDerivationConfig.FactoryUpdated(factory);

        vm.prank(owner);
        config.setFactory(factory);

        assertEq(config.factory(), factory, "factory not set");
    }

    /// @notice Asserts `setFactory` reverts on the second call. The first bind is permanent;
    ///         a rotation would silently break the active factory's `notifyIdentityCreated`
    ///         call path on `LabNFT`.
    function test_RevertWhen_SetFactory_AlreadySet() public {
        address firstFactory = makeAddr("first-factory");
        address secondFactory = makeAddr("second-factory");

        vm.prank(owner);
        config.setFactory(firstFactory);

        vm.expectRevert(OclDerivationConfig.FactoryAlreadySet.selector);
        vm.prank(owner);
        config.setFactory(secondFactory);

        // Confirm the first factory is still the bound one — no partial mutation.
        assertEq(config.factory(), firstFactory, "factory must remain unchanged after revert");
    }

    /// @notice Asserts the existing zero-address rejection on the first (unset) call.
    function test_RevertWhen_SetFactory_ZeroAddress() public {
        vm.expectRevert(OclDerivationConfig.InvalidFactory.selector);
        vm.prank(owner);
        config.setFactory(address(0));
    }

    /// @notice Asserts a non-owner caller is rejected by OZ's `Ownable` access gate.
    function test_RevertWhen_SetFactory_NonOwner() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, nonOwner));
        vm.prank(nonOwner);
        config.setFactory(makeAddr("any-factory"));
    }
}
