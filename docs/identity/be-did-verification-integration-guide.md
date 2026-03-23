# Backend Integration Guide: DID Anchoring via MoleculeOclDidRegistry

This document specifies exactly what the Molecule backend (BE) and relayer must implement to submit DID-binding transactions to the `MoleculeOclDidRegistry` smart contract.

---

## Table of Contents

- [1. System Overview](#1-system-overview)
- [2. Contract Addresses and ABIs](#2-contract-addresses-and-abis)
- [3. On-Chain Data Types](#3-on-chain-data-types)
- [4. Constants the BE Must Replicate](#4-constants-the-be-must-replicate)
- [5. OCL ID Format](#5-ocl-id-format)
- [6. The `linkDid` / `linkDidBatch` Transaction](#6-the-linkdid--linkdidbatch-transaction)
- [7. Building a `LinkDidRequest`](#7-building-a-linkdidrequest)
- [8. Computing `requestHash` (EIP-712 Struct Hash)](#8-computing-requesthash-eip-712-struct-hash)
- [9. Proof Bytes: Canonicalization Rules](#9-proof-bytes-canonicalization-rules)
- [10. Attestation Signatures](#10-attestation-signatures)
  - [10.1 Kamu Attestation (Raw ECDSA)](#101-kamu-attestation-raw-ecdsa)
  - [10.2 Molecule Attestation (EIP-712)](#102-molecule-attestation-eip-712)
- [11. Assembling the Full Transaction](#11-assembling-the-full-transaction)
- [12. Batch Linking (Account + Data Room)](#12-batch-linking-account--data-room)
- [13. Reading DID State](#13-reading-did-state)
- [14. Error Handling](#14-error-handling)
- [15. Relayer Key Management](#15-relayer-key-management)
- [16. End-to-End Flow Walkthrough](#16-end-to-end-flow-walkthrough)
- [17. Pseudocode Reference Implementation](#17-pseudocode-reference-implementation)
- [18. Common Pitfalls](#18-common-pitfalls)
- [19. Events to Index](#19-events-to-index)

---

## 1. System Overview

```
┌─────────┐     ┌──────────┐     ┌──────────────────────────┐     ┌─────────────────────┐
│  Kamu    │────▸│ Mol BE   │────▸│ MoleculeOclDidRegistry   │────▸│ OdfCoAttestVerifier  │
│ (proof)  │     │ (relayer)│     │ (UUPS proxy)             │     │ (verifier)           │
└─────────┘     └──────────┘     └──────────────────────────┘     └─────────────────────┘
```

1. Kamu returns an ed25519 proof (raw signature bytes) and a secp256k1 attestation over the proof hash.
2. The Molecule BE independently produces its own EIP-712 attestation binding the proof to the request.
3. The BE/relayer submits a `linkDid` or `linkDidBatch` transaction to the registry.
4. The registry validates shared controls (oclId, deadline, replay, non-empty DID), then delegates verification to the `OdfCoAttestVerifier`.
5. The verifier recovers both signers from the attestations and confirms they match the allowlisted Kamu and Molecule attester addresses.
6. On success, the DID is stored on-chain and a `DidLinked` event is emitted.

**The relayer address must hold `RELAYER_ROLE` on the registry.** Transactions from any other address will revert with `AccessControlUnauthorizedAccount`.

---

## 2. Contract Addresses and ABIs

After deployment, you will need:

| Contract | What you need |
|---|---|
| `MoleculeOclDidRegistry` (proxy address) | Target for `linkDid`/`linkDidBatch`/`getActiveDid` calls |
| `OdfCoAttestVerifier` | Its deployed address is needed to compute the Molecule EIP-712 domain separator |

The ABI is generated from the `IMoleculeOclDidRegistry` interface and the `OdfCoAttestVerifier` contract. Use `forge inspect MoleculeOclDidRegistry abi` and `forge inspect OdfCoAttestVerifier abi` to extract them.

---

## 3. On-Chain Data Types

These are the Solidity structs the BE must encode. All are defined in `IMoleculeOclDidRegistry`.

### `LinkDidRequest`

```solidity
struct LinkDidRequest {
    bytes32 oclId;       // OCL entity identifier (see §5)
    bytes32 provider;    // keccak256("odf")
    bytes32 subject;     // keccak256("account") or keccak256("data_room")
    string  did;         // The full DID string, e.g. "did:odf:ed25519:z6Mkh..."
    bytes32 requestId;   // Globally unique replay nonce (see §7)
    uint256 deadline;    // Unix timestamp after which the request expires
}
```

### `LinkDidAttestation`

```solidity
struct LinkDidAttestation {
    bytes32 verifierId;  // Must be keccak256("odf/co-attest/v1")
    bytes   signature;   // 65-byte secp256k1 signature (r ++ s ++ v)
}
```

### `VerificationTier`

```solidity
enum VerificationTier {
    ONCHAIN_VERIFIED,  // 0
    CO_ATTESTED        // 1
}
```

The `OdfCoAttestVerifier` always returns `CO_ATTESTED` on success.

---

## 4. Constants the BE Must Replicate

These values are defined in `src/types/Constants.sol`. The BE must compute identical values.

| Name | Value | How to compute |
|---|---|---|
| `DID_REGISTRY_PROVIDER_ODF` | `keccak256("odf")` | `ethers.keccak256(ethers.toUtf8Bytes("odf"))` |
| `DID_REGISTRY_SUBJECT_ACCOUNT` | `keccak256("account")` | `ethers.keccak256(ethers.toUtf8Bytes("account"))` |
| `DID_REGISTRY_SUBJECT_DATA_ROOM` | `keccak256("data_room")` | `ethers.keccak256(ethers.toUtf8Bytes("data_room"))` |
| `ODF_CO_ATTEST_VERIFIER_ID` | `keccak256("odf/co-attest/v1")` | `ethers.keccak256(ethers.toUtf8Bytes("odf/co-attest/v1"))` |
| `DID_REGISTRY_LINK_DID_REQUEST_TYPEHASH` | `keccak256("LinkDidRequest(bytes32 oclId,bytes32 provider,bytes32 subject,string did,bytes32 requestId,uint256 deadline)")` | Hash the exact string (no spaces around commas) |
| `CO_ATTESTATION_BINDING_TYPEHASH` | `keccak256("CoAttestationBinding(bytes32 requestHash,bytes32 verifierId,bytes32 proofHash)")` | Hash the exact string |

### EIP-712 Domain Parameters

**Registry domain** (used both by off-chain signers — e.g. Kamu's EIP-712 signing endpoint — and on-chain via `_hashTypedDataV4()` to domain-bind the `requestHash` before passing it to verifiers, ensuring cross-chain and cross-contract replay protection at the registry level):

| Field | Value |
|---|---|
| `name` | `"MoleculeOclDidRegistry"` |
| `version` | `"1"` |
| `chainId` | Target chain ID |
| `verifyingContract` | Registry proxy address |

**Verifier domain** (used for Molecule's `CoAttestationBinding` signature):

| Field | Value |
|---|---|
| `name` | `"OdfCoAttestVerifier"` |
| `version` | `"1"` |
| `chainId` | Target chain ID |
| `verifyingContract` | OdfCoAttestVerifier deployed address |

---

## 5. OCL ID Format

The `oclId` is a packed `bytes32` with layout: `[version(1B)][namespace(1B)][padding(10B)][address(20B)]`.

```
Byte:  0        1        2-11              12-31
       version  namespace  zero-padding    address (20 bytes)
```

Validation rules (enforced by `OclIdLib.isStructurallyValid`):
- `version` (byte 0) must be non-zero
- `namespace` (byte 1) must be non-zero
- `padding` (bytes 2-11) must be all zeros

For EVM accounts: `version = 0x01`, `namespace = 0x01`.

**How to derive in the BE:**

```typescript
function deriveEvmOclId(tbaAddress: string): string {
  // tbaAddress is the token-bound account (ERC-6551) address
  const version = 0x01n;
  const namespace = 0x01n;
  const addr = BigInt(tbaAddress);
  const packed = (version << 248n) | (namespace << 240n) | addr;
  return "0x" + packed.toString(16).padStart(64, "0");
}
```

The BE must know the token-bound account address for the entity whose DID is being linked.

---

## 6. The `linkDid` / `linkDidBatch` Transaction

### Single DID Link

```solidity
function linkDid(
    LinkDidRequest calldata req,
    bytes calldata proof,
    LinkDidAttestation[] calldata attestations
) external;
```

### Batch DID Link (recommended for account + data_room)

```solidity
function linkDidBatch(
    LinkDidRequest[] calldata reqs,
    bytes[] calldata proofs,
    LinkDidAttestation[][] calldata attestations
) external;
```

**Batch rules:**
- All three arrays must have equal length.
- Empty arrays revert with `BatchEmpty`.
- Each item in the batch must have a **unique `requestId`**. Duplicate request IDs within a single batch cause an atomic revert.
- The batch is fully atomic: if any single item fails, the entire transaction reverts.

**Access control:** The caller must have `RELAYER_ROLE` on the registry.

**Pause:** Both functions revert with `EnforcedPause` if the registry is paused.

---

## 7. Building a `LinkDidRequest`

| Field | How to populate |
|---|---|
| `oclId` | Derive from the user's token-bound account address per §5. |
| `provider` | `keccak256("odf")` — always this value for Kamu/ODF DIDs. |
| `subject` | `keccak256("account")` for the account DID, `keccak256("data_room")` for the data room DID. |
| `did` | The full DID string from the Kamu response, e.g. `"did:odf:ed25519:z6MkhaXgBZDvot..."`. Must be non-empty. |
| `requestId` | A globally unique `bytes32`. Generate with `keccak256(abi.encodePacked(uuid))` or similar. **Every request ever submitted must use a unique requestId.** Re-using a requestId — even for a different oclId — will revert with `RequestAlreadyUsed`. |
| `deadline` | Unix timestamp (seconds). The transaction must be mined before this time. Recommend: `block.timestamp + 1 hour` or similar. |

---

## 8. Computing `requestHash` (Domain-Bound EIP-712 Digest)

The `requestHash` is a **full EIP-712 digest** — a struct hash combined with the registry's domain separator. The registry computes it on-chain via `_hashTypedDataV4(_hashRequest(req))`. The BE must compute the **identical** hash off-chain because it is an input to the Molecule attestation.

**Step 1: Compute the struct hash**

```typescript
const LINK_DID_REQUEST_TYPEHASH = keccak256(
  "LinkDidRequest(bytes32 oclId,bytes32 provider,bytes32 subject,string did,bytes32 requestId,uint256 deadline)"
);

function hashStructLinkDidRequest(req: LinkDidRequest): string {
  return keccak256(
    abiEncode(
      ["bytes32", "bytes32", "bytes32", "bytes32", "bytes32", "bytes32", "uint256"],
      [
        LINK_DID_REQUEST_TYPEHASH,
        req.oclId,
        req.provider,
        req.subject,
        keccak256(toUtf8Bytes(req.did)),  // EIP-712: dynamic string is keccak-hashed
        req.requestId,
        req.deadline
      ]
    )
  );
}
```

**Step 2: Apply the registry's EIP-712 domain separator**

```typescript
const registryDomainSep = computeDomainSeparator(
  "MoleculeOclDidRegistry", "1", chainId, registryProxyAddress
);
const requestHash = keccak256(concat(["0x1901", registryDomainSep, structHash]));
```

**Critical:** Use `abi.encode` (ABI-padded to 32 bytes), NOT `abi.encodePacked`. The `did` field is a dynamic `string` and must be hashed as `keccak256(bytes(did))` before inclusion, per EIP-712 encoding rules for dynamic types.

The `requestHash` is a **full EIP-712 digest** bound to the registry's domain (chain ID + contract address). This ensures cross-chain and cross-contract replay protection at the registry level. Using only the bare struct hash (without the domain separator) will produce a different value than the on-chain computation.

---

## 9. Proof Bytes: Canonicalization Rules

The `proof` parameter is the raw ed25519 signature bytes returned by Kamu's signing response.

**MUST:**
- Hex-decode the `signature` field from Kamu's response directly to `bytes`.
- Pass these exact bytes as the `proof` parameter to `linkDid`/`linkDidBatch`.

**MUST NOT:**
- JSON-encode, wrap in an object, or concatenate with other data.
- Re-encode, pad, or transform the bytes in any way.
- Use a different field from the Kamu response.

The registry computes `proofHash = keccak256(proof)` and stores it. The Kamu attestation is verified against this same `proofHash`. If the proof bytes are transformed between Kamu's response and the transaction, the Kamu attestation will not match and the transaction will revert.

---

## 10. Attestation Signatures

Each `linkDid` call requires exactly 2 attestations in the `attestations[]` array: one from Kamu and one from Molecule. **The order does not matter** — the verifier resolves signers by `ecrecover` result, not array position.

Each attestation has the structure:
```typescript
{
  verifierId: keccak256("odf/co-attest/v1"),  // MUST match this exact value
  signature: <65-byte secp256k1 signature>     // r (32B) ++ s (32B) ++ v (1B)
}
```

### 10.1 Kamu Attestation (Raw ECDSA)

Kamu signs `proofHash` using **raw ECDSA** — the secp256k1 signing function applied directly to the 32-byte hash.

```
proofHash = keccak256(proof)
kamuSignature = ecdsaSign(kamuPrivateKey, proofHash)
```

**THIS IS NOT `personal_sign` / `eth_sign` / EIP-191.**

Most Ethereum signing libraries add a `"\x19Ethereum Signed Message:\n32"` prefix by default. Kamu's signing endpoint MUST NOT use any prefix. If the prefix is added, `ECDSA.recover(proofHash, sig)` will recover a different address and the transaction will revert with `MissingAttester`.

**Verification by the contract:**
```solidity
address recovered = ECDSA.recover(proofHash, attestation.signature);
// recovered must equal the allowlisted kamuAttester address
```

**Signature format:** 65 bytes, packed as `r (32B) || s (32B) || v (1B)`.

### 10.2 Molecule Attestation (EIP-712)

Molecule signs a `CoAttestationBinding` struct using standard EIP-712 typed data signing, under the **verifier's** EIP-712 domain (not the registry's domain).

**Step 1: Compute the struct hash**

```typescript
const CO_ATTESTATION_BINDING_TYPEHASH = keccak256(
  "CoAttestationBinding(bytes32 requestHash,bytes32 verifierId,bytes32 proofHash)"
);

const bindingHash = keccak256(
  abiEncode(
    ["bytes32", "bytes32", "bytes32", "bytes32"],
    [
      CO_ATTESTATION_BINDING_TYPEHASH,
      requestHash,   // from §8 (domain-bound EIP-712 digest, NOT the bare struct hash)
      verifierId,    // keccak256("odf/co-attest/v1")
      proofHash      // keccak256(proof)
    ]
  )
);
```

**Step 2: Compute the EIP-712 domain separator for the VERIFIER contract**

```typescript
const DOMAIN_TYPEHASH = keccak256(
  "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
);

const domainSeparator = keccak256(
  abiEncode(
    ["bytes32", "bytes32", "bytes32", "uint256", "address"],
    [
      DOMAIN_TYPEHASH,
      keccak256(toUtf8Bytes("OdfCoAttestVerifier")),  // verifier name
      keccak256(toUtf8Bytes("1")),                     // verifier version
      chainId,
      odfCoAttestVerifierAddress                       // verifier contract address
    ]
  )
);
```

**Step 3: Compute the full EIP-712 digest and sign**

```typescript
const digest = keccak256(
  concat(["0x1901", domainSeparator, bindingHash])
  // This is: "\x19\x01" ++ domainSeparator ++ bindingHash
);

const moleculeSignature = ecdsaSign(moleculePrivateKey, digest);
```

**Important:** The `verifyingContract` is the `OdfCoAttestVerifier` address, NOT the registry proxy address. A signature under the wrong domain will recover to a different address and revert.

**Verification by the contract:**
```solidity
bytes32 bindingHash = _hashCoAttestationBinding(requestHash, VERIFIER_ID, proofHash);
bytes32 moleculeDigest = _hashTypedDataV4(bindingHash);  // applies verifier domain
address recovered = ECDSA.recover(moleculeDigest, attestation.signature);
// recovered must equal the allowlisted moleculeAttester address
```

---

## 11. Assembling the Full Transaction

Putting it all together for a single `linkDid` call:

```typescript
// 1. Build the request
const req = {
  oclId:     deriveEvmOclId(tbaAddress),
  provider:  keccak256("odf"),
  subject:   keccak256("account"),
  did:       "did:odf:ed25519:z6Mkh...",
  requestId: generateUniqueRequestId(),
  deadline:  Math.floor(Date.now() / 1000) + 3600,
};

// 2. Get proof from Kamu (raw ed25519 signature bytes)
const proof = hexDecode(kamuResponse.signature);

// 3. Compute derived values
const proofHash    = keccak256(proof);
const structHash   = hashStructLinkDidRequest(req);           // struct hash (§8 step 1)
const registryDomainSep = computeRegistryDomainSeparator(chainId, registryProxyAddress);
const requestHash  = keccak256(concat(["0x1901", registryDomainSep, structHash]));  // §8 step 2

// 4. Get Kamu attestation (raw ECDSA over proofHash — from Kamu)
const kamuSig = kamuResponse.attestation; // or sign locally if Kamu provides the key

// 5. Produce Molecule attestation (EIP-712 — signed by Molecule key)
const moleculeSig = signMoleculeAttestation(requestHash, proofHash); // per §10.2

// 6. Build attestation array
const attestations = [
  { verifierId: keccak256("odf/co-attest/v1"), signature: kamuSig },
  { verifierId: keccak256("odf/co-attest/v1"), signature: moleculeSig },
];

// 7. Submit transaction (from relayer wallet)
await registry.linkDid(req, proof, attestations);
```

---

## 12. Batch Linking (Account + Data Room)

The typical Kamu flow links two subjects atomically: `account` and `data_room`. Use `linkDidBatch` with 2 items.

```typescript
const reqs = [
  { ...baseFields, subject: keccak256("account"),   did: accountDid,   requestId: id1 },
  { ...baseFields, subject: keccak256("data_room"), did: dataRoomDid,  requestId: id2 },
];
const proofs = [proof, proof];  // same proof can be used if from same Kamu response

// Compute domain-bound requestHash for each item (§8)
const registryDomainSep = computeRegistryDomainSeparator(chainId, registryProxyAddress);
const reqHash0 = keccak256(concat(["0x1901", registryDomainSep, hashStructLinkDidRequest(reqs[0])]));
const reqHash1 = keccak256(concat(["0x1901", registryDomainSep, hashStructLinkDidRequest(reqs[1])]));

const attestations = [
  buildAttestations(reqHash0, keccak256(proof)),
  buildAttestations(reqHash1, keccak256(proof)),
];

await registry.linkDidBatch(reqs, proofs, attestations);
```

**Each item MUST have a unique `requestId`.** Even though they are in the same batch, the registry consumes each requestId independently. Using the same requestId for both items will cause the second to revert with `RequestAlreadyUsed`, reverting the entire batch.

**Each item gets its own `requestHash`** because the `subject` (and potentially `did`) differ. This means each item needs **its own pair of attestation signatures** — you cannot reuse one Molecule signature for both items.

---

## 13. Reading DID State

### Get Active DID (read-only, no gas)

```typescript
const did = await registry.getActiveDid(oclId, provider, subject);
// Returns "" if no DID is linked
```

### Check if a Request ID was Used

```typescript
const used = await registry.usedRequestId(requestId);
// Returns true if the requestId has been consumed
```

### Get Full DID Record

```typescript
const [did, active, version, updatedAt, tier, proofHash, proofBlockNumber] =
  await registry.didRecord(oclId, provider, subject, didHash);
```

Where `didHash = keccak256(bytes(didString))`.

---

## 14. Error Handling

The registry reverts with typed errors. The BE should decode these for diagnostics.

| Error | Cause | BE Action |
|---|---|---|
| `RequestExpired(deadline, nowTs)` | Transaction mined after `deadline` | Use a longer deadline or submit faster |
| `RequestAlreadyUsed(requestId)` | `requestId` was consumed by a prior tx | Generate a new unique `requestId` and retry |
| `InvalidOclId(oclId)` | oclId has zero version, zero namespace, or non-zero padding | Fix oclId derivation |
| `EmptyDid()` | `did` string is empty | Ensure the DID string is populated |
| `NoVerifierConfigured(provider, subject)` | No verifier registered for the provider/subject pair | Admin must call `setVerifier` first |
| `BatchLengthMismatch(reqs, proofs, attestations)` | Array lengths differ | Fix array construction |
| `BatchEmpty()` | Empty arrays passed to `linkDidBatch` | Ensure at least one item |
| `InvalidVerifier(address)` | Zero-address verifier in `setVerifier` | Admin error — not a relayer concern |
| `MissingAttester(expected)` | ecrecover didn't match kamuAttester or moleculeAttester | Wrong signing key, wrong digest, or signature prefix issue (see §18) |
| `DuplicateAttester(attester)` | Both attestations recovered to the same address | Both sigs were produced by the same key |
| `VerifierIdMismatch(expected, actual)` | Attestation's `verifierId` doesn't match verifier's policy | Use the correct `verifierId` constant |
| `InvalidAttestationCount(count)` | Not exactly 2 attestations | Always provide exactly 2 |
| `EnforcedPause()` | Registry is paused | Wait for admin to unpause |
| `AccessControlUnauthorizedAccount(account, role)` | Caller doesn't have `RELAYER_ROLE` | Submit from the authorized relayer address |

---

## 15. Relayer Key Management

- The relayer address is granted `RELAYER_ROLE` during registry initialization.
- The relayer can be rotated by the admin via `setRelayer(oldRelayer, newRelayer)`.
- The relayer key does NOT sign the DID request or attestations — it only signs the Ethereum transaction itself.
- The Molecule attester key (used for the EIP-712 CoAttestationBinding) is a **separate key** managed by the `OdfCoAttestVerifier`. It is NOT the relayer key.

**Key separation:**

| Key | Purpose | Managed by |
|---|---|---|
| Relayer key | Signs the `linkDid`/`linkDidBatch` Ethereum transaction | BE wallet / KMS |
| Molecule attester key | Signs EIP-712 `CoAttestationBinding` off-chain | Molecule BE (separate from relayer) |
| Kamu attester key | Signs `proofHash` via raw ECDSA | Kamu infrastructure |

---

## 16. End-to-End Flow Walkthrough

```
1. User creates an OCL account (mint NFT + ERC-6551 TBA)
   └─▸ BE records the tbaAddress and derives oclId

2. Kamu processes the DID binding request
   └─▸ Returns: { did, proof (ed25519 sig hex), kamuAttestation (secp256k1 sig) }

3. BE receives Kamu response
   ├─▸ proof     = hexDecode(kamuResponse.signature)  // raw bytes
   ├─▸ proofHash = keccak256(proof)
   └─▸ Stores kamuAttestation signature bytes

4. BE builds LinkDidRequest
   ├─▸ oclId     = deriveEvmOclId(tbaAddress)
   ├─▸ provider  = keccak256("odf")
   ├─▸ subject   = keccak256("account") or keccak256("data_room")
   ├─▸ did       = kamuResponse.did
   ├─▸ requestId = freshUniqueId()
   └─▸ deadline  = now + 1hr

5. BE computes requestHash (domain-bound EIP-712 digest)
   ├─▸ structHash      = hashStructLinkDidRequest(req)   // struct hash (§8 step 1)
   ├─▸ registryDomainSep = computeRegistryDomainSeparator(chainId, registryProxyAddress)
   └─▸ requestHash     = keccak256("\x19\x01" ++ registryDomainSep ++ structHash)  // §8 step 2

6. BE signs Molecule attestation
   └─▸ moleculeSig = signEIP712CoAttestationBinding(requestHash, proofHash)
       under verifier domain (name="OdfCoAttestVerifier", version="1",
       chainId=<target>, verifyingContract=<verifierAddress>)

7. BE assembles attestations array
   └─▸ [ {verifierId, kamuSig}, {verifierId, moleculeSig} ]  // order doesn't matter

8. BE submits tx from relayer wallet
   └─▸ registry.linkDid(req, proof, attestations)
       OR registry.linkDidBatch(reqs, proofs, attestations) for 2+ items

9. On-chain execution
   ├─▸ Registry checks: oclId valid, DID non-empty, deadline ok, requestId unused
   ├─▸ Registry computes requestHash and proofHash
   ├─▸ Registry calls verifier.verify(requestHash, proof, attestations)
   │   ├─▸ Verifier recovers Kamu signer from ecrecover(proofHash, kamuSig)
   │   └─▸ Verifier recovers Molecule signer from ecrecover(eip712Digest, moleculeSig)
   ├─▸ Registry marks requestId consumed
   └─▸ Registry stores DID record and emits DidLinked event
```

---

## 17. Pseudocode Reference Implementation

This TypeScript pseudocode shows the complete signing and encoding flow. Adapt to your actual framework (ethers.js v6 assumed).

```typescript
import { ethers } from "ethers";

// --- Constants (compute once, cache) ---
const PROVIDER_ODF       = ethers.keccak256(ethers.toUtf8Bytes("odf"));
const SUBJECT_ACCOUNT    = ethers.keccak256(ethers.toUtf8Bytes("account"));
const SUBJECT_DATA_ROOM  = ethers.keccak256(ethers.toUtf8Bytes("data_room"));
const VERIFIER_ID        = ethers.keccak256(ethers.toUtf8Bytes("odf/co-attest/v1"));

const LINK_DID_REQUEST_TYPEHASH = ethers.keccak256(ethers.toUtf8Bytes(
  "LinkDidRequest(bytes32 oclId,bytes32 provider,bytes32 subject,string did,bytes32 requestId,uint256 deadline)"
));

const CO_ATTESTATION_BINDING_TYPEHASH = ethers.keccak256(ethers.toUtf8Bytes(
  "CoAttestationBinding(bytes32 requestHash,bytes32 verifierId,bytes32 proofHash)"
));

const DOMAIN_TYPEHASH = ethers.keccak256(ethers.toUtf8Bytes(
  "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
));

// --- Derive OCL ID ---
function deriveEvmOclId(tbaAddress: string): string {
  const addr = BigInt(tbaAddress);
  const packed = (0x01n << 248n) | (0x01n << 240n) | addr;
  return ethers.zeroPadValue(ethers.toBeHex(packed), 32);
}

// --- Compute registry domain separator ---
function computeRegistryDomainSeparator(chainId: bigint, registryProxyAddress: string): string {
  return ethers.keccak256(
    ethers.AbiCoder.defaultAbiCoder().encode(
      ["bytes32", "bytes32", "bytes32", "uint256", "address"],
      [
        DOMAIN_TYPEHASH,
        ethers.keccak256(ethers.toUtf8Bytes("MoleculeOclDidRegistry")),
        ethers.keccak256(ethers.toUtf8Bytes("1")),
        chainId,
        registryProxyAddress,
      ]
    )
  );
}

// --- Compute requestHash (domain-bound EIP-712 digest) ---
function hashRequest(req: {
  oclId: string; provider: string; subject: string;
  did: string; requestId: string; deadline: bigint;
}, chainId: bigint, registryProxyAddress: string): string {
  // Step 1: struct hash
  const structHash = ethers.keccak256(
    ethers.AbiCoder.defaultAbiCoder().encode(
      ["bytes32", "bytes32", "bytes32", "bytes32", "bytes32", "bytes32", "uint256"],
      [
        LINK_DID_REQUEST_TYPEHASH,
        req.oclId,
        req.provider,
        req.subject,
        ethers.keccak256(ethers.toUtf8Bytes(req.did)),
        req.requestId,
        req.deadline,
      ]
    )
  );

  // Step 2: apply registry domain separator
  const registryDomainSep = computeRegistryDomainSeparator(chainId, registryProxyAddress);
  return ethers.keccak256(ethers.concat(["0x1901", registryDomainSep, structHash]));
}

// --- Sign Molecule attestation (EIP-712) ---
function signMoleculeAttestation(
  moleculeSigner: ethers.SigningKey,  // Molecule's secp256k1 private key
  requestHash: string,
  proofHash: string,
  chainId: bigint,
  verifierAddress: string,
): string {
  // Struct hash
  const bindingHash = ethers.keccak256(
    ethers.AbiCoder.defaultAbiCoder().encode(
      ["bytes32", "bytes32", "bytes32", "bytes32"],
      [CO_ATTESTATION_BINDING_TYPEHASH, requestHash, VERIFIER_ID, proofHash]
    )
  );

  // Domain separator (verifier domain, NOT registry domain)
  const domainSep = ethers.keccak256(
    ethers.AbiCoder.defaultAbiCoder().encode(
      ["bytes32", "bytes32", "bytes32", "uint256", "address"],
      [
        DOMAIN_TYPEHASH,
        ethers.keccak256(ethers.toUtf8Bytes("OdfCoAttestVerifier")),
        ethers.keccak256(ethers.toUtf8Bytes("1")),
        chainId,
        verifierAddress,
      ]
    )
  );

  // EIP-712 digest
  const digest = ethers.keccak256(
    ethers.concat(["0x1901", domainSep, bindingHash])
  );

  // Sign (raw ECDSA over digest — this IS standard for EIP-712)
  const sig = moleculeSigner.sign(digest);
  return ethers.Signature.from(sig).serialized; // 65 bytes: r ++ s ++ v
}

// --- Build attestations array ---
function buildAttestations(
  kamuSig: string,      // 65 bytes from Kamu
  moleculeSig: string,  // 65 bytes from signMoleculeAttestation
): Array<{verifierId: string; signature: string}> {
  return [
    { verifierId: VERIFIER_ID, signature: kamuSig },
    { verifierId: VERIFIER_ID, signature: moleculeSig },
  ];
}
```

---

## 18. Common Pitfalls

### Kamu attestation uses `personal_sign` or `eth_sign` instead of raw ECDSA

This is the single most likely integration failure. If Kamu signs with `eth_sign` (which adds `"\x19Ethereum Signed Message:\n32"` prefix), the recovered address will not match `kamuAttester` and the tx will revert with `MissingAttester(kamuAddr)`.

**How to verify:** Locally compute `ecrecover(proofHash, kamuSig)` and confirm it equals the registered `kamuAttester` address. If it doesn't, the signing method is wrong.

### Using the registry's domain for Molecule's signature instead of the verifier's

The `verifyingContract` in Molecule's EIP-712 domain must be the `OdfCoAttestVerifier` address, NOT the registry proxy address. These are different contracts with different addresses.

### Encoding `did` as raw bytes instead of `keccak256(bytes(did))`

In the `requestHash` computation, the `did` field is a dynamic EIP-712 type. Per EIP-712, dynamic types are encoded as their keccak256 hash, not their raw value. Passing raw bytes instead of the hash will produce a different `requestHash`.

### Reusing `requestId` values

Request IDs are consumed globally — not per-oclId. A requestId used for one entity cannot be reused for a different entity. Always generate a fresh unique ID for every request.

### Transforming proof bytes before submission

The `proof` bytes submitted on-chain must be the exact bytes from Kamu's response. Any transformation (JSON wrapping, base64 re-encoding, concatenation with metadata) changes `keccak256(proof)`, which breaks the Kamu attestation verification.

### Wrong signature byte order

Signatures must be 65 bytes in `r (32) || s (32) || v (1)` order. Some libraries return `v || r || s`. Ensure you match the `r ++ s ++ v` format expected by OpenZeppelin's `ECDSA.recover`.

### Using the bare struct hash as `requestHash` instead of the domain-bound hash

The `requestHash` must include the registry's EIP-712 domain separator (chain ID + registry proxy address). Using only the struct hash (output of `hashStructLinkDidRequest`) without applying the domain separator will produce a different value than the on-chain computation, causing the Molecule attestation to fail verification. See §8 for the two-step computation.

### Deadline too tight

The `deadline` is compared against `block.timestamp` at execution time. If the deadline is too close to the current time, the tx may revert if it takes a block or two to be included. Use at least 10-15 minutes buffer, preferably 1 hour.

---

## 19. Events to Index

The BE or an indexer should listen for these events for state tracking:

### `DidLinked`

```solidity
event DidLinked(
    bytes32 indexed oclId,
    bytes32 indexed provider,
    bytes32 subject,
    string did,
    bytes32 didHash,
    uint64 version,
    VerificationTier tier,
    bytes32 requestHash,
    bytes proof,
    LinkDidAttestation[] attestations
);
```

Emitted on every successful DID link or rotation. `proof` and `attestations` are included for off-chain audit/replay.

### `DidDeactivated`

```solidity
event DidDeactivated(
    bytes32 indexed oclId,
    bytes32 indexed provider,
    bytes32 indexed subject,
    bytes32 didHash,
    uint64 version,
    bytes32 requestId
);
```

Emitted when a previously active DID is replaced by a new one. `requestId` identifies which new link caused the deactivation.

### `VerifierSet`

```solidity
event VerifierSet(bytes32 indexed provider, bytes32 indexed subject, address verifier);
```

Admin event: verifier contract changed for a provider/subject pair.

### `RelayerUpdated`

```solidity
event RelayerUpdated(address indexed oldRelayer, address indexed newRelayer);
```

Admin event: relayer address rotated.
