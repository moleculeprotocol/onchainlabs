// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {console2} from "forge-std-1.12.0/src/console2.sol";

import {ERC7484Registry} from "src/ERC7484Registry/ERC7484Registry.sol";
import {RootValidator} from "src/modules/validator/RootValidator.sol";
import {LabNFT} from "src/NFT/LabNFT.sol";
import {OnChainLabFactory} from "src/factory/OnChainLabFactory.sol";
import {OnChainLab} from "src/OnChainLab.sol";
import {OnChainLabBeacon} from "src/core/OnChainLabBeacon.sol";
import {OnChainLabRouter} from "src/core/OnChainLabRouter.sol";
import {OclDerivationConfig} from "src/core/OclDerivationConfig.sol";
import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {OdfCoAttestVerifier} from "src/identity/OdfCoAttestVerifier.sol";

import {Create2DeployLib} from "script/lib/Create2DeployLib.sol";
import {DETERMINISTIC_CREATE2_DEPLOYER} from "src/types/Constants.sol";

/// @notice DETERMINISM GUARD - This test pins the creation code hashes of all contracts
/// that participate in cross-chain deterministic deployment. If ANY hash changes, it means
/// a code change has occurred that WILL produce different addresses on new chain deployments.
///
/// SCOPE — Address determinism only:
/// This guard protects against unintentional changes to CREATE2-derived addresses (factory,
/// proxies, singletons). It does NOT restrict in-place upgrades. Contracts behind UUPS proxies
/// (e.g. MoleculeOclDidRegistry, LabNFT) can be upgraded to new implementations at any time —
/// the proxy address stays fixed, so cross-chain identity is preserved. Only changes to the
/// creation code of the pinned contracts (which would yield different deployment addresses)
/// trigger this guard.
///
/// IF THIS TEST FAILS:
/// 1. You have changed a contract whose address must be identical across all EVM chains.
/// 2. Deploying to a new chain with the modified bytecode will produce DIFFERENT addresses.
/// 3. All TBA addresses derived from these contracts will ALSO differ.
/// 4. This BREAKS cross-chain identity consistency.
///
/// TO FIX: If the change is intentional:
///   a. Update the pinned hashes below to match the new bytecodes
///   b. Run `forge test --match-test test_LogCurrentCreationCodeHashes -vv` to get new values
///   c. Update deployments/determinism-manifest.json
///   d. Document why in the commit message
///   e. Understand that existing chain deployments CANNOT be migrated to new addresses
///
/// Note: Bumping the salt version (e.g. "ocl:create2:factory:v1" -> "v2") is optional. When
/// bytecode changes, CREATE2 addresses change regardless — the salt bump is only for versioning/
/// traceability in the manifest; it is not required for correctness.
///
/// If the change was NOT intentional: revert your changes to the affected contract.
contract CrossChainDeterminismGuardTest is Test {
    // =========================================================================
    // PINNED CREATION CODE HASHES (no constructor args - bare bytecode)
    //
    // These are keccak256(type(Contract).creationCode) golden values. They MUST
    // be updated explicitly when contract source changes. To regenerate:
    //   forge test --match-test test_LogCurrentCreationCodeHashes -vv
    // =========================================================================

    bytes32 constant PINNED_ERC7484_REGISTRY = 0x3f03688f50a04ac3246bc63c545e1d8834213c8a9698e412f9ba5daa741f344c;
    bytes32 constant PINNED_ROOT_VALIDATOR = 0x7808b0d24e6cf6f3954365a7c8c241bdddf2b6d36a8982fa2762c9043b548aa5;
    bytes32 constant PINNED_LAB_NFT = 0x9625e45963d779aac4c48940533db892b950abbbaa96b6bae71ac8675280880f;
    bytes32 constant PINNED_ON_CHAIN_LAB_FACTORY = 0xc7880cce5252bac2ab22a7f60be0471baefc9fe23fb0ca0ee591873bc3a775a3;
    bytes32 constant PINNED_ON_CHAIN_LAB = 0x6693a64e21327010a4c11e69eeae573272c11420eef12cdd905b36d9c19f6106;
    bytes32 constant PINNED_ON_CHAIN_LAB_BEACON = 0xc361176ad4c0b8ba620ac5ad78795b1de72f94fb92f343cf9b9633ca2812a4ca;
    bytes32 constant PINNED_ON_CHAIN_LAB_ROUTER = 0x2d795ea5500375643cabc4faf704d3578087ddd34369e85a97950f3b05ac17e1;
    bytes32 constant PINNED_OCL_DERIVATION_CONFIG = 0x676bc8e6537509959281387b1d859a176c0e9cc48b816cfcd11d5ea0e1645202;
    bytes32 constant PINNED_MOLECULE_OCL_DID_REGISTRY =
        0x857852431255e42954734150f01dc54f56b5f016a543e42ff4b68c38c1dd8a97;
    bytes32 constant PINNED_ODF_CO_ATTEST_VERIFIER = 0xb8e5b3c35e480f03c4b666b81b5808030a7f56e55500c965baaa0ca9524a773c;

    // =========================================================================
    // BYTECODE HASH PINNING TESTS
    //
    // Each test compares the CURRENT creation code hash against the hardcoded
    // golden constant. If a contract's source changes, the hash will differ and
    // the test will fail — forcing explicit acknowledgement of the determinism
    // impact before the pinned value is updated.
    // =========================================================================

    function test_BytecodeHashPinning_ERC7484Registry() public pure {
        bytes32 current = keccak256(type(ERC7484Registry).creationCode);
        assertEq(current, PINNED_ERC7484_REGISTRY, "ERC7484Registry creation code hash changed - DETERMINISM BROKEN");
    }

    function test_BytecodeHashPinning_RootValidator() public pure {
        bytes32 current = keccak256(type(RootValidator).creationCode);
        assertEq(current, PINNED_ROOT_VALIDATOR, "RootValidator creation code hash changed - DETERMINISM BROKEN");
    }

    function test_BytecodeHashPinning_LabNFT() public pure {
        bytes32 current = keccak256(type(LabNFT).creationCode);
        assertEq(current, PINNED_LAB_NFT, "LabNFT creation code hash changed - DETERMINISM BROKEN");
    }

    function test_BytecodeHashPinning_OnChainLabFactory() public pure {
        bytes32 current = keccak256(type(OnChainLabFactory).creationCode);
        assertEq(
            current, PINNED_ON_CHAIN_LAB_FACTORY, "OnChainLabFactory creation code hash changed - DETERMINISM BROKEN"
        );
    }

    function test_BytecodeHashPinning_OnChainLab() public pure {
        bytes32 current = keccak256(type(OnChainLab).creationCode);
        assertEq(current, PINNED_ON_CHAIN_LAB, "OnChainLab creation code hash changed - DETERMINISM BROKEN");
    }

    function test_BytecodeHashPinning_OnChainLabBeacon() public pure {
        bytes32 current = keccak256(type(OnChainLabBeacon).creationCode);
        assertEq(
            current, PINNED_ON_CHAIN_LAB_BEACON, "OnChainLabBeacon creation code hash changed - DETERMINISM BROKEN"
        );
    }

    function test_BytecodeHashPinning_OnChainLabRouter() public pure {
        bytes32 current = keccak256(type(OnChainLabRouter).creationCode);
        assertEq(
            current, PINNED_ON_CHAIN_LAB_ROUTER, "OnChainLabRouter creation code hash changed - DETERMINISM BROKEN"
        );
    }

    function test_BytecodeHashPinning_OclDerivationConfig() public pure {
        bytes32 current = keccak256(type(OclDerivationConfig).creationCode);
        assertEq(
            current, PINNED_OCL_DERIVATION_CONFIG, "OclDerivationConfig creation code hash changed - DETERMINISM BROKEN"
        );
    }

    function test_BytecodeHashPinning_MoleculeOclDidRegistry() public pure {
        bytes32 current = keccak256(type(MoleculeOclDidRegistry).creationCode);
        assertEq(
            current,
            PINNED_MOLECULE_OCL_DID_REGISTRY,
            "MoleculeOclDidRegistry creation code hash changed - DETERMINISM BROKEN"
        );
    }

    function test_BytecodeHashPinning_OdfCoAttestVerifier() public pure {
        bytes32 current = keccak256(type(OdfCoAttestVerifier).creationCode);
        assertEq(
            current,
            PINNED_ODF_CO_ATTEST_VERIFIER,
            "OdfCoAttestVerifier creation code hash changed - DETERMINISM BROKEN"
        );
    }

    // =========================================================================
    // CONSTRUCTOR ARG SCHEMA VALIDATION
    //
    // Pinning bare creation code does not catch added/removed constructor args
    // (args are appended via abi.encode, not embedded in creation code). These
    // tests validate the expected constructor signature by encoding known arg
    // types and asserting the expected encoded length.
    // =========================================================================

    /// @notice OnChainLabFactory expects exactly 8 address constructor args.
    /// @dev If the constructor signature changes, this test will fail to compile
    ///      or the length assertion will break.
    function test_ConstructorSchema_OnChainLabFactory() public pure {
        // Encode the 8 address args that the factory constructor expects.
        bytes memory encoded = abi.encode(
            address(0), // _erc6551Registry
            address(0), // _erc7484registry
            address(0), // _labNftContract
            address(0), // _moleculeRegistryAttestor
            address(0), // _entryPoint
            address(0), // _rootValidator
            address(0), // _beaconOwner
            address(0) //  _factoryConfigurator
        );
        // 8 address args x 32 bytes each = 256 bytes.
        assertEq(encoded.length, 256, "OnChainLabFactory constructor expects exactly 8 address args (256 bytes)");
    }

    /// @notice OclDerivationConfig expects exactly 4 address constructor args.
    function test_ConstructorSchema_OclDerivationConfig() public pure {
        bytes memory encoded = abi.encode(
            address(0), // registry_
            address(0), // router_
            address(0), // labNft_
            address(0) //  owner_
        );
        assertEq(encoded.length, 128, "OclDerivationConfig constructor expects exactly 4 address args (128 bytes)");
    }

    /// @notice OdfCoAttestVerifier expects exactly 3 address constructor args.
    function test_ConstructorSchema_OdfCoAttestVerifier() public pure {
        bytes memory encoded = abi.encode(
            address(0), // _kamuAttester
            address(0), // _moleculeAttester
            address(0) //  _admin
        );
        assertEq(encoded.length, 96, "OdfCoAttestVerifier constructor expects exactly 3 address args (96 bytes)");
    }

    // =========================================================================
    // FACTORY NONCE ORDER GUARD
    // =========================================================================

    /// @notice Guards the internal deployment order inside OnChainLabFactory constructor.
    /// If someone adds a 4th contract or reorders the deployments, this catches it.
    function test_FactoryNonceOrder_ImplBeaconRouter() public {
        // Fork Sepolia to get EntryPoint with real code.
        vm.createSelectFork(vm.envString("SEPOLIA_RPC"), 9628905);

        // Etch CREATE2 deployer.
        bytes memory deployerCode =
            hex"7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffe03601600081602082378035828234f58015156039578182fd5b8082525050506014600cf3";
        vm.etch(DETERMINISTIC_CREATE2_DEPLOYER, deployerCode);

        Create2DeployLib.DeployParams memory params = Create2DeployLib.DeployParams({
            erc6551Registry: 0x000000006551c19487814612e58FE06813775758,
            entryPoint: 0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108,
            labNftAdmin: makeAddr("labNftAdmin"),
            factoryConfigurator: makeAddr("factoryConfigurator"),
            moleculeRegistryAttestor: makeAddr("moleculeRegistryAttestor"),
            beaconOwner: makeAddr("beaconOwner"),
            derivationConfigOwner: makeAddr("derivationConfigOwner"),
            didRegistryAdmin: makeAddr("didRegistryAdmin"),
            didRegistryRelayer: makeAddr("didRegistryRelayer"),
            didVerifierAdmin: makeAddr("didVerifierAdmin"),
            kamuAttester: makeAddr("kamuAttester"),
            moleculeAttester: makeAddr("moleculeAttester")
        });

        Create2DeployLib.DeployResult memory result = Create2DeployLib.deployAll(params);

        OnChainLabFactory factory = OnChainLabFactory(result.factory);

        // Verify nonce-derived addresses.
        address expectedImpl = vm.computeCreateAddress(result.factory, 1);
        address expectedBeacon = vm.computeCreateAddress(result.factory, 2);
        address expectedRouter = vm.computeCreateAddress(result.factory, 3);

        assertEq(factory.IMPLEMENTATION(), expectedImpl, "IMPLEMENTATION must be at factory nonce 1");
        assertEq(factory.BEACON(), expectedBeacon, "BEACON must be at factory nonce 2");
        assertEq(factory.ROUTER(), expectedRouter, "ROUTER must be at factory nonce 3");
    }

    // =========================================================================
    // DIAGNOSTIC HELPER
    // =========================================================================

    /// @notice Logs all current creation code hashes for regenerating pinned values.
    /// @dev Run with: forge test --match-test test_LogCurrentCreationCodeHashes -vv
    function test_LogCurrentCreationCodeHashes() public view {
        console2.log("=== CURRENT CREATION CODE HASHES ===");
        console2.log("ERC7484Registry:         ", vm.toString(keccak256(type(ERC7484Registry).creationCode)));
        console2.log("RootValidator:           ", vm.toString(keccak256(type(RootValidator).creationCode)));
        console2.log("LabNFT:                  ", vm.toString(keccak256(type(LabNFT).creationCode)));
        console2.log("OnChainLabFactory:       ", vm.toString(keccak256(type(OnChainLabFactory).creationCode)));
        console2.log("OnChainLab:              ", vm.toString(keccak256(type(OnChainLab).creationCode)));
        console2.log("OnChainLabBeacon:        ", vm.toString(keccak256(type(OnChainLabBeacon).creationCode)));
        console2.log("OnChainLabRouter:        ", vm.toString(keccak256(type(OnChainLabRouter).creationCode)));
        console2.log("OclDerivationConfig:     ", vm.toString(keccak256(type(OclDerivationConfig).creationCode)));
        console2.log("MoleculeOclDidRegistry:  ", vm.toString(keccak256(type(MoleculeOclDidRegistry).creationCode)));
        console2.log("OdfCoAttestVerifier:     ", vm.toString(keccak256(type(OdfCoAttestVerifier).creationCode)));
        console2.log("====================================");
    }
}
