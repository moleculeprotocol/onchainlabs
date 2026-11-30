// SPDX-License-Identifier: MIT
// NOTE: CREATE2 deterministic deployment script for the full OnChainLab stack.
// All contracts are deployed via Nick's deterministic CREATE2 deployer (0x4e59...),
// producing identical addresses on every EVM chain given identical DeployParams.
//
// This script is fully idempotent: re-running it against a chain where the stack
// is already deployed is a no-op (all deployIfNotExists calls skip existing contracts,
// all wiring calls check current state before writing).

/*
forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy \
  --rpc-url $SEPOLIA_RPC \
  --verify \
  --etherscan-api-key $ETHERSCAN_API_KEY
*/
// Add --broadcast to broadcast the txs
//
// Required env vars (deployer key — pays gas only, holds no on-chain privilege post-deploy):
// - MAINNET_PRIVATE_KEY  (production chains, e.g. Base mainnet 8453)
// - TESTNET_PRIVATE_KEY  (known testnets: Sepolia 11155111, Base Sepolia 84532)
//
// Optional env vars:
// - DEPLOY_STAGE: all | deploy | wire_derivation_config | wire_lab_nft | wire_factory | wire_did_registry
//                 (default: all)
// - EXECUTION_MODE: broadcast | calldata (default: broadcast)
// - DEPLOY_CONFIG_PATH: role-to-address TOML (default: ./deployments.toml). Set to ./deployments.sandbox.toml
//                       for the separate sandbox set.
// - DEPLOY_OUTPUT_PATH: where the deployment JSON is written (default: ./deployments/out/deployments.generated.json,
//                       the canonical record). REQUIRED whenever DEPLOY_CONFIG_PATH is set, so a non-default
//                       config can never overwrite the canonical record. Must end in ".json".
//
// Required role-specific signer keys for wiring (broadcast mode only):
// - DERIVATION_CONFIG_OWNER_PRIVATE_KEY
// - LAB_NFT_ADMIN_PRIVATE_KEY
// - FACTORY_CONFIGURATOR_PRIVATE_KEY
// - DID_REGISTRY_ADMIN_PRIVATE_KEY
// Each key must produce the address configured in deployments.toml for that role.

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Script, console2} from "forge-std-1.12.0/src/Script.sol";
import {Config} from "forge-std-1.12.0/src/Config.sol";

import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";

import {Create2Lib} from "src/utils/Create2Lib.sol";
import {Create2DeployLib} from "script/lib/Create2DeployLib.sol";
import {OnChainLabFactory} from "src/factory/OnChainLabFactory.sol";
import {OclDerivationConfig} from "src/core/OclDerivationConfig.sol";
import {LabNFT} from "src/NFT/LabNFT.sol";
import {ERC7484Registry} from "src/ERC7484Registry/ERC7484Registry.sol";
import {RootValidator} from "src/modules/validator/RootValidator.sol";
import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {OdfCoAttestVerifier} from "src/identity/OdfCoAttestVerifier.sol";
import {IDidVerifier} from "src/interfaces/IDidVerifier.sol";
import {DETERMINISTIC_CREATE2_DEPLOYER} from "src/types/Constants.sol";
import {
    MOLECULE_OCL_DID_REGISTRY_EIP712_NAME,
    MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION,
    DID_REGISTRY_PROVIDER_ODF,
    DID_REGISTRY_SUBJECT_ACCOUNT,
    DID_REGISTRY_SUBJECT_DATA_ROOM
} from "src/types/Constants.sol";

contract Deploy is Script, Config {
    enum Stage {
        All,
        DeployOnly,
        WireDerivationConfig,
        WireLabNft,
        WireFactory,
        WireDidRegistry
    }

    enum ExecutionMode {
        Broadcast,
        CalldataOnly
    }

    string internal constant DEFAULT_CONFIG_PATH = "./deployments.toml";
    string internal constant DEFAULT_OUTPUT_PATH = "./deployments/out/deployments.generated.json";

    function run() public {
        _loadConfig(_configPath(), false);
        console2.log("Config path:  ", _configPath());
        console2.log("Output path:  ", _outputPath());

        // =====================================================================
        // RESOLVE CONFIGURATION
        // =====================================================================

        // Production chains use MAINNET_PRIVATE_KEY; known testnets use TESTNET_PRIVATE_KEY.
        uint256 deployerKey = (block.chainid == 11155111 || block.chainid == 84532)
            ? vm.envUint("TESTNET_PRIVATE_KEY")
            : vm.envUint("MAINNET_PRIVATE_KEY");
        address deployer = vm.addr(deployerKey);
        Stage stage = _resolveStage();
        ExecutionMode mode = _resolveExecutionMode();

        Create2DeployLib.DeployParams memory params = Create2DeployLib.DeployParams({
            erc6551Registry: config.get("erc6551_registry").toAddress(),
            entryPoint: config.get("entry_point").toAddress(),
            labNftAdmin: config.get("lab_nft_admin").toAddress(),
            factoryConfigurator: config.get("factory_configurator").toAddress(),
            moleculeRegistryAttestor: config.get("molecule_registry_attestor").toAddress(),
            beaconOwner: config.get("beacon_owner").toAddress(),
            derivationConfigOwner: config.get("derivation_config_owner").toAddress(),
            didRegistryAdmin: config.get("molecule_ocl_did_registry_admin").toAddress(),
            didRegistryRelayer: config.get("molecule_ocl_did_registry_relayer").toAddress(),
            didVerifierAdmin: config.get("odf_co_attest_verifier_admin").toAddress(),
            kamuAttester: config.get("odf_kamu_attester").toAddress(),
            moleculeAttester: config.get("odf_molecule_attester").toAddress()
        });

        // =====================================================================
        // VALIDATE CONFIG
        // =====================================================================

        _validateConfig(params);

        // =====================================================================
        // PRINT DETERMINISM-CRITICAL INPUTS
        // =====================================================================

        console2.log("");
        console2.log("=== DETERMINISM-CRITICAL INPUTS ===");
        console2.log("erc6551Registry:          ", params.erc6551Registry);
        console2.log("entryPoint:               ", params.entryPoint);
        console2.log("labNftAdmin:              ", params.labNftAdmin);
        console2.log("factoryConfigurator:      ", params.factoryConfigurator);
        console2.log("moleculeRegistryAttestor: ", params.moleculeRegistryAttestor);
        console2.log("beaconOwner:              ", params.beaconOwner);
        console2.log("derivationConfigOwner:    ", params.derivationConfigOwner);
        console2.log("didRegistryAdmin:         ", params.didRegistryAdmin);
        console2.log("didRegistryRelayer:       ", params.didRegistryRelayer);
        console2.log("didVerifierAdmin:         ", params.didVerifierAdmin);
        console2.log("kamuAttester:             ", params.kamuAttester);
        console2.log("moleculeAttester:         ", params.moleculeAttester);
        console2.log("===================================");
        console2.log("");

        // =====================================================================
        // PRE-COMPUTE EXPECTED ADDRESSES
        // =====================================================================

        Create2DeployLib.DeployResult memory expected = _precomputeAddresses(params);

        console2.log("");
        console2.log("=== PRE-COMPUTED EXPECTED ADDRESSES ===");
        console2.log("ERC7484Registry:             ", expected.erc7484Registry);
        console2.log("RootValidator:               ", expected.rootValidator);
        console2.log("LabNFT impl:                 ", expected.labNftImpl);
        console2.log("LabNFT proxy:                ", expected.labNftProxy);
        console2.log("OnChainLabFactory:           ", expected.factory);
        console2.log("  Implementation (nonce 1):  ", expected.implementation);
        console2.log("  Beacon (nonce 2):          ", expected.beacon);
        console2.log("  Router (nonce 3):          ", expected.router);
        console2.log("OclDerivationConfig:         ", expected.oclDerivationConfig);
        console2.log("MoleculeOclDidRegistry impl: ", expected.didRegistryImpl);
        console2.log("MoleculeOclDidRegistry proxy:", expected.didRegistryProxy);
        console2.log("OdfCoAttestVerifier:         ", expected.odfVerifier);
        console2.log("========================================");
        console2.log("");

        if (mode == ExecutionMode.CalldataOnly) {
            _printCalldataPlan(stage, params, expected);
            return;
        }

        // =====================================================================
        // EXECUTE (BROADCAST)
        // =====================================================================

        Create2DeployLib.DeployResult memory result;

        if (stage == Stage.All || stage == Stage.DeployOnly) {
            vm.startBroadcast(deployerKey);
            result = Create2DeployLib.deployAll(params);
            vm.stopBroadcast();

            // Verify deployed addresses match pre-computed predictions.
            require(result.erc7484Registry == expected.erc7484Registry, "POST-DEPLOY: erc7484Registry address mismatch");
            require(result.rootValidator == expected.rootValidator, "POST-DEPLOY: rootValidator address mismatch");
            require(result.labNftImpl == expected.labNftImpl, "POST-DEPLOY: labNftImpl address mismatch");
            require(result.labNftProxy == expected.labNftProxy, "POST-DEPLOY: labNftProxy address mismatch");
            require(result.factory == expected.factory, "POST-DEPLOY: factory address mismatch");
            require(
                result.implementation == expected.implementation,
                "POST-DEPLOY: implementation address mismatch (nonce 1)"
            );
            require(result.beacon == expected.beacon, "POST-DEPLOY: beacon address mismatch (nonce 2)");
            require(result.router == expected.router, "POST-DEPLOY: router address mismatch (nonce 3)");
            require(
                result.oclDerivationConfig == expected.oclDerivationConfig,
                "POST-DEPLOY: oclDerivationConfig address mismatch"
            );
            require(result.didRegistryImpl == expected.didRegistryImpl, "POST-DEPLOY: didRegistryImpl address mismatch");
            require(
                result.didRegistryProxy == expected.didRegistryProxy, "POST-DEPLOY: didRegistryProxy address mismatch"
            );
            require(result.odfVerifier == expected.odfVerifier, "POST-DEPLOY: odfVerifier address mismatch");
        } else {
            result = _loadLiveResultFromExpected(expected);
        }

        // =====================================================================
        // IDEMPOTENT POST-DEPLOYMENT WIRING
        // =====================================================================

        _requireWiringTargetsHaveCode(result);

        if (stage == Stage.All || stage == Stage.WireDerivationConfig) {
            _wireDerivationConfig(params, result);
        }
        if (stage == Stage.All || stage == Stage.WireLabNft) {
            _wireLabNft(params, result);
        }
        if (stage == Stage.All || stage == Stage.WireFactory) {
            _wireFactory(params, result);
        }
        if (stage == Stage.All || stage == Stage.WireDidRegistry) {
            _wireDidRegistry(params, result);
        }

        // =====================================================================
        // EIP-712 DOMAIN VERIFICATION
        // =====================================================================

        MoleculeOclDidRegistry moleculeOclDidRegistry = MoleculeOclDidRegistry(result.didRegistryProxy);
        (, string memory eip712Name, string memory eip712Version, uint256 domainChainId, address domainVerifier,,) =
            moleculeOclDidRegistry.eip712Domain();
        require(
            keccak256(bytes(eip712Name)) == keccak256(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_NAME)),
            "EIP-712 name mismatch on proxy"
        );
        require(
            keccak256(bytes(eip712Version)) == keccak256(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION)),
            "EIP-712 version mismatch on proxy"
        );
        require(domainChainId == block.chainid, "EIP-712 chain ID mismatch on proxy");
        require(domainVerifier == result.didRegistryProxy, "EIP-712 verifying contract mismatch on proxy");

        // =====================================================================
        // OUTPUT
        // =====================================================================

        console2.log("");
        console2.log("=== DEPLOYMENT RESULT ===");
        console2.log("Deployer:                       ", deployer);
        console2.log("ERC7484Registry:                ", result.erc7484Registry);
        console2.log("RootValidator:                  ", result.rootValidator);
        console2.log("LabNFT impl:                    ", result.labNftImpl);
        console2.log("LabNFT proxy:                   ", result.labNftProxy);
        console2.log("OnChainLabFactory:              ", result.factory);
        console2.log("  Implementation (nonce 1):     ", result.implementation);
        console2.log("  Beacon (nonce 2):             ", result.beacon);
        console2.log("  Router (nonce 3):             ", result.router);
        console2.log("OclDerivationConfig:            ", result.oclDerivationConfig);
        console2.log("MoleculeOclDidRegistry impl:    ", result.didRegistryImpl);
        console2.log("MoleculeOclDidRegistry proxy:   ", result.didRegistryProxy);
        console2.log("OdfCoAttestVerifier:            ", result.odfVerifier);
        console2.log("=========================");

        // Persist deployment output to JSON.
        _persistDeployment(deployer, params, result);
    }

    // =====================================================================
    // MODE & STAGE RESOLUTION
    // =====================================================================

    function _configPath() internal view returns (string memory) {
        return vm.envOr("DEPLOY_CONFIG_PATH", DEFAULT_CONFIG_PATH);
    }

    /// @dev Writes the canonical output file plus a timestamped copy next to it ("<stem>.<timestamp>.json").
    function _persistDeployment(
        address deployer,
        Create2DeployLib.DeployParams memory params,
        Create2DeployLib.DeployResult memory result
    ) internal {
        string memory outputPath = _outputPath();
        _writeDeploymentJson(outputPath, deployer, params, result);

        bytes memory outputBytes = bytes(outputPath);
        bytes memory stem = new bytes(outputBytes.length - 5);
        for (uint256 i = 0; i < stem.length; i++) {
            stem[i] = outputBytes[i];
        }
        _writeDeploymentJson(
            string(abi.encodePacked(stem, ".", vm.toString(block.timestamp), ".json")), deployer, params, result
        );
    }

    /// @dev A non-default config must name its own output file, so it can never overwrite the canonical record.
    function _outputPath() internal view returns (string memory outputPath) {
        string memory configPath = _configPath();
        outputPath = vm.envOr("DEPLOY_OUTPUT_PATH", DEFAULT_OUTPUT_PATH);
        bytes memory out = bytes(outputPath);
        require(
            out.length > 5 && out[out.length - 5] == "." && out[out.length - 4] == "j" && out[out.length - 3] == "s"
                && out[out.length - 2] == "o" && out[out.length - 1] == "n",
            "DEPLOY_OUTPUT_PATH must end in .json"
        );
        if (keccak256(bytes(configPath)) != keccak256(bytes(DEFAULT_CONFIG_PATH))) {
            require(
                keccak256(out) != keccak256(bytes(DEFAULT_OUTPUT_PATH)),
                "DEPLOY_OUTPUT_PATH must differ from the canonical record when DEPLOY_CONFIG_PATH is set"
            );
        }
    }

    function _resolveStage() internal view returns (Stage) {
        string memory stage;
        try vm.envString("DEPLOY_STAGE") returns (string memory s) {
            stage = s;
        } catch {
            return Stage.All;
        }

        bytes32 h = keccak256(bytes(stage));
        if (h == keccak256("all")) return Stage.All;
        if (h == keccak256("deploy")) return Stage.DeployOnly;
        if (h == keccak256("wire_derivation_config")) return Stage.WireDerivationConfig;
        if (h == keccak256("wire_lab_nft")) return Stage.WireLabNft;
        if (h == keccak256("wire_factory")) return Stage.WireFactory;
        if (h == keccak256("wire_did_registry")) return Stage.WireDidRegistry;
        revert("Invalid DEPLOY_STAGE");
    }

    function _resolveExecutionMode() internal view returns (ExecutionMode) {
        string memory mode;
        try vm.envString("EXECUTION_MODE") returns (string memory m) {
            mode = m;
        } catch {
            return ExecutionMode.Broadcast;
        }
        bytes32 h = keccak256(bytes(mode));
        if (h == keccak256("broadcast")) return ExecutionMode.Broadcast;
        if (h == keccak256("calldata")) return ExecutionMode.CalldataOnly;
        revert("Invalid EXECUTION_MODE");
    }

    // =====================================================================
    // WIRING (BROADCAST MODE)
    // =====================================================================

    function _wireDerivationConfig(
        Create2DeployLib.DeployParams memory params,
        Create2DeployLib.DeployResult memory result
    ) internal {
        OclDerivationConfig derivConfig = OclDerivationConfig(result.oclDerivationConfig);
        address currentFactory = derivConfig.factory();
        if (currentFactory == address(0)) {
            uint256 key = vm.envUint("DERIVATION_CONFIG_OWNER_PRIVATE_KEY");
            _assertSignerMatchesRole(key, params.derivationConfigOwner, "derivationConfigOwner");
            vm.startBroadcast(key);
            derivConfig.setFactory(result.factory);
            vm.stopBroadcast();
        } else {
            require(currentFactory == result.factory, "OclDerivationConfig.factory mismatch");
        }
    }

    function _wireLabNft(Create2DeployLib.DeployParams memory params, Create2DeployLib.DeployResult memory result)
        internal
    {
        LabNFT labNft = LabNFT(result.labNftProxy);
        address currentLabNftConfig = address(labNft.derivationConfig());
        if (currentLabNftConfig == address(0)) {
            uint256 key = vm.envUint("LAB_NFT_ADMIN_PRIVATE_KEY");
            _assertSignerMatchesRole(key, params.labNftAdmin, "labNftAdmin");
            vm.startBroadcast(key);
            labNft.setDerivationConfig(result.oclDerivationConfig);
            vm.stopBroadcast();
        } else {
            require(currentLabNftConfig == result.oclDerivationConfig, "LabNFT.derivationConfig mismatch");
        }
    }

    function _wireFactory(Create2DeployLib.DeployParams memory params, Create2DeployLib.DeployResult memory result)
        internal
    {
        OnChainLabFactory factory = OnChainLabFactory(result.factory);
        address currentFactoryConfig = address(factory.derivationConfig());
        if (currentFactoryConfig == address(0)) {
            uint256 key = vm.envUint("FACTORY_CONFIGURATOR_PRIVATE_KEY");
            _assertSignerMatchesRole(key, params.factoryConfigurator, "factoryConfigurator");
            vm.startBroadcast(key);
            factory.setDerivationConfig(result.oclDerivationConfig);
            vm.stopBroadcast();
        } else {
            require(currentFactoryConfig == result.oclDerivationConfig, "Factory.derivationConfig mismatch");
        }
    }

    function _wireDidRegistry(Create2DeployLib.DeployParams memory params, Create2DeployLib.DeployResult memory result)
        internal
    {
        MoleculeOclDidRegistry didRegistry = MoleculeOclDidRegistry(result.didRegistryProxy);

        address currentDerivationConfig = address(didRegistry.derivationConfig());
        address currentAccountVerifier =
            address(didRegistry.verifier(DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT));
        address currentDataRoomVerifier =
            address(didRegistry.verifier(DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM));

        // Fail fast on non-zero drift to avoid broadcasting partial verifier writes.
        require(
            currentDerivationConfig == address(0) || currentDerivationConfig == result.oclDerivationConfig,
            "DID registry derivationConfig drift; manual migration required"
        );

        if (
            currentDerivationConfig != result.oclDerivationConfig || currentAccountVerifier != result.odfVerifier
                || currentDataRoomVerifier != result.odfVerifier
        ) {
            uint256 key = vm.envUint("DID_REGISTRY_ADMIN_PRIVATE_KEY");
            _assertSignerMatchesRole(key, params.didRegistryAdmin, "didRegistryAdmin");

            vm.startBroadcast(key);
            if (currentDerivationConfig == address(0)) {
                didRegistry.setDerivationConfig(result.oclDerivationConfig);
            }
            if (currentAccountVerifier != result.odfVerifier) {
                didRegistry.setVerifier(
                    DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, IDidVerifier(result.odfVerifier)
                );
            }
            if (currentDataRoomVerifier != result.odfVerifier) {
                didRegistry.setVerifier(
                    DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM, IDidVerifier(result.odfVerifier)
                );
            }
            vm.stopBroadcast();
        }

        require(
            address(didRegistry.derivationConfig()) == result.oclDerivationConfig,
            "DID registry derivationConfig mismatch after wiring"
        );
        require(
            address(didRegistry.verifier(DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT))
                == result.odfVerifier,
            "DID registry account verifier mismatch after wiring"
        );
        require(
            address(didRegistry.verifier(DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM))
                == result.odfVerifier,
            "DID registry data_room verifier mismatch after wiring"
        );
    }

    function _assertSignerMatchesRole(uint256 signerKey, address expectedRoleAddress, string memory roleName)
        internal
        view
    {
        address signer = vm.addr(signerKey);
        require(signer == expectedRoleAddress, string.concat("Signer mismatch for role: ", roleName));
    }

    // =====================================================================
    // Calldata PLAN (MULTISIG/SAFE FRIENDLY)
    // =====================================================================

    function _printCalldataPlan(
        Stage stage,
        Create2DeployLib.DeployParams memory params,
        Create2DeployLib.DeployResult memory expected
    ) internal view {
        console2.log("");
        console2.log("=== CALldata PLAN (NO BROADCAST) ===");
        console2.log("Use these tx payloads in your multisig/executor.");

        if (stage == Stage.All || stage == Stage.DeployOnly) {
            console2.log("Stage includes `deploy`.");
            console2.log("Deploy stage requires on-chain CREATE2 deploy transactions; run in broadcast mode.");
        }

        if (stage == Stage.All || stage == Stage.WireDerivationConfig) {
            if (expected.oclDerivationConfig.code.length == 0) {
                console2.log("wire_derivation_config: target not deployed yet; post-deploy tx:");
                _printTx(
                    "wire_derivation_config_post_deploy",
                    params.derivationConfigOwner,
                    expected.oclDerivationConfig,
                    abi.encodeCall(OclDerivationConfig.setFactory, (expected.factory))
                );
            } else {
                OclDerivationConfig config = OclDerivationConfig(expected.oclDerivationConfig);
                address currentFactory = config.factory();
                if (currentFactory == address(0)) {
                    _printTx(
                        "wire_derivation_config",
                        params.derivationConfigOwner,
                        expected.oclDerivationConfig,
                        abi.encodeCall(OclDerivationConfig.setFactory, (expected.factory))
                    );
                } else {
                    require(currentFactory == expected.factory, "OclDerivationConfig.factory mismatch");
                    console2.log("wire_derivation_config: already configured");
                }
            }
        }

        if (stage == Stage.All || stage == Stage.WireLabNft) {
            if (expected.labNftProxy.code.length == 0) {
                console2.log("wire_lab_nft: target not deployed yet; post-deploy tx:");
                _printTx(
                    "wire_lab_nft_post_deploy",
                    params.labNftAdmin,
                    expected.labNftProxy,
                    abi.encodeCall(LabNFT.setDerivationConfig, (expected.oclDerivationConfig))
                );
            } else {
                LabNFT labNft = LabNFT(expected.labNftProxy);
                address currentLabNftConfig = address(labNft.derivationConfig());
                if (currentLabNftConfig == address(0)) {
                    _printTx(
                        "wire_lab_nft",
                        params.labNftAdmin,
                        expected.labNftProxy,
                        abi.encodeCall(LabNFT.setDerivationConfig, (expected.oclDerivationConfig))
                    );
                } else {
                    require(currentLabNftConfig == expected.oclDerivationConfig, "LabNFT.derivationConfig mismatch");
                    console2.log("wire_lab_nft: already configured");
                }
            }
        }

        if (stage == Stage.All || stage == Stage.WireFactory) {
            if (expected.factory.code.length == 0) {
                console2.log("wire_factory: target not deployed yet; post-deploy tx:");
                _printTx(
                    "wire_factory_post_deploy",
                    params.factoryConfigurator,
                    expected.factory,
                    abi.encodeCall(OnChainLabFactory.setDerivationConfig, (expected.oclDerivationConfig))
                );
            } else {
                OnChainLabFactory factory = OnChainLabFactory(expected.factory);
                address currentFactoryConfig = address(factory.derivationConfig());
                if (currentFactoryConfig == address(0)) {
                    _printTx(
                        "wire_factory",
                        params.factoryConfigurator,
                        expected.factory,
                        abi.encodeCall(OnChainLabFactory.setDerivationConfig, (expected.oclDerivationConfig))
                    );
                } else {
                    require(currentFactoryConfig == expected.oclDerivationConfig, "Factory.derivationConfig mismatch");
                    console2.log("wire_factory: already configured");
                }
            }
        }

        if (stage == Stage.All || stage == Stage.WireDidRegistry) {
            if (expected.didRegistryProxy.code.length == 0) {
                console2.log("wire_did_registry: target not deployed yet; post-deploy txs:");
                _printTx(
                    "wire_did_registry_derivation_config_post_deploy",
                    params.didRegistryAdmin,
                    expected.didRegistryProxy,
                    abi.encodeCall(MoleculeOclDidRegistry.setDerivationConfig, (expected.oclDerivationConfig))
                );
                _printTx(
                    "wire_did_registry_account_post_deploy",
                    params.didRegistryAdmin,
                    expected.didRegistryProxy,
                    abi.encodeCall(
                        MoleculeOclDidRegistry.setVerifier,
                        (DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, IDidVerifier(expected.odfVerifier))
                    )
                );
                _printTx(
                    "wire_did_registry_data_room_post_deploy",
                    params.didRegistryAdmin,
                    expected.didRegistryProxy,
                    abi.encodeCall(
                        MoleculeOclDidRegistry.setVerifier,
                        (DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM, IDidVerifier(expected.odfVerifier))
                    )
                );
            } else {
                MoleculeOclDidRegistry didRegistry = MoleculeOclDidRegistry(expected.didRegistryProxy);
                address currentDerivationConfig = address(didRegistry.derivationConfig());
                address currentAccountVerifier =
                    address(didRegistry.verifier(DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT));
                address currentDataRoomVerifier =
                    address(didRegistry.verifier(DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM));

                if (currentDerivationConfig == address(0)) {
                    _printTx(
                        "wire_did_registry_derivation_config",
                        params.didRegistryAdmin,
                        expected.didRegistryProxy,
                        abi.encodeCall(MoleculeOclDidRegistry.setDerivationConfig, (expected.oclDerivationConfig))
                    );
                } else {
                    require(
                        currentDerivationConfig == expected.oclDerivationConfig,
                        "DID registry derivationConfig mismatch"
                    );
                    console2.log("wire_did_registry_derivation_config: already configured");
                }

                if (currentAccountVerifier != expected.odfVerifier) {
                    _printTx(
                        "wire_did_registry_account",
                        params.didRegistryAdmin,
                        expected.didRegistryProxy,
                        abi.encodeCall(
                            MoleculeOclDidRegistry.setVerifier,
                            (
                                DID_REGISTRY_PROVIDER_ODF,
                                DID_REGISTRY_SUBJECT_ACCOUNT,
                                IDidVerifier(expected.odfVerifier)
                            )
                        )
                    );
                } else {
                    console2.log("wire_did_registry_account: already configured");
                }

                if (currentDataRoomVerifier != expected.odfVerifier) {
                    _printTx(
                        "wire_did_registry_data_room",
                        params.didRegistryAdmin,
                        expected.didRegistryProxy,
                        abi.encodeCall(
                            MoleculeOclDidRegistry.setVerifier,
                            (
                                DID_REGISTRY_PROVIDER_ODF,
                                DID_REGISTRY_SUBJECT_DATA_ROOM,
                                IDidVerifier(expected.odfVerifier)
                            )
                        )
                    );
                } else {
                    console2.log("wire_did_registry_data_room: already configured");
                }
            }
        }
        console2.log("====================================");
    }

    function _printTx(string memory label, address requiredSigner, address target, bytes memory data) internal view {
        console2.log("");
        console2.log(string.concat("TX: ", label));
        console2.log("required_signer:", requiredSigner);
        console2.log("target:", target);
        console2.log("data:", vm.toString(data));
    }

    // =====================================================================
    // RESULT HELPERS
    // =====================================================================

    function _loadLiveResultFromExpected(Create2DeployLib.DeployResult memory expected)
        internal
        view
        returns (Create2DeployLib.DeployResult memory r)
    {
        r = expected;
        OnChainLabFactory factory = OnChainLabFactory(expected.factory);
        r.implementation = factory.IMPLEMENTATION();
        r.beacon = factory.BEACON();
        r.router = factory.ROUTER();
    }

    function _requireWiringTargetsHaveCode(Create2DeployLib.DeployResult memory result) internal view {
        require(result.factory.code.length > 0, "Factory not deployed");
        require(result.labNftProxy.code.length > 0, "LabNFT proxy not deployed");
        require(result.oclDerivationConfig.code.length > 0, "OclDerivationConfig not deployed");
        require(result.didRegistryProxy.code.length > 0, "DID registry proxy not deployed");
    }

    // =====================================================================
    // VALIDATION
    // =====================================================================

    /// @dev Canonical singleton addresses — must be identical on all target chains.
    address constant CANONICAL_ERC6551_REGISTRY = 0x000000006551c19487814612e58FE06813775758;
    address constant CANONICAL_ENTRY_POINT = 0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108;

    function _validateConfig(Create2DeployLib.DeployParams memory p) internal view {
        // Validate CREATE2 deployer has code on target chain.
        require(
            DETERMINISTIC_CREATE2_DEPLOYER.code.length > 0,
            "CREATE2 deployer not found on target chain - cannot proceed with deterministic deployment"
        );

        // Validate pre-existing singletons are at their canonical addresses.
        require(
            p.erc6551Registry == CANONICAL_ERC6551_REGISTRY,
            "erc6551Registry must be canonical singleton 0x000000006551c19487814612e58FE06813775758"
        );
        require(
            p.entryPoint == CANONICAL_ENTRY_POINT,
            "entryPoint must be canonical singleton 0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108"
        );

        // Validate pre-existing singletons have code at their canonical addresses.
        require(p.erc6551Registry.code.length > 0, "ERC6551Registry not deployed on target chain");
        require(p.entryPoint.code.length > 0, "EntryPoint not deployed on target chain");

        // Validate all pinned params are non-zero.
        require(p.labNftAdmin != address(0), "labNftAdmin required");
        require(p.factoryConfigurator != address(0), "factoryConfigurator required");
        require(p.moleculeRegistryAttestor != address(0), "moleculeRegistryAttestor required");
        require(p.beaconOwner != address(0), "beaconOwner required");
        require(p.derivationConfigOwner != address(0), "derivationConfigOwner required");
        require(p.didRegistryAdmin != address(0), "didRegistryAdmin required");
        require(p.didRegistryRelayer != address(0), "didRegistryRelayer required");
        require(p.didVerifierAdmin != address(0), "didVerifierAdmin required");
        require(p.kamuAttester != address(0), "kamuAttester required");
        require(p.moleculeAttester != address(0), "moleculeAttester required");
    }

    // =====================================================================
    // PRE-COMPUTE
    // =====================================================================

    /// @notice Computes all expected CREATE2 addresses without deploying.
    /// @dev Mirrors the exact creation code construction in Create2DeployLib.deployAll().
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

        // Factory internal CREATE addresses derived from factory address + nonces.
        // CREATE address = keccak256(rlp([address, nonce]))[12:]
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

    // =====================================================================
    // JSON OUTPUT
    // =====================================================================

    function _writeDeploymentJson(
        string memory path,
        address deployer,
        Create2DeployLib.DeployParams memory params,
        Create2DeployLib.DeployResult memory result
    ) internal {
        string memory obj = "deployment";
        string memory json = vm.serializeUint(obj, "chain_id", block.chainid);
        json = vm.serializeAddress(obj, "deployer", deployer);

        // Params (determinism-critical inputs)
        json = vm.serializeAddress(obj, "erc6551_registry", params.erc6551Registry);
        json = vm.serializeAddress(obj, "entry_point", params.entryPoint);
        json = vm.serializeAddress(obj, "lab_nft_admin", params.labNftAdmin);
        json = vm.serializeAddress(obj, "factory_configurator", params.factoryConfigurator);
        json = vm.serializeAddress(obj, "molecule_registry_attestor", params.moleculeRegistryAttestor);
        json = vm.serializeAddress(obj, "beacon_owner", params.beaconOwner);
        json = vm.serializeAddress(obj, "derivation_config_owner", params.derivationConfigOwner);
        json = vm.serializeAddress(obj, "did_registry_admin", params.didRegistryAdmin);
        json = vm.serializeAddress(obj, "did_registry_relayer", params.didRegistryRelayer);
        json = vm.serializeAddress(obj, "did_verifier_admin", params.didVerifierAdmin);
        json = vm.serializeAddress(obj, "kamu_attester", params.kamuAttester);
        json = vm.serializeAddress(obj, "molecule_attester", params.moleculeAttester);

        // Results
        json = vm.serializeAddress(obj, "erc7484_registry", result.erc7484Registry);
        json = vm.serializeAddress(obj, "root_validator", result.rootValidator);
        json = vm.serializeAddress(obj, "lab_nft_impl", result.labNftImpl);
        json = vm.serializeAddress(obj, "lab_nft_proxy", result.labNftProxy);
        json = vm.serializeAddress(obj, "factory", result.factory);
        json = vm.serializeAddress(obj, "implementation", result.implementation);
        json = vm.serializeAddress(obj, "beacon", result.beacon);
        json = vm.serializeAddress(obj, "router", result.router);
        json = vm.serializeAddress(obj, "ocl_derivation_config", result.oclDerivationConfig);
        json = vm.serializeAddress(obj, "did_registry_impl", result.didRegistryImpl);
        json = vm.serializeAddress(obj, "did_registry_proxy", result.didRegistryProxy);
        json = vm.serializeAddress(obj, "odf_verifier", result.odfVerifier);

        // Salts (for auditability)
        json = vm.serializeBytes32(obj, "salt_erc7484_registry", Create2DeployLib.SALT_ERC7484_REGISTRY);
        json = vm.serializeBytes32(obj, "salt_root_validator", Create2DeployLib.SALT_ROOT_VALIDATOR);
        json = vm.serializeBytes32(obj, "salt_lab_nft_impl", Create2DeployLib.SALT_LAB_NFT_IMPL);
        json = vm.serializeBytes32(obj, "salt_lab_nft_proxy", Create2DeployLib.SALT_LAB_NFT_PROXY);
        json = vm.serializeBytes32(obj, "salt_factory", Create2DeployLib.SALT_FACTORY);
        json = vm.serializeBytes32(obj, "salt_derivation_config", Create2DeployLib.SALT_DERIVATION_CONFIG);
        json = vm.serializeBytes32(obj, "salt_did_registry_impl", Create2DeployLib.SALT_DID_REGISTRY_IMPL);
        json = vm.serializeBytes32(obj, "salt_did_registry_proxy", Create2DeployLib.SALT_DID_REGISTRY_PROXY);
        json = vm.serializeBytes32(obj, "salt_odf_verifier", Create2DeployLib.SALT_ODF_VERIFIER);

        json = vm.serializeUint(obj, "deployed_at", block.timestamp);
        vm.writeJson(json, path);
    }
}
