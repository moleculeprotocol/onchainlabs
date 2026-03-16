> **SUPERSEDED** — This specification has been replaced by [OCL Identity Specification v2.0](ocl-id-spec-v2.md) (structured packed layout). Refer to v2.0 for all new implementation and integration work.

# OCL Identity Specification v1.0

## 1. Scope and Status

This document defines the production identity model for OCL.

It is normative for:

- smart contract engineers,
- backend and data-platform engineers,
- indexer developers,
- protocol auditors.

Normative keywords **MUST**, **MUST NOT**, **SHOULD**, and **MAY** are interpreted as described in RFC 2119.

## 2. High-Level Overview (Non-Normative)

OCL has one identity value: `oclId`.

That identity is derived directly from the canonical account primitive of the ecosystem (for example ERC-6551 TBA address on EVM, account pubkey on Solana). There is no second identity layer and no registration step.

The same canonical EVM account value produces the same `oclId` on any EVM chain. Chain-specific data such as account balances are stored in offchain systems separately under `(oclId, chainNamespace)`.

In short:

- identity = account-rooted and ecosystem-scoped,
- state = chain-local and keyed by `(oclId, chainNamespace)`.

## 3. Terminology

- `oclId`: the only canonical OCL identity. Onchain type is `bytes32`. Offchain format is lowercase `0x`-prefixed 64-hex string.
- canonical account primitive: the ecosystem-native account value from which identity is derived.
  - EVM: ERC-6551 token-bound account address (20 bytes).
  - SVM: Solana account public key (32 bytes).
- ecosystem namespace: lowercase identifier for derivation domain (for example `evm`, `svm`).
- chain namespace: chain identifier used for partitioning chain-local state in offchain systems (for example eip155:1, eip155:8453, solana:mainnet). It is not part of identity derivation.

## 4. Core Identity Rules

### 4.1 Identity Primitive

- `oclId` is the **only canonical OCL identity**.
- `oclId` is immutable once derived.
- No secondary identity abstraction exists in this specification.

### 4.2 Ecosystem Scope

- OCL identity is ecosystem-scoped, not chain-scoped.
- Chain namespace MUST NOT be included in identity derivation.

Plain-language rationale:

- Identity answers "which account-owned OCL is this?"
- Chain namespace answers "where is chain-local state stored or observed?"
- Keeping these concerns separate prevents accidental identity fragmentation across chains.

## 5. Derivation Domain and Versioning

`ocl:1` is the identity derivation domain separator, not the broader protocol version.

- `ocl:1` MUST change only if the derivation algorithm changes.
- Protocol upgrades alone MUST NOT change `ocl:1`.
- A future `ocl:2` defines a separate identity universe.

## 6. Normative Derivation Algorithms

Identity MUST be derived from the canonical account primitive for the ecosystem.

### 6.1 General Form

`oclId = keccak256("ocl:1|" + ecosystemNamespace + "|" + accountPrimitiveCanonicalBytes)`

Where:

- `ecosystemNamespace` is lowercase ASCII (for example `evm`, `svm`).
- `accountPrimitiveCanonicalBytes` is canonical bytes for that ecosystem account primitive.

### 6.2 EVM (ERC-6551 TBA)

`oclId = keccak256( UTF8("ocl:1|evm|") || tbaAddress20Bytes )`

Normative requirements:

- The TBA address is the canonical onchain representation of an EVM OCL.
- Input MAY be received as any valid hex address string.
- Implementations MUST parse to raw 20-byte address bytes before hashing.
- Hash input MUST use raw 20-byte address bytes (not ASCII address string bytes).
- Solidity implementations MUST use:
  - `keccak256(abi.encodePacked("ocl:1|evm|", bytes20(tba)))`
- Solidity implementations MUST NOT use `abi.encode` for this derivation step.
- EIP-55 validation SHOULD be performed at API boundaries for safety and operator ergonomics.

### 6.3 Solana (SVM)

`oclId = keccak256( UTF8("ocl:1|svm|") || solanaPubkey32Bytes )`

Normative requirements:

- Input MUST be a valid base58 public key string that decodes to exactly 32 bytes.
- Implementations MUST base58-decode to raw 32-byte pubkey bytes before hashing.
- Hash input MUST use raw 32-byte pubkey bytes (not base58 ASCII string bytes).

### 6.4 Cross-Chain EVM Consequence

Multiple deployments across EVM chains resolve to the same `oclId` only if they resolve to the same canonical TBA address.

This requires deterministic deployment inputs to remain identical across those chains (see Section 12). Chain namespace is excluded from identity derivation and does not affect this property.

## 7. Canonicalization and Encoding Requirements

This section is mandatory for cross-language reproducibility.

### 7.1 Text and Delimiters

- Text segments (`"ocl:1"`, namespace, delimiter `"|"`) MUST be UTF-8 encoded.
- The literal `ocl:1` MUST be ASCII bytes `0x6f 0x63 0x6c 0x3a 0x31` and MUST NOT use UTF-16 or other wide-character encodings.
- For EVM derivation, `ocl:1|evm|` MUST be exact ASCII bytes `0x6f636c3a317c65766d7c`.
- Concatenation format is exact: `ocl:1|<ecosystemNamespace>|<accountPrimitiveBytes>`.
- There MUST be no trailing delimiter.
- There MUST be no whitespace in derivation preimages.

### 7.2 `ecosystemNamespace`

- MUST be lowercase ASCII.
- MUST match `^[a-z0-9][a-z0-9-]{0,31}$`.
- Current registry:
  - `evm`
  - `svm`

### 7.3 EVM Address Canonicalization

- Accepted API forms MAY include lowercase or mixed-case `0x`-prefixed addresses.
- Implementations MUST:
  1. validate as a 20-byte EVM address,
  2. parse to raw 20-byte bytes,
  3. hash raw bytes with prefix `UTF8("ocl:1|evm|")`.
- String case MUST NOT affect `oclId` once parsed to bytes.

### 7.4 Solana Pubkey Canonicalization

- Input MUST be base58 text.
- Implementations MUST:
  1. base58-decode,
  2. verify decoded length is exactly 32 bytes,
  3. hash raw 32-byte value with prefix `UTF8("ocl:1|svm|")`.
- Base58 text MUST NOT be hashed directly.

### 7.5 Offchain `oclId` Serialization and Comparison

- Offchain serialized form MUST be lowercase `0x` + 64 hex chars.
- Systems MUST normalize case before persistence or comparison.
- Equality and ordering semantics for `oclId` MUST be defined on raw 32-byte values, not string representations.

## 8. Conceptual Flow (Non-Normative)

1. Protocol creates the canonical account primitive (for example ERC-6551 TBA on EVM).
2. In the same creation flow, protocol derives `oclId` from canonical primitive bytes.
3. `oclId` becomes the permanent identity key for all global records.
4. Chain-local records are keyed separately under `(oclId, chainNamespace)`.

## 9. Worked Example (Non-Normative but Reproducible)

Given:

- ecosystem namespace: `evm`
- TBA address: `0x1111111111111111111111111111111111111111`

Derivation:

- preimage bytes = `UTF8("ocl:1|evm|") || 0x1111111111111111111111111111111111111111`
- `oclId` = `0xe2b994afb8f9566b64c9a0db5668058f90632213fac9f4c8ec1594296ccc0329`

Cross-chain behavior:

- If the same deterministic TBA exists on Ethereum (`eip155:1`) and Base (`eip155:8453`), both resolve to this same `oclId`.

Chain-local state storage:

- ETH balance row key: `(0xe2b994afb8f9566b64c9a0db5668058f90632213fac9f4c8ec1594296ccc0329, eip155:1)`
- Base balance row key: `(0xe2b994afb8f9566b64c9a0db5668058f90632213fac9f4c8ec1594296ccc0329, eip155:8453)`

## 10. Normative Pseudocode

```text
function deriveOclId(ecosystemNamespace, accountPrimitiveInput) -> bytes32:
    require ecosystemNamespace is lowercase ASCII
    prefix = UTF8("ocl:1|" + ecosystemNamespace + "|")

    switch ecosystemNamespace:
        case "evm":
            addrBytes = parseEvmAddressTo20Bytes(accountPrimitiveInput)
            return keccak256(prefix || addrBytes)
        case "svm":
            pubkeyBytes = base58Decode(accountPrimitiveInput)
            require length(pubkeyBytes) == 32
            return keccak256(prefix || pubkeyBytes)
        default:
            revert "unsupported ecosystem namespace"
```

## 11. Reference Implementations (Deterministic)

### 11.1 Solidity (EVM)

```solidity
function deriveOclIdFromTba(address tba) internal pure returns (bytes32) {
    return keccak256(abi.encodePacked("ocl:1|evm|", bytes20(tba)));
}
```

### 11.2 TypeScript (Node.js)

```ts
import { getAddress, keccak256, concat, toUtf8Bytes } from "ethers";
import bs58 from "bs58";

export function deriveEvmOclId(tbaAddress: string): string {
  const checksummed = getAddress(tbaAddress); // validates address
  const addrBytes = Buffer.from(checksummed.slice(2), "hex"); // 20 bytes
  const preimage = concat([toUtf8Bytes("ocl:1|evm|"), addrBytes]);
  return keccak256(preimage).toLowerCase();
}

export function deriveSvmOclId(pubkeyBase58: string): string {
  const keyBytes = bs58.decode(pubkeyBase58);
  if (keyBytes.length !== 32) throw new Error("invalid Solana pubkey length");
  const preimage = concat([toUtf8Bytes("ocl:1|svm|"), keyBytes]);
  return keccak256(preimage).toLowerCase();
}
```

### 11.3 Rust

```rust
use tiny_keccak::{Hasher, Keccak};

pub fn derive_evm_ocl_id(addr20: [u8; 20]) -> [u8; 32] {
    let mut input = b"ocl:1|evm|".to_vec();
    input.extend_from_slice(&addr20);
    let mut out = [0u8; 32];
    let mut hasher = Keccak::v256();
    hasher.update(&input);
    hasher.finalize(&mut out);
    out
}
```

## 12. ERC-6551 Address-Derivation Invariants (Protocol-Level)

This section is normative for EVM identity stability.

For an ERC-6551-based OCL, `oclId` stability across EVM chains depends entirely on whether deployments resolve to the same TBA address. The TBA address is computed through `CREATE2` and therefore depends on fixed derivation inputs.

### 12.1 Deterministic Address Formula (EVM)

The canonical TBA address is:

`tba = last20bytes( keccak256( 0xff || create2Deployer || create2Salt || keccak256(initCode) ) )`

In the current protocol implementation:

- `create2Deployer` = `ERC6551Registry` address (the contract executing `create2`)
- `create2Salt` = `salt` argument to registry `createAccount`
- `initCode` = ERC-1167 proxy creation code that embeds:
  - `implementation` (passed by factory as `ROUTER`)
  - `salt`
  - `chainId` parameter passed to registry
  - `tokenContract`
  - `tokenId`

Therefore, any change to any input above changes the TBA address and changes the derived `oclId`.

### 12.2 Address-Derivation Invariants and Current Protocol Values

For cross-EVM identity stability, the following MUST remain identical across supported EVM deployments.

- **`CREATE2` deployer address**
  - Current protocol value: `OnChainLabFactory.ERC6551_REGISTRY` (registry contract address).
  - Why it matters: included directly in `CREATE2` preimage.

- **Registry implementation semantics**
  - Current protocol value: ERC-6551 reference-style registry at `src/core/ERC6551Registry.sol`.
  - Why it matters: defines exact initcode layout/hash used for `account()` and `createAccount()`.

- **Implementation parameter passed to registry**
  - Current protocol value: `OnChainLabFactory.ROUTER` (from `src/core/OnChainLabRouter.sol`).
  - Why it matters: encoded into initcode hash.

- **Router address and deployment reproducibility**
  - Current protocol value: router deployed by factory constructor (`ROUTER` immutable).
  - Why it matters: this address is the `implementation` input above.

- **Salt derivation logic**
  - Current protocol value: externally provided `bytes32 salt` passed through factory to registry.
  - Why it matters: salt appears both as `CREATE2` salt and in initcode payload.

- **`chainId` parameter used in registry derivation**
  - Current protocol value in repository code: `CANONICAL_CHAIN_ID = 1` passed from `OnChainLabFactory._createAccount`.
  - Why it matters: included in initcode payload hash.
  - If changed across chains: different TBA addresses across chains, therefore different `oclId` values.

- **`tokenContract` and `tokenId`**
  - Current protocol value: NFT address and token ID used when calling factory.
  - Why it matters: included in initcode payload hash.

- **ERC-1167 initcode structure and bytecode hash**
  - Current protocol value: registry assembly constants and layout in `src/core/ERC6551Registry.sol`.
  - Why it matters: `keccak256(initCode)` is a direct `CREATE2` input.

### 12.3 Canonical Chain ID Constraint

For identity-stable cross-EVM deployments, the protocol MUST define and enforce a canonical NFT-origin chain identifier (`canonicalNftChainId`) per identity universe.

Normative requirements:

- The `chainId` argument used in ERC-6551 address derivation MUST be the canonical NFT-origin chain id for that identity universe.
- That value MUST remain fixed across all supported EVM deployments that are expected to resolve to the same `oclId`.
- Deployments that instead use local `block.chainid` on each chain produce chain-specific TBA addresses and therefore chain-specific `oclId` values.

Operational note:

- The current repository factory passes `CANONICAL_CHAIN_ID=1` into registry creation.
- Production systems requiring one OCL identity across EVM chains MUST enforce canonical chain-id input consistently at deployment/creation time.

### 12.4 New-Chain Deployment Verification Checklist

Before treating a newly supported EVM chain as identity-compatible with existing deployments, operators MUST verify at minimum:

1. `ERC6551_REGISTRY` (the `CREATE2` deployer) is the expected canonical registry address for the protocol.
2. `ROUTER` and registry initcode semantics match expected deterministic derivation behavior.
3. Canonical chain-id input policy is enforced (`chainId = canonicalNftChainId`, currently `1`).
4. Salt derivation logic and token binding inputs (`tokenContract`, `tokenId`) are unchanged.
5. Deterministic address parity checks pass against a reference chain for representative fixtures.
6. Cross-chain ownership resolution path (Section 14.4) is active and verified before enabling authorization-sensitive flows.

### 12.5 Beacon and Implementation Topology Constraints

The following affect account behavior and upgrade topology; they are operationally critical and SHOULD be treated as deployment invariants even when they do not directly enter the `CREATE2` preimage.

- **Beacon address (`OnChainLabRouter.BEACON`)**
  - Why it matters: determines which implementation logic executes for all routed accounts.
  - Address impact: indirect; changes behavior and may require router redeployment, which can change router address and then TBA address.

- **Beacon implementation target (`OnChainLabBeacon` -> `OnChainLab`)**
  - Why it matters: changes runtime account semantics, authorization, and security model.
  - Address impact: no direct `CREATE2` impact unless deployment topology changes inputs above.

An `oclId` is valid if it is derived from the protocol-defined deterministic canonical account derivation inputs/mechanism. Implementations MUST NOT treat arbitrary externally deployed lookalike accounts as identity-authoritative.
Canonical account deployment/finality determines activation and authorization safety, not whether the `oclId` value is derivable.

## 13. Offchain Data Model and Database Rules

### 13.1 Primary and Foreign Keys

- `oclId` MUST be the primary key for OCL entities in relational and document stores.
- All foreign-key relationships MUST reference `oclId`.

### 13.2 Chain-Local State

- Chain-specific state MUST use composite keys:
  - `(oclId, chainNamespace)` preferred, or
  - equivalent composite index strategy with identical semantics.

### 13.3 Computation and Storage Safety

- `oclId` MUST be computed from canonical account primitive bytes at creation/backfill time.
- `oclId` MUST NEVER be recomputed from arbitrary metadata fields stored in a database.
- `oclId` MUST be treated as opaque; consumers MUST NOT infer business semantics from its value.
- Schema and data migrations MUST preserve `oclId` immutability.

## 14. Security and Threat Model

### 14.1 Registration and Claiming

- No separate registration step exists.
- No pre-claim attack exists in this model because identity derivation is deterministic from canonical account primitive bytes and does not require first-writer registration.
- Identity existence is defined by deterministic derivability from canonical account primitive bytes.

### 14.2 Cryptographic Assumptions

- Collision resistance relies on Keccak-256.
- Ecosystem namespace separation (`evm`, `svm`, etc.) prevents cross-ecosystem domain collisions.

### 14.3 Reorg and Finality

- Systems SHOULD apply ecosystem-appropriate confirmation/finality thresholds before treating new identities as final.
- Reorg handling MUST treat identity observations as provisional until finality policy is satisfied.
- Derived `oclId` is deterministic and immutable from canonical primitive bytes.
- Finalized canonical account existence establishes production-safe activation/observation, especially for authorization-sensitive flows.

### 14.4 Canonical Ownership Resolution Across Chains

Deterministic cross-EVM TBA addresses are necessary for identity stability, but they are not sufficient to guarantee safe cross-chain authorization semantics.

The protocol requirement is "the canonical-chain NFT owner controls all same-address TBAs on other EVM chains," and therefore implementations MUST define and enforce a canonical ownership resolution mechanism.

Normative requirements:

- A non-canonical chain MUST NOT treat unverified local `ownerOf(tokenId)` at the same token-contract address as authoritative for canonical ownership.
- Ownership used for authorization on non-canonical chains MUST be derived from canonical-chain truth via a verified mechanism (for example finalized bridge messages, light-client proofs, or equivalent trust-minimized attestation path).
- Cross-chain ownership updates MUST include replay protection and finality handling appropriate to the transport layer.
- Signature validation domains MUST remain chain- and contract-bound to prevent cross-chain signature replay.

Operational consequence:

- Protocols that only fix ERC-6551 derivation inputs (for same address / same `oclId`) but do not implement canonical ownership resolution MAY preserve identity determinism while still allowing authorization inconsistencies across chains.

## 15. DID Binding Model

DID bindings are informational only in v1.0.

- DID bindings MUST NOT influence identity derivation.
- DID bindings MUST NOT mutate or replace `oclId`.
- Authorization semantics based on DID are out of scope for v1.0 and require a separate specification.
- DID binding lifecycle data MAY be stored as metadata records keyed by `oclId`.

## 16. Migration Guidance

### 16.1 Legacy IPNFT-Based Identifiers

- Legacy `ipnftUid` (or equivalent) MUST NOT remain a primary identifier.
- Backfill process SHOULD:
  1. map legacy records to canonical account primitives,
  2. derive immutable `oclId`,
  3. update all references to use `oclId` foreign keys,
  4. preserve legacy IDs as non-authoritative metadata.

### 16.2 Identity Rotation

- Identity rotation is not supported.
- Identity cannot be changed without changing the canonical account primitive.
- Deploying a new canonical account primitive creates a new identity (`oclId`).

## 17. Auditor Checklist

An implementation is conformant only if all checks below pass:

- `oclId` derivation uses only `ocl:1|namespace|canonicalAccountBytes`.
- chain namespace is excluded from identity derivation.
- cross-EVM identity-stable deployments enforce fixed ERC-6551 address-derivation inputs (Section 12), including canonical chain-id policy.
- EVM uses raw 20-byte address bytes, not ASCII address strings.
- Solana uses raw 32-byte decoded pubkey bytes, not base58 ASCII strings.
- `ocl:1` and `ocl:1|evm|` byte sequences are exact and stable.
- Solidity implementation uses `abi.encodePacked` and does not use `abi.encode`.
- `oclId` is immutable and used as primary key everywhere.
- chain-local state keys use `(oclId, chainNamespace)`.
- ERC-6551 determinism invariants are documented and enforced operationally.
- only protocol-defined canonical deployment paths are accepted as identity-authoritative.
- cross-chain authorization (if in scope) is anchored to canonical-chain ownership truth via a verified transport/proof path, not by unverified local address collisions.
- DID bindings are decoupled from identity derivation.

## 18. Non-Goals

- Defining a universal account abstraction shared by all ecosystems.
- Defining DID-based authorization policy in v1.0.
- Encoding chain-local business semantics directly into `oclId`.

