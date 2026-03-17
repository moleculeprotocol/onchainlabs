// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Script, console2} from "forge-std-1.12.0/src/Script.sol";
import {stdToml} from "forge-std-1.12.0/src/StdToml.sol";
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";

import {Create2Lib} from "src/utils/Create2Lib.sol";
import {Create2DeployLib} from "script/lib/Create2DeployLib.sol";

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

/// @title GenerateManifest
/// @notice Generates determinism-manifest.json containing predicted addresses, salts, and
///         creation code hashes for ALL CREATE2-deployed contracts (including constructor-dependent
///         ones) plus factory-internal nonce-derived addresses.
/// @dev Run with: forge script script/GenerateDeterminismManifest.s.sol:GenerateManifest
///      Reads DeployParams from deployments.toml [sepolia.address] section.
///      No RPC required - pure address computation.
contract GenerateManifest is Script {
    using stdToml for string;

    function run() public {
        // =====================================================================
        // LOAD DEPLOY PARAMS FROM TOML (no RPC needed)
        // =====================================================================

        string memory toml = vm.readFile("./deployments.toml");

        Create2DeployLib.DeployParams memory params = Create2DeployLib.DeployParams({
            erc6551Registry: toml.readAddress(".sepolia.address.erc6551_registry"),
            entryPoint: toml.readAddress(".sepolia.address.entry_point"),
            labNftAdmin: toml.readAddress(".sepolia.address.lab_nft_admin"),
            factoryConfigurator: toml.readAddress(".sepolia.address.factory_configurator"),
            moleculeRegistryAttestor: toml.readAddress(".sepolia.address.molecule_registry_attestor"),
            beaconOwner: toml.readAddress(".sepolia.address.beacon_owner"),
            derivationConfigOwner: toml.readAddress(".sepolia.address.derivation_config_owner"),
            didRegistryAdmin: toml.readAddress(".sepolia.address.molecule_ocl_did_registry_admin"),
            didRegistryRelayer: toml.readAddress(".sepolia.address.molecule_ocl_did_registry_relayer"),
            didVerifierAdmin: toml.readAddress(".sepolia.address.odf_co_attest_verifier_admin"),
            kamuAttester: toml.readAddress(".sepolia.address.odf_kamu_attester"),
            moleculeAttester: toml.readAddress(".sepolia.address.odf_molecule_attester")
        });

        // =====================================================================
        // COMPUTE ALL PREDICTED ADDRESSES
        // =====================================================================

        Create2DeployLib.DeployResult memory predicted = _precomputeAddresses(params);

        // =====================================================================
        // BUILD MANIFEST JSON
        // =====================================================================

        string memory obj = "manifest";

        // Compiler info
        string memory json = vm.serializeString(obj, "compiler", "solc-0.8.33");

        // Optimizer settings (matching foundry.toml)
        string memory optObj = "optimizer";
        string memory optJson = vm.serializeBool(optObj, "enabled", true);
        optJson = vm.serializeUint(optObj, "runs", 200);
        optJson = vm.serializeBool(optObj, "via_ir", true);
        json = vm.serializeString(obj, "optimizer", optJson);

        json = vm.serializeUint(obj, "generated_at", block.timestamp);

        // Creation code hashes (bare bytecode, no constructor args)
        string memory hashObj = "creation_code_hashes";
        string memory hashJson =
            vm.serializeBytes32(hashObj, "erc7484_registry", keccak256(type(ERC7484Registry).creationCode));
        hashJson = vm.serializeBytes32(hashObj, "root_validator", keccak256(type(RootValidator).creationCode));
        hashJson = vm.serializeBytes32(hashObj, "lab_nft", keccak256(type(LabNFT).creationCode));
        hashJson = vm.serializeBytes32(hashObj, "on_chain_lab_factory", keccak256(type(OnChainLabFactory).creationCode));
        hashJson = vm.serializeBytes32(hashObj, "on_chain_lab", keccak256(type(OnChainLab).creationCode));
        hashJson = vm.serializeBytes32(hashObj, "on_chain_lab_beacon", keccak256(type(OnChainLabBeacon).creationCode));
        hashJson = vm.serializeBytes32(hashObj, "on_chain_lab_router", keccak256(type(OnChainLabRouter).creationCode));
        hashJson =
            vm.serializeBytes32(hashObj, "ocl_derivation_config", keccak256(type(OclDerivationConfig).creationCode));
        hashJson = vm.serializeBytes32(
            hashObj, "molecule_ocl_did_registry", keccak256(type(MoleculeOclDidRegistry).creationCode)
        );
        hashJson =
            vm.serializeBytes32(hashObj, "odf_co_attest_verifier", keccak256(type(OdfCoAttestVerifier).creationCode));
        json = vm.serializeString(obj, "creation_code_hashes", hashJson);

        // Salt values
        string memory saltObj = "salts";
        string memory saltJson =
            vm.serializeBytes32(saltObj, "erc7484_registry", Create2DeployLib.SALT_ERC7484_REGISTRY);
        saltJson = vm.serializeBytes32(saltObj, "root_validator", Create2DeployLib.SALT_ROOT_VALIDATOR);
        saltJson = vm.serializeBytes32(saltObj, "lab_nft_impl", Create2DeployLib.SALT_LAB_NFT_IMPL);
        saltJson = vm.serializeBytes32(saltObj, "lab_nft_proxy", Create2DeployLib.SALT_LAB_NFT_PROXY);
        saltJson = vm.serializeBytes32(saltObj, "factory", Create2DeployLib.SALT_FACTORY);
        saltJson = vm.serializeBytes32(saltObj, "derivation_config", Create2DeployLib.SALT_DERIVATION_CONFIG);
        saltJson = vm.serializeBytes32(saltObj, "did_registry_impl", Create2DeployLib.SALT_DID_REGISTRY_IMPL);
        saltJson = vm.serializeBytes32(saltObj, "did_registry_proxy", Create2DeployLib.SALT_DID_REGISTRY_PROXY);
        saltJson = vm.serializeBytes32(saltObj, "odf_verifier", Create2DeployLib.SALT_ODF_VERIFIER);
        json = vm.serializeString(obj, "salts", saltJson);

        // Predicted addresses for ALL contracts
        string memory addrObj = "predicted_addresses";
        string memory addrJson = vm.serializeAddress(addrObj, "erc7484_registry", predicted.erc7484Registry);
        addrJson = vm.serializeAddress(addrObj, "root_validator", predicted.rootValidator);
        addrJson = vm.serializeAddress(addrObj, "lab_nft_impl", predicted.labNftImpl);
        addrJson = vm.serializeAddress(addrObj, "lab_nft_proxy", predicted.labNftProxy);
        addrJson = vm.serializeAddress(addrObj, "factory", predicted.factory);
        addrJson = vm.serializeAddress(addrObj, "ocl_derivation_config", predicted.oclDerivationConfig);
        addrJson = vm.serializeAddress(addrObj, "did_registry_impl", predicted.didRegistryImpl);
        addrJson = vm.serializeAddress(addrObj, "did_registry_proxy", predicted.didRegistryProxy);
        addrJson = vm.serializeAddress(addrObj, "odf_verifier", predicted.odfVerifier);
        json = vm.serializeString(obj, "predicted_addresses", addrJson);

        // Factory internal nonce-derived predicted addresses
        string memory nonceObj = "factory_internal";
        string memory nonceJson = vm.serializeUint(nonceObj, "implementation_nonce", 1);
        nonceJson = vm.serializeAddress(nonceObj, "implementation_predicted_address", predicted.implementation);
        nonceJson = vm.serializeUint(nonceObj, "beacon_nonce", 2);
        nonceJson = vm.serializeAddress(nonceObj, "beacon_predicted_address", predicted.beacon);
        nonceJson = vm.serializeUint(nonceObj, "router_nonce", 3);
        nonceJson = vm.serializeAddress(nonceObj, "router_predicted_address", predicted.router);
        json = vm.serializeString(obj, "factory_internal", nonceJson);

        // Deploy params used for this manifest (for reproducibility)
        string memory paramsObj = "deploy_params";
        string memory paramsJson = vm.serializeAddress(paramsObj, "erc6551_registry", params.erc6551Registry);
        paramsJson = vm.serializeAddress(paramsObj, "entry_point", params.entryPoint);
        paramsJson = vm.serializeAddress(paramsObj, "lab_nft_admin", params.labNftAdmin);
        paramsJson = vm.serializeAddress(paramsObj, "factory_configurator", params.factoryConfigurator);
        paramsJson = vm.serializeAddress(paramsObj, "molecule_registry_attestor", params.moleculeRegistryAttestor);
        paramsJson = vm.serializeAddress(paramsObj, "beacon_owner", params.beaconOwner);
        paramsJson = vm.serializeAddress(paramsObj, "derivation_config_owner", params.derivationConfigOwner);
        paramsJson = vm.serializeAddress(paramsObj, "did_registry_admin", params.didRegistryAdmin);
        paramsJson = vm.serializeAddress(paramsObj, "did_registry_relayer", params.didRegistryRelayer);
        paramsJson = vm.serializeAddress(paramsObj, "did_verifier_admin", params.didVerifierAdmin);
        paramsJson = vm.serializeAddress(paramsObj, "kamu_attester", params.kamuAttester);
        paramsJson = vm.serializeAddress(paramsObj, "molecule_attester", params.moleculeAttester);
        json = vm.serializeString(obj, "deploy_params", paramsJson);

        vm.writeJson(json, "./deployments/out/determinism-manifest.generated.json");
        console2.log("Manifest written to ./deployments/out/determinism-manifest.generated.json");
    }

    // =====================================================================
    // ADDRESS COMPUTATION (mirrors deploy script _precomputeAddresses)
    // =====================================================================

    function _precomputeAddresses(Create2DeployLib.DeployParams memory p)
        internal
        pure
        returns (Create2DeployLib.DeployResult memory r)
    {
        r.erc7484Registry =
            Create2Lib.computeAddress(Create2DeployLib.SALT_ERC7484_REGISTRY, type(ERC7484Registry).creationCode);
        r.rootValidator =
            Create2Lib.computeAddress(Create2DeployLib.SALT_ROOT_VALIDATOR, type(RootValidator).creationCode);
        r.labNftImpl = Create2Lib.computeAddress(Create2DeployLib.SALT_LAB_NFT_IMPL, type(LabNFT).creationCode);

        bytes memory labNftProxyCode = abi.encodePacked(
            type(ERC1967Proxy).creationCode,
            abi.encode(r.labNftImpl, abi.encodeCall(LabNFT.initialize, (p.labNftAdmin)))
        );
        r.labNftProxy = Create2Lib.computeAddress(Create2DeployLib.SALT_LAB_NFT_PROXY, labNftProxyCode);

        bytes memory factoryCode = abi.encodePacked(
            type(OnChainLabFactory).creationCode,
            abi.encode(
                p.erc6551Registry,
                r.erc7484Registry,
                r.labNftProxy,
                p.moleculeRegistryAttestor,
                p.entryPoint,
                r.rootValidator,
                p.beaconOwner,
                p.factoryConfigurator
            )
        );
        r.factory = Create2Lib.computeAddress(Create2DeployLib.SALT_FACTORY, factoryCode);

        // Factory internal CREATE addresses: keccak256(rlp([address, nonce]))[12:]
        // For nonces 1-3, RLP encoding is: 0xd6 0x94 <20-byte-address> <nonce-byte>
        r.implementation =
            address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xd6), bytes1(0x94), r.factory, bytes1(0x01))))));
        r.beacon =
            address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xd6), bytes1(0x94), r.factory, bytes1(0x02))))));
        r.router =
            address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xd6), bytes1(0x94), r.factory, bytes1(0x03))))));

        bytes memory derivationConfigCode = abi.encodePacked(
            type(OclDerivationConfig).creationCode,
            abi.encode(p.erc6551Registry, r.router, r.labNftProxy, p.derivationConfigOwner)
        );
        r.oclDerivationConfig = Create2Lib.computeAddress(Create2DeployLib.SALT_DERIVATION_CONFIG, derivationConfigCode);

        r.didRegistryImpl = Create2Lib.computeAddress(
            Create2DeployLib.SALT_DID_REGISTRY_IMPL, type(MoleculeOclDidRegistry).creationCode
        );

        bytes memory didRegistryProxyCode = abi.encodePacked(
            type(ERC1967Proxy).creationCode,
            abi.encode(
                r.didRegistryImpl,
                abi.encodeCall(MoleculeOclDidRegistry.initialize, (p.didRegistryAdmin, p.didRegistryRelayer))
            )
        );
        r.didRegistryProxy = Create2Lib.computeAddress(Create2DeployLib.SALT_DID_REGISTRY_PROXY, didRegistryProxyCode);

        bytes memory odfVerifierCode = abi.encodePacked(
            type(OdfCoAttestVerifier).creationCode, abi.encode(p.kamuAttester, p.moleculeAttester, p.didVerifierAdmin)
        );
        r.odfVerifier = Create2Lib.computeAddress(Create2DeployLib.SALT_ODF_VERIFIER, odfVerifierCode);
    }
}
