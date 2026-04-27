# OCL ID Implementation and Architecture

## Purpose

This document describes how `oclId` is implemented in this codebase, how it is derived, where it is exposed, and which invariants keep it stable and safe.

`oclId` is the canonical identity for an OnChainLab account and is always derived from the canonical ERC-6551 account address (TBA), not stored as mutable state.

---

## High-Level Architecture

The identity pipeline spans five core contracts:

1. `OnChainLabFactory`  
   Creates/initializes ERC-6551 accounts, verifies identity correctness, and triggers identity event emission.
2. `OclDerivationConfig`  
   Canonical source of derivation inputs (`REGISTRY`, `ROUTER`, `LAB_NFT`, canonical chain id, and authorized factory).
3. `ERC6551Registry`  
   Deterministically computes/deploys token-bound account addresses via `CREATE2`.
4. `OnChainLab`  
   Account implementation that exposes `oclId()` as a pure derivation from `address(this)`.
5. `LabNFT`  
   Exposes compute-only views (`accountOf`, `oclIdOf`) and emits `OclIdentityCreated` exactly once per token.

---

## Core Derivation Primitives

## 1) OCL identity derivation (`oclId`)

Defined in `src/utils/OclIdLib.sol`. See [OCL Identity Specification v2.0](ocl-id-spec-v2.md) for full normative details.

- Formula (v2 structured packed layout):
  - `oclId = bytes32( (uint256(OCL_ID_VERSION_1) << 248) | (uint256(OCL_ID_NAMESPACE_EVM) << 240) | uint256(uint160(tba)) )`
- Layout: `[version(1B) | namespace(1B) | padding(10B) | address(20B)]`
- Constants (`src/types/Constants.sol`):
  - `OCL_ID_VERSION_1 = 0x01`
  - `OCL_ID_NAMESPACE_EVM = 0x01`
  - `OCL_ID_NAMESPACE_SVM = 0x02`
- Accessor functions in `OclIdLib`: `extractAddress`, `version`, `namespace`, `isStructurallyValid`

## 2) Canonical account salt derivation

Also in `src/utils/OclIdLib.sol`:

- Formula:
  - `canonicalSalt = keccak256(abi.encode(OCL_CANONICAL_SALT_DOMAIN, tokenContract, tokenId))`
- Domain constant:
  - `OCL_CANONICAL_SALT_DOMAIN = keccak256("ocl:1|evm|canonical-salt:v1")`

This binds account derivation to the NFT contract + token id under a versioned domain.

---

## Deterministic Account Address Layer

`oclId` stability depends on deterministic account address derivation.

`OclDerivationConfig.accountOf(tokenId)` computes:

- `salt = deriveCanonicalSalt(LAB_NFT, tokenId)`
- `account = REGISTRY.account(ROUTER, salt, CANONICAL_CHAIN_ID_VALUE, LAB_NFT, tokenId)`

Where `CANONICAL_CHAIN_ID_VALUE` is immutable and set to `8453` (Base) via `CANONICAL_CHAIN_ID`.

### Why this matters

Since `oclId` is derived from account address, any drift in registry/router/salt/chainId/token binding would produce a different account address and therefore a different `oclId`.

---

## Contract Responsibilities and Trust Boundaries

## `OnChainLab` (`src/OnChainLab.sol`)

- `oclId()` is compute-only:
  - `return OclIdLib.deriveEvmOclId(address(this));`
- No storage slot is used for identity; this avoids initialization-time identity writes.
- Identity is therefore immutable as long as contract address is immutable.

## `OclDerivationConfig` (`src/core/OclDerivationConfig.sol`)

- Stores immutable derivation anchors:
  - `REGISTRY`, `ROUTER`, `LAB_NFT`, `CANONICAL_CHAIN_ID_VALUE`
- Stores mutable authorization pointer:
  - `factory` (owner-updatable with `setFactory`)
- Exposes canonical `accountOf(tokenId)` used by factory/NFT/views.

## `OnChainLabFactory` (`src/factory/OnChainLabFactory.sol`)

- One-time bind to derivation config (`setDerivationConfig`) with strict checks:
  - configured router must equal factory router
  - config factory pointer must equal `address(this)`
  - LabNFT `derivationConfig()` pointer must match same config
- During account creation (`_createAccount`):
  - uses config values for deterministic ERC-6551 creation
  - initializes account idempotently
  - verifies derived identity:
    - `expected = deriveEvmOclId(account)`
    - `actual = OnChainLab(account).oclId()`
    - reverts on mismatch (`OclIdMismatch`)
  - calls `LabNFT.notifyIdentityCreated(tokenId)`

## `LabNFT` (`src/NFT/LabNFT.sol`)

- Holds one-time `derivationConfig` pointer (`setDerivationConfig`, set-once).
- Emits canonical identity event in `notifyIdentityCreated(tokenId)`.
- Emits once per token via `_identityNotified[tokenId]`.
- Restricts notifier to `derivationConfig.factory()`.
- Also provides compute-only views:
  - `accountOf(tokenId)` via config
  - `oclIdOf(tokenId)` via `deriveEvmOclId(config.accountOf(tokenId))`

---

## End-to-End Flows

## Flow A: `mintAndCreateAccount(to)`

1. Factory loads bound derivation config (`_getDerivationConfig`).
2. Factory mints NFT on `LabNFT`, receives `tokenId`.
3. Factory derives canonical salt from `(labNft, tokenId)`.
4. Factory asks ERC-6551 registry to create account with `(router, salt, canonicalChainId, labNft, tokenId)`.
5. Factory initializes account (idempotent; tolerates already initialized).
6. Factory verifies account self-reported `oclId()` equals expected derivation.
7. Factory instructs LabNFT to emit `OclIdentityCreated` (single-emission guard).
8. Returns `(account, tokenId)`.

## Flow B: `createAccount(tokenId)` for pre-minted NFT

Same as Flow A except mint is skipped and caller must be current NFT owner; otherwise revert `UnauthorizedCreateAccountCaller`.

## Flow C: Read-only identity queries

- `OnChainLab(account).oclId()` -> account-address rooted identity.
- `OnChainLabFactory.oclIdOfToken(tokenId)` -> derives from canonical `accountOfToken`.
- `LabNFT.oclIdOf(tokenId)` -> same derivation path via config.

All three should converge to the same value for a valid setup.

---

## Idempotency and Event Semantics

The system is intentionally idempotent:

- ERC-6551 registry `createAccount` returns existing address if already deployed.
- Factory initializer tolerates `AlreadyInitialized`.
- `LabNFT.notifyIdentityCreated` returns early after first notification for a token.

Result: repeated `createAccount` calls do not create identity drift or duplicate identity events.

---

## Security and Consistency Invariants

## Invariant 1: Identity is address-rooted and immutable

- `oclId` derives from `address(this)` in `OnChainLab`.
- No mutable identity storage path exists.

## Invariant 2: Derivation config is bound once and validated

- Factory `setDerivationConfig` is set-once and deployer-gated.
- LabNFT `setDerivationConfig` is set-once and admin-gated (`DEFAULT_ADMIN_ROLE`).
- Cross-pointer validation prevents partial/mismatched wiring.

## Invariant 3: Only authorized factory can emit identity lifecycle event

- LabNFT validates `msg.sender == derivationConfig.factory()`.

## Invariant 4: Canonical account derivation is deterministic

- Salt domain + `(tokenContract, tokenId)` bind uniqueness.
- Config-fixed registry/router/chain-id stabilize address derivation.

## Invariant 5: Runtime self-check catches identity drift

- Factory compares expected derived `oclId` to account-reported `oclId` before notifying identity creation.

---

## Error Surfaces Relevant to `oclId`

- `OnChainLabFactory.DerivationConfigNotSet`  
  Creation blocked when config not bound.
- `OnChainLabFactory.DerivationConfigAlreadySet`  
  Prevents rebinding after initial setup.
- `OnChainLabFactory.DerivationConfigRouterMismatch`  
  Prevents using config from a different router universe.
- `OnChainLabFactory.FactoryNotAuthorizedByDerivationConfig`  
  Prevents unauthorized factory operation.
- `OnChainLabFactory.OclIdMismatch`  
  Fails fast if account identity computation does not match expected value.
- `LabNFT.InvalidFactory`  
  Rejects identity notifications from unauthorized callers.
- `LabNFT.InvalidDerivationConfig`  
  Blocks identity views/notifications without valid config.

---

## Deployment/Wiring Order (Required)

The deployment script and test setup both follow this order:

1. Deploy `OnChainLabFactory` (which deploys implementation/beacon/router).
2. Deploy or reference `OclDerivationConfig` with `(registry, router, labNft, owner)`.
3. `OclDerivationConfig.setFactory(factory)`.
4. `LabNFT.setDerivationConfig(config)`.
5. `OnChainLabFactory.setDerivationConfig(config)`.

This order is critical because factory binding performs cross-contract validation against config + NFT pointers.

---

## Testing Coverage Snapshot for Identity Architecture

`test/OclIdentity.t.sol` validates the architecture with unit + fuzz checks:

- Spec vector reproducibility for `deriveEvmOclId`.
- Mint/create flow sets expected on-account `oclId`.
- `LabNFT.accountOf` and config `accountOf` consistency.
- `LabNFT.oclIdOf` equals derivation over canonical account.
- Identity event emitted from `LabNFT` as canonical emitter.
- No duplicate identity event on repeated `createAccount`.
- Unauthorized notifier rejection.
- Config set-once protections.
- Owner-gated account creation path.
- Missing config fail-fast behavior.
- Router mismatch rejection during config bind.
- Factory rotation preserves deterministic account/`oclId` views.
- Fuzz determinism for salt and `oclId` derivation.

---

## Practical Integration Notes

- For indexers, the canonical lifecycle event is `LabNFT.OclIdentityCreated`.
- For contract reads, prefer `OnChainLabFactory.accountOfToken(tokenId)` and `oclIdOfToken(tokenId)` once factory config is bound.
- Treat `oclId` as a self-descriptive structured packed `bytes32`; do not encode business semantics beyond what the layout defines (version, namespace, account identifier).
- If any deterministic derivation input changes (router/registry/chain-id/salt scheme), identity universe changes.

---

## Quick Reference

- Identity derivation function: `OclIdLib.deriveEvmOclId(address)`
- Salt derivation function: `OclIdLib.deriveCanonicalSalt(address,uint256)`
- Canonical account resolver: `OclDerivationConfig.accountOf(uint256)`
- Account identity source of truth: `OnChainLab.oclId()`
- Token-level identity views: `LabNFT.oclIdOf(uint256)`, `OnChainLabFactory.oclIdOfToken(uint256)`
- Canonical identity event: `LabNFT.OclIdentityCreated(...)`
