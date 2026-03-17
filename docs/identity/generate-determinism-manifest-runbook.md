# Determinism Manifest Generation Runbook

This runbook explains how to use:

- `script/GenerateDeterminismManifest.s.sol`

to generate and maintain the deterministic deployment manifest:

- `deployments/determinism-manifest.json`

## Why this runbook exists

`GenerateDeterminismManifest.s.sol` is part of the deterministic deployment guardrail system.  
It computes pinned addresses and bytecode metadata that operators and reviewers rely on to detect determinism drift.

Because the script has important assumptions (for example, hardcoded compiler/optimizer metadata), these must be explicit and reviewed when tooling/config changes.

## What the script does

The script:

1. Reads `Create2DeployLib.DeployParams` from `deployments.toml` (`.sepolia.address.*` keys).
2. Computes predicted addresses for all 9 CREATE2-deployed artifacts:
   - `erc7484_registry`
   - `root_validator`
   - `lab_nft_impl`
   - `lab_nft_proxy`
   - `factory`
   - `ocl_derivation_config`
   - `did_registry_impl`
   - `did_registry_proxy`
   - `odf_verifier`
3. Computes factory-internal nonce-derived addresses:
   - `implementation` (nonce 1)
   - `beacon` (nonce 2)
   - `router` (nonce 3)
4. Emits:
   - creation code hashes
   - salt values
   - predicted addresses
   - factory internal predicted addresses
   - deploy params used for reproducibility
5. Writes output to:
   - `deployments/out/determinism-manifest.generated.json`

## Important assumptions and nuances

### 1) Deploy params source is fixed to `.sepolia.address`

The script currently reads:

- `.sepolia.address.erc6551_registry`
- `.sepolia.address.entry_point`
- etc.

This means manifest generation is tied to that section unless the script is changed.

### 2) Compiler/optimizer metadata is hardcoded

The manifest fields:

- `compiler = "solc-0.8.33"`
- `optimizer.enabled = true`
- `optimizer.runs = 200`
- `optimizer.via_ir = true`

are currently hardcoded in the script. They are expected to match `foundry.toml`.

If `foundry.toml` is changed (compiler/optimizer/via_ir), update this script and regenerate the manifest in the same change.

### 3) No RPC required

The script is deterministic and file-driven. It does not require fork or chain RPC access.

### 4) `generated_at` is timestamp-based

`generated_at` is written from `block.timestamp` during script execution.  
If your review process wants stable diffs, either ignore this field in CI diff checks or accept timestamp-only churn as expected.

## Prerequisites

- Project compiles:
  - `forge build`
- `deployments.toml` has all required `.sepolia.address.*` keys populated.
- You understand whether `deployments.toml` values are intended to be globally pinned for your target release.

## Generation workflow

### 1) Generate fresh manifest output

```bash
forge script script/GenerateDeterminismManifest.s.sol:GenerateManifest
```

### 2) Compare with checked-in golden file

```bash
diff deployments/determinism-manifest.json deployments/out/determinism-manifest.generated.json
```

### 3) If diff is expected, update golden manifest

```bash
cp deployments/out/determinism-manifest.generated.json deployments/determinism-manifest.json
```

### 4) Re-run determinism guard tests

```bash
forge test --match-contract CrossChainDeterminismGuardTest -vv
forge test --match-contract CrossChainDeterminismTest -vv
```

## When to regenerate the manifest

Regenerate whenever any of the following changes:

- CREATE2 salt constants in `Create2DeployLib`
- any contract bytecode for deterministic artifacts
- constructor argument schema or encoding in deployment/precompute paths
- deploy params in `deployments.toml` used as pinned values
- compiler/optimizer/via_ir configuration

## Review checklist (PR-ready)

1. `deployments/out/determinism-manifest.generated.json` was regenerated.
2. `deployments/determinism-manifest.json` matches generated output.
3. `script/GenerateDeterminismManifest.s.sol` metadata still matches `foundry.toml`.
4. `CrossChainDeterminismGuardTest` and `CrossChainDeterminismTest` pass.
5. Any intentional determinism-impacting change is documented in PR notes.

