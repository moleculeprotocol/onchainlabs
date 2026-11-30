// SPDX-License-Identifier: MIT
/*
End-to-end smoke test for a deployed OCL stack.

For the user identified by MINT_USER_PRIVATE_KEY this script:
  1. Predicts the next tokenId, the bound ERC-6551 account address, and the oclId.
  2. Mints a LabNFT via the factory (which atomically creates and initializes
     the bound account).
  3. Asserts every onchain invariant we can read back: predicted == actual,
     NFT ownership, account code, account-level getters (owner/signer/oclId/
     token/rootValidator), and consistency between LabNFT and Factory views.

Reverts on the first failed assertion, so a clean run = full stack is wired.

  forge script script/Lab/MintAndCreateAccount_v0.0.1.s.sol:MintAndCreateAccount \
    --rpc-url $BASE_SEPOLIA_RPC \
    --broadcast \
    -vvvv

Required env:
  - MINT_USER_PRIVATE_KEY  (must hold mint fee + gas on the target chain)

Inputs are read from ./deployments/out/deployments.generated.json, which is
written by DeployOnChainLab_v0.1.0.s.sol on every successful deploy — so the
script automatically targets whatever chain was deployed to last.
*/

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Script, console2} from "forge-std-1.12.0/src/Script.sol";
import {stdJson} from "forge-std-1.12.0/src/StdJson.sol";

import {OnChainLabFactory} from "src/factory/OnChainLabFactory.sol";
import {OnChainLab} from "src/OnChainLab.sol";
import {LabNFT} from "src/NFT/LabNFT.sol";
import {ValidationId} from "src/types/Types.sol";

contract MintAndCreateAccount is Script {
    using stdJson for string;

    function run() public {
        // =====================================================================
        // LOAD DEPLOYMENT
        // =====================================================================
        string memory json = vm.readFile("./deployments/out/deployments.generated.json");
        address factoryAddr = json.readAddress(".factory");
        address labNftAddr = json.readAddress(".lab_nft_proxy");

        require(factoryAddr != address(0), "Factory address missing");
        require(labNftAddr != address(0), "LabNFT address missing");
        require(factoryAddr.code.length > 0, "Factory not deployed");
        require(labNftAddr.code.length > 0, "LabNFT not deployed");

        OnChainLabFactory factory = OnChainLabFactory(factoryAddr);
        LabNFT labNft = LabNFT(labNftAddr);

        uint256 userKey = vm.envUint("MINT_USER_PRIVATE_KEY");
        address user = vm.addr(userKey);

        // =====================================================================
        // PRE-MINT PREDICTIONS
        // =====================================================================
        uint256 mintFee = labNft.mintFeeWei();
        uint256 predictedTokenId = labNft.nextTokenId();
        address predictedAccount = factory.accountOfToken(predictedTokenId);
        bytes32 predictedOclId = factory.oclIdOfToken(predictedTokenId);
        // Accounts are bound to the canonical chain id (not block.chainid) so that
        // ERC-6551 addresses are identical on every chain. token() returns this value.
        (,,, uint256 canonicalChainId) = factory.getDerivationConfigDetails();

        console2.log("=== PRE-MINT ===");
        console2.log("Live chain id:      ", block.chainid);
        console2.log("Canonical chain id: ", canonicalChainId);
        console2.log("User:               ", user);
        console2.log("User balance (wei): ", user.balance);
        console2.log("Factory:            ", factoryAddr);
        console2.log("LabNFT:             ", labNftAddr);
        console2.log("Mint fee (wei):     ", mintFee);
        console2.log("Predicted tokenId:  ", predictedTokenId);
        console2.log("Predicted account:  ", predictedAccount);
        console2.log("Predicted oclId:");
        console2.logBytes32(predictedOclId);

        // =====================================================================
        // MINT + CREATE ACCOUNT
        // =====================================================================
        vm.startBroadcast(userKey);
        (address account, uint256 tokenId) = factory.mintAndCreateAccount{value: mintFee}(user);
        vm.stopBroadcast();

        console2.log("");
        console2.log("=== MINTED ===");
        console2.log("tokenId:            ", tokenId);
        console2.log("account:            ", account);

        // =====================================================================
        // VERIFY
        // =====================================================================
        // 1) Returned values match deterministic predictions.
        require(tokenId == predictedTokenId, "tokenId != predicted");
        require(account == predictedAccount, "account != predicted");

        // 2) NFT ownership and LabNFT-side getters.
        require(labNft.ownerOf(tokenId) == user, "LabNFT.ownerOf(tokenId) != user");
        require(labNft.accountOf(tokenId) == account, "LabNFT.accountOf(tokenId) mismatch");
        require(labNft.oclIdOf(tokenId) == predictedOclId, "LabNFT.oclIdOf(tokenId) mismatch");

        // 3) Account proxy was actually deployed.
        require(account.code.length > 0, "Account proxy has no code");

        // 4) Account-level getters (proxy → router → beacon → impl chain works).
        OnChainLab acct = OnChainLab(payable(account));
        require(acct.owner() == user, "account.owner() != user");
        require(acct.signer() == user, "account.signer() != user");
        require(acct.oclId() == predictedOclId, "account.oclId() != predicted");

        (uint256 boundChainId, address boundNft, uint256 boundTokenId) = acct.token();
        require(boundChainId == canonicalChainId, "account.token() chainId != canonical");
        require(boundNft == labNftAddr, "account.token() nft mismatch");
        require(boundTokenId == tokenId, "account.token() tokenId mismatch");

        // 5) Root validator installed during account initialization.
        ValidationId vid = acct.rootValidator();
        require(ValidationId.unwrap(vid) != bytes21(0), "account rootValidator not installed");

        console2.log("");
        console2.log("=== VERIFICATION ===");
        console2.log("[OK] tokenId == predicted");
        console2.log("[OK] account == predicted");
        console2.log("[OK] LabNFT.ownerOf(tokenId) == user");
        console2.log("[OK] LabNFT.accountOf(tokenId) == account");
        console2.log("[OK] LabNFT.oclIdOf(tokenId) == predicted oclId");
        console2.log("[OK] account proxy has bytecode");
        console2.log("[OK] account.owner() == user");
        console2.log("[OK] account.signer() == user");
        console2.log("[OK] account.oclId() == predicted oclId");
        console2.log("[OK] account.token() == (canonicalChainId, labNft, tokenId)");
        console2.log("[OK] account.rootValidator() installed");
        console2.log("");
        console2.log("Smoke test PASSED. Stack is live.");
    }
}
