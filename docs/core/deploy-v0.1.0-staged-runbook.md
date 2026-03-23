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

## Required accounts (EOAs / multisigs)

Every address below is configured in `deployments.toml` under `[<chain>.address]`. The **Controller** column indicates which organisation must hold the private key.

### Deployer EOA (not in `deployments.toml`)

| Role | Controller | Purpose |
|------|-----------|---------|
| **Deployer** | Molecule | Signs and pays gas for all deployment transactions. Loaded from `TESTNET_PRIVATE_KEY` (testnet) or `MAINNET_PRIVATE_KEY` (production). Retains **no on-chain privilege** after deployment completes — it is purely a gas-paying broadcaster. |

The deployer EOA is not persisted in `deployments.toml` because it has no post-deployment role — it is an environment-variable-only concern. However, the deployer address **does affect CREATE2 addresses** if the script uses deployer-dependent salts, so the same deployer key should be used across all target chains for a given deployment campaign.

### External protocol singletons

| Key in `deployments.toml` | Controller | Contract | Purpose |
|---------------------------|-----------|----------|---------|
| `entry_point` | External (immutable) | ERC-4337 EntryPoint v0.7 | Canonical singleton for UserOperation validation and execution. Must already exist on target chain. |
| `erc6551_registry` | External (immutable) | ERC-6551 Registry | Canonical singleton for token-bound account creation via CREATE2. Must already exist on target chain. |

These are not controlled by Molecule or Kamu. They are protocol-level infrastructure that must be present before deployment.

### Molecule-controlled — ongoing operational roles

These accounts retain active privileges after deployment and are used during normal system operation.

| Key in `deployments.toml` | Contract | Role granted | Ongoing responsibilities | Determinism-critical? |
|---------------------------|----------|-------------|--------------------------|----------------------|
| `beacon_owner` | `OnChainLabBeacon` | Owner (Ownable) | Controls `upgradeTo()` — a single call upgrades the implementation for **every** account. High-privilege, production should be a multisig with timelock. | Yes |
| `molecule_registry_attestor` | `OnChainLabFactory` | Immutable constructor param | Trusted ERC-7484 attestor address passed to every created account. Gates all module installations system-wide. | Yes |
| `lab_nft_admin` | `LabNFT` | DEFAULT_ADMIN + UPGRADER | Sets base URI, withdraws funds, authorises UUPS proxy upgrades. Also calls `setDerivationConfig()` once during wiring. | Yes |
| `molecule_ocl_did_registry_admin` | `MoleculeOclDidRegistry` | DEFAULT_ADMIN + UPGRADER | Pause/unpause registry, register/rotate verifiers, rotate relayer, authorise UUPS proxy upgrades, set derivation config. | Yes |
| `molecule_ocl_did_registry_relayer` | `MoleculeOclDidRegistry` | RELAYER_ROLE | Submits `linkDid` and `linkDidBatch` transactions. Hot operational key — should be rotatable without redeployment (via admin's `setRelayer()`). | Yes |
| `odf_co_attest_verifier_admin` | `OdfCoAttestVerifier` | DEFAULT_ADMIN | Rotates `kamuAttester` and `moleculeAttester` addresses. | Yes |
| `odf_molecule_attester` | `OdfCoAttestVerifier` | State variable (not a role) | Signs EIP-712 `CoAttestationBinding` for DID verification. **Must be a different address from `odf_kamu_attester`.** | Yes |

### Molecule-controlled — ephemeral deployment-only roles

These accounts are only needed during deployment wiring. After their one-time `setX()` call succeeds, they retain no further privilege.

| Key in `deployments.toml` | Contract | One-time action | Determinism-critical? |
|---------------------------|----------|----------------|----------------------|
| `factory_configurator` | `OnChainLabFactory` | Calls `setDerivationConfig()` once. Immutable constructor param — cannot be changed. | Yes |
| `derivation_config_owner` | `OclDerivationConfig` | Calls `setFactory()` once. Ownable — ownership could be transferred but the function is set-once guarded. | Yes |

In production, these can be a short-lived hot wallet or even the deployer EOA itself, since they need no ongoing access.

### Kamu-controlled

| Key in `deployments.toml` | Contract | Role | Ongoing responsibilities | Determinism-critical? |
|---------------------------|----------|------|--------------------------|----------------------|
| `odf_kamu_attester` | `OdfCoAttestVerifier` | State variable (not a role) | Signs raw ECDSA attestations over `proofHash` for DID verification. **Must be a different address from `odf_molecule_attester`.** Rotatable by `odf_co_attest_verifier_admin`. | Yes |

### Determinism-critical note

All addresses marked **Determinism-critical: Yes** are baked into CREATE2 initcode or constructor arguments. Changing any of these values between chains will produce different deployed contract addresses, breaking cross-chain address determinism.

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

**External singletons:**
- `entry_point`
- `erc6551_registry`

**Molecule-controlled (ongoing):**
- `beacon_owner`
- `molecule_registry_attestor`
- `lab_nft_admin`
- `molecule_ocl_did_registry_admin`
- `molecule_ocl_did_registry_relayer`
- `odf_co_attest_verifier_admin`
- `odf_molecule_attester`

**Molecule-controlled (ephemeral):**
- `factory_configurator`
- `derivation_config_owner`

**Kamu-controlled:**
- `odf_kamu_attester`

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

| Variable | Purpose |
|----------|---------|
| `SEPOLIA_RPC` (or target chain RPC) | RPC endpoint for the target chain |
| `TESTNET_PRIVATE_KEY` | Default deployer/signer key. Used for gas payment and as fallback for all role-specific keys if they are not set. The derived address retains **no on-chain privilege** after deployment. |

### Optional role-specific keys (broadcast mode only)

If omitted, each stage falls back to `TESTNET_PRIVATE_KEY`. In production with role separation, set these to the private key of the respective role holder.

| Variable | Role in `deployments.toml` | Controller | Used by stage |
|----------|---------------------------|-----------|---------------|
| `DERIVATION_CONFIG_OWNER_PRIVATE_KEY` | `derivation_config_owner` | Molecule (ephemeral) | `wire_derivation_config` |
| `LAB_NFT_ADMIN_PRIVATE_KEY` | `lab_nft_admin` | Molecule | `wire_lab_nft` |
| `FACTORY_CONFIGURATOR_PRIVATE_KEY` | `factory_configurator` | Molecule (ephemeral) | `wire_factory` |
| `DID_REGISTRY_ADMIN_PRIVATE_KEY` | `molecule_ocl_did_registry_admin` | Molecule | `wire_did_registry` |

The script validates that each key's derived address matches the corresponding address in `deployments.toml`. A mismatch produces a `Signer mismatch for role: ...` error.

## Recommended workflows

## A) Dry-run deployment only (no writes)

```bash
DEPLOY_STAGE=deploy EXECUTION_MODE=broadcast forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy --rpc-url $SEPOLIA_RPC
```

## B) Full single-signer deployment (all roles same signer)

All role addresses in `deployments.toml` point to the same EOA, and `TESTNET_PRIVATE_KEY` holds that key.

```bash
DEPLOY_STAGE=all EXECUTION_MODE=broadcast forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy --rpc-url $SEPOLIA_RPC --broadcast --verify --etherscan-api-key $ETHERSCAN_API_KEY
```

## C) Staged multi-signer broadcast flow

Each wiring stage is executed by the signer that holds the corresponding role.

### 1) Deploy contracts only (deployer EOA)

```bash
DEPLOY_STAGE=deploy EXECUTION_MODE=broadcast forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy --rpc-url $SEPOLIA_RPC --broadcast --verify --etherscan-api-key $ETHERSCAN_API_KEY
```

### 2) Wire derivation config (derivation_config_owner signer)

```bash
DEPLOY_STAGE=wire_derivation_config EXECUTION_MODE=broadcast DERIVATION_CONFIG_OWNER_PRIVATE_KEY=0x... forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy --rpc-url $SEPOLIA_RPC --broadcast
```

### 3) Wire LabNFT (lab_nft_admin signer)

```bash
DEPLOY_STAGE=wire_lab_nft EXECUTION_MODE=broadcast LAB_NFT_ADMIN_PRIVATE_KEY=0x... forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy --rpc-url $SEPOLIA_RPC --broadcast
```

### 4) Wire factory (factory_configurator signer)

```bash
DEPLOY_STAGE=wire_factory EXECUTION_MODE=broadcast FACTORY_CONFIGURATOR_PRIVATE_KEY=0x... forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy --rpc-url $SEPOLIA_RPC --broadcast
```

### 5) Wire DID registry verifiers (molecule_ocl_did_registry_admin signer)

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

1. Confirm all accounts are available and keys are accessible to the correct controller (Molecule or Kamu).
2. Confirm determinism-critical config values are correct and pinned cross-chain.
3. Run pre-deploy alignment checks (steps 1-6 above).
4. Run deploy stage once.
5. Run each required wiring stage with the correct signer (or via multisig calldata).
6. Re-run `DEPLOY_STAGE=all` to confirm idempotent no-op behavior.
7. Archive `deployments/out/deployments.generated.json` and timestamped output.
