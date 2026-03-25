// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";

import {OnChainLabFactory} from "src/factory/OnChainLabFactory.sol";
import {IOnChainLabFactory} from "src/interfaces/IOnChainLabFactory.sol";
import {ERC6551Registry} from "src/core/ERC6551Registry.sol";
import {ERC7484Registry} from "src/ERC7484Registry/ERC7484Registry.sol";
import {LabNFT} from "src/NFT/LabNFT.sol";
import {RootValidator} from "src/modules/validator/RootValidator.sol";
import {OclDerivationConfig} from "src/core/OclDerivationConfig.sol";
import {IEntryPoint} from "src/interfaces/IEntryPoint.sol";

/// @title OnChainLabFactoryTest
/// @notice Tests for the FACTORY_CONFIGURATOR refactor (Step 1 of CREATE2 deterministic deployment).
contract OnChainLabFactoryTest is Test {
    ERC6551Registry public erc6551Registry;
    ERC7484Registry public erc7484Registry;
    LabNFT public labNft;
    RootValidator public rootValidator;
    IEntryPoint public entryPoint;

    address public deployer;
    address public configurator;
    address public attacker;
    address public moleculeAttestor;

    uint256 public sepoliaFork;

    function setUp() public {
        sepoliaFork = vm.createFork(vm.envString("SEPOLIA_RPC"), 9628905);
        vm.selectFork(sepoliaFork);

        entryPoint = IEntryPoint(payable(0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108));

        deployer = makeAddr("Deployer");
        configurator = makeAddr("Configurator");
        attacker = makeAddr("Attacker");
        moleculeAttestor = makeAddr("MoleculeAttestor");

        vm.startPrank(deployer);
        LabNFT labNftImpl = new LabNFT();
        ERC1967Proxy labNftProxy = new ERC1967Proxy(address(labNftImpl), abi.encodeCall(LabNFT.initialize, (deployer)));
        labNft = LabNFT(address(labNftProxy));
        erc6551Registry = new ERC6551Registry();
        erc7484Registry = new ERC7484Registry();
        rootValidator = new RootValidator();
        vm.stopPrank();
    }

    /// @notice factoryConfigurator (not msg.sender) can call setDerivationConfig.
    function test_SetDerivationConfig_FactoryConfigurator() public {
        vm.startPrank(deployer);
        OnChainLabFactory factory = new OnChainLabFactory(
            address(erc6551Registry),
            address(erc7484Registry),
            address(labNft),
            moleculeAttestor,
            address(entryPoint),
            address(rootValidator),
            deployer,
            configurator // configurator != deployer (msg.sender)
        );

        OclDerivationConfig config =
            new OclDerivationConfig(address(erc6551Registry), factory.ROUTER(), address(labNft), deployer);
        config.setFactory(address(factory));
        labNft.setDerivationConfig(address(config));
        vm.stopPrank();

        // The configurator (not the deployer) can set derivation config.
        vm.prank(configurator);
        factory.setDerivationConfig(address(config));

        assertEq(address(factory.derivationConfig()), address(config), "derivation config must be set");
    }

    /// @notice msg.sender != factoryConfigurator reverts with UnauthorizedFactoryConfigurator.
    function test_RevertWhen_SetDerivationConfig_NotFactoryConfigurator() public {
        vm.startPrank(deployer);
        OnChainLabFactory factory = new OnChainLabFactory(
            address(erc6551Registry),
            address(erc7484Registry),
            address(labNft),
            moleculeAttestor,
            address(entryPoint),
            address(rootValidator),
            deployer,
            configurator
        );
        vm.stopPrank();

        // Attacker tries to set derivation config.
        vm.expectRevert(
            abi.encodeWithSelector(IOnChainLabFactory.UnauthorizedFactoryConfigurator.selector, configurator, attacker)
        );
        vm.prank(attacker);
        factory.setDerivationConfig(address(0xBEEF));
    }

    /// @notice Constructor reverts on address(0) factoryConfigurator.
    function test_RevertWhen_FactoryConfigurator_ZeroAddress() public {
        vm.startPrank(deployer);
        vm.expectRevert(IOnChainLabFactory.InvalidFactoryConfigurator.selector);
        new OnChainLabFactory(
            address(erc6551Registry),
            address(erc7484Registry),
            address(labNft),
            moleculeAttestor,
            address(entryPoint),
            address(rootValidator),
            deployer,
            address(0) // zero address configurator
        );
        vm.stopPrank();
    }

    /// @notice FACTORY_CONFIGURATOR is immutable after construction.
    function test_FactoryConfigurator_ImmutableAfterConstruction() public {
        vm.startPrank(deployer);
        OnChainLabFactory factory = new OnChainLabFactory(
            address(erc6551Registry),
            address(erc7484Registry),
            address(labNft),
            moleculeAttestor,
            address(entryPoint),
            address(rootValidator),
            deployer,
            configurator
        );
        vm.stopPrank();

        assertEq(factory.FACTORY_CONFIGURATOR(), configurator, "FACTORY_CONFIGURATOR must match constructor arg");
    }

    /// @notice When deployer == factoryConfigurator, existing behavior is preserved.
    function test_SetDerivationConfig_DeployerIsConfigurator() public {
        vm.startPrank(deployer);
        OnChainLabFactory factory = new OnChainLabFactory(
            address(erc6551Registry),
            address(erc7484Registry),
            address(labNft),
            moleculeAttestor,
            address(entryPoint),
            address(rootValidator),
            deployer,
            deployer // deployer is also the configurator
        );

        OclDerivationConfig config =
            new OclDerivationConfig(address(erc6551Registry), factory.ROUTER(), address(labNft), deployer);
        config.setFactory(address(factory));
        labNft.setDerivationConfig(address(config));

        // Deployer (who is also configurator) can set derivation config.
        factory.setDerivationConfig(address(config));
        vm.stopPrank();

        assertEq(address(factory.derivationConfig()), address(config), "derivation config must be set");
    }

    /// @notice setDerivationConfig reverts when config's factory pointer doesn't match the calling factory.
    function test_RevertWhen_SetDerivationConfig_FactoryMismatch() public {
        vm.startPrank(deployer);
        OnChainLabFactory freshFactory = new OnChainLabFactory(
            address(erc6551Registry),
            address(erc7484Registry),
            address(labNft),
            moleculeAttestor,
            address(entryPoint),
            address(rootValidator),
            deployer,
            deployer
        );

        // Create a config that points to a DIFFERENT factory (deployer instead of freshFactory)
        OclDerivationConfig badConfig =
            new OclDerivationConfig(address(erc6551Registry), freshFactory.ROUTER(), address(labNft), deployer);
        // Set the factory pointer to deployer (not freshFactory)
        badConfig.setFactory(deployer);

        vm.expectRevert(
            abi.encodeWithSelector(
                IOnChainLabFactory.FactoryNotAuthorizedByDerivationConfig.selector,
                deployer, // config says this factory
                address(freshFactory) // but we're calling from this factory
            )
        );
        freshFactory.setDerivationConfig(address(badConfig));
        vm.stopPrank();
    }

    /// @notice setDerivationConfig reverts when LabNFT's config pointer doesn't match the provided config.
    function test_RevertWhen_SetDerivationConfig_LabNftPointerMismatch() public {
        vm.startPrank(deployer);
        OnChainLabFactory freshFactory = new OnChainLabFactory(
            address(erc6551Registry),
            address(erc7484Registry),
            address(labNft),
            moleculeAttestor,
            address(entryPoint),
            address(rootValidator),
            deployer,
            deployer
        );

        // Create a config that correctly points to freshFactory
        OclDerivationConfig newConfig =
            new OclDerivationConfig(address(erc6551Registry), freshFactory.ROUTER(), address(labNft), deployer);
        newConfig.setFactory(address(freshFactory));

        // labNft.derivationConfig() is either zero or points to a different config.
        // We don't call labNft.setDerivationConfig(address(newConfig)), so it won't match.
        // The LabNFT's config is zero at this point (fresh setUp), so we need to set it to something else first.
        // Actually, labNft.setDerivationConfig can only be called once — and it hasn't been called in this test's setUp.
        // So labNft.derivationConfig() == address(0) which != address(newConfig).
        vm.expectRevert(
            abi.encodeWithSelector(
                IOnChainLabFactory.DerivationConfigLabNftPointerMismatch.selector,
                address(newConfig),
                address(0) // labNft's derivation config is not set
            )
        );
        freshFactory.setDerivationConfig(address(newConfig));
        vm.stopPrank();
    }
}
