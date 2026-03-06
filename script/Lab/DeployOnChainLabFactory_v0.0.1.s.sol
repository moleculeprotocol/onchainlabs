//NOTE: Factory-only deployment script.
// It reads the necessary contract addresses from the previous deployment output, which is located at ./deployments/out/deployments.generated.json

/*
forge script script/Lab/DeployOnChainLabFactory_v0.0.1.s.sol:DeployFactory \
  --rpc-url $SEPOLIA_RPC \
  --verify \
  --etherscan-api-key $ETHERSCAN_API_KEY
*/
// Add --broadcast to broadcast the txs

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Script, console2} from "forge-std-1.12.0/src/Script.sol";
import {stdJson} from "forge-std-1.12.0/src/StdJson.sol";
import {OnChainLabFactory} from "src/factory/OnChainLabFactory.sol";
import {OclDerivationConfig} from "src/core/OclDerivationConfig.sol";

contract DeployFactory is Script {
    using stdJson for string;

    OnChainLabFactory public onChainLabFactory;

    function run() public {
        string memory json = vm.readFile("./deployments/out/deployments.generated.json");

        // Resolve deployer key/address.
        uint256 deployerKey = vm.envUint("TESTNET_PRIVATE_KEY");
        address deployer = vm.addr(deployerKey);

        // Resolve required addresses from the previous deployment output.
        address entryPoint = json.readAddress(".entry_point");
        address moleculeRegistryAttestor = json.readAddress(".molecule_registry_attestor");
        address beaconOwner = json.readAddress(".beacon_owner");
        address erc6551RegistryAddress = json.readAddress(".erc6551_registry");
        address erc7484RegistryAddress = json.readAddress(".erc7484_registry");
        address labNftAddress = json.readAddress(".lab_nft");
        address rootValidatorAddress = json.readAddress(".root_validator");
        address derivationConfigAddress = json.readAddress(".ocl_derivation_config");

        require(entryPoint != address(0), "EntryPoint missing");
        require(moleculeRegistryAttestor != address(0), "Molecule attestor missing");
        require(beaconOwner != address(0), "Beacon owner missing");
        require(erc6551RegistryAddress != address(0), "ERC6551Registry missing");
        require(erc7484RegistryAddress != address(0), "ERC7484Registry missing");
        require(labNftAddress != address(0), "LabNFT missing");
        require(rootValidatorAddress != address(0), "RootValidator missing");

        require(entryPoint.code.length > 0, "EntryPoint not deployed");
        require(erc6551RegistryAddress.code.length > 0, "ERC6551Registry not deployed");
        require(erc7484RegistryAddress.code.length > 0, "ERC7484Registry not deployed");
        require(labNftAddress.code.length > 0, "LabNFT not deployed");
        require(rootValidatorAddress.code.length > 0, "RootValidator not deployed");
        require(derivationConfigAddress.code.length > 0, "Derivation config not deployed");

        // Begin broadcasting transactions with the deployer key.
        vm.startBroadcast(deployerKey);

        // Deploy the upgradeable OnChainLab factory (beacon pattern enforced).
        onChainLabFactory = new OnChainLabFactory(
            erc6551RegistryAddress,
            erc7484RegistryAddress,
            labNftAddress,
            moleculeRegistryAttestor,
            entryPoint,
            rootValidatorAddress,
            beaconOwner
        );
        OclDerivationConfig(derivationConfigAddress).setFactory(address(onChainLabFactory));
        onChainLabFactory.setDerivationConfig(derivationConfigAddress);

        // Stop broadcasting and print summary for visibility.
        vm.stopBroadcast();

        console2.log("Deployer:", deployer);
        console2.log("ERC6551Registry:", erc6551RegistryAddress);
        console2.log("ERC7484Registry:", erc7484RegistryAddress);
        console2.log("LabNFT:", labNftAddress);
        console2.log("RootValidator:", rootValidatorAddress);
        console2.log("OnChainLabFactory:", address(onChainLabFactory));
        console2.log("Implementation:", onChainLabFactory.IMPLEMENTATION());
        console2.log("Router:", onChainLabFactory.ROUTER());
        console2.log("Beacon:", onChainLabFactory.BEACON());
    }
}
