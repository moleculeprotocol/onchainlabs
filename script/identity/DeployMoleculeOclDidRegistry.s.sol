// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Script, console2} from "forge-std-1.12.0/src/Script.sol";
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";

import {IDidVerifier} from "src/interfaces/IDidVerifier.sol";
import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {OdfCoAttestVerifier} from "src/identity/OdfCoAttestVerifier.sol";
import {
    DID_REGISTRY_PROVIDER_ODF,
    DID_REGISTRY_SUBJECT_ACCOUNT,
    DID_REGISTRY_SUBJECT_DATA_ROOM
} from "src/types/Constants.sol";

contract DeployMoleculeOclDidRegistry is Script {
    function run() external {
        uint256 deployerKey = vm.envUint("TESTNET_PRIVATE_KEY");
        address admin = vm.envAddress("MOLECULE_DID_REGISTRY_ADMIN");
        address relayer = vm.envAddress("MOLECULE_DID_REGISTRY_RELAYER");
        address verifierAdmin = vm.envAddress("ODF_CO_ATTEST_VERIFIER_ADMIN");
        address kamuAttester = vm.envAddress("ODF_KAMU_ATTESTER");
        address moleculeAttester = vm.envAddress("ODF_MOLECULE_ATTESTER");
        address derivationConfig = vm.envAddress("MOLECULE_OCL_DERIVATION_CONFIG");

        // Deployer must be the registry admin to call setVerifier during deployment.
        require(vm.addr(deployerKey) == admin, "deployer must match MOLECULE_DID_REGISTRY_ADMIN");

        vm.startBroadcast(deployerKey);
        MoleculeOclDidRegistry implementation = new MoleculeOclDidRegistry();
        bytes memory initData = abi.encodeCall(MoleculeOclDidRegistry.initialize, (admin, relayer));
        ERC1967Proxy proxy = new ERC1967Proxy(address(implementation), initData);
        OdfCoAttestVerifier verifier = new OdfCoAttestVerifier(kamuAttester, moleculeAttester, verifierAdmin);

        MoleculeOclDidRegistry registry = MoleculeOclDidRegistry(address(proxy));
        registry.setDerivationConfig(derivationConfig);
        registry.setVerifier(DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT, IDidVerifier(address(verifier)));
        registry.setVerifier(DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM, IDidVerifier(address(verifier)));
        vm.stopBroadcast();

        console2.log("MoleculeOclDidRegistry implementation:", address(implementation));
        console2.log("MoleculeOclDidRegistry proxy:", address(proxy));
        console2.log("OdfCoAttestVerifier:", address(verifier));
        console2.log("Registry admin:", admin);
        console2.log("Registry relayer:", relayer);
        console2.log("Verifier admin:", verifierAdmin);
        console2.log("Kamu attester:", kamuAttester);
        console2.log("Molecule attester:", moleculeAttester);
        console2.log("Derivation config:", derivationConfig);
    }
}
