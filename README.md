# Modular OnChainLab (PoC)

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
- **Account implementation** (`Modular_OnChainLab`) manages execution, validation, and module installation.
- **Factory** deploys the account implementation, beacon, and router and initializes accounts.
- **Registry** supports ERC-6551 account creation and ERC-7484 module attestations.
- **Modules** provide validation/execution/fallback capabilities.

## Core Contracts and Modules

- `src/Modular_OnChainLab.sol`  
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
- `src/ERC7484Registry/ERC7484Registry.sol`  
  On-chain module registry with attestation checks.
- `src/ERC7484Registry/ERC7484RegistryAdapter.sol`  
  Adapter that enforces module attestation on installs.
- `src/modules/validator/RootValidator.sol`  
  Default validator using NFT ownership as signer.
- `src/NFT/LabNFT721A.sol`  
  NFT implementation (ERC721A) used to bind accounts.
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
forge test --match-contract Modular_OnChainLabTest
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

## Deployment

Script: `script/Lab/DeployOnChainLab_v0.0.1.s.sol`

```shell
forge script script/Lab/DeployOnChainLab_v0.0.1.s.sol:Deploy \
  --rpc-url $SEPOLIA_RPC \
  --verify \
  --etherscan-api-key $ETHERSCAN_API_KEY

# Add --broadcast to publish transactions
```

The script:
- Loads config from `deployments.toml`
- Validates required on-chain dependencies
- Deploys or attaches to optional components
- Deploys the upgradeable factory and prints addresses
- Writes deployment metadata to `deployments/out/*.json`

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
- **Gas comparisons**: standard vs upgradeable deployments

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