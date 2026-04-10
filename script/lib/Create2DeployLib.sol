// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";

import {Create2Lib} from "src/utils/Create2Lib.sol";
import {ERC7484Registry} from "src/ERC7484Registry/ERC7484Registry.sol";
import {RootValidator} from "src/modules/validator/RootValidator.sol";
import {LabNFT} from "src/NFT/LabNFT.sol";
import {OnChainLabFactory} from "src/factory/OnChainLabFactory.sol";
import {OclDerivationConfig} from "src/core/OclDerivationConfig.sol";
import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {OdfCoAttestVerifier} from "src/identity/OdfCoAttestVerifier.sol";

/// @title Create2DeployLib
/// @notice Shared full-stack CREATE2 deployment sequence. Used by both the production deploy
///         script and the cross-chain determinism tests to single-source the deployment logic.
/// @dev All deployment calls use `Create2Lib.deployIfNotExists` for strict idempotency.
library Create2DeployLib {
    // ============================================================================
    // SALT CONSTANTS
    // ============================================================================

    /// @dev Deterministic domain-prefixed salts. Bumped to `:v3` for fresh deployment with
    ///      distinct per-role addresses (v1/v2 contracts remain on-chain but are no longer referenced).
    bytes32 internal constant SALT_ERC7484_REGISTRY = keccak256("ocl:create2:erc7484-registry:v3");
    bytes32 internal constant SALT_ROOT_VALIDATOR = keccak256("ocl:create2:root-validator:v3");
    bytes32 internal constant SALT_LAB_NFT_IMPL = keccak256("ocl:create2:lab-nft-impl:v3");
    bytes32 internal constant SALT_LAB_NFT_PROXY = keccak256("ocl:create2:lab-nft-proxy:v3");
    bytes32 internal constant SALT_FACTORY = keccak256("ocl:create2:factory:v3");
    bytes32 internal constant SALT_DERIVATION_CONFIG = keccak256("ocl:create2:derivation-config:v3");
    bytes32 internal constant SALT_DID_REGISTRY_IMPL = keccak256("ocl:create2:did-registry-impl:v3");
    bytes32 internal constant SALT_DID_REGISTRY_PROXY = keccak256("ocl:create2:did-registry-proxy:v3");
    bytes32 internal constant SALT_ODF_VERIFIER = keccak256("ocl:create2:odf-verifier:v3");

    // ============================================================================
    // STRUCTS
    // ============================================================================

    /// @notice ALL fields are globally pinned — every value must be byte-identical
    ///         across all target chains for CREATE2 address determinism to hold.
    struct DeployParams {
        address erc6551Registry; // pre-existing singleton
        address entryPoint; // pre-existing singleton
        address labNftAdmin; // embedded in LabNFT proxy initcode
        address factoryConfigurator; // embedded in Factory initcode
        address moleculeRegistryAttestor; // embedded in Factory initcode
        address beaconOwner; // embedded in Factory -> Beacon initcode
        address derivationConfigOwner; // embedded in OclDerivationConfig initcode
        address didRegistryAdmin; // embedded in DID registry proxy initcode
        address didRegistryRelayer; // embedded in DID registry proxy initcode
        address didVerifierAdmin; // embedded in OdfCoAttestVerifier initcode
        address kamuAttester; // embedded in OdfCoAttestVerifier initcode
        address moleculeAttester; // embedded in OdfCoAttestVerifier initcode
    }

    struct DeployResult {
        address erc7484Registry;
        address rootValidator;
        address labNftImpl;
        address labNftProxy;
        address factory;
        address implementation; // from factory (nonce 1)
        address beacon; // from factory (nonce 2)
        address router; // from factory (nonce 3)
        address oclDerivationConfig;
        address didRegistryImpl;
        address didRegistryProxy;
        address odfVerifier;
    }

    // ============================================================================
    // ERRORS
    // ============================================================================

    error InvalidDeployParam(string name);

    // ============================================================================
    // DEPLOYMENT FUNCTION
    // ============================================================================

    /// @notice Deploys the full OnChainLab stack via CREATE2 using `deployIfNotExists`.
    /// @dev Every artifact is idempotent — safe to call multiple times. The factory's internal
    ///      CREATE deployments (impl, beacon, router) are deterministic because the factory
    ///      itself is at a deterministic address (same nonce sequence on every chain).
    /// @param params All globally pinned deployment parameters.
    /// @return result Struct containing all deployed contract addresses.
    function deployAll(DeployParams memory params) internal returns (DeployResult memory result) {
        _validateParams(params);

        // 1. ERC7484Registry (no constructor args)
        result.erc7484Registry = Create2Lib.deployIfNotExists(SALT_ERC7484_REGISTRY, type(ERC7484Registry).creationCode);

        // 2. RootValidator (no constructor args)
        result.rootValidator = Create2Lib.deployIfNotExists(SALT_ROOT_VALIDATOR, type(RootValidator).creationCode);

        // 3. LabNFT implementation (no constructor args)
        result.labNftImpl = Create2Lib.deployIfNotExists(SALT_LAB_NFT_IMPL, type(LabNFT).creationCode);

        // 4. LabNFT proxy (impl + initData embedded in creation code)
        bytes memory labNftProxyCreationCode = abi.encodePacked(
            type(ERC1967Proxy).creationCode,
            abi.encode(result.labNftImpl, abi.encodeCall(LabNFT.initialize, (params.labNftAdmin)))
        );
        result.labNftProxy = Create2Lib.deployIfNotExists(SALT_LAB_NFT_PROXY, labNftProxyCreationCode);

        // 5. OnChainLabFactory (deploys impl/beacon/router internally via CREATE)
        bytes memory factoryCreationCode = abi.encodePacked(
            type(OnChainLabFactory).creationCode,
            abi.encode(
                params.erc6551Registry,
                result.erc7484Registry,
                result.labNftProxy,
                params.moleculeRegistryAttestor,
                params.entryPoint,
                result.rootValidator,
                params.beaconOwner,
                params.factoryConfigurator
            )
        );
        result.factory = Create2Lib.deployIfNotExists(SALT_FACTORY, factoryCreationCode);

        // Read internal CREATE addresses from the factory.
        OnChainLabFactory factory = OnChainLabFactory(result.factory);
        result.implementation = factory.IMPLEMENTATION();
        result.beacon = factory.BEACON();
        result.router = factory.ROUTER();

        // 6. OclDerivationConfig
        bytes memory derivationConfigCreationCode = abi.encodePacked(
            type(OclDerivationConfig).creationCode,
            abi.encode(params.erc6551Registry, result.router, result.labNftProxy, params.derivationConfigOwner)
        );
        result.oclDerivationConfig = Create2Lib.deployIfNotExists(SALT_DERIVATION_CONFIG, derivationConfigCreationCode);

        // 7. MoleculeOclDidRegistry implementation (no constructor args beyond EIP-712 strings which are hardcoded)
        result.didRegistryImpl =
            Create2Lib.deployIfNotExists(SALT_DID_REGISTRY_IMPL, type(MoleculeOclDidRegistry).creationCode);

        // 8. MoleculeOclDidRegistry proxy
        bytes memory didRegistryProxyCreationCode = abi.encodePacked(
            type(ERC1967Proxy).creationCode,
            abi.encode(
                result.didRegistryImpl,
                abi.encodeCall(MoleculeOclDidRegistry.initialize, (params.didRegistryAdmin, params.didRegistryRelayer))
            )
        );
        result.didRegistryProxy = Create2Lib.deployIfNotExists(SALT_DID_REGISTRY_PROXY, didRegistryProxyCreationCode);

        // 9. OdfCoAttestVerifier
        bytes memory odfVerifierCreationCode = abi.encodePacked(
            type(OdfCoAttestVerifier).creationCode,
            abi.encode(params.kamuAttester, params.moleculeAttester, params.didVerifierAdmin)
        );
        result.odfVerifier = Create2Lib.deployIfNotExists(SALT_ODF_VERIFIER, odfVerifierCreationCode);
    }

    // ============================================================================
    // INTERNAL HELPERS
    // ============================================================================

    /// @notice Validates that all DeployParams fields are non-zero.
    function _validateParams(DeployParams memory p) private pure {
        if (p.erc6551Registry == address(0)) revert InvalidDeployParam("erc6551Registry");
        if (p.entryPoint == address(0)) revert InvalidDeployParam("entryPoint");
        if (p.labNftAdmin == address(0)) revert InvalidDeployParam("labNftAdmin");
        if (p.factoryConfigurator == address(0)) revert InvalidDeployParam("factoryConfigurator");
        if (p.moleculeRegistryAttestor == address(0)) revert InvalidDeployParam("moleculeRegistryAttestor");
        if (p.beaconOwner == address(0)) revert InvalidDeployParam("beaconOwner");
        if (p.derivationConfigOwner == address(0)) revert InvalidDeployParam("derivationConfigOwner");
        if (p.didRegistryAdmin == address(0)) revert InvalidDeployParam("didRegistryAdmin");
        if (p.didRegistryRelayer == address(0)) revert InvalidDeployParam("didRegistryRelayer");
        if (p.didVerifierAdmin == address(0)) revert InvalidDeployParam("didVerifierAdmin");
        if (p.kamuAttester == address(0)) revert InvalidDeployParam("kamuAttester");
        if (p.moleculeAttester == address(0)) revert InvalidDeployParam("moleculeAttester");
    }
}
