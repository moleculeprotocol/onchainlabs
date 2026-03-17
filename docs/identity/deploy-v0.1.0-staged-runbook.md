# Deploy v0.1.0 Staged Runbook

This runbook explains how to use:

- `script/Lab/DeployOnChainLab_v0.1.0.s.sol`

for deterministic CREATE2 deployment with either:

- single-signer broadcast flow, or
- staged multi-signer / multisig flow.

## Why staged deployment exists

The v0.1.0 script supports role-separated wiring after deployment:

- `derivation_config_owner` wires `OclDerivationConfig.setFactory(...)`
- `lab_nft_admin` wires `LabNFT.setDerivationConfig(...)`
- `factory_configurator` wires `OnChainLabFactory.setDerivationConfig(...)`
- `molecule_ocl_did_registry_admin` wires DID verifiers

This enables production-safe separation of duties while preserving deterministic addresses.

## Prerequisites

- Foundry installed and project builds:
  - `forge build`
- `deployments.toml` populated (especially all determinism-critical fields).
- RPC and key env vars loaded (`.env` or shell).

## Pre-deploy alignment checks (required before any broadcast)

Run these checks first, especially when deployments are separated by weeks/months.
The goal is to prove that code, salts, config, and tooling are still aligned so CREATE2
addresses stay identical across EVM chains.

### 1) Confirm toolchain + compiler settings are unchanged

- Open `foundry.toml` and verify:
  - `solc_version = "0.8.33"`
  - `optimizer = true`
  - `optimizer_runs = 200`
  - `via_ir = true`
- Confirm these still match assumptions used in deterministic guardrails and manifest generation.

### 2) Regenerate and diff determinism manifest

```bash
forge script script/GenerateDeterminismManifest.s.sol:GenerateManifest
diff deployments/determinism-manifest.json deployments/out/determinism-manifest.generated.json
```

- `diff` must be empty before production broadcast.
- If there is a diff, stop and investigate before deploying.
- If changes are intentional, update manifest + documentation in the same reviewed change.

### 3) Verify determinism guard tests are green

```bash
forge test --match-contract CrossChainDeterminismGuardTest -vv
forge test --match-contract CrossChainDeterminismTest -vv
```

- These tests guard bytecode hash pinning, nonce order assumptions, and cross-chain determinism invariants.
- Do not proceed to broadcast while any determinism guard test is failing.

### 4) Re-validate globally pinned deploy params across target chains

In `deployments.toml`, confirm all determinism-critical values are intentionally pinned and current:

- `erc6551_registry`
- `entry_point`
- `lab_nft_admin`
- `factory_configurator`
- `molecule_registry_attestor`
- `beacon_owner`
- `derivation_config_owner`
- `molecule_ocl_did_registry_admin`
- `molecule_ocl_did_registry_relayer`
- `odf_co_attest_verifier_admin`
- `odf_kamu_attester`
- `odf_molecule_attester`

Any unintended change to these values will change CREATE2 initcode inputs and can produce different addresses.

### 5) Run a no-broadcast script simulation and compare expected addresses

```bash
DEPLOY_STAGE=deploy EXECUTION_MODE=broadcast forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy --rpc-url $SEPOLIA_RPC
```

- This prints determinism-critical inputs and precomputed expected addresses.
- Ensure output matches your approved manifest / deployment expectations before using `--broadcast`.

### 6) Multi-chain timing safety (when deployments are not same-day)

Before deploying to the next chain, re-run steps 1-5 again (do not assume prior results still hold).
This catches:

- accidental config drift,
- dependency/bytecode drift,
- toolchain drift,
- stale operator assumptions.

## Script modes

The script supports two runtime dimensions:

### 1) Stage selector (`DEPLOY_STAGE`)

Valid values:

- `all` (default)
- `deploy`
- `wire_derivation_config`
- `wire_lab_nft`
- `wire_factory`
- `wire_did_registry`

### 2) Execution mode (`EXECUTION_MODE`)

Valid values:

- `broadcast` (default): sends transactions
- `calldata`: prints required tx payloads, does not broadcast

## Environment variables

### Required

- `SEPOLIA_RPC` (or target chain RPC passed in CLI)
- `TESTNET_PRIVATE_KEY`

### Optional role-specific keys (broadcast mode only)

If omitted, each stage falls back to `TESTNET_PRIVATE_KEY`.

- `DERIVATION_CONFIG_OWNER_PRIVATE_KEY`
- `LAB_NFT_ADMIN_PRIVATE_KEY`
- `FACTORY_CONFIGURATOR_PRIVATE_KEY`
- `DID_REGISTRY_ADMIN_PRIVATE_KEY`

## Recommended workflows

## A) Dry-run deployment only (no writes)

```bash
DEPLOY_STAGE=deploy EXECUTION_MODE=broadcast forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy --rpc-url $SEPOLIA_RPC
```

## B) Full single-signer deployment (all roles same signer)

```bash
DEPLOY_STAGE=all EXECUTION_MODE=broadcast forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy --rpc-url $SEPOLIA_RPC --broadcast --verify --etherscan-api-key $ETHERSCAN_API_KEY
```

## C) Staged multi-signer broadcast flow

### 1) Deploy contracts only

```bash
DEPLOY_STAGE=deploy EXECUTION_MODE=broadcast forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy --rpc-url $SEPOLIA_RPC --broadcast --verify --etherscan-api-key $ETHERSCAN_API_KEY
```

### 2) Wire derivation config (owner signer)

```bash
DEPLOY_STAGE=wire_derivation_config EXECUTION_MODE=broadcast DERIVATION_CONFIG_OWNER_PRIVATE_KEY=0x... forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy --rpc-url $SEPOLIA_RPC --broadcast
```

### 3) Wire LabNFT (admin signer)

```bash
DEPLOY_STAGE=wire_lab_nft EXECUTION_MODE=broadcast LAB_NFT_ADMIN_PRIVATE_KEY=0x... forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy --rpc-url $SEPOLIA_RPC --broadcast
```

### 4) Wire factory (factory configurator signer)

```bash
DEPLOY_STAGE=wire_factory EXECUTION_MODE=broadcast FACTORY_CONFIGURATOR_PRIVATE_KEY=0x... forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy --rpc-url $SEPOLIA_RPC --broadcast
```

### 5) Wire DID registry verifiers (DID admin signer)

```bash
DEPLOY_STAGE=wire_did_registry EXECUTION_MODE=broadcast DID_REGISTRY_ADMIN_PRIVATE_KEY=0x... forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy --rpc-url $SEPOLIA_RPC --broadcast
```

## D) Multisig-friendly calldata flow (no direct broadcast)

Generate all required payloads:

```bash
DEPLOY_STAGE=all EXECUTION_MODE=calldata forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy --rpc-url $SEPOLIA_RPC
```

The script prints, per transaction:

- `required_signer`
- `target`
- `data`

Use these in your multisig tooling (Safe UI or custom proposer).

Notes:

- `deploy` stage cannot be fully executed in `calldata` mode because CREATE2 deployment is onchain action driven by script execution itself.
- Wiring stages are fully compatible with calldata mode.

## Safety checks built into the script

- Validates deterministic deployer exists on target chain.
- Validates canonical singleton addresses for `erc6551_registry` and `entry_point`.
- Precomputes expected deterministic addresses and verifies post-deploy equality.
- Wiring is idempotent: if already correctly wired, stage is a no-op.
- Fails on mismatched existing wiring to prevent silent misconfiguration.

## Common errors and fixes

- `Signer mismatch for role: ...`
  - Your signer key address does not match role address in `deployments.toml`.
  - Fix key or config.

- `... mismatch` during wiring
  - Contract is already wired to a different address.
  - Confirm expected config; if intentional, update config and redeploy strategy.

- `... not deployed`
  - You ran a wiring stage before `deploy`, or wrong network/output context.

- `CREATE2 deployer not found on target chain`
  - Target network does not expose the deterministic deployer at canonical address.

## Minimal operator checklist

1. Confirm determinism-critical config values are correct and pinned cross-chain.
2. Run deploy stage once.
3. Run each required wiring stage with the correct signer (or via multisig calldata).
4. Re-run `DEPLOY_STAGE=all` to confirm idempotent no-op behavior.
5. Archive `deployments/out/deployments.generated.json` and timestamped output.

