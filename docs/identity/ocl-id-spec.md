# OCL Identity Specification v2.0 — Structured Packed Identity

## 1. Scope and Status

This document defines the production identity model for OCL using a structured, self-descriptive `bytes32` encoding that embeds version, ecosystem namespace, and the account identifier directly in the `oclId` value.

It is normative for:

- smart contract engineers,
- backend and data-platform engineers,
- indexer developers,
- protocol auditors.

Normative keywords **MUST**, **MUST NOT**, **SHOULD**, and **MAY** are interpreted as described in RFC 2119.

## 2. High-Level Overview (Non-Normative)

OCL has one identity value: `oclId`.

The `oclId` uses a structured `bytes32` layout:

```
[ version (1) | namespace (1) | tokenId (10) | accountId (20) ]
```

For EVM (`namespace = 0x01`), bytes 2–11 encode the 80-bit token ID of the bound LabNFT. For other namespaces, bytes 2–11 MAY be reserved or padding per namespace-specific rules.

The `oclId` is self-descriptive. Any observer can extract the derivation version, ecosystem namespace, token identifier (for EVM), and a 20-byte account identifier directly from the raw bytes without external lookups or event log queries.

The following identity rules apply:

- identity = account-rooted and ecosystem-scoped,
- state = chain-local and keyed by `(oclId, chainNamespace)`,
- `oclId` is immutable once derived.

## 3. Terminology

- `oclId`: the only canonical OCL identity. Onchain type is `bytes32`. Offchain format is lowercase `0x`-prefixed 64-hex string. The value is a structured packed encoding.
- canonical account primitive: the ecosystem-native account value from which identity is derived.
  - EVM: ERC-6551 token-bound account address (20 bytes).
  - SVM: Solana account public key (32 bytes).
- account identifier (`accountId`): a 20-byte value derived from the canonical account primitive. For ecosystems with primitives that are 20 bytes or fewer, this is the raw primitive. For ecosystems with larger primitives, this is `bytes20(keccak256(primitive))`.
- version byte: single byte encoding the identity derivation version.
- namespace byte: single byte encoding the ecosystem namespace.
- tokenId (EVM): 80-bit unsigned integer (10 bytes) encoding the LabNFT token ID bound to the TBA. Bytes 2–11 for EVM namespace. MUST fit in `uint80`.
- ecosystem namespace: identifier for derivation domain (for example `evm`, `svm`).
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

### 4.3 Self-Descriptive Property

- `oclId` is structured.
- Consumers MAY extract the version, namespace, and account identifier directly from the `oclId` bytes.
- Consumers MUST NOT infer business semantics beyond what the layout defines (version, namespace, tokenId when applicable, account identifier).

## 5. Binary Layout

### 5.1 Fixed Layout

`oclId` is a 32-byte (`bytes32`) value with the following fixed structure:

```
Byte position:  [0]      [1]         [2 .. 11]       [12 .. 31]
Field:          version  namespace   tokenId*         accountId
Size:           1 byte   1 byte      10 bytes        20 bytes
```
\* For EVM (`namespace = 0x01`): tokenId (80-bit). For other namespaces: reserved/padding per namespace rules.

All `oclId` values MUST conform to this layout. There is no variable-length encoding.

### 5.2 Field Definitions

**version** (byte 0):

- Encodes the identity derivation version.
- Value `0x00` is permanently reserved and MUST NOT appear in any valid `oclId`.
- Value `0x01` corresponds to `ocl:1` — the derivation scheme defined in this specification.
- Future derivation algorithm changes MUST increment the version byte. Each distinct version value defines a separate identity universe.

**namespace** (byte 1):

- Encodes the ecosystem namespace.
- Value `0x00` is permanently reserved and MUST NOT appear in any valid `oclId`.
- Assigned values:

| Byte   | Namespace | Account primitive              | accountId derivation                   |
|--------|-----------|--------------------------------|----------------------------------------|
| `0x00` | *invalid* | —                              | —                                      |
| `0x01` | `evm`     | 20-byte ERC-6551 TBA address   | raw `bytes20(address)`                 |
| `0x02` | `svm`     | 32-byte ed25519 public key     | `bytes20(keccak256(pubkey32))`         |

- New ecosystem namespaces MUST be assigned the next sequential value.
- The namespace registry is append-only. Assigned values MUST NOT be reassigned.

**tokenId** (bytes 2–11, EVM namespace only):

- For EVM (`namespace = 0x01`): encodes the 80-bit LabNFT token ID bound to the TBA. Right-aligned in the 10-byte field. Values MUST fit in `uint80` (≤ 2^80 - 1).
- The tokenId associates the identity with a specific NFT token; it is required for canonical account resolution (one token → one canonical TBA).
- For non-EVM namespaces: bytes 2–11 are reserved. Future namespace specs may define semantics or require zero padding.

**accountId** (bytes 12–31):

- 20-byte account identifier derived from the canonical account primitive.
- For ecosystems where the canonical primitive is 20 bytes or fewer: the raw primitive bytes, right-aligned in the 20-byte field.
- For ecosystems where the canonical primitive exceeds 20 bytes: `bytes20(keccak256(primitive))` — the first 20 bytes of the Keccak-256 hash of the raw primitive.

### 5.3 Bit-Level Encoding

Using `uint256` representation (big-endian, byte 0 is the most significant):

```
bits [255..248]  = version   (8 bits)
bits [247..240]  = namespace (8 bits)
bits [239..160]  = tokenId   (80 bits, EVM: LabNFT token ID; other ns: reserved)
bits [159..0]    = accountId (160 bits)
```

The accountId occupies the least-significant 160 bits, allowing extraction via `address(uint160(uint256(oclId)))` in Solidity. The tokenId is extractable via `(uint256(oclId) >> 160) & 0xFFFFFFFFFFFFFFFFFFFF`.

### 5.4 Zero Value Invariant

`bytes32(0)` is never a valid `oclId`. This is guaranteed by the version byte: byte 0 of a zero-value `bytes32` is `0x00`, which is permanently invalid. This property ensures that uninitialized storage slots and default mapping return values are always distinguishable from real identities.

## 6. Derivation Domain and Versioning

`ocl:1` is the identity derivation domain, encoded as version byte `0x01`.

- The version byte MUST change only if the derivation algorithm or layout changes.
- Protocol upgrades alone MUST NOT change the version byte.
- A future version byte `0x02` defines a separate identity universe. All `oclId` values derived under `0x01` are unrelated to values derived under `0x02`.

## 7. Normative Derivation Algorithms

Identity MUST be derived from the canonical account primitive for the ecosystem.

### 7.1 General Form (EVM)

For EVM namespace (`0x01`):

```
oclId = (uint256(VERSION) << 248) | (uint256(NAMESPACE) << 240) | (uint256(tokenId) << 160) | uint256(uint160(accountId))
```

Where:

- `VERSION` is the version byte for the current derivation scheme.
- `NAMESPACE` is the assigned namespace byte for the ecosystem (`0x01` for EVM).
- `tokenId` is the 80-bit LabNFT token ID bound to the TBA (MUST fit in `uint80`).
- `accountId` is a 20-byte value derived from the canonical account primitive per the namespace-specific rules below.

### 7.2 EVM (ERC-6551 TBA)

`accountId = bytes20(tbaAddress)`

The TBA address is embedded directly. No hashing is required.

Normative requirements:

- The TBA address is the canonical onchain representation of an EVM OCL.
- The `tokenId` MUST be the bound LabNFT token ID and MUST fit in 80 bits (`uint80`).
- Input MAY be received as any valid hex address string.
- Implementations MUST parse to raw 20-byte address bytes before packing.
- The `tokenId` MUST be placed in bits 239..160; the 20-byte address MUST be placed in bytes 12–31 (the least-significant 160 bits).
- Solidity implementations MUST use bit-shift packing or equivalent byte assembly. `abi.encodePacked` MUST NOT be used for identity derivation in this specification.
- EIP-55 validation SHOULD be performed at API boundaries for safety and operator ergonomics.

### 7.3 Solana (SVM)

`accountId = bytes20(keccak256(solanaPubkey32Bytes))`

The 32-byte ed25519 public key is hashed via Keccak-256 and truncated to 20 bytes. This follows the same pattern Ethereum uses to derive 20-byte addresses from public keys.

Normative requirements:

- Input MUST be a valid base58 public key string that decodes to exactly 32 bytes.
- Implementations MUST base58-decode to raw 32-byte pubkey bytes before hashing.
- Implementations MUST compute `keccak256` over the raw 32-byte pubkey bytes (not base58 ASCII string bytes).
- The first 20 bytes (most-significant) of the Keccak-256 output MUST be used as the `accountId`.
- The resulting 20-byte `accountId` MUST be placed in bytes 12–31 of the `oclId`, identical to the EVM layout.

### 7.4 Adding New Ecosystems

To add a new ecosystem namespace:

1. Assign the next sequential namespace byte value.
2. Define the canonical account primitive for the ecosystem.
3. Define the `accountId` derivation rule:
   - If the primitive is 20 bytes or fewer: embed raw bytes.
   - If the primitive exceeds 20 bytes: use `bytes20(keccak256(primitive))`.
4. Document the derivation in this specification.
5. Update all implementations (onchain and offchain) to recognize the new namespace byte.

### 7.5 Cross-Chain EVM Consequence

Multiple deployments across EVM chains resolve to the same `oclId` only if they resolve to the same canonical TBA address.

This requires deterministic deployment inputs to remain identical across those chains (see Section 13). Chain namespace is excluded from identity derivation and does not affect this property.

## 8. Validation Rules

### 8.1 Structural Validation

Any system accepting an `oclId` from an external source MUST validate:

1. **Version byte** (byte 0): MUST NOT be `0x00`. MUST be a recognized version value.
2. **Namespace byte** (byte 1): MUST NOT be `0x00`. MUST be a recognized namespace value for the given version.
3. **Bytes 2–11**: For EVM (`namespace = 0x01`), the 80-bit tokenId field — no zero requirement. For SVM and other namespaces, bytes 2–11 are reserved/padding; namespace-specific rules MAY require zero.

An `oclId` that fails any of these checks is structurally invalid and MUST be rejected.

### 8.2 Semantic Validation

Structural validity does not imply that the referenced account exists or is canonical. Semantic validation (confirming the packed `(tokenId, accountId)` matches the canonical account derived from `IOclDerivationConfig.accountOf(tokenId)` for EVM v1 oclIds) is performed by `MoleculeOclDidRegistry` and is addressed in Section 13.5.

### 8.3 Onchain Validation (Solidity)

```solidity
function isStructurallyValid(bytes32 id) internal pure returns (bool) {
    uint256 raw = uint256(id);
    uint8 v = uint8(raw >> 248);
    uint8 ns = uint8(raw >> 240);
    return v != 0 && ns != 0;
}
```

### 8.4 Field Extraction (Solidity)

```solidity
function version(bytes32 id) internal pure returns (uint8) {
    return uint8(uint256(id) >> 248);
}

function namespace(bytes32 id) internal pure returns (uint8) {
    return uint8(uint256(id) >> 240);
}

function extractTokenId(bytes32 id) internal pure returns (uint80) {
    return uint80((uint256(id) >> 160) & 0xFFFFFFFFFFFFFFFFFFFF);
}

function accountId(bytes32 id) internal pure returns (address) {
    return address(uint160(uint256(id)));
}
```

## 9. Canonicalization and Encoding Requirements

This section is mandatory for cross-language reproducibility.

### 9.1 Byte Order

- All multi-byte fields are big-endian (most-significant byte first), consistent with Solidity `bytes32` and EVM `uint256` semantics.
- The version byte is the most-significant byte (byte 0).
- The accountId occupies the least-significant 20 bytes (bytes 12–31).

### 9.2 EVM Address Canonicalization

- Accepted API forms MAY include lowercase or mixed-case `0x`-prefixed addresses.
- Implementations MUST:
  1. validate as a 20-byte EVM address,
  2. parse to raw 20-byte bytes,
  3. pack into the `oclId` layout at bytes 12–31.
- String case MUST NOT affect `oclId` once parsed to bytes.

### 9.3 Solana Pubkey Canonicalization

- Input MUST be base58 text.
- Implementations MUST:
  1. base58-decode,
  2. verify decoded length is exactly 32 bytes,
  3. compute `keccak256` over the raw 32 bytes,
  4. take the first 20 bytes of the hash output as the `accountId`,
  5. pack into the `oclId` layout at bytes 12–31.
- Base58 text MUST NOT be hashed directly.

### 9.4 Offchain `oclId` Serialization and Comparison

- Offchain serialized form MUST be lowercase `0x` + 64 hex chars.
- Systems MUST normalize case before persistence or comparison.
- Equality and ordering semantics for `oclId` MUST be defined on raw 32-byte values, not string representations.

### 9.5 Cross-Namespace Collision Safety

- Namespace byte separation guarantees that identical account primitives in different ecosystems produce different `oclId` values.
- For SVM, the `keccak256` truncation step introduces a theoretical collision space of 2^160 (birthday bound 2^80). This is the same collision resistance as the Ethereum address space and is considered safe for production use (see Section 15.2).

## 10. Conceptual Flow (Non-Normative)

1. Protocol creates the canonical account primitive (for example ERC-6551 TBA on EVM).
2. In the same creation flow, protocol packs `oclId` from version byte, namespace byte, tokenId (for EVM) or padding (for SVM), and account identifier.
3. `oclId` becomes the permanent identity key for all global records.
4. Chain-local records are keyed separately under `(oclId, chainNamespace)`.

## 11. Worked Examples (Non-Normative but Reproducible)

### 11.1 EVM

Given:

- version: `0x01` (`ocl:1`)
- namespace: `0x01` (`evm`)
- tokenId: `42` (LabNFT token ID)
- TBA address: `0x1111111111111111111111111111111111111111`

Derivation:

- `accountId` = `0x1111111111111111111111111111111111111111` (raw address)
- `oclId` = `0x01010000000000000000002A1111111111111111111111111111111111111111`

Breakdown:

```
0x 01 01 0000000000000000002A 1111111111111111111111111111111111111111
   ── ── ──────────────────── ────────────────────────────────────────
   v1 evm    tokenId (42)                  TBA address
```

Extraction:

- `version(oclId)` = `0x01`
- `namespace(oclId)` = `0x01`
- `extractTokenId(oclId)` = `42`
- `accountId(oclId)` = `0x1111111111111111111111111111111111111111`

Cross-chain behavior:

- If the same deterministic TBA exists on Ethereum (`eip155:1`) and Base (`eip155:8453`), both resolve to this same `oclId`.

Chain-local state storage:

- ETH balance row key: `(0x01010000000000000000002A1111111111111111111111111111111111111111, eip155:1)`
- Base balance row key: `(0x01010000000000000000002A1111111111111111111111111111111111111111, eip155:8453)`

### 11.2 Solana (SVM)

Given:

- version: `0x01` (`ocl:1`)
- namespace: `0x02` (`svm`)
- Solana public key (base58): `11111111111111111111111111111112` (32 zero bytes except last byte = 1)

Derivation:

- Raw pubkey bytes: `0x0000000000000000000000000000000000000000000000000000000000000001`
- `keccak256(pubkeyBytes)` = compute full 32-byte hash
- `accountId` = first 20 bytes of that hash
- `oclId` = `0x01` || `0x02` || `0x00000000000000000000` || `accountId`

Breakdown:

```
0x 01 02 00000000000000000000 <20-byte keccak output>
   ── ── ──────────────────── ──────────────────────────
   v1 svm      padding         hash-derived accountId
```

## 12. Normative Pseudocode

```text
constant VERSION_1    = 0x01
constant NS_EVM       = 0x01
constant NS_SVM       = 0x02

function deriveOclId(ecosystemNamespace, accountPrimitiveInput, tokenId?) -> bytes32:
    require ecosystemNamespace is valid (non-zero, recognized)

    switch ecosystemNamespace:
        case NS_EVM:
            require tokenId is present and fits in uint80
            addrBytes = parseEvmAddressTo20Bytes(accountPrimitiveInput)
            accountId = addrBytes
            return packOclIdEvm(VERSION_1, NS_EVM, tokenId, accountId)

        case NS_SVM:
            pubkeyBytes = base58Decode(accountPrimitiveInput)
            require length(pubkeyBytes) == 32
            accountId = keccak256(pubkeyBytes)[0:20]
            return packOclId(VERSION_1, NS_SVM, 0, accountId)

        default:
            revert "unsupported ecosystem namespace"

function packOclIdEvm(version, namespace, tokenId, accountId20) -> bytes32:
    require version != 0x00
    require namespace != 0x00
    require tokenId fits in uint80
    require length(accountId20) == 20
    return bytes32(
        (uint256(version) << 248) |
        (uint256(namespace) << 240) |
        (uint256(tokenId) << 160) |
        uint256(uint160(accountId20))
    )

function packOclId(version, namespace, paddingOrTokenId, accountId20) -> bytes32:
    // For SVM: paddingOrTokenId = 0. For EVM: use packOclIdEvm.
    require version != 0x00
    require namespace != 0x00
    require length(accountId20) == 20
    return bytes32(
        (uint256(version) << 248) |
        (uint256(namespace) << 240) |
        (uint256(paddingOrTokenId) << 160) |
        uint256(uint160(accountId20))
    )

function unpackOclId(oclId) -> (version, namespace, tokenIdOrPadding, accountId):
    raw = uint256(oclId)
    version   = uint8(raw >> 248)
    namespace = uint8(raw >> 240)
    tokenIdOrPadding = (raw >> 160) & 0xFFFFFFFFFFFFFFFFFFFF
    accountId = address(uint160(raw))
    require version != 0x00
    require namespace != 0x00
    return (version, namespace, tokenIdOrPadding, accountId)

function extractTokenId(oclId) -> uint80:
    return uint80((uint256(oclId) >> 160) & 0xFFFFFFFFFFFFFFFFFFFF)
```

## 13. ERC-6551 Address-Derivation Invariants (Protocol-Level)

This section is normative for EVM identity stability.

For an ERC-6551-based OCL, `oclId` stability across EVM chains depends entirely on whether deployments resolve to the same TBA address. The TBA address is computed through `CREATE2` and therefore depends on fixed derivation inputs.

### 13.1 Deterministic Address Formula (EVM)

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

### 13.2 Address-Derivation Invariants and Current Protocol Values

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
  - Current protocol value in repository code: `CANONICAL_CHAIN_ID = 8453` (Base) passed from `OnChainLabFactory._createAccount`.
  - Why it matters: included in initcode payload hash.
  - If changed across chains: different TBA addresses across chains, therefore different `oclId` values.

- **`tokenContract` and `tokenId`**
  - Current protocol value: NFT address and token ID used when calling factory.
  - Why it matters: included in initcode payload hash.

- **ERC-1167 initcode structure and bytecode hash**
  - Current protocol value: registry assembly constants and layout in `src/core/ERC6551Registry.sol`.
  - Why it matters: `keccak256(initCode)` is a direct `CREATE2` input.

### 13.3 Canonical Chain ID Constraint

For identity-stable cross-EVM deployments, the protocol MUST define and enforce a canonical NFT-origin chain identifier (`canonicalNftChainId`) per identity universe.

Normative requirements:

- The `chainId` argument used in ERC-6551 address derivation MUST be the canonical NFT-origin chain id for that identity universe.
- That value MUST remain fixed across all supported EVM deployments that are expected to resolve to the same `oclId`.
- Deployments that instead use local `block.chainid` on each chain produce chain-specific TBA addresses and therefore chain-specific `oclId` values.

Operational note:

- The current repository factory passes `CANONICAL_CHAIN_ID=8453` (Base) into registry creation.
- Production systems requiring one OCL identity across EVM chains MUST enforce canonical chain-id input consistently at deployment/creation time.

### 13.4 New-Chain Deployment Verification Checklist

Before treating a newly supported EVM chain as identity-compatible with existing deployments, operators MUST verify at minimum:

1. `ERC6551_REGISTRY` (the `CREATE2` deployer) is the expected canonical registry address for the protocol.
2. `ROUTER` and registry initcode semantics match expected deterministic derivation behavior.
3. Canonical chain-id input policy is enforced (`chainId = canonicalNftChainId`, currently `8453`).
4. Salt derivation logic and token binding inputs (`tokenContract`, `tokenId`) are unchanged.
5. Deterministic address parity checks pass against a reference chain for representative fixtures.
6. Cross-chain ownership resolution path (Section 15.4) is active and verified before enabling authorization-sensitive flows.

### 13.5 Beacon and Implementation Topology Constraints

The following affect account behavior and upgrade topology; they are operationally critical and SHOULD be treated as deployment invariants even when they do not directly enter the `CREATE2` preimage.

- **Beacon address (`OnChainLabRouter.BEACON`)**
  - Why it matters: determines which implementation logic executes for all routed accounts.
  - Address impact: indirect; changes behavior and may require router redeployment, which can change router address and then TBA address.

- **Beacon implementation target (`OnChainLabBeacon` -> `OnChainLab`)**
  - Why it matters: changes runtime account semantics, authorization, and security model.
  - Address impact: no direct `CREATE2` impact unless deployment topology changes inputs above.

An `oclId` is valid if it is structurally valid (Section 8.1) and the referenced account was deployed through the protocol-defined deterministic canonical account derivation path. Implementations MUST NOT treat arbitrary externally deployed lookalike accounts as identity-authoritative. For EVM `ocl:1` identities, semantic validation additionally requires that the packed `(tokenId, accountId)` matches the canonical account derived from protocol deployment. The `MoleculeOclDidRegistry` contract enforces this via `_validateOclIdSemanticBinding()` when a derivation config is configured (see deployment scripts).

## 14. Offchain Data Model and Database Rules

### 14.1 Primary and Foreign Keys

- `oclId` MUST be the primary key for OCL entities in relational and document stores.
- All foreign-key relationships MUST reference `oclId`.

### 14.2 Chain-Local State

- Chain-specific state MUST use composite keys:
  - `(oclId, chainNamespace)` preferred, or
  - equivalent composite index strategy with identical semantics.

### 14.3 Computation and Storage Safety

- `oclId` MUST be computed from canonical account primitive bytes at creation time using the packing algorithm defined in this specification.
- `oclId` MUST NEVER be recomputed from arbitrary metadata fields stored in a database.
- Schema and data migrations MUST preserve `oclId` immutability.

### 14.4 Indexing and Extraction

- Offchain systems MAY extract the version, namespace, and account identifier directly from stored `oclId` values without additional lookups.
- For EVM `oclId` values, the embedded address MAY be used for direct chain queries (for example, querying TBA state at the extracted address).
- For SVM `oclId` values, the embedded `accountId` is a hash-derived value. Recovery of the original Solana public key requires a reverse lookup against indexed data; it cannot be extracted from the `oclId` alone.

## 15. Security and Threat Model

### 15.1 Registration and Claiming

- No separate registration step exists.
- No pre-claim attack exists in this model because identity derivation is deterministic from canonical account primitive bytes and does not require first-writer registration.
- Identity existence is defined by deterministic derivability from canonical account primitive bytes.

### 15.2 Collision Resistance

**EVM:** Collision resistance is perfect. Two distinct 20-byte TBA addresses always produce distinct `oclId` values because the address is embedded without hashing. The only way two EVM `oclId` values can collide is if the underlying TBA addresses are identical.

**SVM:** The `accountId` is derived via `bytes20(keccak256(pubkey32))`, which truncates a 256-bit hash to 160 bits. The collision space is 2^160 with a birthday bound of 2^80. This is the same collision resistance as the Ethereum address space, which has been in production since 2015 with no known collision. For an identity system where the real-world population of accounts will not approach 2^40 (approximately one trillion), the probability of an accidental collision is negligible (approximately 2^-80 at one trillion accounts).

**Cross-namespace:** The namespace byte guarantees that identical raw primitives in different ecosystems produce different `oclId` values. An EVM address `0xABC...` and an SVM hash-derived `accountId` of `0xABC...` will differ at byte 1 (`0x01` vs `0x02`).

### 15.3 Reorg and Finality

- Systems SHOULD apply ecosystem-appropriate confirmation/finality thresholds before treating new identities as final.
- Reorg handling MUST treat identity observations as provisional until finality policy is satisfied.
- Derived `oclId` is deterministic and immutable from canonical primitive bytes.
- Finalized canonical account existence establishes production-safe activation/observation, especially for authorization-sensitive flows.

### 15.4 Canonical Ownership Resolution Across Chains

Deterministic cross-EVM TBA addresses are necessary for identity stability, but they are not sufficient to guarantee safe cross-chain authorization semantics.

The protocol requirement is "the canonical-chain NFT owner controls all same-address TBAs on other EVM chains," and therefore implementations MUST define and enforce a canonical ownership resolution mechanism.

Normative requirements:

- A non-canonical chain MUST NOT treat unverified local `ownerOf(tokenId)` at the same token-contract address as authoritative for canonical ownership.
- Ownership used for authorization on non-canonical chains MUST be derived from canonical-chain truth via a verified mechanism (for example finalized bridge messages, light-client proofs, or equivalent trust-minimized attestation path).
- Cross-chain ownership updates MUST include replay protection and finality handling appropriate to the transport layer.
- Signature validation domains MUST remain chain- and contract-bound to prevent cross-chain signature replay.

Operational consequence:

- Protocols that only fix ERC-6551 derivation inputs (for same address / same `oclId`) but do not implement canonical ownership resolution MAY preserve identity determinism while still allowing authorization inconsistencies across chains.

### 15.5 Structured Layout Security Considerations

- The self-descriptive layout exposes the version, namespace, and account identifier to any observer. This is intentional. The `oclId` is not a secret — it is a public identity key. No security property depends on obscuring the `oclId` contents.
- For EVM, the embedded address is publicly queryable on-chain. Embedding it in the `oclId` does not leak additional information.
- For SVM, the `accountId` is a one-way hash truncation. The original 32-byte public key cannot be recovered from the `oclId` alone. However, Solana public keys are public by nature, so this is a convenience property, not a security property.

## 16. Reference Implementations (Deterministic)

### 16.1 Solidity (EVM)

```solidity
uint8 constant OCL_ID_VERSION_1 = 0x01;
uint8 constant OCL_ID_NAMESPACE_EVM = 0x01;

function deriveEvmOclId(address tba, uint80 tokenId) internal pure returns (bytes32) {
    return bytes32(
        (uint256(OCL_ID_VERSION_1) << 248) |
        (uint256(OCL_ID_NAMESPACE_EVM) << 240) |
        (uint256(tokenId) << 160) |
        uint256(uint160(tba))
    );
}

function extractAddress(bytes32 id) internal pure returns (address) {
    return address(uint160(uint256(id)));
}

function extractTokenId(bytes32 id) internal pure returns (uint80) {
    return uint80((uint256(id) >> 160) & 0xFFFFFFFFFFFFFFFFFFFF);
}

function isStructurallyValid(bytes32 id) internal pure returns (bool) {
    uint256 raw = uint256(id);
    uint8 v = uint8(raw >> 248);
    uint8 ns = uint8(raw >> 240);
    return v != 0 && ns != 0;
}
```

### 16.2 TypeScript (Node.js)

```ts
import { getAddress, keccak256, zeroPadValue, toBeHex } from "ethers";
import bs58 from "bs58";

const OCL_ID_VERSION_1 = 0x01;
const NS_EVM = 0x01;
const NS_SVM = 0x02;

export function deriveEvmOclId(tbaAddress: string, tokenId: bigint): string {
  const checksummed = getAddress(tbaAddress);
  const addrBytes = checksummed.slice(2).toLowerCase();
  const packed = toBeHex(
    (BigInt(OCL_ID_VERSION_1) << 248n) |
    (BigInt(NS_EVM) << 240n) |
    ((tokenId & 0xffffffffffffffffffn) << 160n) |
    BigInt("0x" + addrBytes),
    32
  );
  return packed.toLowerCase();
}

export function deriveSvmOclId(pubkeyBase58: string): string {
  const keyBytes = bs58.decode(pubkeyBase58);
  if (keyBytes.length !== 32) throw new Error("invalid Solana pubkey length");
  const hash = keccak256(keyBytes);
  const accountId = hash.slice(2, 42); // first 20 bytes (40 hex chars)
  const packed = toBeHex(
    (BigInt(OCL_ID_VERSION_1) << 248n) |
    (BigInt(NS_SVM) << 240n) |
    BigInt("0x" + accountId),
    32
  );
  return packed.toLowerCase();
}

export function extractAddress(oclId: string): string {
  const raw = BigInt(oclId);
  return getAddress(toBeHex(raw & ((1n << 160n) - 1n), 20));
}

export function unpackOclId(oclId: string): {
  version: number;
  namespace: number;
  tokenId: bigint;
  accountId: string;
} {
  const raw = BigInt(oclId);
  const version = Number((raw >> 248n) & 0xffn);
  const ns = Number((raw >> 240n) & 0xffn);
  const tokenId = (raw >> 160n) & 0xffffffffffffffffffn;
  if (version === 0 || ns === 0) {
    throw new Error("invalid oclId structure");
  }
  const accountId = toBeHex(raw & ((1n << 160n) - 1n), 20);
  return { version, namespace: ns, tokenId, accountId };
}

export function extractTokenId(oclId: string): bigint {
  return (BigInt(oclId) >> 160n) & 0xffffffffffffffffffn;
}
```

### 16.3 Rust

```rust
use tiny_keccak::{Hasher, Keccak};

const OCL_ID_VERSION_1: u8 = 0x01;
const NS_EVM: u8 = 0x01;
const NS_SVM: u8 = 0x02;

pub fn derive_evm_ocl_id(addr20: [u8; 20], token_id: u64) -> [u8; 32] {
    let mut out = [0u8; 32];
    out[0] = OCL_ID_VERSION_1;
    out[1] = NS_EVM;
    // bytes 2..12: tokenId (80-bit, big-endian)
    out[2..12].copy_from_slice(&token_id.to_be_bytes());
    out[12..32].copy_from_slice(&addr20);
    out
}

pub fn derive_svm_ocl_id(pubkey32: [u8; 32]) -> [u8; 32] {
    let mut hasher = Keccak::v256();
    hasher.update(&pubkey32);
    let mut hash = [0u8; 32];
    hasher.finalize(&mut hash);

    let mut out = [0u8; 32];
    out[0] = OCL_ID_VERSION_1;
    out[1] = NS_SVM;
    // bytes 2..12 are zero (padding)
    out[12..32].copy_from_slice(&hash[0..20]);
    out
}

pub fn extract_address(ocl_id: [u8; 32]) -> [u8; 20] {
    let mut addr = [0u8; 20];
    addr.copy_from_slice(&ocl_id[12..32]);
    addr
}

pub fn is_structurally_valid(ocl_id: [u8; 32]) -> bool {
    ocl_id[0] != 0 && ocl_id[1] != 0
}

pub fn extract_token_id(ocl_id: [u8; 32]) -> u64 {
    u64::from_be_bytes(ocl_id[2..10].try_into().unwrap())
}
```

## 17. DID Binding Model

DID bindings are informational only in this specification.

- DID bindings MUST NOT influence identity derivation.
- DID bindings MUST NOT mutate or replace `oclId`.
- Authorization semantics based on DID are out of scope and require a separate specification.
- DID binding lifecycle data MAY be stored as metadata records keyed by `oclId`.

## 18. Migration Guidance

### 18.1 Replacing Other Identifier Schemes

When replacing another identifier scheme with `oclId`:

- The previous identifier MUST NOT remain the primary key.
- Backfill process SHOULD:
  1. map existing records to canonical account primitives,
  2. derive immutable `oclId` using the packed layout defined in this specification,
  3. update all references to use `oclId` foreign keys,
  4. preserve old identifiers as non-authoritative metadata only.

### 18.2 Identity Rotation

- Identity rotation is not supported.
- Identity cannot be changed without changing the canonical account primitive.
- Deploying a new canonical account primitive creates a new identity (`oclId`).

## 19. Auditor Checklist

An implementation is conformant only if all checks below pass:

- `oclId` derivation produces a packed `bytes32` with layout `[version(1) | namespace(1) | tokenId(10) | accountId(20)]`.
- Version byte is `0x01`. Namespace byte is `0x01` (EVM) or `0x02` (SVM).
- For EVM: bytes 2–11 encode the 80-bit LabNFT token ID. For SVM: bytes 2–11 are padding (zero).
- `bytes32(0)` is never treated as a valid `oclId`.
- EVM `accountId` is the raw 20-byte TBA address, not a hash.
- SVM `accountId` is `bytes20(keccak256(pubkey32))`, not raw pubkey bytes or base58 ASCII.
- No `abi.encodePacked` or `abi.encode` is used in identity derivation. Packing is via bit shifts or byte assembly.
- `oclId` is immutable and used as primary key everywhere.
- Chain namespace is excluded from identity derivation.
- Chain-local state keys use `(oclId, chainNamespace)`.
- Structural validation (version, namespace) is enforced at system boundaries.
- Cross-EVM identity-stable deployments enforce fixed ERC-6551 address-derivation inputs (Section 13), including canonical chain-id policy.
- Only protocol-defined canonical deployment paths are accepted as identity-authoritative.
- Cross-chain authorization (if in scope) is anchored to canonical-chain ownership truth via a verified transport/proof path, not by unverified local address collisions.
- DID bindings are decoupled from identity derivation.

## 20. Non-Goals

- Defining a universal account abstraction shared by all ecosystems.
- Defining DID-based authorization policy in this specification.
- Encoding chain-local business semantics (chain ID, account type) into `oclId`. (EVM `oclId` does embed token ID per this spec.)
- Using the padding bytes for future extensibility. Any layout change requires a new version byte and a new identity universe.
