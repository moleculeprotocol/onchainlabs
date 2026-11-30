// SPDX-License-Identifier: MIT
// NOTE: Deploys the two OnChainLabs governance multisigs (G1 "Upgrade Authority", G2 "Ops Admin") as
// Gnosis Safe v1.4.1 proxies via the canonical SafeProxyFactory, at an IDENTICAL address on every EVM
// chain. The address is a pure function of (factory, SafeL2 singleton, proxy creation code,
// keccak256(initializer), saltNonce) — none chain-dependent — so re-running this script with the SAME
// safe-multisig-owners.toml [safe] owners reproduces the same address on Base, Ethereum, and any future
// chain.
//
// Owners live in safe-multisig-owners.toml (NOT deployments.toml): they must be a single, chain-
// independent source of truth, and a non-chain top-level table in deployments.toml would break
// forge-std StdConfig (it treats every top-level table as a chain alias). This file is read via raw
// stdToml only.
//
// Predict (no broadcast) — run on each chain and confirm the printed addresses are identical:
//   forge script script/Lab/DeployParitySafes_v0.1.0.s.sol:DeployParitySafes --sig "predict()" --rpc-url $BASE_RPC
//   forge script script/Lab/DeployParitySafes_v0.1.0.s.sol:DeployParitySafes --sig "predict()" --rpc-url $MAINNET_RPC
//
// Deploy (Base first), once deployments.toml [safe] owners are filled in:
//   forge script script/Lab/DeployParitySafes_v0.1.0.s.sol:DeployParitySafes --rpc-url $BASE_RPC --broadcast
//
// Idempotent: if the Safe already exists at the predicted address, the script verifies its owners
// (in order) and threshold and no-ops (the factory itself REVERTS on a redeploy collision).
//
// Required env (deployer key — pays gas only; it is NOT a Safe owner and holds no privilege):
// - MAINNET_PRIVATE_KEY  (production chains, e.g. Base mainnet 8453, Ethereum 1)
// - TESTNET_PRIVATE_KEY  (Sepolia 11155111, Base Sepolia 84532)

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Script, console2} from "forge-std-1.12.0/src/Script.sol";
import {stdToml} from "forge-std-1.12.0/src/StdToml.sol";

import {SafeParityLib, ISafe, ISafeProxyFactory} from "script/lib/SafeParityLib.sol";

contract DeployParitySafes is Script {
    using stdToml for string;

    // -- G1 "Upgrade Authority" — beacon owner + UUPS upgrader (highest privilege) --
    uint256 internal constant G1_OWNER_COUNT = 5;
    uint256 internal constant G1_THRESHOLD = 3;
    uint256 internal constant G1_SALT_NONCE = 1;

    // -- G2 "Ops Admin" — rotates attesters, sends infrequent attestation txs --
    uint256 internal constant G2_OWNER_COUNT = 3;
    uint256 internal constant G2_THRESHOLD = 2;
    uint256 internal constant G2_SALT_NONCE = 2;

    string internal constant CONFIG_PATH = "./safe-multisig-owners.toml";
    string internal constant OUT_PATH = "./deployments/out/safe-parity.generated.json";

    /// @notice Validates and prints the predicted G1/G2 addresses for the current chain WITHOUT
    ///         broadcasting. Run on every target chain and confirm the addresses are identical.
    function predict() public {
        SafeParityLib.SafeConfig memory g1 = _g1Config();
        SafeParityLib.SafeConfig memory g2 = _g2Config();
        SafeParityLib.validate(g1, G1_OWNER_COUNT, G1_THRESHOLD);
        SafeParityLib.validate(g2, G2_OWNER_COUNT, G2_THRESHOLD);

        _logInputs("G1 (Upgrade Authority)", g1, SafeParityLib.predict(g1));
        _logInputs("G2 (Ops Admin)", g2, SafeParityLib.predict(g2));
    }

    /// @notice Validates, deploys (or verifies-existing), and records both Safes.
    function run() public {
        SafeParityLib.SafeConfig memory g1 = _g1Config();
        SafeParityLib.SafeConfig memory g2 = _g2Config();

        SafeParityLib.validate(g1, G1_OWNER_COUNT, G1_THRESHOLD);
        SafeParityLib.validate(g2, G2_OWNER_COUNT, G2_THRESHOLD);

        address g1Predicted = SafeParityLib.predict(g1);
        address g2Predicted = SafeParityLib.predict(g2);

        _logInputs("G1 (Upgrade Authority)", g1, g1Predicted);
        _logInputs("G2 (Ops Admin)", g2, g2Predicted);

        // Deployer pays gas only; it is not an owner and msg.sender is not part of the CREATE2 salt.
        uint256 deployerKey = (block.chainid == 11155111 || block.chainid == 84532)
            ? vm.envUint("TESTNET_PRIVATE_KEY")
            : vm.envUint("MAINNET_PRIVATE_KEY");
        address deployer = vm.addr(deployerKey);

        vm.startBroadcast(deployerKey);
        address g1Addr = _deploySafe(g1, g1Predicted, G1_THRESHOLD);
        address g2Addr = _deploySafe(g2, g2Predicted, G2_THRESHOLD);
        vm.stopBroadcast();

        _writeJson(OUT_PATH, deployer, g1, g1Addr, g2, g2Addr);
        string memory tsPath =
            string(abi.encodePacked("./deployments/out/safe-parity.generated.", vm.toString(block.timestamp), ".json"));
        _writeJson(tsPath, deployer, g1, g1Addr, g2, g2Addr);

        console2.log("");
        console2.log("=== SAFE PARITY DEPLOYMENT COMPLETE ===");
        console2.log("G1 (Upgrade Authority): ", g1Addr);
        console2.log("G2 (Ops Admin):         ", g2Addr);
        console2.log("Record written to:      ", OUT_PATH);
        console2.log("");
    }

    // =====================================================================
    // CONFIG LOADING
    // =====================================================================

    /// @dev Owners are read from a SINGLE, chain-independent `[safe]` table in safe-multisig-owners.toml
    ///      via raw stdToml — NOT the per-chain Config abstraction — so the determinism-critical owner
    ///      set cannot diverge between chains. Threshold and saltNonce are pinned constants for the same
    ///      reason.
    function _g1Config() internal view returns (SafeParityLib.SafeConfig memory) {
        string memory toml = vm.readFile(CONFIG_PATH);
        return SafeParityLib.SafeConfig({
            owners: toml.readAddressArray(".safe.g1_owners"), threshold: G1_THRESHOLD, saltNonce: G1_SALT_NONCE
        });
    }

    function _g2Config() internal view returns (SafeParityLib.SafeConfig memory) {
        string memory toml = vm.readFile(CONFIG_PATH);
        return SafeParityLib.SafeConfig({
            owners: toml.readAddressArray(".safe.g2_owners"), threshold: G2_THRESHOLD, saltNonce: G2_SALT_NONCE
        });
    }

    // =====================================================================
    // DEPLOY / VERIFY
    // =====================================================================

    function _deploySafe(SafeParityLib.SafeConfig memory cfg, address predicted, uint256 expectedThreshold)
        internal
        returns (address)
    {
        // Idempotency + collision/front-run safety: if a Safe already exists at the predicted address,
        // verify it is OURS (matching owners in order + threshold) and skip. The factory reverts on a
        // genuine redeploy, so this guard is required, not just an optimization.
        if (predicted.code.length > 0) {
            _assertSafeMatches(predicted, cfg, expectedThreshold);
            console2.log("  already deployed (verified):", predicted);
            return predicted;
        }

        address deployed = ISafeProxyFactory(SafeParityLib.FACTORY)
            .createProxyWithNonce(SafeParityLib.SINGLETON_L2, SafeParityLib.buildInitializer(cfg), cfg.saltNonce);

        require(deployed == predicted, "SafeParity: deployed != predicted");
        require(deployed.code.length > 0, "SafeParity: no code at deployed Safe");
        _assertSafeMatches(deployed, cfg, expectedThreshold);
        return deployed;
    }

    /// @dev Asserts the on-chain Safe has exactly the expected owners (in order) and threshold.
    function _assertSafeMatches(address safe, SafeParityLib.SafeConfig memory cfg, uint256 expectedThreshold)
        internal
        view
    {
        address[] memory owners = ISafe(safe).getOwners();
        require(owners.length == cfg.owners.length, "SafeParity: owner count mismatch at Safe");
        for (uint256 i = 0; i < owners.length; i++) {
            require(owners[i] == cfg.owners[i], "SafeParity: owner order mismatch at Safe");
        }
        require(ISafe(safe).getThreshold() == expectedThreshold, "SafeParity: threshold mismatch at Safe");
    }

    // =====================================================================
    // LOGGING / JSON OUTPUT
    // =====================================================================

    function _logInputs(string memory label, SafeParityLib.SafeConfig memory cfg, address predicted) internal pure {
        console2.log("");
        console2.log("=== DETERMINISM-CRITICAL INPUTS:", label, "===");
        console2.log("Predicted address: ", predicted);
        console2.log("Threshold:         ", cfg.threshold);
        console2.log("Owner count:       ", cfg.owners.length);
        console2.log("SaltNonce:         ", cfg.saltNonce);
        console2.log("Singleton (L2):    ", SafeParityLib.SINGLETON_L2);
        console2.log("Factory:           ", SafeParityLib.FACTORY);
        console2.log("FallbackHandler:   ", SafeParityLib.FALLBACK_HANDLER);
        for (uint256 i = 0; i < cfg.owners.length; i++) {
            console2.log("  owner", i, ":", cfg.owners[i]);
        }
    }

    function _writeJson(
        string memory path,
        address deployer,
        SafeParityLib.SafeConfig memory g1,
        address g1Addr,
        SafeParityLib.SafeConfig memory g2,
        address g2Addr
    ) internal {
        string memory obj = "safe-parity";
        string memory json = vm.serializeUint(obj, "chain_id", block.chainid);
        json = vm.serializeAddress(obj, "deployer", deployer);

        // Determinism-critical, chain-independent inputs.
        json = vm.serializeAddress(obj, "factory", SafeParityLib.FACTORY);
        json = vm.serializeAddress(obj, "singleton", SafeParityLib.SINGLETON_L2);
        json = vm.serializeAddress(obj, "fallback_handler", SafeParityLib.FALLBACK_HANDLER);

        // G1
        json = vm.serializeAddress(obj, "g1_address", g1Addr);
        json = vm.serializeAddress(obj, "g1_owners", g1.owners);
        json = vm.serializeUint(obj, "g1_threshold", g1.threshold);
        json = vm.serializeUint(obj, "g1_salt_nonce", g1.saltNonce);
        json = vm.serializeBytes32(obj, "g1_initializer_hash", keccak256(SafeParityLib.buildInitializer(g1)));

        // G2
        json = vm.serializeAddress(obj, "g2_address", g2Addr);
        json = vm.serializeAddress(obj, "g2_owners", g2.owners);
        json = vm.serializeUint(obj, "g2_threshold", g2.threshold);
        json = vm.serializeUint(obj, "g2_salt_nonce", g2.saltNonce);
        json = vm.serializeBytes32(obj, "g2_initializer_hash", keccak256(SafeParityLib.buildInitializer(g2)));

        json = vm.serializeUint(obj, "deployed_at", block.timestamp);
        vm.writeJson(json, path);
    }
}
