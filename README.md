# OnChainLab (PoC)

A Foundry-based proof-of-concept for a modular, NFT-bound account abstraction architecture that combines:

- **ERC-6551** token-bound accounts: account ownership follows NFT ownership
- **ERC-4337** account abstraction: entryPoint-based validation and execution
- **ERC-7579** modular account features: executors and fallbacks with explicit install state and caller policy
- **ERC-7484** module registry gating: attestation-based module gating

The system supports an **upgradeable beacon-based account implementation** and includes a factory, registries, validation modules, and tests.

## Table of Contents

- Overview
- Architecture
- Core Contracts and Modules
- Key Flows
- Project Structure
- Quickstart
- Configuration
- Deployment
- Testing
- Security Considerations
- Contributing

## Overview

This repository implements a modular account system where each account is a token-bound account (TBA). The account’s signer is derived from the owner of a bound NFT, and execution/validation is designed to be compatible with ERC-4337 and ERC-7579.

Key design goals:
- **Modularity**: executors and fallback modules are installable.
- **Security**: 4337 execution is gated by EntryPoint and module registry attestation.
- **Upgradeability**: accounts are deployed behind a new beacon/router pattern for system-wide upgrades (potential ERC here).

## Architecture

High-level components:
- **Account implementation** (`OnChainLab`) manages execution, validation, and module installation.
- **Factory** deploys the account implementation, beacon, and router and initializes accounts.
- **Registry** supports ERC-6551 account creation and ERC-7484 module attestations.
- **Modules** provide validation/execution/fallback capabilities.

## Core Contracts and Modules

- `src/OnChainLab.sol`  
  Main account implementation supporting ERC-6551/4337/7579 and modular execution.
- `src/core/ValidationManager.sol`  
  Root validator configuration and `validateUserOp` pipeline.
- `src/core/ExecutorManager.sol`  
  Executor installation and explicit install-state tracking.
- `src/core/SelectorManager.sol`  
  Fallback selector routing with call/delegatecall support.
- `src/core/OnChainLabRouter.sol`  
  Delegatecall router for beacon-based implementations.
- `src/core/OnChainLabBeacon.sol`  
  Upgradeable beacon; single upgrade point for all accounts.
- `src/core/ERC6551Registry.sol`  
  ERC-6551 registry (CREATE2 account creation).
- `src/factory/OnChainLabFactory.sol`  
  Deploys implementation/beacon/router and initializes accounts.
- `src/identity/MoleculeOclDidRegistry.sol`  
  UUPS-upgradeable DID linkage registry for binding OCL identities (`oclId`) to external DIDs via pluggable verifiers.
- `src/ERC7484Registry/ERC7484Registry.sol`  
  On-chain module registry with attestation checks.
- `src/ERC7484Registry/ERC7484RegistryAdapter.sol`  
  Adapter that enforces module attestation on installs.
- `src/modules/validator/RootValidator.sol`  
  Default validator using NFT ownership as signer.
- `src/NFT/LabNFT.sol`
  NFT implementation (Solady ERC721, UUPS upgradeable) used to bind accounts.
- `src/types/` and `src/utils/`  
  Packed type definitions, constants, and exec/validation helpers.

## Key Flows

**Account Creation**
1. (Preferred) User calls `mintAndCreateAccount` on the factory to mint a LabNFT directly to the caller and create/initialize the bound account in one transaction.
2. Factory initializes the account with registry and root validator; signer is the current NFT owner.

**UserOp Validation (ERC-4337)**
1. EntryPoint calls `validateUserOp`.
2. Account delegates to `RootValidator`.
3. Validator checks signatures against NFT owner.

**Execution**
- `execute` and `executeUserOp` require EntryPoint (or owner for specific paths).
- `execute(ExecMode, ...)` supports ERC-7579 executor modules.
- Fallback selectors route to installed fallback modules with explicit caller policy.

**Module Installation**
- Module installs are gated by ERC-7484 registry attestations.
- Executors/fallbacks use typed install payloads and explicit configuration fields.

**Upgradeability**
- Account proxies point to a router.
- Router delegates to the beacon’s current implementation.
- Beacon owner upgrades affect all accounts.

**DID Linkage (MoleculeOclDidRegistry)**
1. Backend/relayer prepares one or more `LinkDidRequest` payloads (`oclId`, `provider`, `subject`, `did`, `requestId`, `deadline`).
2. Verifier-specific proof bytes and attestations are assembled offchain.
3. Authorized relayer calls `linkDid` (single) or `linkDidBatch` (atomic multi-link).
4. Registry enforces shared controls before verifier dispatch: OCL-ID structural validity, expiry, and replay guard.
5. Registry delegates verification to `verifier[provider][subject]`, stores `proofHash`, and updates active/history DID records.

## Project Structure

```
src/           Core contracts, modules, types, and utilities
test/          Foundry tests and fixtures
script/        Deployment scripts
deployments/   Deployment config and outputs
snapshots/     Gas snapshot outputs
```

## Quickstart

### Prerequisites
- Foundry: https://book.getfoundry.sh/
- A Sepolia RPC endpoint (for fork tests)

### Install dependencies

```shell
forge soldeer install
```

If you are using git submodules instead of Soldeer:

```shell
git submodule update --init --recursive
```

### Configure environment

```shell
cp .env.example .env
# then edit .env to set:
# TESTNET_PRIVATE_KEY, SEPOLIA_RPC, ETHERSCAN_API_KEY
```

### Build

```shell
forge build
```

### Test

```shell
forge test
forge test --match-contract OnChainLabTest
forge test -vvv
```

### Gas Snapshots

```shell
forge snapshot
forge snapshot --diff
```

### Lint (optional)

```shell
forge lint
```

## Configuration

### Foundry
`foundry.toml` includes:
- `solc_version = "0.8.33"`
- `via_ir = true`
- optimizer enabled (200 runs)
- dependencies managed in `dependencies/`

### Deployment Configuration
`deployments.toml` is the source of truth for chain config:
- `erc6551_registry` **must** be set to a deployed registry address.
- `entry_point`, `molecule_registry_attestor`, and `beacon_owner` are required.
- Optional contracts can be set to `0x0` to deploy fresh instances.
- DID registry settings are also config-driven:
  - required: `molecule_ocl_did_registry_admin`, `molecule_ocl_did_registry_relayer`

## Deployment

Script: `script/Lab/DeployOnChainLab_v0.0.1.s.sol`

### Prerequisites
- Foundry installed and dependencies synced (`forge soldeer install`).
- A funded deployer account on the target chain (Sepolia by default).
- `TESTNET_PRIVATE_KEY`, `SEPOLIA_RPC`, and `ETHERSCAN_API_KEY` set in `.env`.
- `deployments.toml` updated for your chain section (for example `[sepolia.address]`).

### Required configuration
`deployments.toml` drives all deployment inputs for this script:
- Required existing addresses:
  - `entry_point`
  - `molecule_registry_attestor`
  - `beacon_owner`
  - `erc6551_registry` (must already be deployed)
- Optional addresses (set to `0x000...000` to deploy fresh):
  - `erc7484_registry`
  - `lab_nft`
  - `root_validator`
- Required DID role addresses:
  - `molecule_ocl_did_registry_admin`
  - `molecule_ocl_did_registry_relayer`
- Required DID verifier addresses:
  - `odf_co_attest_verifier_admin`
  - `odf_kamu_attester`
  - `odf_molecule_attester`

Minimal `deployments.toml` example:

```toml
[sepolia]
endpoint_url = "${SEPOLIA_RPC}"

[sepolia.address]
entry_point = "0x..."
molecule_registry_attestor = "0x..."
beacon_owner = "0x..."
erc6551_registry = "0x..."

# Set to zero address to deploy fresh instances
erc7484_registry = "0x0000000000000000000000000000000000000000"
lab_nft = "0x0000000000000000000000000000000000000000"
root_validator = "0x0000000000000000000000000000000000000000"

# Required DID role configuration
molecule_ocl_did_registry_admin = "0x..."
molecule_ocl_did_registry_relayer = "0x..."
odf_co_attest_verifier_admin = "0x..."
odf_kamu_attester = "0x..."
odf_molecule_attester = "0x..."
```

### Run sequence
1. Build first:

```shell
forge build
```

2. Dry run (no transactions broadcast):

```shell
forge script script/Lab/DeployOnChainLab_v0.0.1.s.sol:Deploy \
  --rpc-url $SEPOLIA_RPC
```

3. Broadcast + verify:

```shell
forge script script/Lab/DeployOnChainLab_v0.0.1.s.sol:Deploy \
  --rpc-url $SEPOLIA_RPC \
  --broadcast \
  --verify \
  --etherscan-api-key $ETHERSCAN_API_KEY
```

The script:
- Loads config from `deployments.toml`
- Validates required on-chain dependencies
- Deploys or attaches to optional components
- Always deploys the Molecule OCL DID registry (UUPS implementation + ERC1967 proxy)
- Deploys `OdfCoAttestVerifier` and registers it for ODF `account` and `data_room` subjects
- Deploys the upgradeable factory and prints addresses
- Writes deployment metadata to `deployments/out/*.json`

### Post-deploy checks
- Confirm output files were written:
  - `deployments/out/deployments.generated.json`
  - `deployments/out/deployments.generated.<timestamp>.json`
- Confirm key addresses in JSON are non-zero:
  - `factory`, `implementation`, `router`, `beacon`
  - `molecule_ocl_did_registry_implementation`, `molecule_ocl_did_registry_proxy`
- Quick on-chain sanity check:

```shell
cast code $(jq -r '.factory' deployments/out/deployments.generated.json) --rpc-url $SEPOLIA_RPC
cast code $(jq -r '.molecule_ocl_did_registry_proxy' deployments/out/deployments.generated.json) --rpc-url $SEPOLIA_RPC
```

## Molecule OCL DID Registry

Contract: `src/identity/MoleculeOclDidRegistry.sol`

### Purpose
- Bind canonical OCL identity (`oclId`) to external DID subjects.
- Track both active DID pointers and historical versions.
- Provide replay-safe verifier-routed DID updates.

### Roles and trust assumptions
- `DEFAULT_ADMIN_ROLE`: pause/unpause and role administration.
- `RELAYER_ROLE`: the only caller allowed to submit link transactions.
- `UPGRADER_ROLE`: authorizes UUPS implementation upgrades.
- v1 operational model assumes a trusted relayer submission path, while payload integrity is enforced by configured verifier contracts.

### Data model
- `usedRequestId[requestId]`: global one-time replay guard.
- `activeDidHash[oclId][provider][subject]`: current active DID hash.
- `verifier[provider][subject]`: verifier contract routing table.
- `didRecord[oclId][provider][subject][didHash]`: historical lifecycle record:
  - `did`
  - `active`
  - `version`
  - `updatedAt`
  - `tier`
  - `proofHash`
  - `proofBlockNumber`

### Request/signature model
The registry computes EIP-712 struct-hash for:

- `LinkDidRequest(bytes32 oclId,bytes32 provider,bytes32 subject,string did,bytes32 requestId,uint256 deadline)`

Runtime checks include:
- request not expired
- request ID not previously used
- OCL ID structural validity
- verifier configured for `(provider, subject)`
- verifier `verify(requestHash, proof, attestations)` succeeds

For ODF v1, `OdfCoAttestVerifier` enforces asymmetric co-attestation:

- Kamu attests over `proofHash = keccak256(proof)` via raw ECDSA (no personal-sign prefix),
- Molecule attests over EIP-712 `CoAttestationBinding(requestHash, verifierId, proofHash)`.

### Lifecycle behavior
- First link writes initial active DID record with version `1`.
- DID rotation deactivates previous active hash, activates new hash, increments version, and emits lifecycle events.
- Re-linking an already-active DID is a benign no-op for storage mutation, but still consumes `requestId`.

### Test coverage
Focused suites for the DID registry are under:
- `test/identity/MoleculeOclDidRegistry.t.sol`
- `test/fuzz/MoleculeOclDidRegistry.fuzz.t.sol`
- `test/invariant/MoleculeOclDidRegistry.invariant.t.sol`
- `test/integration/MoleculeOclDidRegistryFlow.t.sol`

Run only DID registry suites:

```shell
forge test --match-contract "MoleculeOclDidRegistry(Test|FuzzTest|InvariantTest|FlowTest)"
```

### Account Address vs Router (ERC-6551)

After calling the OnChainLabFactory's mintAndCreateAccount function and then exploring the tx on Etherscan, it is easy to confuse the ERC-6551 account (the minimal proxy) with the router because explorers often label the account address as a "OnChainLabRouter." This is expected and correct.

What is deployed:
- The ERC-6551 registry deploys an ERC-1167 minimal proxy.
- The proxy embeds the router address as its implementation target.
- Calls flow: `Account (proxy) -> delegatecall Router -> delegatecall Beacon.implementation()`.
- Storage, balance, and `address(this)` are all the **account address**, not the router.

Why explorers look confusing:
- The proxy bytecode points at the router, so block explorers match the deployed bytecode to the router’s implementation and label it accordingly.

Concrete example:
- Tx trace (Sepolia): https://app.blocksec.com/phalcon/explorer/tx/sepolia/0x5ab6a29982033115032239393199f94911417f6190ee8a7972e8c742307686d5?line=14
- The created address shown in the trace is the **account (proxy)**. It is not the router.

How to confirm the account is the OCL (not the router):
- Call a stateful OCL getter on the **account address**. If it returns a non-zero value, you are reading account storage.
- Example:

```shell
cast call 0x67faf43f3af8fadda0b3e6c766439a79391ed18a "signer()(address)" --rpc-url $SEPOLIA_RPC
```

Expected behavior:
- The call above should return a non-zero `address` - this is the owner of the LabNft and therefore OCL owner.
- If you call the router address directly, it should return zero/uninitialized because the router has no account state.

## Testing

Tests are in `test/` and include:
- **Core functionality**: account creation, validation, execution
- **Module installation**: executors and fallbacks
- **Registry flows**: attestation, revocation, expiry checks
- **Upgradeability**: beacon upgrade affects all accounts
- **Gas snapshots**: router/beacon execution and account lifecycle operations

Fork tests use Sepolia at block `9628905` (set `SEPOLIA_RPC`).

### Sepolia Deployment (2026-01-23)

Verified contracts:
- Factory: https://sepolia.etherscan.io/address/0xd88414860Db550091D638bE7c7ca5d09f1E77032#code
- ModuleRegistry: https://sepolia.etherscan.io/address/0x005ad978548657Bd208aFC238b24a17311365b5e#code
- LabNFT: https://sepolia.etherscan.io/address/0xEAcb6c8f3729ACaE808172c0506c9330e2898eb6#code
- RootValidator: https://sepolia.etherscan.io/address/0x4F63252944ac8C7846F73fD057A114E71A374585#code
- Beacon: https://sepolia.etherscan.io/address/0x594033a186535B6A4DeFc67226fDef51CA921C5D#code
- Implementation: https://sepolia.etherscan.io/address/0x6B06A0c97c9fE201579b969a6ee70eE35cB80013#code
- Router: https://sepolia.etherscan.io/address/0x47a2bb32Bc4EC7C405544355000fd2a952504d4c#code

## Security Considerations

- **Upgradeable beacon**: beacon owner controls system-wide upgrades.
- **EntryPoint gating**: critical execution paths require the ERC-4337 EntryPoint.
- **NFT-based ownership**: signer authority is derived from NFT ownership.
- **Module registry gating**: modules must be attested in ERC-7484 registry.
- **Replay protection**: chain ID checks and state counters reduce replay risk.
- **Fallback routing**: selector-based fallbacks must be carefully reviewed.