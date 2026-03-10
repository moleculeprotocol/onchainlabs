// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Script, console2} from "forge-std-1.12.0/src/Script.sol";
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";

import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";

contract DeployMoleculeOclDidRegistry is Script {
    function run() external {
        uint256 deployerKey = vm.envUint("TESTNET_PRIVATE_KEY");
        address admin = vm.envAddress("MOLECULE_DID_REGISTRY_ADMIN");
        address relayer = vm.envAddress("MOLECULE_DID_REGISTRY_RELAYER");

        vm.startBroadcast(deployerKey);
        MoleculeOclDidRegistry implementation = new MoleculeOclDidRegistry();
        bytes memory initData = abi.encodeCall(MoleculeOclDidRegistry.initialize, (admin, relayer));
        ERC1967Proxy proxy = new ERC1967Proxy(address(implementation), initData);
        vm.stopBroadcast();

        console2.log("MoleculeOclDidRegistry implementation:", address(implementation));
        console2.log("MoleculeOclDidRegistry proxy:", address(proxy));
        console2.log("Registry admin:", admin);
        console2.log("Registry relayer:", relayer);
    }
}
