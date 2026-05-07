/*
forge script script/Lab/MintAndCreateAccount_v0.0.1.s.sol:MintAndCreateAccount \
  --rpc-url $SEPOLIA_RPC \
  -vvvv
*/

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Script, console2} from "forge-std-1.12.0/src/Script.sol";
import {stdJson} from "forge-std-1.12.0/src/StdJson.sol";

import {OnChainLabFactory} from "src/factory/OnChainLabFactory.sol";
import {ILabNFT} from "src/interfaces/ILabNFT.sol";

contract MintAndCreateAccount is Script {
    using stdJson for string;

    function run() public {
        string memory json = vm.readFile("./deployments/out/deployments.generated.json");
        address factory = json.readAddress(".factory");
        address labNft = json.readAddress(".lab_nft_proxy");

        require(factory != address(0), "Factory address missing");
        require(labNft != address(0), "LabNFT address missing");
        require(factory.code.length > 0, "Factory not deployed");
        require(labNft.code.length > 0, "LabNFT not deployed");

        uint256 userKey = vm.envUint("MINT_USER_PRIVATE_KEY");
        address user = vm.addr(userKey);

        // Read the live mint fee from the LabNFT so the broadcast forwards exactly what
        // `LabNFT.mint` requires today; survives `setMintFee` rotations without script changes.
        uint256 fee = ILabNFT(labNft).mintFeeWei();

        vm.startBroadcast(userKey);
        (address account, uint256 tokenId) = OnChainLabFactory(factory).mintAndCreateAccount{value: fee}(user);
        vm.stopBroadcast();

        console2.log("Mint user:", user);
        console2.log("Mint fee (wei):", fee);
        console2.log("Factory:", factory);
        console2.log("LabNFT:", labNft);
        console2.log("Account:", account);
        console2.log("TokenId:", tokenId);
    }
}
