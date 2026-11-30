# OnChainLab

A modular, NFT-bound smart account system for the [Molecule](https://molecule.xyz) protocol. OnChainLab combines token-bound accounts, account abstraction, and modular execution into a unified identity and account layer designed for cross-chain deterministic deployment.

| Standard | Role |
|----------|------|
| [ERC-6551](https://eips.ethereum.org/EIPS/eip-6551) | Token-bound accounts — account ownership follows NFT ownership |
| [ERC-4337](https://eips.ethereum.org/EIPS/eip-4337) | Account abstraction — EntryPoint-based validation and execution |
| [ERC-7579](https://eips.ethereum.org/EIPS/eip-7579) | Modular account — installable validators, executors, and fallback handlers |
| [ERC-7484](https://eips.ethereum.org/EIPS/eip-7484) | Module registry — attestation-gated module installation |
| [ERC-7739](https://eips.ethereum.org/EIPS/eip-7739) | Nested EIP-712 signatures — cross-chain replay protection |

## Table of Contents

- [Architecture](#architecture)
- [Contracts](#contracts)
- [Key Flows](#key-flows)
- [Project Structure](#project-structure)
- [Getting Started](#getting-started)
- [Testing](#testing)
- [Deployment](#deployment)
- [DID Registry](#did-registry)
- [Security Model](#security-model)
- [Audits](#audits)

## Architecture

### Upgrade Pattern: Beacon-Router-Proxy

All accounts share a single upgradeable implementation via a triple-delegation pattern:

```
Account (EIP-1167 minimal proxy)
  └─ delegatecall ──▶ OnChainLabRouter (immutable)
                        └─ delegatecall ──▶ Beacon.implementation()
                                              └─ delegatecall ──▶ OnChainLab (logic)
```

- **Account** — deterministic ERC-6551 proxy. Holds storage, ETH, and `address(this)` context.
- **Router** — stateless, immutable forwarder. Reads beacon and delegates. No upgrade surface.
- **Beacon** — `UpgradeableBeacon` owned by governance. A single `upgradeTo()` upgrades every account.
- **Implementation** — `OnChainLab` account logic (validation, execution, modules).

### Identity Model

Each account carries a deterministic **OCL ID** — a 32-byte packed identifier derived from `(chainId, nftContract, tokenId)`:

```
┌──────────┬───────────┬───────────┬──────────────────────┐
│ version  │ namespace │ tokenId   │ account address      │
│ (1 byte) │ (1 byte)  │ (10 bytes)│ (20 bytes)           │
└──────────┴───────────┴───────────┴──────────────────────┘
```

Account ownership is dynamic — the signer is always the current NFT owner, resolved on every call.

### System Topology

```
                    ┌─────────────────────┐
                    │   ERC-4337          │
                    │   EntryPoint        │
                    └────────┬────────────┘
                             │ validateUserOp / execute
                             ▼
┌──────────┐    ┌────────────────────────┐    ┌─────────────────┐
│  LabNFT  │───▶│      OnChainLab        │◀───│  RootValidator  │
│ (ERC-721)│    │   (Account Impl)       │    │  (ECDSA signer) │
└──────────┘    └────┬──────────┬────────┘    └─────────────────┘
                     │          │
              ┌──────┘          └──────┐
              ▼                        ▼
   ┌───────────────────┐    ┌──────────────────┐
   │  ExecutorManager   │    │  SelectorManager  │
   │  (module install)  │    │  (fallback route) │
   └───────────────────┘    └──────────────────┘
              │                        │
              ▼                        ▼
   ┌───────────────────┐    ┌──────────────────┐
   │  ERC7484Registry   │    │  ERC7484Registry  │
   │  (attestation gate)│    │  (attestation gate│
   └───────────────────┘    └──────────────────┘
```

## Contracts

### Core

| Contract | Path | Description |
|----------|------|-------------|
| `OnChainLab` | `src/OnChainLab.sol` | Main account — ERC-6551/4337/7579 execution, validation, module management, ERC-1271 signatures |
| `ValidationManager` | `src/core/ValidationManager.sol` | Root validator config, nonce tracking, `validateUserOp` pipeline |
| `ExecutorManager` | `src/core/ExecutorManager.sol` | Executor module installation and install-state tracking |
| `SelectorManager` | `src/core/SelectorManager.sol` | Fallback selector routing with call/delegatecall and caller policy |
| `OnChainLabRouter` | `src/core/OnChainLabRouter.sol` | Stateless delegatecall router — reads beacon, forwards all calls |
| `OnChainLabBeacon` | `src/core/OnChainLabBeacon.sol` | `UpgradeableBeacon` — single upgrade point for all accounts |
| `ERC6551Registry` | `src/core/ERC6551Registry.sol` | Token-bound account creation via CREATE2 |
| `OclDerivationConfig` | `src/core/OclDerivationConfig.sol` | Canonical derivation source for OCL ID resolution |

### Factory

| Contract | Path | Description |
|----------|------|-------------|
| `OnChainLabFactory` | `src/factory/OnChainLabFactory.sol` | Deploys infrastructure (impl, beacon, router), creates and initializes accounts, mint-and-create in one tx |

### Identity

| Contract | Path | Description |
|----------|------|-------------|
| `MoleculeOclDidRegistry` | `src/identity/MoleculeOclDidRegistry.sol` | UUPS-upgradeable DID registry — binds OCL IDs to external DIDs via EIP-712 signed requests |
| `OdfCoAttestVerifier` | `src/identity/OdfCoAttestVerifier.sol` | Asymmetric co-attestation verifier for ODF (Kamu ECDSA + Molecule EIP-712) |

### Modules

| Contract | Path | Description |
|----------|------|-------------|
| `RootValidator` | `src/modules/validator/RootValidator.sol` | Default ECDSA validator — recovers signer, compares against NFT owner |

### NFT

| Contract | Path | Description |
|----------|------|-------------|
| `LabNFT` | `src/NFT/LabNFT.sol` | Solady ERC-721, UUPS upgradeable, sequential minting, identity event emission |

### Registry

| Contract | Path | Description |
|----------|------|-------------|
| `ERC7484Registry` | `src/ERC7484Registry/ERC7484Registry.sol` | Module attestation registry — attester management, threshold checks |
| `ERC7484RegistryAdapter` | `src/ERC7484Registry/ERC7484RegistryAdapter.sol` | Account-side adapter enforcing attestation on module installs |

### Libraries

| Library | Path | Description |
|---------|------|-------------|
| `OclIdLib` | `src/utils/OclIdLib.sol` | OCL ID derivation, encoding, extraction, structural validation |
| `ExecLib` | `src/utils/ExecLib.sol` | Execution encoding/dispatch, ERC-2771 fallback calls, delegatecall |
| `ValidationTypeLib` | `src/utils/ValidationTypeLib.sol` | Validator type/address extraction from `ValidationId` |
| `ModuleLib` | `src/utils/ModuleLib.sol` | Module uninstall helpers |
| `Create2Lib` | `src/utils/Create2Lib.sol` | Deterministic CREATE2 deployment utilities |

### Types

| File | Path | Contents |
|------|------|----------|
| `Types.sol` | `src/types/Types.sol` | `ExecMode`, `CallType`, `ExecType`, `ValidationType`, `ValidationId`, `CallerPolicy` |
| `Constants.sol` | `src/types/Constants.sol` | Call/exec types, module types, ERC-1271 magic values, storage slots, OCL ID constants |
| `Structs.sol` | `src/types/Structs.sol` | `Execution`, `FallbackInstallData`, `SelectorConfig` |

## Key Flows

### Account Creation

```
User ──▶ Factory.mintAndCreateAccount(to)
           │
           ├─ LabNFT.mint(to) → tokenId
           ├─ ERC6551Registry.createAccount(router, salt, chainId, nft, tokenId)
           │    └─ deploys EIP-1167 minimal proxy with token binding in bytecode
           ├─ Account.initialize(registry, attesters, threshold, rootValidator)
           ├─ verify oclId matches expected derivation
           └─ LabNFT.notifyIdentityCreated(tokenId)
                └─ emits OclIdentityCreated(account, oclId, tokenId, salt, chainId)
```

### UserOp Validation (ERC-4337)

```
EntryPoint ──▶ Account.validateUserOp(userOp, userOpHash, missingFunds)
                 └─ RootValidator.validateUserOp(userOp, userOpHash)
                      ├─ ECDSA.recover(userOpHash, signature)
                      ├─ compare recovered signer == LabNFT.ownerOf(tokenId)
                      └─ return SIG_VALIDATION_SUCCESS or SIG_VALIDATION_FAILED
```

### Execution

| Path | Caller | Mode |
|------|--------|------|
| `execute(to, value, data)` | EntryPoint or Owner | ERC-6551 / ERC-4337 single call |
| `execute(mode, calldata)` | EntryPoint only | ERC-7579 encoded (single, batch, try, delegatecall) |
| `executeFromExecutor(mode, calldata)` | Installed executor | ERC-7579 executor-initiated |
| `fallback()` | EntryPoint only | Selector-routed to installed fallback module |

### Module Installation

```
Account (via EntryPoint) ──▶ installModule(type, module, data)
                               ├─ ERC7484Registry.check(module, type)  ◀── attestation gate
                               ├─ if EXECUTOR: register + module.onInstall(data)
                               └─ if FALLBACK: register selector routing + caller policy
```

### Signature Validation (ERC-1271)

```
Verifier ──▶ Account.isValidSignature(hash, signature)
               ├─ try ERC-7739 nested EIP-712 validation
               └─ fallback to raw ECDSA / EIP-191 recovery
                    └─ compare recovered address == current NFT owner
```

## Project Structure

```
src/
├── OnChainLab.sol                 Main account implementation
├── core/                          Account managers, router, beacon, registry
├── factory/                       OnChainLabFactory
├── identity/                      DID registry, co-attestation verifier
├── interfaces/                    All interfaces (I-prefixed)
├── modules/validator/             Validator modules
├── NFT/                           LabNFT (ERC-721)
├── ERC7484Registry/               Module attestation registry + adapter
├── types/                         Types.sol, Constants.sol, Structs.sol
└── utils/                         OclIdLib, ExecLib, Create2Lib, etc.

test/
├── base/                          OnChainLabTestSetup, OnChainLabTestBase
├── mock/                          Mock contracts
├── fuzz/                          Property-based fuzz tests (*.fuzz.t.sol)
├── invariant/                     Stateful invariant tests (*.invariant.t.sol)
├── integration/                   End-to-end flow tests
├── identity/                      DID registry + verifier unit tests
└── *.t.sol                        Unit tests (account, NFT, router, factory, registry, identity)

script/
├── Lab/
│   ├── DeployOnChainLab_v0.1.0.s.sol       Full-stack deterministic deployment
│   ├── DeployParitySafes_v0.1.0.s.sol      Cross-chain-parity governance Safes (G1/G2)
│   └── MintAndCreateAccount_v0.0.1.s.sol   Post-deploy mint + account creation
├── identity/
│   ├── DeployMoleculeOclDidRegistry.s.sol  Standalone DID registry deployment
│   └── LinkDid_v0.0.1.s.sol               Link ODF DIDs to an OCL account
├── GenerateDeterminismManifest.s.sol       Pre-deploy address computation
└── lib/
    ├── Create2DeployLib.sol                Shared CREATE2 deployment library
    └── SafeParityLib.sol                   Safe v1.4.1 deterministic address derivation

docs/                              Architecture docs, runbooks, integration guides
deployments/                       Per-chain config (deployments.toml) and output JSON
```

## Getting Started

### Prerequisites

- [Foundry](https://book.getfoundry.sh/) (forge, cast, anvil)
- A Sepolia RPC endpoint (required for fork tests)

### Install

```shell
soldeer install
cp .env.example .env
```

Then populate `.env` with your private keys and RPC endpoints. See [Configuration](#configuration) for how `.env` and `deployments.toml` work together.

### Build

```shell
forge build
```

### Format and Lint

```shell
forge fmt
forge lint
```

## Testing

The test suite includes unit, fuzz, invariant, and integration tests across 28 test files and 18 mock contracts.

### Run Tests

```shell
forge test                                      # All tests
forge test --match-contract OnChainLabTest      # Specific contract
forge test --match-test test_Execute            # Specific test
forge test -vvv                                 # Verbose trace
```

### Test Categories

| Category | Files | Coverage |
|----------|-------|---------|
| **Unit** | `test/*.t.sol`, `test/identity/*.t.sol` | Account, NFT, router, factory, registry, identity, CREATE2 |
| **Fuzz** | `test/fuzz/*.fuzz.t.sol` | DID registry inputs, co-attestation verification |
| **Invariant** | `test/invariant/*.invariant.t.sol` | OCL ID consistency, nonce monotonicity, DID request uniqueness |
| **Integration** | `test/integration/*.t.sol` | Full DID linking flow, account creation gas profiling |
| **Cross-chain** | `test/CrossChainDeterminism*.t.sol` | CREATE2 address consistency across chain IDs, bytecode hash pinning |
| **Events/Getters** | `test/DataEventsGetters.t.sol` | All frontend-facing events and view functions |

### Focused Suites

```shell
# DID registry only
forge test --match-contract "MoleculeOclDidRegistry(Test|FuzzTest|InvariantTest|FlowTest)"

# Identity and OCL ID
forge test --match-contract "OclIdentity"

# Cross-chain determinism
forge test --match-contract "CrossChainDeterminism"

# Gas profiling
forge test --match-contract "OclFullCreationGas" -vvv
```

### Invariant Testing

```shell
# Local (default): 16 runs, depth 50
forge test --match-contract "InvariantTest"

# CI profile: 256 runs, depth 500
FOUNDRY_PROFILE=ci forge test --match-contract "InvariantTest"
```

### Gas Snapshots

```shell
forge snapshot
forge snapshot --diff
```

## Deployment

### Overview

All contracts are deployed via CREATE2 for cross-chain address determinism. The deployment is idempotent, staged, and supports both EOA broadcast and multisig calldata-only modes.

**Script:** `script/Lab/DeployOnChainLab_v0.1.0.s.sol`

### Live Deployments

| Chain | Version | Record |
|-------|---------|--------|
| Base mainnet (8453) | v0.1.0 | [`deployments/base-mainnet-v0.1.0.md`](deployments/base-mainnet-v0.1.0.md) |
| Base Sepolia (84532) | v0.1.0 | [`deployments/base-sepolia-v0.1.0.md`](deployments/base-sepolia-v0.1.0.md) |
| Base Sepolia (84532), **sandbox** | v0.1.0 | [`deployments/base-sepolia-sandbox-v0.1.0.md`](deployments/base-sepolia-sandbox-v0.1.0.md) |

Contracts are CREATE2-deployed for cross-chain address determinism and verified on Basescan. See the record files for the full address set, governance multisigs, and role mappings.

### Sandbox (Base Sepolia, separate set)

A second, independent OCL contract set on Base Sepolia for the sandbox environment. It runs next to the shared staging set and does not touch it: every role parameter is baked into the CREATE2 initcode, so different roles produce different addresses for the role-dependent contracts.

| Contract | Address |
|---|---|
| LabNFT (proxy) | `0x0FCACD29bE871688EeF853e9fBc6DCEA78343a14` |
| OnChainLabFactory | `0x66CCDDbe7d5EF968d0EFD8F6f7B2A3Ee527825DB` |
| OclDerivationConfig | `0xeC4358Ca5B4f1cC9e36407126408D391959916B0` |
| MoleculeOclDidRegistry (proxy) | `0xFD478b192eA86d38899a0D45a85E0b141A12aE87` |
| OdfCoAttestVerifier | `0x0400F5F61B49F8C3E5C9fF72CC83D73375300205` |

The full set (including the factory's implementation, beacon and router), the role table, transactions and the mainnet bytecode parity are in the [sandbox record](deployments/base-sepolia-sandbox-v0.1.0.md). The four param-free contracts (ERC7484Registry, RootValidator, LabNFT impl, DID registry impl) are shared with staging and mainnet.

It is configured by [`deployments.sandbox.toml`](deployments.sandbox.toml) and selected with two environment variables:

```shell
export DEPLOY_CONFIG_PATH=./deployments.sandbox.toml
export DEPLOY_OUTPUT_PATH=./deployments/out/sandbox.generated.json   # required whenever DEPLOY_CONFIG_PATH is set
```

If `DEPLOY_CONFIG_PATH` is set, the script reverts unless `DEPLOY_OUTPUT_PATH` is set to a `.json` file other than the canonical `deployments/out/deployments.generated.json` (which holds the Base mainnet record). Run the stages one at a time (`deploy`, `wire_derivation_config`, a Safe batch for `wire_lab_nft` / `wire_did_registry` via `EXECUTION_MODE=calldata`, then `wire_factory`); `DEPLOY_STAGE=all` cannot finish because the admin roles are Safes.

> ⚠️ **Never run the deployment script for the sandbox against the shared `[84532]` section of `deployments.toml`.** It would re-point the live staging DID registry.

### Deployed Contracts (in order)

1. `ERC7484Registry` — module attestation registry
2. `RootValidator` — ECDSA signature validator
3. `LabNFT` — implementation + ERC1967 proxy
4. `OnChainLabFactory` — creates impl, beacon, router internally
5. `OclDerivationConfig` — canonical derivation source
6. `MoleculeOclDidRegistry` — implementation + ERC1967 proxy
7. `OdfCoAttestVerifier` — co-attestation verifier

### Configuration

The project uses two config files with distinct responsibilities:

| File | Contains | Committed? | Purpose |
|------|----------|------------|---------|
| `deployments.toml` | Public addresses | Yes | **Single source of truth** for which address holds which role |
| `.env` | Private keys, RPC URLs, API keys | Never | Secrets needed to *act as* those addresses |

**`deployments.toml`** defines the role-to-address mapping for every chain. All addresses are baked into CREATE2 initcode, so changing any value changes all deployed contract addresses. This file is version controlled and should be reviewed before every deployment.

**`.env`** holds the private keys corresponding to the addresses in `deployments.toml`. Scripts validate at runtime that each key produces the expected address. A mismatch causes an immediate, descriptive revert rather than a confusing on-chain failure.

```
deployments.toml                          .env
┌──────────────────────────────┐          ┌────────────────────────────────┐
│ odf_kamu_attester = "0xABC"  │◄─────────│ ODF_KAMU_ATTESTER_PRIVATE_KEY  │
│ lab_nft_admin = "0xDEF"      │◄─────────│ LAB_NFT_ADMIN_PRIVATE_KEY      │
│ ...                          │          │ ...                            │
└──────────────────────────────┘          └────────────────────────────────┘
         addresses (public)                    private keys (secret)
         version controlled                    never committed
```

There is no fallback behaviour — if a required key is missing or produces the wrong address, the script fails. This prevents accidentally assigning a responsibility to the wrong account, which would be a security vulnerability in production.

### Required Accounts

The system requires a set of privileged accounts (EOAs or multisigs) controlled by Molecule, Kamu, or neither. All addresses are determinism-critical — changing any value changes all deployed contract addresses.

**Deployer EOA** (env var only, not in `deployments.toml`):

| Role | Controller | Purpose |
|------|-----------|---------|
| Deployer | Molecule | Pays gas for deployment transactions via `TESTNET_PRIVATE_KEY` / `MAINNET_PRIVATE_KEY`. Retains no on-chain privilege after deployment. |

**External protocol singletons:**

| Key | Controller | Purpose |
|-----|-----------|---------|
| `entry_point` | External | ERC-4337 EntryPoint v0.8 singleton (`0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108`) |
| `erc6551_registry` | External | ERC-6551 Registry singleton |

**Molecule-controlled — ongoing operational roles:**

| Key | Contract | Purpose |
|-----|----------|---------|
| `beacon_owner` | `OnChainLabBeacon` | Upgrades implementation for all accounts |
| `molecule_registry_attestor` | `OnChainLabFactory` | Trusted ERC-7484 attestor; gates all module installs |
| `lab_nft_admin` | `LabNFT` | Admin + UUPS upgrades; base URI, withdrawal |
| `molecule_ocl_did_registry_admin` | `MoleculeOclDidRegistry` | Admin + UUPS upgrades; pause, verifier mgmt, relayer rotation |
| `molecule_ocl_did_registry_relayer` | `MoleculeOclDidRegistry` | Submits `linkDid` / `linkDidBatch` transactions |
| `odf_co_attest_verifier_admin` | `OdfCoAttestVerifier` | Rotates attester addresses |
| `odf_molecule_attester` | `OdfCoAttestVerifier` | Signs EIP-712 co-attestations for DID verification |

**Molecule-controlled — ephemeral (deployment wiring only, no ongoing privilege):**

| Key | Contract | One-time action |
|-----|----------|----------------|
| `factory_configurator` | `OnChainLabFactory` | Calls `setDerivationConfig()` once |
| `derivation_config_owner` | `OclDerivationConfig` | Calls `setFactory()` once |

**Kamu-controlled:**

| Key | Contract | Purpose |
|-----|----------|---------|
| `odf_kamu_attester` | `OdfCoAttestVerifier` | Signs ECDSA co-attestations for DID verification |

> `odf_kamu_attester` and `odf_molecule_attester` **must be different addresses**.

For full account documentation, see [`docs/core/deploy-v0.1.0-staged-runbook.md`](docs/core/deploy-v0.1.0-staged-runbook.md).

### Run

```shell
# 1. Pre-compute addresses (no RPC required)
forge script script/GenerateDeterminismManifest.s.sol:GenerateManifest

# 2. Dry run
forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy \
  --rpc-url $SEPOLIA_RPC

# 3. Deploy + verify
forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy \
  --rpc-url $SEPOLIA_RPC \
  --broadcast \
  --verify \
  --etherscan-api-key $ETHERSCAN_API_KEY
```

### Staged Execution

The `DEPLOY_STAGE` environment variable controls which phase runs:

| Stage | Action |
|-------|--------|
| `all` (default) | Full deploy + all wiring |
| `deploy` | Contract deployment only |
| `wire_derivation_config` | Set factory on derivation config |
| `wire_lab_nft` | Set derivation config on LabNFT |
| `wire_factory` | Set derivation config on factory |
| `wire_did_registry` | Set derivation config + verifiers on DID registry |

### Multisig Mode

```shell
EXECUTION_MODE=calldata forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy \
  --rpc-url $SEPOLIA_RPC
# Outputs transaction payloads for Safe / multisig submission
```

### Post-Deploy Verification

```shell
# Confirm deployment output
cat deployments/out/deployments.generated.json | jq '.factory, .router, .beacon'

# On-chain sanity check
cast code $(jq -r '.factory' deployments/out/deployments.generated.json) --rpc-url $SEPOLIA_RPC
```

## DID Registry

**Contract:** `src/identity/MoleculeOclDidRegistry.sol`

The DID registry binds OCL identities to external DID subjects with versioned history, replay protection, and pluggable verification.

### Roles

| Role | Permission |
|------|-----------|
| `DEFAULT_ADMIN_ROLE` | Pause/unpause, role admin, verifier configuration |
| `RELAYER_ROLE` | Submit `linkDid` / `linkDidBatch` transactions |
| `UPGRADER_ROLE` | Authorize UUPS implementation upgrades |

### Data Model

```
activeDidHash[oclId][provider][subject] → current DID hash
didRecord[oclId][provider][subject][didHash] → DidLinkRecord {
    did, active, version, updatedAt, tier, proofHash, proofBlockNumber
}
usedRequestId[requestId] → replay guard (one-time use)
verifier[provider][subject] → IDidVerifier contract
```

### Request Flow

1. Relayer submits `LinkDidRequest` (EIP-712 typed: `oclId`, `provider`, `subject`, `did`, `requestId`, `deadline`)
2. Registry validates: expiry, replay, OCL ID structure, verifier existence
3. Verifier executes `verify(requestHash, proof, attestations)`
4. Registry stores/activates DID record, emits `DidLinked`

### ODF Co-Attestation

`OdfCoAttestVerifier` enforces asymmetric dual-signature verification:
- **Kamu** attests over `proofHash = keccak256(proof)` via raw ECDSA
- **Molecule** attests over EIP-712 `CoAttestationBinding(requestHash, verifierId, proofHash)`

### Lifecycle

- **First link** — creates active DID record at version 1
- **Rotation** — deactivates previous, activates new, increments version
- **Re-link** — no-op for storage but consumes `requestId`

## Security Model

### Access Control

| Gate | Enforcement |
|------|-------------|
| Account execution | EntryPoint-only for `execute(mode, ...)`, `installModule`, `uninstallModule` |
| Account ownership | Dynamic NFT owner lookup on every call — no cached keys |
| Module installation | ERC-7484 attestation threshold must be met |
| Fallback routing | `CallerPolicy.ENTRYPOINT_ONLY` enforced per selector |
| DID operations | `RELAYER_ROLE` + verifier contract validation |
| Upgrades (beacon) | Beacon owner (governance multisig) |
| Upgrades (UUPS) | `UPGRADER_ROLE` on DID registry and LabNFT |

### Protections

- **Replay** — ERC-7739 nested EIP-712 for cross-chain signatures, state counter for NFT transfer frontrunning, one-time `requestId` for DID operations
- **Module safety** — attestation-gated installs, explicit caller policy, overwrite protection on selectors
- **Circular ownership** — `onERC721Received` check prevents LabNFT from being sent to its own bound account
- **Pausability** — DID registry has circuit-breaker pause via admin role
- **Custom errors** — all reverts use custom errors with relevant parameters (no string messages)

### Account Address vs Router

Block explorers may label an account address as "OnChainLabRouter" because the EIP-1167 proxy bytecode points at the router. This is expected. The account proxy holds all storage and ETH — the router is stateless.

To confirm you are reading account state:

```shell
cast call <account-address> "signer()(address)" --rpc-url $SEPOLIA_RPC
# Returns the NFT owner (non-zero). The router address returns zero.
```

## Audits

OnChainLab has been audited by [Cyfrin](https://www.cyfrin.io/). Reports live in [`audits/`](audits/).

| Date | Auditor | Report | Scope |
|------|---------|--------|-------|
| 2026-05-12 | Cyfrin | [v2.0 report (PDF)](audits/2026-05-12-cyfrin-molecule-onchainlab-v2.0.pdf) | `src/` — fixes merged at tag `audit-2026-04-cyfrin-fixes-merged` (`ca9817e`) |

The **v0.1.0** contracts deployed on Base mainnet were built from this audited code (`src/` unchanged since the tag). See [`audits/README.md`](audits/README.md) for detail.

## Dependencies

| Package | Version | Purpose |
|---------|---------|---------|
| `forge-std` | 1.12.0 | Testing framework |
| `@openzeppelin-contracts` | 5.6.0 | Access control, proxies, EIP-712, UUPS |
| `solady` | 0.1.26 | Gas-optimized ERC-721, ECDSA, utilities |
| `eth-infinitism-account-abstraction` | 0.9.0 | ERC-4337 EntryPoint interface |
| `excessively-safe-call` | 0.0.1-rc.1 | Bounded external call safety |

Managed with [Soldeer](https://soldeer.xyz). Do not use git submodules.

## Build Configuration

| Setting | Value |
|---------|-------|
| Solidity | `^0.8.33` |
| Optimizer | Enabled, 200 runs |
| EVM version | `prague` (pinned; the deployed bytecode and every CREATE2 address depend on it) |
| IR pipeline | `via_ir = true` |
| Formatter | `forge fmt` (4-space indent, 120-char lines) |
| Linter | `forge lint` |

## Links

- **Website:** [molecule.xyz](https://molecule.xyz)
- **X / Twitter:** [@Molecule_sci](https://x.com/Molecule_sci)

## License

Released under the [MIT License](LICENSE).

Six interface files under `src/interfaces/` (`IAggregator`, `IERC4337Account`, `IERC4337AccountExecutable`, `IEntryPoint`, `INonceManager` and `IStakeManager`) derive from the [ERC-4337 reference implementation](https://github.com/eth-infinitism/account-abstraction) and keep the GPL-3.0 identifier they carried when they were copied. The reference implementation publishes its interfaces under MIT as of v0.9.0. The headers are left as they were so that `src/` stays identical to the audited source.

The audit reports in [`audits/`](audits/) belong to their authors and are not covered by this licence.
