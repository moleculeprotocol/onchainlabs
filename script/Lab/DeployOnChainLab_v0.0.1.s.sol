// NOTE: This script deploys the OnChainLabFactory, ERC7484Registry, LabNFT, and RootValidator.
// This represents all the onchain infra needed for OnChainLabs.

/*
forge script script/Lab/DeployOnChainLab_v0.0.1.s.sol:Deploy \
  --rpc-url $SEPOLIA_RPC \
  --verify \
  --etherscan-api-key $ETHERSCAN_API_KEY
*/
// Add --broadcast to broadcast the txs

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Script, console2} from "forge-std-1.12.0/src/Script.sol";
import {Config} from "forge-std-1.12.0/src/Config.sol";
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";

import {ERC6551Registry} from "src/core/ERC6551Registry.sol";
import {ERC7484Registry} from "src/ERC7484Registry/ERC7484Registry.sol";
import {LabNFT} from "src/NFT/LabNFT721A.sol";
import {RootValidator} from "src/modules/validator/RootValidator.sol";
import {OnChainLabFactory} from "src/factory/OnChainLabFactory.sol";
import {OclDerivationConfig} from "src/core/OclDerivationConfig.sol";
import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {MOLECULE_OCL_DID_REGISTRY_EIP712_NAME, MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION} from "src/types/Constants.sol";

contract Deploy is Script, Config {
    // Deployment artifacts
    ERC6551Registry public erc6551Registry;
    ERC7484Registry public erc7484Registry;
    LabNFT public labNft;
    RootValidator public rootValidator;
    OnChainLabFactory public onChainLabFactory;
    OclDerivationConfig public oclDerivationConfig;
    MoleculeOclDidRegistry public moleculeOclDidRegistryImplementation;
    MoleculeOclDidRegistry public moleculeOclDidRegistry;

    function run() public {
        // Load input configuration (read-only).
        // We keep deployments.toml as the human-curated source of truth.
        _loadConfig("./deployments.toml", false);

        // Validate config values before any transactions are broadcast.
        _validateConfig();

        // Resolve deployer key/address.
        // PRIVATE_KEY should be set in the environment.
        uint256 deployerKey = vm.envUint("TESTNET_PRIVATE_KEY");
        address deployer = vm.addr(deployerKey);

        // Resolve required config values for this deployment.
        // These should be set per-chain in deployments.toml.
        address entryPoint = config.get("entry_point").toAddress();
        address moleculeRegistryAttestor = config.get("molecule_registry_attestor").toAddress();
        address beaconOwner = config.get("beacon_owner").toAddress();
        address didRegistryAdmin = config.get("molecule_ocl_did_registry_admin").toAddress();
        address didRegistryRelayer = config.get("molecule_ocl_did_registry_relayer").toAddress();
        require(didRegistryAdmin != address(0), "Molecule DID registry admin required");
        require(didRegistryRelayer != address(0), "Molecule DID registry relayer required");

        // Resolve existing deployment addresses (if any).
        // ERC6551Registry MUST already exist as it is a community singleton contract.
        address erc6551RegistryAddress = config.get("erc6551_registry").toAddress();
        address erc7484RegistryAddress = config.get("erc7484_registry").toAddress();
        address labNftAddress = config.get("lab_nft").toAddress();
        address rootValidatorAddress = config.get("root_validator").toAddress();

        // Begin broadcasting transactions with the deployer key.
        vm.startBroadcast(deployerKey);

        // Attach to the existing ERC6551Registry (required for upgradeable path).
        erc6551Registry = ERC6551Registry(erc6551RegistryAddress);

        // Deploy or attach to the ERC7484Registry.
        if (erc7484RegistryAddress == address(0)) {
            erc7484Registry = new ERC7484Registry();
            erc7484RegistryAddress = address(erc7484Registry);
        } else {
            require(erc7484RegistryAddress.code.length > 0, "ERC7484Registry not deployed");
            erc7484Registry = ERC7484Registry(erc7484RegistryAddress);
        }

        // Deploy or attach to the LabNFT contract.
        if (labNftAddress == address(0)) {
            labNft = new LabNFT();
            labNftAddress = address(labNft);
        } else {
            require(labNftAddress.code.length > 0, "LabNFT not deployed");
            labNft = LabNFT(labNftAddress);
        }

        // Deploy or attach to the RootValidator.
        if (rootValidatorAddress == address(0)) {
            rootValidator = new RootValidator();
            rootValidatorAddress = address(rootValidator);
        } else {
            require(rootValidatorAddress.code.length > 0, "RootValidator not deployed");
            rootValidator = RootValidator(rootValidatorAddress);
        }

        // Deploy the upgradeable OnChainLab factory (beacon pattern enforced).
        // The factory deploys:
        // - The account implementation
        // - The beacon (upgrade admin = beaconOwner)
        // - The router that points to the beacon
        onChainLabFactory = new OnChainLabFactory(
            erc6551RegistryAddress,
            erc7484RegistryAddress,
            labNftAddress,
            moleculeRegistryAttestor,
            entryPoint,
            rootValidatorAddress,
            beaconOwner
        );
        oclDerivationConfig =
            new OclDerivationConfig(erc6551RegistryAddress, onChainLabFactory.ROUTER(), labNftAddress, deployer);
        oclDerivationConfig.setFactory(address(onChainLabFactory));
        labNft.setDerivationConfig(address(oclDerivationConfig));
        onChainLabFactory.setDerivationConfig(address(oclDerivationConfig));

        // Deploy DID registry as UUPS implementation + ERC1967 proxy.
        // Roles are initialized on the proxy:
        // - admin: DEFAULT_ADMIN_ROLE + UPGRADER_ROLE
        // - relayer: RELAYER_ROLE
        moleculeOclDidRegistryImplementation = new MoleculeOclDidRegistry();
        bytes memory didRegistryInitData =
            abi.encodeCall(MoleculeOclDidRegistry.initialize, (didRegistryAdmin, didRegistryRelayer));
        ERC1967Proxy didRegistryProxy =
            new ERC1967Proxy(address(moleculeOclDidRegistryImplementation), didRegistryInitData);
        moleculeOclDidRegistry = MoleculeOclDidRegistry(address(didRegistryProxy));

        // Verify EIP-712 domain separator resolves correctly through the proxy.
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
        require(domainVerifier == address(moleculeOclDidRegistry), "EIP-712 verifying contract mismatch on proxy");

        // Stop broadcasting and print summary for visibility.
        vm.stopBroadcast();

        // ---------------------------------------------------------------------
        // END OF DEPLOYMENT - the following code is creating the output files
        // ---------------------------------------------------------------------

        console2.log("Deployer:", deployer);
        console2.log("ERC6551Registry:", erc6551RegistryAddress);
        console2.log("ERC7484Registry:", erc7484RegistryAddress);
        console2.log("LabNFT:", labNftAddress);
        console2.log("RootValidator:", rootValidatorAddress);
        console2.log("OnChainLabFactory:", address(onChainLabFactory));
        console2.log("Implementation:", onChainLabFactory.IMPLEMENTATION());
        console2.log("Router:", onChainLabFactory.ROUTER());
        console2.log("Beacon:", onChainLabFactory.BEACON());
        console2.log("OclDerivationConfig:", address(oclDerivationConfig));
        console2.log("MoleculeOclDidRegistry implementation:", address(moleculeOclDidRegistryImplementation));
        console2.log("MoleculeOclDidRegistry proxy:", address(moleculeOclDidRegistry));
        console2.log("MoleculeOclDidRegistry admin:", didRegistryAdmin);
        console2.log("MoleculeOclDidRegistry relayer:", didRegistryRelayer);

        // Persist deployment output to JSON (simple, no Config constraints).
        _writeDeploymentJson(
            "./deployments/out/deployments.generated.json",
            didRegistryAdmin,
            didRegistryRelayer,
            deployer,
            block.timestamp
        );

        // Also write a timestamped snapshot for audit/history.
        string memory timestampedPath =
            string(abi.encodePacked("./deployments/out/deployments.generated.", vm.toString(block.timestamp), ".json"));
        _writeDeploymentJson(timestampedPath, didRegistryAdmin, didRegistryRelayer, deployer, block.timestamp);
    }

    function _validateConfig() internal view {
        // Required addresses (must be non-zero).
        address entryPoint = config.get("entry_point").toAddress();
        address moleculeRegistryAttestor = config.get("molecule_registry_attestor").toAddress();
        address beaconOwner = config.get("beacon_owner").toAddress();
        address erc6551RegistryAddress = config.get("erc6551_registry").toAddress();

        // Optional pre-deployed addresses (only validated if provided).
        address erc7484RegistryAddress = config.get("erc7484_registry").toAddress();
        address labNftAddress = config.get("lab_nft").toAddress();
        address rootValidatorAddress = config.get("root_validator").toAddress();
        address didRegistryAdmin = config.get("molecule_ocl_did_registry_admin").toAddress();
        address didRegistryRelayer = config.get("molecule_ocl_did_registry_relayer").toAddress();

        require(entryPoint != address(0), "EntryPoint required");
        require(moleculeRegistryAttestor != address(0), "Molecule attestor required");
        require(beaconOwner != address(0), "Beacon owner required");
        require(erc6551RegistryAddress != address(0), "ERC6551Registry required");
        require(didRegistryAdmin != address(0), "Molecule DID registry admin required");
        require(didRegistryRelayer != address(0), "Molecule DID registry relayer required");

        // Required deployed code checks (must already exist on-chain).
        require(entryPoint.code.length > 0, "EntryPoint not deployed");
        require(erc6551RegistryAddress.code.length > 0, "ERC6551Registry not deployed");

        // Optional deployed code checks (only if address is set).
        if (erc7484RegistryAddress != address(0)) {
            require(erc7484RegistryAddress.code.length > 0, "ERC7484Registry not deployed");
        }
        if (labNftAddress != address(0)) {
            require(labNftAddress.code.length > 0, "LabNFT not deployed");
        }
        if (rootValidatorAddress != address(0)) {
            require(rootValidatorAddress.code.length > 0, "RootValidator not deployed");
        }
    }

    function _writeDeploymentJson(
        string memory path,
        address didRegistryAdmin,
        address didRegistryRelayer,
        address deployer,
        uint256 deployedAt
    ) internal {
        string memory obj = "deployment";
        string memory json = vm.serializeUint(obj, "chain_id", block.chainid);
        json = vm.serializeAddress(obj, "entry_point", config.get("entry_point").toAddress());
        json = vm.serializeAddress(
            obj, "molecule_registry_attestor", config.get("molecule_registry_attestor").toAddress()
        );
        json = vm.serializeAddress(obj, "beacon_owner", config.get("beacon_owner").toAddress());
        json = vm.serializeAddress(obj, "erc6551_registry", address(erc6551Registry));
        json = vm.serializeAddress(obj, "erc7484_registry", address(erc7484Registry));
        json = vm.serializeAddress(obj, "lab_nft", address(labNft));
        json = vm.serializeAddress(obj, "root_validator", address(rootValidator));
        json = vm.serializeAddress(obj, "factory", address(onChainLabFactory));
        json = vm.serializeAddress(obj, "implementation", onChainLabFactory.IMPLEMENTATION());
        json = vm.serializeAddress(obj, "router", onChainLabFactory.ROUTER());
        json = vm.serializeAddress(obj, "beacon", onChainLabFactory.BEACON());
        json = vm.serializeAddress(obj, "ocl_derivation_config", address(oclDerivationConfig));
        json = vm.serializeAddress(
            obj, "molecule_ocl_did_registry_implementation", address(moleculeOclDidRegistryImplementation)
        );
        json = vm.serializeAddress(obj, "molecule_ocl_did_registry_proxy", address(moleculeOclDidRegistry));
        json = vm.serializeAddress(obj, "molecule_ocl_did_registry_admin", didRegistryAdmin);
        json = vm.serializeAddress(obj, "molecule_ocl_did_registry_relayer", didRegistryRelayer);
        json = vm.serializeAddress(obj, "deployer", deployer);
        json = vm.serializeUint(obj, "deployed_at", deployedAt);
        vm.writeJson(json, path);
    }
}
