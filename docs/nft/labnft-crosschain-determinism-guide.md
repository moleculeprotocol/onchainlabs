# LabNFT Cross-Chain Determinism Guide

## Purpose

This document describes the changes required to upgrade LabNFT (V1 → V2) for cross-chain deployment. It explains why these changes are needed, what the upgrade adds, how to execute it safely, and the operational procedure for replicating mainnet state on a destination chain.

This is a **future reference guide**, not an immediate implementation plan. The features described here should be implemented as a UUPS upgrade to the existing V1 LabNFT proxy **when the project is ready to deploy onto a second EVM chain**.

**Prerequisite:** V1 must be deployed as specified in [`docs/nft/labnft-solady-migration-plan.md`](./labnft-solady-migration-plan.md) — Solady ERC721 base, UUPS upgradeable, AccessControl, deployed behind ERC1967Proxy via CREATE2.

---

## Table of Contents

- [A. Problem Statement](#a-problem-statement)
- [B. Architecture: Why Cross-Chain TBAs Require Coordinated Minting](#b-architecture-why-cross-chain-tbas-require-coordinated-minting)
- [C. V2 Upgrade: What Changes](#c-v2-upgrade-what-changes)
- [D. Storage Layout Constraints](#d-storage-layout-constraints)
- [E. Operational Procedure: Deploying to a New Chain](#e-operational-procedure-deploying-to-a-new-chain)
- [F. Security Considerations](#f-security-considerations)
- [G. Test Requirements for V2](#g-test-requirements-for-v2)

---

## A. Problem Statement

Each LabNFT token has a deterministic Token Bound Account (TBA) derived from:

```
TBA address = CREATE2(
    registry,
    canonicalSalt,       // = keccak256(DOMAIN, labNftContract, tokenId)
    bytecode             // embeds (canonicalChainId=8453, labNftContract, tokenId, router)
)
```

For the **same tokenId** to produce the **same TBA address** on two chains, all inputs must match:
- `registry` — same address on both chains (deploy via CREATE2)
- `router` — same address on both chains (deploy via CREATE2)
- `labNftContract` — same address on both chains (deploy proxy via CREATE2)
- `tokenId` — must be assigned to the same owner on both chains
- `canonicalChainId` — hardcoded to `8453` (Base), already chain-agnostic

The first three are solved by deploying all infrastructure at identical addresses using CREATE2. The fourth — ensuring the same `tokenId → owner` mapping — is the problem this guide addresses.

### Why This Is Hard

V1 LabNFT mints sequentially (`_nextTokenId++`). On mainnet, tokenId 0 goes to Alice, tokenId 1 goes to Bob, etc. If we deploy LabNFT on Base and open it to public minting, there is no guarantee that the same users mint in the same order. TokenId 0 on Base could go to Carol, giving Carol control of Alice's mainnet TBA on Base.

### Additional Complexity: Multisig Owners

LabNFT owners are almost always **multisigs** (e.g., Gnosis Safes), not EOAs. A multisig's address on Base is only usable if:
1. It was deployed via the **canonical Safe singleton factory** (deterministic CREATE2 — same address cross-chain)
2. The Safe is **actually deployed on Base** (the address may be correct but empty)

Safe addresses deployed via the canonical factory *are* deterministic cross-chain. An owner whose Safe doesn't yet exist on Base can deploy it there to claim access — the tokens are not lost, just temporarily inaccessible until the Safe is deployed.

---

## B. Architecture: Why Cross-Chain TBAs Require Coordinated Minting

### The Derivation Chain

```
tokenId → canonicalSalt → CREATE2 → TBA address → oclId
```

Every step is deterministic. If `tokenId N` is owned by the same address on both chains, the TBA address and oclId are identical. The entire identity system — DID registry, account modules, attestations — can reference the same oclId cross-chain.

### What Breaks Without Coordination

| Scenario | Result |
|----------|--------|
| TokenId 5 → Alice on mainnet, TokenId 5 → Bob on Base | Two different people control TBAs that share the same address. Identity split. |
| TokenId range 0–99 exists on mainnet, Base starts fresh at 0 | First 100 Base users collide with mainnet identities. |
| Admin replays mainnet state but misses some tokens | Gaps where TBAs exist on mainnet but not on Base. Not broken, but incomplete. |

### The Solution: Admin-Controlled Minting on Destination Chains

The admin needs the ability to:
1. **Mint specific tokenIds to specific addresses** — replay mainnet's `tokenId → owner` mapping
2. **Batch mint** — replay efficiently in a single transaction
3. **Advance the sequential counter** — ensure public mints on the destination chain start *after* all replayed tokenIds

These three capabilities are the V2 upgrade.

---

## C. V2 Upgrade: What Changes

V2 adds three new functions to LabNFT. No existing functions are modified. No existing state variables are altered.

### C.1 `adminMint(address to, uint256 tokenId)`

Mints a specific tokenId to a specific address. For replaying individual mainnet NFTs on a destination chain.

```solidity
/// @notice Admin-only mint of a specific tokenId to a specific address.
/// @dev Advances _nextTokenId past the minted tokenId if necessary to prevent future collisions.
/// @param to The recipient address.
/// @param tokenId The specific tokenId to mint.
function adminMint(address to, uint256 tokenId) external onlyRole(DEFAULT_ADMIN_ROLE) {
    _mint(to, tokenId);
    ++totalSupply;
    if (tokenId >= _nextTokenId) {
        _nextTokenId = tokenId + 1;
    }
    emit Mint(to, tokenId);
}
```

**Behavior:**
- Solady's `_mint` reverts with `TokenAlreadyExists()` if the tokenId is already minted.
- Solady's `_mint` reverts with `TransferToZeroAddress()` if `to` is `address(0)`.
- If the minted tokenId exceeds the current `_nextTokenId`, the counter advances to `tokenId + 1`. If below, the counter is unchanged.

### C.2 `adminBatchMint(address[] calldata recipients, uint256[] calldata tokenIds)`

Batch version for gas-efficient cross-chain replay.

```solidity
/// @notice Admin-only batch mint of specific tokenIds to specific addresses.
/// @dev Advances _nextTokenId past the highest minted tokenId. Reverts if array lengths differ.
/// @param recipients Ordered array of recipient addresses.
/// @param tokenIds Corresponding array of tokenIds to mint.
function adminBatchMint(address[] calldata recipients, uint256[] calldata tokenIds)
    external
    onlyRole(DEFAULT_ADMIN_ROLE)
{
    if (recipients.length != tokenIds.length) revert ArrayLengthMismatch();
    uint256 highestId = _nextTokenId;
    for (uint256 i; i < recipients.length; ++i) {
        _mint(recipients[i], tokenIds[i]);
        emit Mint(recipients[i], tokenIds[i]);
        if (tokenIds[i] >= highestId) {
            highestId = tokenIds[i] + 1;
        }
    }
    totalSupply += recipients.length;
    _nextTokenId = highestId;
}
```

**Behavior:**
- Atomic — if any mint fails (duplicate tokenId, zero address), the entire batch reverts.
- TokenIds do not need to be sequential or ordered.
- The admin controls batch size to stay within block gas limits. Large replays should be chunked across multiple transactions.

### C.3 `setNextTokenId(uint256 newNextTokenId)`

Advances the sequential mint counter to reserve or skip a tokenId range.

```solidity
/// @notice Advances the sequential mint counter to reserve or skip a tokenId range.
/// @dev Can only move forward, never backward. Useful for aligning with mainnet state before
///      opening public mints on a destination chain.
/// @param newNextTokenId The new value for the sequential counter.
function setNextTokenId(uint256 newNextTokenId) external onlyRole(DEFAULT_ADMIN_ROLE) {
    if (newNextTokenId < _nextTokenId) revert InvalidNextTokenId();
    _nextTokenId = newNextTokenId;
    emit NextTokenIdUpdated(newNextTokenId);
}
```

**Behavior:**
- Forward-only — cannot decrease the counter.
- Setting to the current value is a no-op (succeeds, emits event).
- Useful when the admin wants to reserve a range beyond what `adminBatchMint` already set (e.g., anticipating future mainnet mints before opening destination chain to public minting).

### C.4 New Errors and Events

| Error | Purpose |
|-------|---------|
| `ArrayLengthMismatch()` | `adminBatchMint` recipients/tokenIds length mismatch |
| `InvalidNextTokenId()` | `setNextTokenId` called with value less than current `_nextTokenId` |

| Event | Purpose |
|-------|---------|
| `NextTokenIdUpdated(uint256 indexed newNextTokenId)` | Emitted when admin advances the sequential counter |

The existing `Mint(address indexed to, uint256 indexed tokenId)` event is emitted for all admin mint paths — indexers and the backend can track admin mints using the same event.

### C.5 Counter Policy: Frontier Model

`_nextTokenId` always tracks `max(previousNextTokenId, highestMintedId + 1)`.

- **Admin mints above the counter** advance it. Example: counter is 2, admin mints tokenId 5 → counter becomes 6.
- **Admin mints below the counter** leave it unchanged. Example: counter is 10, admin mints tokenId 3 → counter stays 10.
- **Public mints** always consume and increment `_nextTokenId`. After admin-minting tokenId 5 (counter = 6), the next public mint gets tokenId 6.
- **Gaps are intentional.** Admin-minting tokenId 5 when counter was 0 creates a gap (tokenIds 0–4 are unminted). These can be filled later by admin mints or left empty. Public mints skip over them.

---

## D. Storage Layout Constraints

V2 must preserve the V1 storage layout exactly. New state variables may only be **appended** after existing ones.

### V1 Storage Layout

```
Inherited (computed/namespaced slots — no sequential collision):
  - Solady ERC721: keccak256-computed ownership/balance/approval slots
  - OZ Initializable: ERC-7201 namespaced slot (0xf0c57e16...)
  - OZ AccessControl: sequential mapping slots (role → members)
  - OZ UUPSUpgradeable: immutable __self (not in storage)

Sequential slots (LabNFT's own state):
  slot 0: derivationConfig   (IOclDerivationConfig)
  slot 1: _identityNotified  (mapping(uint256 => bool))
  slot 2: _nextTokenId       (uint256)
  slot 3: totalSupply        (uint256)
  slot 4: _baseTokenURI      (string)
```

### V2 Rules

1. **Do not reorder or remove any V1 state variables.**
2. **Do not insert new variables between existing ones.**
3. **Append new variables after `_baseTokenURI` (slot 5+).**
4. **Preserve the inheritance order:** `Initializable, ERC721, AccessControl, UUPSUpgradeable`.
5. **Do not add new base contracts between existing ones.** New inheritance (if any) must go after `UUPSUpgradeable`.

V2 as described here adds no new state variables — `adminMint`, `adminBatchMint`, and `setNextTokenId` all operate on existing V1 state (`_nextTokenId`, `totalSupply`). The new errors and events are part of the contract ABI, not storage.

---

## E. Operational Procedure: Deploying to a New Chain

### Prerequisites

1. V1 LabNFT is deployed on mainnet behind an ERC1967Proxy via CREATE2.
2. All infrastructure (ERC6551Registry, OnChainLabRouter, OclDerivationConfig, OnChainLabFactory) is deployed at the **same addresses** on the destination chain via CREATE2.
3. The LabNFT proxy on the destination chain is at the **same address** as mainnet (CREATE2).

### Step-by-Step

#### Step 1: Snapshot Mainnet State

Query mainnet for the current `tokenId → owner` mapping:

```
For each tokenId from 0 to labNft.nextTokenId() - 1:
  owner = labNft.ownerOf(tokenId)
  Record: (tokenId, owner)
```

This snapshot should be taken at a specific block number for consistency. If the project has an indexer or subgraph, the snapshot can be pulled from there instead.

#### Step 2: Deploy V1 on Destination Chain

Deploy the full infrastructure stack on the destination chain using CREATE2, ensuring all addresses match mainnet. The LabNFT proxy is initialized with the deployer as admin.

**Do not open public minting yet.**

#### Step 3: Upgrade to V2 on Destination Chain

Deploy the V2 LabNFT implementation on the destination chain. The admin (who has `UPGRADER_ROLE`) calls:

```solidity
labNftProxy.upgradeToAndCall(address(v2Implementation), "");
```

The proxy now has `adminMint`, `adminBatchMint`, and `setNextTokenId` available.

Note: V2 does not need to be deployed on mainnet unless mainnet also needs admin minting. The upgrade is per-chain.

#### Step 4: Replay Mainnet State via Admin Batch Mint

Using the snapshot from Step 1, call `adminBatchMint` in chunks:

```solidity
// Chunk 1: tokenIds 0–49
labNft.adminBatchMint(
    [owner_0, owner_1, ..., owner_49],
    [0, 1, ..., 49]
);

// Chunk 2: tokenIds 50–99
labNft.adminBatchMint(
    [owner_50, owner_51, ..., owner_99],
    [50, 51, ..., 99]
);

// Continue until all mainnet tokens are replayed.
```

Chunk size depends on gas limits. For ~100 mints per transaction, expect ~3–5M gas per chunk.

After the final batch, `_nextTokenId` will be `max(tokenId) + 1` automatically (frontier policy).

#### Step 5: Optionally Reserve a Buffer

If you expect more mints on mainnet before the destination chain goes live, reserve a buffer:

```solidity
// Mainnet currently has 100 tokens. Reserve up to 150 for future mainnet mints.
labNft.setNextTokenId(150);
```

This ensures destination chain public mints start at 150, leaving room for 50 more mainnet replays later.

#### Step 6: Create TBAs

Each NFT owner (or the factory on their behalf) calls `factory.createAccount(tokenId)` to deploy their TBA on the destination chain. Since all derivation inputs match mainnet, the TBA address is identical.

#### Step 7: Open Public Minting

Once the replay is complete and TBAs are created, public minting can be opened on the destination chain. New mints will get tokenIds starting from `_nextTokenId`.

**Important:** From this point, new mints on mainnet and the destination chain will produce **different** tokenIds (unless further coordination is implemented, e.g., via a cross-chain bridge or single-source-of-truth minting). This is acceptable if the chains are treated as independent for new mints, with only the initial state replayed.

### Ongoing Coordination (Optional, Future)

If ongoing cross-chain identity consistency is required (not just a one-time replay), the project would need one of:

1. **Single-source-of-truth minting:** Mint only on mainnet, bridge mint messages to destination chains.
2. **TokenId range partitioning:** Mainnet uses tokenIds 0–999999, Base uses 1000000+. No overlap.
3. **Cross-chain message bridge:** Relay mint events between chains to keep state in sync.

These are architectural decisions beyond the scope of the V2 upgrade and should be evaluated when the need arises.

---

## F. Security Considerations

### Access Control

All three V2 functions are gated by `onlyRole(DEFAULT_ADMIN_ROLE)`. Only the admin can replay state or advance the counter. Public users cannot influence tokenId assignment beyond sequential `mint()`.

### Duplicate Minting Protection

Solady's `_mint` reverts with `TokenAlreadyExists()` if a tokenId has already been minted. This prevents:
- Double-replaying the same tokenId in multiple batches
- Admin accidentally minting a tokenId that was already publicly minted
- Duplicate tokenIds within a single batch

### Atomicity

`adminBatchMint` is atomic — if any single mint in the batch fails, the entire transaction reverts. No partial replays. This simplifies error handling: either the full batch succeeds or nothing changes.

### Snapshot Staleness

If the mainnet snapshot is taken at block N but minting continues on mainnet, tokens minted after block N will not be replayed. This is expected — the admin can take a fresh snapshot and replay the delta. The `TokenAlreadyExists` guard prevents accidentally re-minting already-replayed tokens.

### Counter Manipulation

`setNextTokenId` is forward-only. The admin cannot decrease it, which would risk collisions with already-minted sequential tokens. Setting it into a range where tokens already exist (via admin mint) is allowed — the existing tokens remain, and public mints will skip to the counter value. This is by design (the counter tracks the sequential frontier, not "next unminted ID").

### Multisig Owner Safety

Minting to a multisig address that doesn't yet exist on the destination chain does not lose the token. The multisig owners can deploy their Safe on the destination chain at any time to claim access. The platform should notify users when they need to deploy their Safe on the new chain.

---

## G. Test Requirements for V2

When V2 is implemented, the following tests should be written. These follow the same conventions as V1 tests (red/green TDD, extend `OnChainLabTestBase` for integration, `Test` directly for unit).

### `adminMint()` — Unit Tests

| Test Name | Description |
|-----------|-------------|
| `test_AdminMint_MintsSpecificTokenId` | Admin mints tokenId 42. `ownerOf(42)` returns recipient. |
| `test_AdminMint_AdvancesNextTokenId` | `_nextTokenId` is 0, admin mints tokenId 5 → `nextTokenId()` is 6. |
| `test_AdminMint_DoesNotRegressNextTokenId` | `_nextTokenId` is 10, admin mints tokenId 3 → `nextTokenId()` stays 10. |
| `test_AdminMint_IncrementsTotalSupply` | `totalSupply` increments by 1. |
| `test_AdminMint_EmitsMintEvent` | Emits `Mint(to, tokenId)` with correct values. |
| `test_AdminMint_EmitsERC721TransferEvent` | Emits `Transfer(address(0), to, tokenId)`. |
| `test_RevertWhen_AdminMint_NonAdmin` | Reverts with `AccessControlUnauthorizedAccount`. |
| `test_RevertWhen_AdminMint_DuplicateTokenId` | Reverts with `TokenAlreadyExists()`. |
| `test_RevertWhen_AdminMint_ZeroAddress` | Reverts with `TransferToZeroAddress()`. |

### `adminBatchMint()` — Unit Tests

| Test Name | Description |
|-----------|-------------|
| `test_AdminBatchMint_MintsAllTokenIds` | Mints N tokens. `ownerOf(tokenIds[i])` returns `recipients[i]`. |
| `test_AdminBatchMint_AdvancesNextTokenId` | `nextTokenId()` is `max(tokenIds) + 1`. |
| `test_AdminBatchMint_DoesNotRegressNextTokenId` | All batch IDs below counter → counter unchanged. |
| `test_AdminBatchMint_IncrementsTotalSupply` | `totalSupply` increases by `recipients.length`. |
| `test_AdminBatchMint_EmitsMintEvents` | Emits `Mint` for each token in order. |
| `test_AdminBatchMint_EmptyArraysNoOp` | Empty arrays succeed, no state change. |
| `test_AdminBatchMint_NonSequentialTokenIds` | Can batch-mint non-contiguous IDs like [5, 100, 42]. |
| `test_RevertWhen_AdminBatchMint_ArrayLengthMismatch` | Reverts with `ArrayLengthMismatch()`. |
| `test_RevertWhen_AdminBatchMint_NonAdmin` | Reverts with `AccessControlUnauthorizedAccount`. |
| `test_RevertWhen_AdminBatchMint_DuplicateInBatch` | Reverts with `TokenAlreadyExists()`. Atomic — no tokens minted. |
| `test_RevertWhen_AdminBatchMint_AlreadyMinted` | Reverts if tokenId was previously minted via `mint()` or `adminMint()`. |

### `setNextTokenId()` — Unit Tests

| Test Name | Description |
|-----------|-------------|
| `test_SetNextTokenId_AdvancesCounter` | `nextTokenId()` reflects new value. Next `mint()` uses it. |
| `test_SetNextTokenId_SameValueNoOp` | Setting to current value succeeds, emits event. |
| `test_SetNextTokenId_EmitsEvent` | Emits `NextTokenIdUpdated(newNextTokenId)`. |
| `test_RevertWhen_SetNextTokenId_Decrease` | Reverts with `InvalidNextTokenId()`. |
| `test_RevertWhen_SetNextTokenId_NonAdmin` | Reverts with `AccessControlUnauthorizedAccount`. |

### Cross-Mint Interaction Tests

| Test Name | Description |
|-----------|-------------|
| `test_PublicMintThenAdminMint_AdvancesCounter` | Public mints 0, 1. Admin mints 5. `nextTokenId()` is 6. Next public mint is 6. |
| `test_AdminMintThenPublicMint_NoCollision` | Admin mints [0,1,2], `setNextTokenId(3)`, public mint returns 3. |
| `test_AdminBatchMintThenPublicMint_ContinuesFromHighest` | Batch [10,20,30] → `nextTokenId()` is 31, public mint is 31. |
| `test_AdminMintBelowCounter_PublicMintSkipsGap` | `setNextTokenId(10)`, admin mints 5, counter stays 10, public mint is 10. |

### Integration Tests

| Test Name | Description |
|-----------|-------------|
| `test_AdminMint_CompatibleWithFactoryCreateAccount` | Admin mints tokenId X. Owner calls `factory.createAccount(X)`. TBA created. |
| `test_AdminBatchMint_CompatibleWithFactoryCreateAccount` | Batch mint, each owner creates TBA. |
| `test_AdminMint_NotifyIdentityCreated_Works` | Admin mint → factory createAccount → `OclIdentityCreated` event from proxy. |

### Fuzz Tests

| Test Name | Description |
|-----------|-------------|
| `testFuzz_AdminMint_AnyTokenId(uint256 tokenId)` | Any tokenId can be admin-minted. `ownerOf` correct. |
| `testFuzz_AdminMint_NextTokenIdAlwaysAdvances(uint256 tokenId)` | `nextTokenId()` >= `tokenId + 1` after admin mint. |
| `testFuzz_SetNextTokenId_OnlyForward(uint256 current, uint256 next)` | Reverts when `next < current`, succeeds otherwise. |
| `testFuzz_MintSequence_NeverCollides(uint8 publicCount, uint8 adminCount)` | Interleave public + admin mints without collision. |

### Upgrade Tests

| Test Name | Description |
|-----------|-------------|
| `test_V2Upgrade_PreservesV1State` | Mint tokens + set base URI + set derivation config in V1. Upgrade to V2. All V1 state preserved. |
| `test_V2Upgrade_AdminMintAvailable` | After upgrade, `adminMint` is callable. |
| `test_V2Upgrade_V1FunctionsStillWork` | After upgrade, `mint`, `tokenURI`, `withdraw`, `setBaseURI` all work. |
