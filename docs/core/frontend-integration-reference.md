# Frontend Integration Reference

Complete reference for all data accessible to a frontend from the OnChainLabs smart contract system. Covers direct getters, indexed events, multi-step data flows, and the deployed contract topology.

**Date:** 2026-05-13

---

## Contract Topology

A frontend interacts with six deployed contract addresses. Understanding which contract holds which data is essential for knowing where to query.

```
┌─────────────────────────┐
│   OnChainLabFactory     │  Entry point: create accounts, batch reads
│   (one per chain)       │
└────────────┬────────────┘
             │ deploys / derives
             ▼
┌─────────────────────────┐     ┌─────────────────────────┐
│   LabNFT (ERC-721)      │◄───►│  OclDerivationConfig    │
│   (one per chain, UUPS) │     │  (one per chain)        │
└────────────┬────────────┘     └─────────────────────────┘
             │ one NFT = one account
             ▼
┌─────────────────────────┐
│   OnChainLab            │  Per-account: the smart account itself
│   (one per tokenId)     │  (ERC-6551 + ERC-4337 + ERC-7579)
└─────────────────────────┘

┌─────────────────────────┐     ┌─────────────────────────┐
│   ERC7484Registry       │     │  MoleculeOclDidRegistry │
│   (module attestation)  │     │  (DID identity, UUPS)   │
└─────────────────────────┘     └─────────────────────────┘
```

**Address discovery:** The factory's immutables and `getDerivationConfigDetails()` expose every other system address. A frontend only needs the factory address to bootstrap.

---

## 1. Account Discovery & Identity

### Direct Getters

| Data | Contract | Function | Params | Returns |
|------|----------|----------|--------|---------|
| Account address for a token | Factory | `accountOfToken(uint256 tokenId)` | tokenId | `address` |
| OclId for a token | Factory | `oclIdOfToken(uint256 tokenId)` | tokenId | `bytes32` |
| Batch account addresses | Factory | `accountsOfTokens(uint256[] tokenIds)` | tokenId array | `address[]` |
| Batch oclIds | Factory | `oclIdsOfTokens(uint256[] tokenIds)` | tokenId array | `bytes32[]` |
| Account's oclId (self-read) | OnChainLab | `oclId()` | — | `bytes32` |
| Token binding (chain, nft, tokenId) | OnChainLab | `token()` | — | `(uint256, address, uint256)` |
| Account impl ID / version | OnChainLab | `accountId()` | — | `string` (e.g. `"onchainlab.v0.0.1"`) |
| Account execution state counter | OnChainLab | `state()` | — | `uint256` |
| ERC-165 interface support | OnChainLab | `supportsInterface(bytes4)` | interfaceId | `bool` |

### Events for Indexing

| Event | Contract | Indexed Fields | When Emitted |
|-------|----------|---------------|--------------|
| `AccountProvisioned(tokenId, account, initiator, mintedInSameTx)` | Factory | tokenId, account, initiator | Every `createAccount` or `mintAndCreateAccount` |
| `ERC6551AccountCreated(account, implementation, salt, chainId, tokenContract, tokenId)` | ERC6551Registry | implementation, tokenContract, tokenId | Account proxy deployed |
| `OclIdentityCreated(account, oclId, tokenId, salt, canonicalChainId)` | LabNFT | account, oclId, tokenId | First account creation per tokenId |

### Multi-Step Flows

**"Get all accounts ever created"**
1. Index `AccountProvisioned` events from the Factory — each event gives you `(tokenId, account, initiator, mintedInSameTx)`
2. Alternatively, index `OclIdentityCreated` from LabNFT — gives `(account, oclId, tokenId)`
3. For current data on any account, call `factory.accountOfToken(tokenId)` or use the batch getter

**"Resolve an oclId to its account address and owner"**
1. The oclId encodes the account address in its lower 20 bytes (packed format: `[version(1B)][namespace(1B)][tokenId(10B)][address(20B)]`)
2. Parse the address directly from the oclId bytes, OR call `OnChainLab(account).oclId()` and confirm match
3. Call `OnChainLab(account).owner()` to get the current NFT owner

**"Bootstrap from factory address only"**
1. Call `factory.getDerivationConfigDetails()` → returns `(registry, router, labNft, canonicalChainId)` — now you have every system address
2. Call `factory.IMPLEMENTATION()`, `factory.BEACON()`, `factory.ERC7484_REGISTRY()` for infrastructure addresses
3. Read `labNft.totalSupply()` and `labNft.nextTokenId()` to know the token range
4. Call `factory.accountsOfTokens([0, 1, 2, ...])` to batch-resolve all accounts

---

## 2. Ownership & Signing

### Direct Getters

| Data | Contract | Function | Params | Returns |
|------|----------|----------|--------|---------|
| Current account owner | OnChainLab | `owner()` | — | `address` (queries NFT ownerOf; reverts `WrongChain` if invoked on a non-canonical chain — see Common Errors) |
| Current authorized signer | OnChainLab | `signer()` | — | `address` (same as owner) |
| Is address a valid signer? | OnChainLab | `isValidSigner(address, bytes)` | signer, context | `bytes4` magic value |
| ERC-1271 signature validation | OnChainLab | `isValidSignature(bytes32, bytes)` | hash, signature | `bytes4` — `0x1626ba7e` valid, `0xffffffff` invalid, `0x77390001` if ERC-7739 format detected but invalid (see signing flow below) |
| EIP-712 domain separator | OnChainLab | `DOMAIN_SEPARATOR()` | — | `bytes32` (canonical separator encoding chainId + verifyingContract + name + version — used by off-chain signers for the ECDSA-fallback path of `isValidSignature`) |
| NFT owner (direct) | LabNFT | `ownerOf(uint256)` | tokenId | `address` (ERC-721 standard) |
| NFT balance | LabNFT | `balanceOf(address)` | owner | `uint256` (ERC-721 standard) |

### Events for Indexing

Ownership changes are tracked via standard ERC-721 `Transfer(from, to, tokenId)` events on the LabNFT contract. When the NFT transfers, the account's `owner()` return value changes automatically — no OCL-specific event needed.

### Multi-Step Flows

**"Who owns account X?"**
1. Call `OnChainLab(account).token()` → get `(chainId, tokenContract, tokenId)`
2. Call `IERC721(tokenContract).ownerOf(tokenId)` → owner address
3. Shortcut: just call `OnChainLab(account).owner()` which does steps 1-2 internally

**"What accounts does address X own?"**
1. Index ERC-721 `Transfer` events on LabNFT to build an ownership map
2. For each tokenId owned by X, call `factory.accountOfToken(tokenId)` to get the account address
3. Or batch: collect all tokenIds → call `factory.accountsOfTokens(tokenIds)`

---

## 3. NFT Metadata & Supply

### Direct Getters

| Data | Contract | Function | Params | Returns |
|------|----------|----------|--------|---------|
| Total minted supply | LabNFT | `totalSupply()` | — | `uint256` |
| Next token ID to be minted | LabNFT | `nextTokenId()` | — | `uint256` |
| Token metadata URI | LabNFT | `tokenURI(uint256)` | tokenId | `string` |
| Collection name | LabNFT | `name()` | — | `string` (`"LabNFT"`) |
| Collection symbol | LabNFT | `symbol()` | — | `string` (`"LAB"`) |
| Account address for token | LabNFT | `accountOf(uint256)` | tokenId | `address` |
| OclId for token | LabNFT | `oclIdOf(uint256)` | tokenId | `bytes32` |
| Derivation config address | LabNFT | `derivationConfig()` | — | `IOclDerivationConfig` |

### Events for Indexing

| Event | Contract | Indexed Fields | When Emitted |
|-------|----------|---------------|--------------|
| `Mint(to, tokenId)` | LabNFT | to, tokenId | Every mint |
| `Transfer(from, to, tokenId)` | LabNFT | from, to, tokenId | Every transfer (ERC-721 standard) |
| `BaseURIUpdated(newBaseURI)` | LabNFT | — | Admin updates metadata base URI |
| `DerivationConfigUpdated(config)` | LabNFT | config | One-time config binding |
| `Withdrawn(to, amount)` | LabNFT | to | Admin withdraws ETH from contract |

---

## 4. DID Identity

### Direct Getters

| Data | Contract | Function | Params | Returns |
|------|----------|----------|--------|---------|
| Active DID string | DID Registry | `getActiveDid(bytes32, bytes32, bytes32)` | oclId, provider, subject | `string` |
| Active DID hash | DID Registry | `activeDidHash(bytes32, bytes32, bytes32)` | oclId, provider, subject | `bytes32` (public mapping) |
| Full DID record | DID Registry | `didRecord(bytes32, bytes32, bytes32, bytes32)` | oclId, provider, subject, didHash | `DidLinkRecord` struct |
| Lineage version counter | DID Registry | `didVersionCounter(bytes32, bytes32, bytes32)` | oclId, provider, subject | `uint64` (monotonic, strictly increasing across the lineage; latest value matches the active record's `version`) |
| Verifier for (provider, subject) | DID Registry | `verifier(bytes32, bytes32)` | provider, subject | `IDidVerifier` (public mapping) |
| Was request ID consumed? | DID Registry | `usedRequestId(bytes32, bytes32, bytes32, bytes32)` | oclId, provider, subject, requestId | `bool` (replay protection is scoped per `(oclId, provider, subject)` tuple — the same `requestId` can be reused across different tuples) |
| Registry derivation config | DID Registry | `derivationConfig()` | — | `IOclDerivationConfig` |

The `DidLinkRecord` struct returned by `didRecord()`:
```
{
  string did;              // The DID string
  bool active;             // Whether this DID is currently active
  uint64 version;          // Unique version within this (oclId, provider, subject) lineage; strictly increasing per transition. Matches `didVersionCounter` at the time of this record's activation.
  uint64 updatedAt;        // Timestamp of last update
  VerificationTier tier;   // ONCHAIN_VERIFIED or CO_ATTESTED
  bytes32 proofHash;       // keccak256 of the proof bytes
  uint256 proofBlockNumber; // Block number when linked
}
```

### Events for Indexing

| Event | Contract | Indexed Fields | When Emitted |
|-------|----------|---------------|--------------|
| `DidLinked(oclId, provider, subject, did, didHash, version, tier, requestHash, proof, attestations)` | DID Registry | oclId, provider | New DID linked or re-linked |
| `DidDeactivated(oclId, provider, subject, didHash, version, requestId)` | DID Registry | oclId, provider, subject | Previous DID deactivated during rotation |
| `VerifierSet(provider, subject, verifier)` | DID Registry | provider, subject | Verifier configured for a (provider, subject) pair |
| `RelayerUpdated(oldRelayer, newRelayer)` | DID Registry | oldRelayer, newRelayer | Relayer address rotated |
| `DerivationConfigSet(derivationConfig)` | DID Registry | derivationConfig | One-time config binding |

### Multi-Step Flows

**"List all DIDs for an account"**
1. Get the account's oclId: call `OnChainLab(account).oclId()` → `bytes32 oclId`
2. Index all `DidLinked` events filtered by `oclId` — each gives a `(provider, subject, did, version, tier)` tuple
3. For each unique `(provider, subject)`, call `didRegistry.getActiveDid(oclId, provider, subject)` to confirm current state
4. An empty string return means the DID was deactivated and not replaced

**"Get the full history of a specific DID slot"**
1. Know the `(oclId, provider, subject)` tuple
2. Index all `DidLinked` events for that `(oclId, provider)` pair → collect all `didHash` values emitted for your `subject`
3. For each `didHash`, call `didRegistry.didRecord(oclId, provider, subject, didHash)` → full version history with timestamps, tiers, and proof hashes

**"Check if a specific account has a verified DID"**
1. Call `OnChainLab(account).oclId()` → `oclId`
2. Call `didRegistry.getActiveDid(oclId, provider, subject)` with the known provider/subject keys
3. If non-empty, the account has an active DID. For tier info, get the `didHash` from `didRegistry.activeDidHash(oclId, provider, subject)` then read `didRegistry.didRecord(oclId, provider, subject, didHash).tier`

---

## 5. Module System (Executors & Fallbacks)

### Direct Getters

| Data | Contract | Function | Params | Returns |
|------|----------|----------|--------|---------|
| Is module installed? | OnChainLab | `isModuleInstalled(uint256, address, bytes)` | moduleType, module, context | `bool` (supports moduleType `1` (validator), `2` (executor), and `3` (fallback)) |
| Executor install status | OnChainLab | `executorConfig(IExecutor)` | executor address | `ExecutorConfig { bool installed, address ownerAtInstall }` |
| Fallback selector config | OnChainLab | `selectorConfig(bytes4)` | selector | `SelectorConfig { address module, CallType, CallerPolicy }` |
| Supports module type? | OnChainLab | `supportsModule(uint256)` | moduleTypeId | `bool` |
| Supports execution mode? | OnChainLab | `supportsExecutionMode(ExecMode)` | encoded mode | `bool` |

**Module type constants:**
- `1` = Validator
- `2` = Executor
- `3` = Fallback

**Note on checking fallback installation:** `isModuleInstalled(3, moduleAddr, selectorBytes)` requires passing the 4-byte selector as `additionalContext`. It returns true if that selector routes to the given module.

**Note on executor owner-binding:** Each executor is installed with `ownerAtInstall` set to the account's owner at install time. If the bound NFT is later transferred, executor dispatch is automatically gated off until the new owner re-installs (or refreshes) the executor — `executorConfig(executor).ownerAtInstall` will not match `signer()`, so calls revert with `ExecutorOwnerMismatch`.

### Events for Indexing

| Event | Contract | Indexed Fields | When Emitted |
|-------|----------|---------------|--------------|
| `ModuleInstalled(moduleTypeId, module)` | OnChainLab | — | Module installed (executor, fallback, or validator) |
| `ModuleUninstalled(moduleTypeId, module)` | OnChainLab | — | Module uninstalled |
| `FallbackSelectorInstalled(selector, module, callType, callerPolicy)` | OnChainLab* | selector, module | Fallback selector bound to module |
| `FallbackSelectorUninstalled(selector, module)` | OnChainLab* | selector, module | Fallback selector unbound |
| `ModuleUninstallResult(module, result)` | OnChainLab* | — | Result of module's `onUninstall` callback |
| `TryExecuteUnsuccessful(batchIndex, result)` | OnChainLab* | — | Execution failed in TRY mode |

*These events are emitted from within the OnChainLab account context (from inherited managers/libraries), so they appear on the account's address in logs.

### Multi-Step Flows

**"List all installed modules on an account"**
1. Index `ModuleInstalled` and `ModuleUninstalled` events on the account address
2. Build a set: add on `ModuleInstalled`, remove on `ModuleUninstalled`
3. For each module still in the set, optionally call `account.isModuleInstalled(type, module, context)` to confirm current state

**"What function selectors does account X support via fallback?"**
1. Index `FallbackSelectorInstalled` and `FallbackSelectorUninstalled` events on the account address
2. Build a map of `selector → { module, callType, callerPolicy }`
3. Or, if you know the selector, call `account.selectorConfig(selector)` directly — returns `(address(0), ...)` if not installed

---

## 6. Module Attestation Registry

### Direct Getters

| Data | Contract | Function | Params | Returns |
|------|----------|----------|--------|---------|
| Full attestation record | ERC7484Registry | `getAttestation(address, address)` | module, attester | `AttestationRecord` struct |
| Account's trusted attesters | ERC7484Registry | `getAttesterConfig(address)` | account | `(address[] attesters, uint256 threshold)` |
| Is module attested? (non-reverting) | ERC7484Registry | `isAttested(address, address[], uint256)` | module, attesters, threshold | `bool` |
| Check attestation (reverting) | ERC7484Registry | `check(address)` | module | reverts if not attested by caller's config |
| Check attestation for account | ERC7484Registry | `checkForAccount(address, address)` | account, module | reverts if not attested by account's config |
| Check with explicit attesters | ERC7484Registry | `check(address, address[], uint256)` | module, attesters, threshold | reverts if insufficient attestations |
| Check with type + attesters | ERC7484Registry | `check(address, uint256, address[], uint256)` | module, type, attesters, threshold | also validates moduleType |
| Account's module registry ref | OnChainLab | `registry()` | — | `IERC7484Registry` address |

The `AttestationRecord` struct returned by `getAttestation()`:
```
{
  uint48 createdAt;        // Timestamp when attested
  uint48 expirationTime;   // Timestamp when attestation expires (0 = never)
  uint48 revocationTime;   // Timestamp when revoked (0 = not revoked)
  address attester;        // Who attested
  uint256 moduleType;      // Module type (2=executor, 3=fallback)
  bytes attestationData;   // Arbitrary data attached by attester
}
```

### Events for Indexing

| Event | Contract | Indexed Fields | When Emitted |
|-------|----------|---------------|--------------|
| `ModuleAttested(module, attester, moduleType, expirationTime)` | ERC7484Registry | module, attester, moduleType | Module attested |
| `ModuleRevoked(module, attester, revocationTime)` | ERC7484Registry | module, attester | Attestation revoked |
| `AttesterTrustConfigured(account, threshold, attesters)` | ERC7484Registry | account | Account sets trusted attesters |

### Multi-Step Flows

**"Show all attested modules"**
1. Index `ModuleAttested` events from the registry contract
2. For each, check if it's still valid: call `registry.getAttestation(module, attester)` and verify `revocationTime == 0` and `expirationTime == 0 || expirationTime > now`
3. Or, index both `ModuleAttested` and `ModuleRevoked` to maintain an active set

**"Is module X safe to install on account Y?"**
1. Call `registry.getAttesterConfig(accountAddress)` → get the account's trusted `(attesters[], threshold)`
2. Call `registry.isAttested(module, attesters, threshold)` → `true`/`false`
3. Or use the reverting version: `registry.checkForAccount(accountAddress, module)` — reverts if not attested

**"Show an account's trust configuration"**
1. Call `registry.getAttesterConfig(accountAddress)` → `(attesters[], threshold)`
2. If empty/zero: the account hasn't configured attesters (default state after initialization — the factory sets this during `initialize()`)

---

## 7. Validation

### Direct Getters

| Data | Contract | Function | Params | Returns |
|------|----------|----------|--------|---------|
| Root validator ID | OnChainLab | `rootValidator()` | — | `ValidationId` (bytes21) |
| Validator initialized for account? | RootValidator | `isInitialized(address)` | smartAccount | `bool` |
| Validator's stored account ref | RootValidator | `ecdsaValidatorStorage(address)` | account address | `EcdsaValidatorStorage { address payable onchainlab }` |

### Events for Indexing

| Event | Contract | Indexed Fields | When Emitted |
|-------|----------|---------------|--------------|
| `RootValidatorRegistered(onchainlab)` | RootValidator | onchainlab | Validator installed on an account |
| `RootValidatorUnregistered(onchainlab)` | RootValidator | onchainlab | Validator removed from an account |

### Multi-Step Flows

**"Is this account's validator still valid?"**
1. Call `account.rootValidator()` → `ValidationId` (encodes type + validator address)
2. Extract the validator address from the lower 20 bytes
3. Call `RootValidator(validatorAddr).isInitialized(accountAddress)` → `true` if active

---

## 8. System Configuration & Infrastructure

### Direct Getters

| Data | Contract | Function | Params | Returns |
|------|----------|----------|--------|---------|
| **Factory immutables** | | | | |
| Implementation address | Factory | `IMPLEMENTATION()` | — | `address` |
| Router address | Factory | `ROUTER()` | — | `address` |
| Beacon address | Factory | `BEACON()` | — | `address` |
| Module registry address | Factory | `ERC7484_REGISTRY()` | — | `address` |
| Molecule attestor address | Factory | `MOLECULE_REGISTRY_ATTESTOR()` | — | `address` |
| Factory configurator | Factory | `FACTORY_CONFIGURATOR()` | — | `address` |
| Derivation config ref | Factory | `derivationConfig()` | — | `IOclDerivationConfig` |
| All config details (convenience) | Factory | `getDerivationConfigDetails()` | — | `(registry, router, labNft, chainId)` |
| **Derivation config** | | | | |
| ERC-6551 registry | OclDerivationConfig | `REGISTRY()` | — | `address` |
| Router | OclDerivationConfig | `ROUTER()` | — | `address` |
| LabNFT contract | OclDerivationConfig | `LAB_NFT()` | — | `address` |
| Canonical chain ID | OclDerivationConfig | `CANONICAL_CHAIN_ID()` | — | `uint256` |
| Authorized factory | OclDerivationConfig | `factory()` | — | `address` |
| Canonical account for token | OclDerivationConfig | `accountOf(uint256)` | tokenId | `address` |
| **Account immutables** | | | | |
| Factory that deployed account | OnChainLab | `FACTORY()` | — | `address` |
| Default root validator ID | OnChainLab | `DEFAULT_ROOT_VALIDATOR()` | — | `ValidationId` |
| EntryPoint address | OnChainLab | `ENTRYPOINT()` | — | `IEntryPoint` |
| **Beacon/Router** | | | | |
| Current implementation | Router | `implementation()` | — | `address` |
| Beacon reference | Router | `beacon()` | — | `address` |
| **Verifier config** | | | | |
| Kamu attester address | OdfCoAttestVerifier | `kamuAttester()` | — | `address` |
| Molecule attester address | OdfCoAttestVerifier | `moleculeAttester()` | — | `address` |
| Verifier policy ID | OdfCoAttestVerifier | `VERIFIER_ID()` | — | `bytes32` |

### Events for Indexing

| Event | Contract | Indexed Fields | When Emitted |
|-------|----------|---------------|--------------|
| `DerivationConfigBound(config, configurator)` | Factory | config, configurator | Factory bound to derivation config (one-time) |
| `FactoryUpdated(factory)` | OclDerivationConfig | factory | Factory address set on config |
| `RegistryConfigured(registry)` | OnChainLab* | registry | Account's module registry set during init |
| `KamuAttesterUpdated(old, new)` | OdfCoAttestVerifier | old, new | Kamu attester rotated |
| `MoleculeAttesterUpdated(old, new)` | OdfCoAttestVerifier | old, new | Molecule attester rotated |

---

## 9. Account Balances & Withdrawals

### Direct Getters

| Data | Contract | Function | Params | Returns |
|------|----------|----------|--------|---------|
| Account ETH balance | — | `address(account).balance` | — | `uint256` (native RPC) |
| EntryPoint deposit info | EntryPoint | `getDepositInfo(address)` | account | `DepositInfo` struct |
| EntryPoint balance | EntryPoint | `balanceOf(address)` | account | `uint256` |

### User-Facing Write Functions

All three are callable only by the account owner (signer) or the EntryPoint. They all revert with `NotInitialized` if the account has not yet been initialized.

| Function | Contract | Params | Behavior |
|----------|----------|--------|----------|
| `withdraw(address to, uint256 amount)` | OnChainLab | recipient, wei amount | Sends ETH from the account's native balance to `to`. Emits `WithdrawExecuted(to, amount)`. |
| `depositToEntryPoint()` (payable) | OnChainLab | — (value attached as `msg.value`) | Forwards `msg.value` into the EntryPoint as a deposit credit for this account. Emits `EntryPointDepositExecuted(amount)`. |
| `withdrawFromEntryPoint(address payable to, uint256 amount)` | OnChainLab | recipient, wei amount | Pulls `amount` out of the account's EntryPoint deposit and sends it to `to`. Emits `EntryPointWithdrawExecuted(to, amount)`. |

### Events for Indexing

| Event | Contract | Indexed Fields | When Emitted |
|-------|----------|---------------|--------------|
| `WithdrawExecuted(to, amount)` | OnChainLab | to | Account owner withdraws ETH from the account's native balance |
| `EntryPointDepositExecuted(amount)` | OnChainLab | — | Account owner tops up the account's EntryPoint deposit |
| `EntryPointWithdrawExecuted(to, amount)` | OnChainLab | to | Account owner pulls ETH from the account's EntryPoint deposit |

### Multi-Step Flows

**"Show account's ETH balance and deposit"**
1. Read native balance: `provider.getBalance(accountAddress)`
2. Read EntryPoint deposit: `entryPoint.getDepositInfo(accountAddress)` → includes deposit amount, stake, unstake delay

**"Show an account's full ETH outflow history"**
1. Native withdrawals: index `WithdrawExecuted` on the account address
2. EntryPoint deposits made by the account: index `EntryPointDepositExecuted` on the account address
3. EntryPoint withdrawals to external recipients: index `EntryPointWithdrawExecuted` on the account address
4. For deposit/balance reconciliation, combine these with EntryPoint's own `Deposited` / `Withdrawn` events filtered by `account == accountAddress`

---

## 10. ERC-4337 UserOperation Data

These events come from the EntryPoint contract (external to OCL, but relevant for frontend UX).

| Event | Contract | Indexed Fields | When Emitted |
|-------|----------|---------------|--------------|
| `UserOperationEvent(userOpHash, sender, paymaster, nonce, success, gasCost, gasUsed)` | EntryPoint | userOpHash, sender, paymaster | Every UserOp executed |
| `AccountDeployed(userOpHash, sender, factory, paymaster)` | EntryPoint | userOpHash, sender | Account deployed via UserOp |
| `UserOperationRevertReason(userOpHash, sender, nonce, revertReason)` | EntryPoint | userOpHash, sender | UserOp execution reverted |

### Multi-Step Flows

**"Show transaction history for an account"**
1. Index `UserOperationEvent` events filtered by `sender == accountAddress`
2. Each gives the `userOpHash`, success status, gas costs
3. For failed operations, cross-reference `UserOperationRevertReason` for the revert data
4. For the full calldata, look up the original `PackedUserOperation` from the bundler/mempool or decode from the `handleOps` transaction input

---

## Complete Event Reference

Every event in the system, which contract emits it, and what frontend concern it serves.

| Event | Emitted By | Frontend Use |
|-------|-----------|-------------|
| `AccountProvisioned` | Factory | Account creation feed, linking tokenId→account→initiator |
| `DerivationConfigBound` | Factory | System setup tracking |
| `Mint` | LabNFT | NFT minting feed |
| `OclIdentityCreated` | LabNFT | Identity creation, oclId discovery |
| `DerivationConfigUpdated` | LabNFT | Config tracking |
| `BaseURIUpdated` | LabNFT | Metadata refresh trigger |
| `Withdrawn` (LabNFT) | LabNFT | Admin withdrawal tracking |
| `ERC6551AccountCreated` | ERC6551Registry | Low-level account deployment tracking |
| `Transfer` (ERC-721) | LabNFT | Ownership changes |
| `ModuleInstalled` | OnChainLab | Module lifecycle |
| `ModuleUninstalled` | OnChainLab | Module lifecycle |
| `FallbackSelectorInstalled` | OnChainLab | Selector-level module routing |
| `FallbackSelectorUninstalled` | OnChainLab | Selector-level module routing |
| `WithdrawExecuted` | OnChainLab | Account ETH outflow tracking |
| `EntryPointDepositExecuted` | OnChainLab | Account EntryPoint deposit top-up |
| `EntryPointWithdrawExecuted` | OnChainLab | Account EntryPoint deposit withdrawal |
| `RegistryConfigured` | OnChainLab | Account initialization |
| `TryExecuteUnsuccessful` | OnChainLab | Failed try-executions |
| `ModuleUninstallResult` | OnChainLab | Module cleanup status |
| `RootValidatorRegistered` | RootValidator | Validator linked to account |
| `RootValidatorUnregistered` | RootValidator | Validator unlinked from account |
| `ModuleAttested` | ERC7484Registry | Module trust tracking |
| `ModuleRevoked` | ERC7484Registry | Attestation revocation |
| `AttesterTrustConfigured` | ERC7484Registry | Account trust policy |
| `DidLinked` | DID Registry | DID linking |
| `DidDeactivated` | DID Registry | DID rotation/deactivation |
| `VerifierSet` | DID Registry | Verifier config |
| `RelayerUpdated` | DID Registry | Relayer rotation |
| `DerivationConfigSet` | DID Registry | Config binding |
| `FactoryUpdated` | OclDerivationConfig | Factory binding |
| `KamuAttesterUpdated` | OdfCoAttestVerifier | Attester rotation |
| `MoleculeAttesterUpdated` | OdfCoAttestVerifier | Attester rotation |
| `UserOperationEvent` | EntryPoint | Transaction history |
| `AccountDeployed` | EntryPoint | Account deployment via AA |

---

## Common Errors

User-facing reverts a frontend will encounter when calling account or NFT functions, with the conditions that trigger them and how to surface them in UI.

| Error | Source | Triggered When | Frontend Handling |
|-------|--------|---------------|-------------------|
| `NotInitialized()` | OnChainLab | State-mutating function called on an account whose proxy exists but `initialize()` has not yet run. | Treat the account as "not deployed yet"; prompt the user (or your relayer) to call `factory.createAccount(tokenId)` first. |
| `WrongChain(uint256 actual, uint256 expected)` | OnChainLab | `owner()`, `signer()`, signature validation, or any owner-gated function called on a chain that is not the NFT's canonical chain (the chain where the bound NFT lives). | Check `account.token()` → `chainId` and prompt the user to switch networks. The error itself carries both values for diagnostics. |
| `DirectCallNotAllowed()` | OnChainLab | An installed executor or fallback module is invoked directly by an EOA / EntryPoint instead of being dispatched through the account's `execute*` / fallback path. | Always route module interactions through the account; never call the module address directly. |
| `ExecutorOwnerMismatch()` | OnChainLab | An installed executor attempts to dispatch after the bound NFT has been transferred to a new owner (executor's `ownerAtInstall` no longer matches the current signer). | Surface as "executor needs to be re-installed by the new owner". The new owner must uninstall and reinstall (or refresh) the executor. |
| `UnsupportedCallType()` | OnChainLab | A UserOperation or `execute` call specifies a `CallType` that the account does not support. | Validate `account.supportsExecutionMode(mode)` client-side before submitting. |
| `TransferToBoundAccountForbidden(uint256 tokenId, address boundAccount)` | LabNFT | An ERC-721 transfer would deliver the NFT to its own token-bound account (which would orphan it). | Block the transfer in the UI before submission; the bound account address is computable from `factory.accountOfToken(tokenId)`. |

**ERC-1271 signature validation return values:**

`isValidSignature(bytes32, bytes)` does not revert on bad signatures — it returns a magic value instead. The values to check for:

| Return value | Meaning |
|--------------|---------|
| `0x1626ba7e` | Valid signature (ERC-1271 standard `MAGICVALUE`) |
| `0xffffffff` | Invalid signature |
| `0x77390001` | The signature parsed as ERC-7739 nested format but failed nested-domain validation — treat as invalid |

---

## OclId Format Reference

The `bytes32` oclId is a packed identifier with this layout:

```
Byte:  [0]      [1]         [2-11]        [12-31]
Field: version  namespace   tokenId(10B)  address(20B)
```

- **version:** `0x01` for v1
- **namespace:** `0x01` for EVM
- **tokenId:** 80-bit unsigned integer (supports up to ~1.2 × 10²⁴ tokens)
- **address:** The ERC-6551 token-bound account address

To parse client-side:
```typescript
const version = (BigInt(oclId) >> 248n) & 0xFFn;
const namespace = (BigInt(oclId) >> 240n) & 0xFFn;
const tokenId = (BigInt(oclId) >> 160n) & ((1n << 80n) - 1n);
const account = '0x' + oclId.slice(-40);
```

---

## Interface ABIs for Frontend

Every contract has a dedicated interface that defines its public API. Use these for ABI generation:

| Contract | Interface File | Key Functions |
|----------|---------------|---------------|
| OnChainLab | `IOnChainLab.sol` + `IERC7579Account.sol` + `IERC6551Account.sol` | Combined: all OCL-specific + modular account + token-bound |
| OnChainLabFactory | `IOnChainLabFactory.sol` | Account creation, batch getters, config |
| LabNFT | `ILabNFT.sol` | Minting, metadata, identity, supply |
| MoleculeOclDidRegistry | `IMoleculeOclDidRegistry.sol` | DID linking, querying, admin |
| ERC7484Registry | `IERC7484Registry.sol` | Attestation, trust config, getters |
| OclDerivationConfig | `IOclDerivationConfig.sol` | Deterministic derivation reads |
| RootValidator | `IERC7579Modules.sol` (IValidator) | Validation, signature checking |
| EntryPoint | `IEntryPoint.sol` | UserOp submission, nonce/deposit reads |
