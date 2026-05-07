# Backend Implementation Guide: DID Linking via `MoleculeOclDidRegistry`

This document is a **self-contained implementation reference** for the Molecule backend (BE) that must perform DID linking against the `MoleculeOclDidRegistry` smart contract. It describes, at implementation granularity, how to construct every payload, compute every hash, produce every signature, submit the transaction, and interpret the resulting events and errors.

> **Reader assumption:** You have not read the Solidity source of the registry. Everything you need to replicate on-chain behavior is specified here. Where ground truth is required, the canonical reference is the integration test `test/integration/MoleculeOclDidRegistryFlow.t.sol`, which exercises the full flow.

---

## Table of Contents

1. [System Overview](#1-system-overview)
2. [The Three Signatures](#2-the-three-signatures)
3. [Deployed Addresses (Base Sepolia)](#3-deployed-addresses-base-sepolia)
4. [Data Types](#4-data-types)
5. [Constants the BE Must Replicate](#5-constants-the-be-must-replicate)
6. [OCL Identity](#6-ocl-identity)
7. [OCL Creation Pre-Flow](#7-ocl-creation-pre-flow)
8. [`LinkDidRequest` and `requestHash`](#8-linkdidrequest-and-requesthash)
9. [Proof Bytes (the ed25519 signature)](#9-proof-bytes-the-ed25519-signature)
10. [Kamu Attestation (raw ECDSA over `proofHash`)](#10-kamu-attestation-raw-ecdsa-over-proofhash)
11. [Molecule Attestation (EIP-712 over `CoAttestationBinding`)](#11-molecule-attestation-eip-712-over-coattestationbinding)
12. [Submitting `linkDid` / `linkDidBatch`](#12-submitting-linkdid--linkdidbatch)
13. [Batch Semantics](#13-batch-semantics)
14. [DID Rotation and Deactivation](#14-did-rotation-and-deactivation)
15. [Reading Registry State](#15-reading-registry-state)
16. [Events to Index](#16-events-to-index)
17. [Error Reference](#17-error-reference)
18. [Common Integration Pitfalls](#18-common-integration-pitfalls)
19. [Reference Implementation](#19-reference-implementation)
20. [Worked Example: OCL ID Packing](#20-worked-example-ocl-id-packing)
21. [Key Management Note](#21-key-management-note)

---

## 1. System Overview

```
┌────────┐  ed25519 + ECDSA  ┌────────────┐  linkDid tx   ┌─────────────────────────┐  verify()  ┌──────────────────────┐
│  Kamu  │──────────────────▸│ Molecule BE│──────────────▸│ MoleculeOclDidRegistry  │───────────▸│ OdfCoAttestVerifier  │
│        │                   │  (relayer) │               │     (UUPS proxy)        │            │                      │
└────────┘                   └────────────┘               └─────────────────────────┘            └──────────────────────┘
```

**Actors**

| Actor | Role |
|---|---|
| **Kamu node** | Custodies the DID's ed25519 key; custodies a secp256k1 "node attestation" key. Signs the EIP-712 `LinkDidRequest` digest with the ed25519 key (the "proof") and attests to it with the secp256k1 key (the "Kamu attestation"). |
| **Molecule BE** | Prepares the `LinkDidRequest`, computes `requestHash`, calls Kamu, verifies Kamu's attestation server-side, produces Molecule's own EIP-712 attestation, and submits the `linkDid` / `linkDidBatch` transaction from the relayer address. |
| **`MoleculeOclDidRegistry`** | Enforces shared controls (oclId validity, deadline, replay nonce, non-empty DID), dispatches to a verifier registered for the `(provider, subject)` pair, stores DID state, and emits events. Only addresses with `RELAYER_ROLE` can submit. |
| **`OdfCoAttestVerifier`** | The verifier registered for `(provider = keccak256("odf"), subject ∈ {account, data_room})`. Verifies the two ECDSA attestations in the `attestations[]` array and returns `VerificationTier.CO_ATTESTED` on success. |

**High-level flow (single DID link):**

1. The OCL account already exists on-chain (LabNFT minted; ERC-6551 TBA deployed).
2. BE constructs a `LinkDidRequest`.
3. BE computes `requestHash = EIP-712 digest(LinkDidRequest)` under the **Registry** domain.
4. BE calls Kamu's `/keys/{did}/sign/eip712?includeNodeProof=true` endpoint with the typed data. Kamu returns `{ signature: <ed25519 over requestHash>, proof: { signature: <Kamu ECDSA over keccak256(signature)> } }`.
5. BE verifies Kamu's ECDSA attestation locally (`ecrecover(keccak256(ed25519Sig), kamuAttestationSig) == kamuAttester`).
6. BE produces Molecule's EIP-712 attestation over `CoAttestationBinding(requestHash, verifierId, proofHash)` under the **Verifier** domain.
7. BE submits `linkDid(req, proof, [kamuAttestation, moleculeAttestation])` from the relayer wallet.
8. Registry validates, calls the verifier, stores the record, emits `DidLinked`.

---

## 2. The Three Signatures

There are **three distinct cryptographic signatures** in this flow. Confusing them is the single largest source of integration failure. Hold this table in mind.

| # | Name | Signer | Curve | What is signed (input) | How it is encoded | Verified on-chain? | Purpose |
|---|---|---|---|---|---|---|---|
| 1 | **ed25519 proof** | Kamu (as DID controller) | Ed25519 | The **full EIP-712 `requestHash`** under the **Registry** domain (see §8) | 64-byte ed25519 signature, delivered as raw bytes in the `proof` parameter to `linkDid` | **No** — ed25519 cannot be verified efficiently in EVM. Stored and emitted in `DidLinked.proof` for off-chain audit. | Proves the DID's private key controller authorized this specific link. Any party reading the `DidLinked` event can re-verify this signature against the DID's public key off-chain. |
| 2 | **Kamu attestation** | Kamu node | secp256k1 (raw ECDSA) | `proofHash = keccak256(proof)` — **no EIP-191 prefix, no EIP-712 wrapping** | 65-byte `r ‖ s ‖ v` secp256k1 signature | **Yes** — `OdfCoAttestVerifier` calls `ECDSA.recover(proofHash, sig)` and asserts the result equals the allowlisted `kamuAttester` address. | Kamu node attests "I produced this ed25519 proof." Anchors the off-chain proof to an on-chain-identifiable node key. |
| 3 | **Molecule attestation** | Molecule BE | secp256k1 (EIP-712) | EIP-712 digest of `CoAttestationBinding(requestHash, verifierId, proofHash)` under the **Verifier** domain (see §11) | 65-byte `r ‖ s ‖ v` secp256k1 signature | **Yes** — `OdfCoAttestVerifier` calls `ECDSA.recover(moleculeDigest, sig)` and asserts the result equals the allowlisted `moleculeAttester` address. | Co-attestation: Molecule independently binds the request hash and the proof hash together, preventing Kamu from unilaterally linking DIDs without Molecule's acknowledgement. |

Key corollaries:

- The ed25519 proof's **payload is the same `requestHash` that the registry computes on-chain**. This was confirmed with Kamu. It is what makes `DidLinked` events self-auditable: anyone reading `(requestHash, proof, did)` from the event can re-verify the ed25519 signature against the DID's public key without trusting the registry or the attesters.
- The two on-chain attestations sign **different digests** with the **same curve (secp256k1)**. Kamu's is raw ECDSA over a 32-byte hash; Molecule's is EIP-712 over a typed struct. They are not interchangeable.
- The two on-chain attestations use **different EIP-712 domains** (Registry domain for the struct that `requestHash` derives from; Verifier domain for `CoAttestationBinding`). This is intentional: it prevents domain cross-replay.

---

## 3. Deployed Addresses (Base Sepolia)

Source: `deployments/out/deployments.generated.json`.

| Contract / key | Address | Purpose |
|---|---|---|
| `MoleculeOclDidRegistry` (proxy) | `0x4F161EFABB094cB66791EE70b57ec9558e932230` | `verifyingContract` for the **Registry** EIP-712 domain. Target for `linkDid`/`linkDidBatch`/read calls. |
| `MoleculeOclDidRegistry` (implementation) | `0x492F6d96C6c1B5Fea0381f4C229B12d3B2731F5e` | Implementation behind the proxy. Do not call directly. |
| `OdfCoAttestVerifier` | `0x7bCF5B7946C6A71622bB912b4fe01F7Ab57638c1` | `verifyingContract` for the **Verifier** EIP-712 domain used by Molecule's attestation. |
| `OclDerivationConfig` | `0xb164f81C67BF0D2AaD7BbBab02f7164c9C4a0B51` | Canonical `tokenId → account` resolver. Used by the registry's semantic binding check and by BE to look up the canonical TBA for an `oclId`. |
| `LabNFT` (proxy) | `0xfE1Deaa8Ca7D27d7596edbDB549AA3C427010c55` | The NFT contract; `tokenId` source for `oclId`. |
| `OnChainLabFactory` | `0xeFDa69c3722b7822E6c4CDa714d5Ee9091680ebA` | Mints LabNFTs and creates ERC-6551 accounts. Exposes `accountOfToken(tokenId)` and `oclIdOfToken(tokenId)`. |
| Registry admin | `0xc60B3c17e6b7008Ba4121097A0F789fcB0377eD1` | Holds `DEFAULT_ADMIN_ROLE` and `UPGRADER_ROLE` on the registry. |
| Registry relayer | `0x44a1aA4D42d2b44948dCeAddb3ecee2Cce7a64Af` | Currently the sole holder of `RELAYER_ROLE`. The registry checks the role, not this specific address — admin can grant the role to additional addresses. BE transactions must be signed by a key that holds `RELAYER_ROLE`; verify dynamically with `registry.hasRole(RELAYER_ROLE, addr)` rather than comparing to this literal. |
| Kamu attester | `0x4F28C344853CAc9dD6C397404c2D3d17A4cC3AED` | Allowlisted secp256k1 address that Kamu's ECDSA attestation must `ecrecover` to. |
| Molecule attester | `0x5313923aD84C07D572cf2C3ac4F52a893C2e4a4F` | Allowlisted secp256k1 address that Molecule's EIP-712 attestation must `ecrecover` to. |

**Chain ID:** `84532` (Base Sepolia).

Attester and relayer addresses can be rotated by admin; always read them from the contract at runtime rather than hard-coding (`registry.hasRole(RELAYER_ROLE, ...)`, `verifier.kamuAttester()`, `verifier.moleculeAttester()`).

---

## 4. Data Types

All structs and the enum below are defined in `IMoleculeOclDidRegistry`.

### `LinkDidRequest`

```solidity
struct LinkDidRequest {
    bytes32 oclId;       // see §6
    bytes32 provider;    // keccak256("odf")
    bytes32 subject;     // keccak256("account") | keccak256("data_room")
    string  did;         // full DID string, e.g. "did:odf:ed25519:z6Mk..."; must be non-empty
    bytes32 requestId;   // globally unique replay nonce; see §8
    uint256 deadline;    // unix seconds; on-chain check reverts iff deadline < block.timestamp (so equality passes; see §8)
}
```

### `LinkDidAttestation`

```solidity
struct LinkDidAttestation {
    bytes32 verifierId;  // must equal keccak256("odf/co-attest/v1")
    bytes   signature;   // 65 bytes: r (32) || s (32) || v (1)
}
```

### `DidLinkRecord` (storage shape)

```solidity
struct DidLinkRecord {
    string            did;
    bool              active;
    uint64            version;          // monotonic per (oclId, provider, subject, didHash)
    uint64            updatedAt;        // block.timestamp of last mutation
    VerificationTier  tier;             // always CO_ATTESTED for ODF flow today
    bytes32           proofHash;        // keccak256(proof) at time of linking
    uint256           proofBlockNumber; // block.number when DidLinked was emitted
}
```

The Solidity-auto-generated getter on the `didRecord` mapping returns a flattened 7-field tuple in this exact order — **not** a `DidLinkRecord` struct. Clients must decode positionally:

```solidity
(
    string memory did,
    bool active,
    uint64 version,
    uint64 updatedAt,
    IMoleculeOclDidRegistry.VerificationTier tier,
    bytes32 proofHash,
    uint256 proofBlockNumber
) = registry.didRecord(oclId, provider, subject, didHash);
```

See §15 for the read-path reference.

### `VerificationTier`

```solidity
enum VerificationTier {
    ONCHAIN_VERIFIED, // 0 — reserved for future on-chain-verifiable DID methods; not used by ODF
    CO_ATTESTED       // 1 — returned by OdfCoAttestVerifier
}
```

---

## 5. Constants the BE Must Replicate

These are defined in `src/types/Constants.sol`. The BE must compute byte-identical values; the source of truth is always the contract.

### `bytes32` constants (all `keccak256(utf8(...))`)

| Name | Preimage (UTF-8 string) |
|---|---|
| `DID_REGISTRY_PROVIDER_ODF` | `odf` |
| `DID_REGISTRY_SUBJECT_ACCOUNT` | `account` |
| `DID_REGISTRY_SUBJECT_DATA_ROOM` | `data_room` |
| `ODF_CO_ATTEST_VERIFIER_ID` | `odf/co-attest/v1` |

### EIP-712 type hashes

| Name | Type string (hash with keccak256 exactly as written — no whitespace changes) |
|---|---|
| `DID_REGISTRY_LINK_DID_REQUEST_TYPEHASH` | `LinkDidRequest(bytes32 oclId,bytes32 provider,bytes32 subject,string did,bytes32 requestId,uint256 deadline)` |
| `CO_ATTESTATION_BINDING_TYPEHASH` | `CoAttestationBinding(bytes32 requestHash,bytes32 verifierId,bytes32 proofHash)` |
| `DID_REGISTRY_EIP712_DOMAIN_TYPEHASH` | `EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)` |

### EIP-712 domains

Two distinct domains are used in this flow. Do not mix them.

**Registry domain** — used for (a) the Kamu `sign/eip712` request payload, and (b) the on-chain derivation of `requestHash` that the verifier receives:

| Field | Value |
|---|---|
| `name` | `MoleculeOclDidRegistry` |
| `version` | `1` |
| `chainId` | target chain (e.g. `84532` for Base Sepolia) |
| `verifyingContract` | Registry **proxy** address (NOT the implementation) |

**Verifier domain** — used **only** for Molecule's `CoAttestationBinding` signature:

| Field | Value |
|---|---|
| `name` | `OdfCoAttestVerifier` |
| `version` | `1` |
| `chainId` | target chain |
| `verifyingContract` | `OdfCoAttestVerifier` address |

---

## 6. OCL Identity

An `oclId` is a packed `bytes32` identifying a specific OCL entity (a LabNFT + its canonical ERC-6551 account).

### Layout (v1 EVM)

```
byte offset: 0      1        2 — 11           12 — 31
             version namespace tokenId (10B)   address (20B)
             0x01    0x01     uint80           canonical TBA (uint160)
```

### Derivation formula

```
oclId = bytes32(
    (uint256(0x01) << 248)
  | (uint256(0x01) << 240)
  | (uint256(tokenId) << 160)
  | uint256(uint160(tba))
)
```

Constraints:
- `tba` must not be `address(0)`.
- `tokenId` must fit in `uint80` (≤ `2^80 − 1`).

### How the BE should obtain `oclId`

Three equivalent options; pick whichever is most convenient for the current call path:

1. **Read from the account.** The OCL account exposes `function oclId() view returns (bytes32)`. If the BE already has the account address, this is one RPC call and needs no derivation logic.
2. **Read from the factory.** `OnChainLabFactory.oclIdOfToken(tokenId)` returns the canonical `oclId` for a token. Also: `oclIdsOfTokens(tokenId[])` for batches.
3. **Derive locally.** Call `OclDerivationConfig.accountOf(tokenId)` (or `LabNFT.accountOf(tokenId)`) to get the canonical TBA, then apply the packing formula above.

**All three yield the same `bytes32`.** The registry's semantic binding check (see §17 — `OclIdTokenAccountBindingMismatch`) rejects any `oclId` whose embedded `(tokenId, address)` does not match the canonical derivation, so the BE must not hand-roll a different packing.

### Validation (enforced by the registry)

- Byte 0 (version) must be non-zero.
- Byte 1 (namespace) must be non-zero.
- For `(version, namespace) = (0x01, 0x01)`: `OclDerivationConfig.accountOf(extractTokenId(oclId))` must equal `extractAddress(oclId)`. Non-EVM and future versions skip this check for forward compatibility.

---

## 7. OCL Creation Pre-Flow

DID linking requires an OCL account to exist on-chain. Typical path:

1. Frontend (or BE) calls `OnChainLabFactory.mintAndCreateAccount(to)` — mints a LabNFT to `to` and deploys its canonical ERC-6551 account in a single transaction. Returns `(account, tokenId)`.
2. BE records `(tokenId, account)` and derives `oclId` by any method in §6.
3. BE calls Kamu's project-creation API to provision the Kamu-side resources (account DID, data room DID).
4. BE now has everything needed to build `LinkDidRequest` payloads for each `(subject, did)` pair and proceed with §8–§12.

If the account already exists (subsequent linkings, or a user linking a pre-existing OCL), skip to step 2. `createAccount(tokenId)` is idempotent.

---

## 8. `LinkDidRequest` and `requestHash`

### Field population

| Field | How to populate |
|---|---|
| `oclId` | Per §6. |
| `provider` | `keccak256("odf")`. |
| `subject` | `keccak256("account")` for the account DID, `keccak256("data_room")` for the data room DID. |
| `did` | The DID string returned by Kamu. Must be non-empty. |
| `requestId` | A globally unique `bytes32`. Suggested: `keccak256(uuidv7 ‖ oclId ‖ subject)` or any domain-separated UUID derivative. **Uniqueness is global across the entire registry, not per-oclId.** Reusing a `requestId` — even for a different oclId — reverts `RequestAlreadyUsed`. |
| `deadline` | Unix seconds. On-chain check is `if (req.deadline < block.timestamp) revert`, so `deadline == block.timestamp` is technically allowed at inclusion. In practice, set the value strictly greater with 15–60 minutes of headroom to absorb mempool delay and block-time drift. |

### `requestHash` — what it is

`requestHash` is the **full EIP-712 digest** of the `LinkDidRequest` struct under the **Registry** domain. The registry computes it on-chain as:

```solidity
bytes32 requestHash = _hashTypedDataV4(_hashRequest(req));
```

which is equivalent to:

```
structHash  = keccak256(
                abi.encode(
                  DID_REGISTRY_LINK_DID_REQUEST_TYPEHASH,
                  req.oclId,
                  req.provider,
                  req.subject,
                  keccak256(bytes(req.did)),   // EIP-712: dynamic string → its keccak hash
                  req.requestId,
                  req.deadline
                )
              )

domainSep   = keccak256(
                abi.encode(
                  DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
                  keccak256(bytes("MoleculeOclDidRegistry")),
                  keccak256(bytes("1")),
                  chainId,
                  registryProxyAddress
                )
              )

requestHash = keccak256(abi.encodePacked("\x19\x01", domainSep, structHash))
```

### Why this matters

1. **The Kamu ed25519 proof signs this exact `requestHash`.** This is what makes `DidLinked` events self-auditable: given the `(requestHash, proof, did)` from the event, any client can recompute the DID's public key binding and verify the ed25519 signature without trusting anyone. Confirmed with Kamu.
2. **The Molecule attestation embeds this `requestHash` inside `CoAttestationBinding`.** The BE must compute `requestHash` identically to the on-chain computation; otherwise Molecule's ecrecover will resolve to a different address and the transaction will revert with `MissingAttester`.

### Encoding rules

- Use `abi.encode` (32-byte ABI-padded fields), not `abi.encodePacked`, when computing the struct hash.
- The `did` field is a dynamic EIP-712 type. It must be included as `keccak256(bytes(did))`, not as the raw string.
- The `chainId` in the domain separator is the **execution chain**, not `CANONICAL_CHAIN_ID` (which is an unrelated OCL identity constant — see the architecture docs).
- `verifyingContract` is the **proxy** address. The implementation address is never used as a signing target.

---

## 9. Proof Bytes (the ed25519 signature)

The `proof` parameter to `linkDid` is the **raw ed25519 signature bytes** returned by Kamu's `/keys/{did}/sign/eip712` endpoint, encoded as a `bytes` value.

**MUST:**
- Hex-decode the `signature` field from Kamu's response directly to bytes.
- Pass those exact bytes, unmodified, as the `proof` parameter.

**MUST NOT:**
- Wrap in JSON, base64-reencode, pad, or concatenate with any metadata.
- Substitute the Kamu ECDSA attestation for the proof (the attestation goes into `attestations[]`).

The registry computes `proofHash = keccak256(proof)` and stores it in the `DidLinkRecord`. The Kamu ECDSA attestation (§10) must sign exactly this same `proofHash`. Any transformation of proof bytes between Kamu's response and the transaction breaks both the on-chain Kamu-attestation check and the off-chain ed25519 verification.

Typical size: 64 bytes for ed25519. The contract does not enforce a specific length — it only hashes whatever bytes arrive — but off-chain consumers will expect 64 bytes for ODF.

---

## 10. Kamu Attestation (raw ECDSA over `proofHash`)

Kamu's `/keys/{did}/sign/eip712?includeNodeProof=true` endpoint returns, alongside the ed25519 `signature`, a `proof.signature` field which is the Kamu node's **raw ECDSA** signature over `proofHash`:

```
proofHash     = keccak256(proof)
kamuAttestSig = secp256k1.sign(kamuAttesterPrivateKey, proofHash)   // NO EIP-191 PREFIX
```

**The critical property is: no prefix, no wrapping.** This is NOT `eth_sign` / `personal_sign` / `signMessage`. Most Ethereum libraries default to EIP-191 prefixing (`"\x19Ethereum Signed Message:\n32" ‖ hash`) — that mode is wrong here and will produce a signature that `ecrecover`s to a different address, reverting the transaction with `MissingAttester(kamuAttester)`.

**Signature encoding:** 65 bytes, packed as `r (32) ‖ s (32) ‖ v (1)`. Some libraries return `v ‖ r ‖ s` — reorder if necessary.

### Server-side verification before submitting

The BE should verify Kamu's attestation locally before spending gas on a transaction. Perform **three** checks — if any fails, reject the Kamu response with a descriptive BE-layer error instead of paying gas to have the contract revert with a cryptic OZ error:

1. **Length check.** Signature must be exactly 65 bytes (`r ‖ s ‖ v`). OZ's `ECDSA.recover` also accepts 64-byte EIP-2098 compact signatures, but this flow is prescriptive about 65-byte: reject anything else up front.
2. **Low-`s` check.** Extract `s` (bytes 32–63) and assert `s <= n/2` where `n` is the secp256k1 curve order. The half-order constant OZ's `ECDSA` uses is `0x7FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF5D576E7357A4501DDFE92F46681B20A0`. A high-`s` signature will cause the on-chain verifier to revert with `ECDSAInvalidSignatureS`. Kamu cannot fix this — so if Kamu returns non-canonical `s`, raise a BE alert rather than submitting. See §18 pitfall 13.
3. **Signer check.** `recovered = ecrecover(proofHash, kamuAttestSig)`; assert `recovered == OdfCoAttestVerifier.kamuAttester()`. Read the allowlisted address dynamically at runtime (admin can rotate it).

---

## 11. Molecule Attestation (EIP-712 over `CoAttestationBinding`)

Molecule independently signs a `CoAttestationBinding` struct under the **Verifier** domain. This is a standard EIP-712 signature.

### Struct hash

```
bindingHash = keccak256(
                abi.encode(
                  CO_ATTESTATION_BINDING_TYPEHASH,
                  requestHash,                  // from §8 — full EIP-712 digest, NOT the bare struct hash
                  ODF_CO_ATTEST_VERIFIER_ID,    // keccak256("odf/co-attest/v1")
                  proofHash                     // keccak256(proof)
                )
              )
```

### Domain separator (Verifier domain)

```
verifierDomainSep = keccak256(
                      abi.encode(
                        DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
                        keccak256(bytes("OdfCoAttestVerifier")),
                        keccak256(bytes("1")),
                        chainId,
                        odfCoAttestVerifierAddress    // NOT the registry proxy
                      )
                    )
```

### Digest and signature

```
moleculeDigest = keccak256(abi.encodePacked("\x19\x01", verifierDomainSep, bindingHash))
moleculeSig    = secp256k1.sign(moleculeAttesterPrivateKey, moleculeDigest)   // 65 bytes r ‖ s ‖ v
```

### What the contract does

```solidity
bytes32 bindingHash     = _hashCoAttestationBinding(requestHash, VERIFIER_ID, proofHash);
bytes32 moleculeDigest  = _hashTypedDataV4(bindingHash);   // applies VERIFIER's domain separator
address recovered       = ECDSA.recover(moleculeDigest, attestation.signature);
// recovered must equal OdfCoAttestVerifier.moleculeAttester()
```

### Post-signing validation (recommended)

Molecule controls this signature end-to-end, so malformed output is a BE bug. After signing, run these checks locally — a failure means your signing library misbehaved and the transaction will revert with a cryptic OZ error:

1. **Low-`s` normalization.** If your library does not auto-normalize (ethers v5/v6, viem, and web3.js v4 do; raw libsecp256k1 bindings and some Go/Rust primitives do not), check `s <= n/2` and if not, replace with `n - s` and flip `v` (27 ↔ 28). Non-canonical `s` will cause `ECDSAInvalidSignatureS` on-chain. See §18 pitfall 13.
2. **Length check.** Must be exactly 65 bytes (`r ‖ s ‖ v`).
3. **Recover-and-compare.** `recovered = ecrecover(moleculeDigest, moleculeSig)`; assert `recovered == OdfCoAttestVerifier.moleculeAttester()`. This single check simultaneously catches: wrong domain (`name` / `verifyingContract`), wrong digest (bare struct hash vs domain-bound `requestHash`), high-`s` malleability, byte-order errors, and attester-key rotation drift. Read `moleculeAttester()` dynamically at runtime.

### Common mistakes

- Using the **Registry** domain instead of the **Verifier** domain. Different `name`, different `verifyingContract`. The recovered address will differ.
- Passing the bare `structHash` of `LinkDidRequest` as `requestHash` instead of the domain-bound EIP-712 digest. The registry passes the domain-bound digest to the verifier.
- Signing with an EIP-191 prefix on top of the EIP-712 digest (some libraries do this for `eth_sign` calls). EIP-712 signing is raw ECDSA over the digest; no further wrapping.

---

## 12. Submitting `linkDid` / `linkDidBatch`

### Function signatures

```solidity
function linkDid(
    LinkDidRequest calldata req,
    bytes calldata proof,
    LinkDidAttestation[] calldata attestations
) external;

function linkDidBatch(
    LinkDidRequest[] calldata reqs,
    bytes[] calldata proofs,
    LinkDidAttestation[][] calldata attestations
) external;
```

### Access control and guards

- Caller must have `RELAYER_ROLE`. Any other caller reverts with `AccessControlUnauthorizedAccount`.
- If the registry is paused, reverts with `EnforcedPause`.

### Order of attestations inside a single `LinkDidAttestation[]`

Order does **not** matter. The verifier iterates and resolves each entry by ecrecover:
1. Try `ECDSA.recover(proofHash, sig) == kamuAttester` → classify as Kamu.
2. Else try `ECDSA.recover(moleculeDigest, sig) == moleculeAttester` → classify as Molecule.

The array must have **exactly 2 entries** and **both** must resolve — one as Kamu, one as Molecule. If either is missing the call reverts with `MissingAttester(expected)`. If both entries resolve to the same signer it reverts with `DuplicateAttester`.

### Every attestation's `verifierId` must be `keccak256("odf/co-attest/v1")`

Mismatches revert with `VerifierIdMismatch`.

### What the registry does on success (ordering matters if you're reasoning about failure modes)

```
1.  Structural oclId check             (revert InvalidOclId on failure)
2.  Semantic oclId binding check       (revert OclIdTokenAccountBindingMismatch or DerivationConfigNotSet)
3.  Non-empty DID check                (revert EmptyDid)
4.  Deadline check                     (revert RequestExpired)
5.  Replay check on requestId          (revert RequestAlreadyUsed)
6.  Compute requestHash = _hashTypedDataV4(_hashRequest(req))
7.  Resolve verifier for (provider, subject)   (revert NoVerifierConfigured if missing)
8.  Compute proofHash = keccak256(proof); mark usedRequestId[requestId] = true
9.  Call verifier.verify(requestHash, proof, attestations)   (reverts propagate)
10. Upsert DID state, emit DidLinked (and DidDeactivated on rotation)
```

**`requestId` consumption semantics.** The `usedRequestId[requestId] = true` write at step 8 happens **before** the verifier call, but Solidity rolls back all state on revert. So:

- If the verifier (or any later step) reverts, the `usedRequestId` write is rolled back; **you can retry with the same `requestId`**.
- The `requestId` is only permanently consumed when the transaction succeeds.
- In practice, BE retry logic should still generate a fresh `requestId` on failure — it's cheaper than reasoning about which failures preserved it.

---

## 13. Batch Semantics

Use `linkDidBatch` to link multiple `(subject, did)` pairs for the same `oclId` atomically. This is the expected path for Kamu's standard flow (link account DID + data room DID together).

### Rules

- All three arrays must have equal length; otherwise `BatchLengthMismatch`.
- Empty arrays revert with `BatchEmpty`.
- Each item needs its **own** `requestId`, `proof`, and `attestations[]`. Because `subject` and `did` differ, each item has a different `structHash`, a different `requestHash`, and therefore a different Kamu ed25519 proof, a different `proofHash`, and a different Molecule attestation. **You cannot reuse signatures across items.**
- The batch is fully atomic. Any item reverting rolls back the entire transaction.

### Suggested construction

For each `(subject, did)` pair `i`:

1. Build `reqs[i]` with a fresh `requestId`.
2. Ask Kamu to sign the EIP-712 typed data for `reqs[i]` → receive `{ ed25519Sig_i, kamuAttestation_i }`.
3. Verify Kamu's attestation locally.
4. Compute `requestHash_i` and `proofHash_i = keccak256(ed25519Sig_i)`.
5. Produce `moleculeSig_i = signMoleculeAttestation(requestHash_i, proofHash_i)`.
6. Assemble `proofs[i] = ed25519Sig_i` and `attestations[i] = [ {verifierId, kamuAttestation_i}, {verifierId, moleculeSig_i} ]`.

Submit all arrays in one `linkDidBatch` call.

### Gas note

`linkDidBatch` is roughly `N × linkDid` minus one transaction overhead. Not a huge saving on gas, but it gives atomicity: either all DIDs bind or none do.

---

## 14. DID Rotation and Deactivation

**There is no explicit deactivation function.** DID rotation is handled implicitly by re-calling `linkDid` with a new DID for the same `(oclId, provider, subject)` tuple.

### Behavior

Given `(oclId, provider, subject)` and a new `did`:

- If `keccak256(bytes(newDid)) == activeDidHash[...][...]`: **no DID-state change, no events emitted**. The transaction still succeeds, the `requestId` is still consumed (so it can't be replayed), and gas is still paid. Use `getActiveDid` first if you want to avoid paying for a no-op.
- If there was no prior active DID: the new DID is stored with `version = 1`, `active = true`. Emits `DidLinked`.
- If there was a different prior active DID: the prior record's `active` is set to `false` and `DidDeactivated` is emitted; the new record is stored with `version = previousVersion + 1`, `active = true`; `DidLinked` is emitted.
- If the new DID was previously active and has been deactivated, re-activating it increments its own `version` field (monotonic per-DID).

In a rotation transaction, indexers see **`DidDeactivated` followed by `DidLinked` in the same tx**. Treat this pair as a single rotation event.

### Reading state after rotation

- `getActiveDid(oclId, provider, subject)` always returns the currently-active DID string (or `""` if none).
- `didRecord(oclId, provider, subject, didHash)` still returns the deactivated record with `active = false` — historical DIDs are preserved for audit.

---

## 15. Reading Registry State

### Active DID

```solidity
function getActiveDid(bytes32 oclId, bytes32 provider, bytes32 subject) external view returns (string memory);
```

Returns `""` if no DID has ever been linked for that tuple or if the most recent state is somehow empty (should not happen in normal operation).

### Replay nonce check

```solidity
mapping(bytes32 requestId => bool) public usedRequestId;  // auto-generated getter
```

Returns `true` if the `requestId` has been consumed (by any prior `linkDid` call, successful or reverted post-step-8).

### Full DID record (including historical)

```solidity
mapping(
  bytes32 => mapping(
    bytes32 => mapping(
      bytes32 => mapping(bytes32 => DidLinkRecord)
    )
  )
) public didRecord;   // keyed by (oclId, provider, subject, didHash)
```

Auto-generated getter returns the 7-tuple of the `DidLinkRecord`. Use `didHash = keccak256(bytes(didString))`.

### Other useful reads

- `registry.hasRole(RELAYER_ROLE, addr)` — check if an address can submit.
- `registry.eip712Domain()` — returns the live domain parameters; useful as a runtime cross-check of your `domainSeparator` computation.
- `OdfCoAttestVerifier.kamuAttester()` / `.moleculeAttester()` — runtime-current attester addresses.

---

## 16. Events to Index

### `DidLinked`

```solidity
event DidLinked(
    bytes32 indexed oclId,
    bytes32 indexed provider,
    bytes32 subject,                 // NOT indexed — filter client-side
    string did,
    bytes32 didHash,
    uint64 version,
    VerificationTier tier,           // always CO_ATTESTED for ODF flow
    bytes32 requestHash,
    bytes proof,
    LinkDidAttestation[] attestations
);
```

Emitted on every successful link or rotation. The `proof` and `attestations` fields are included in the event body (expensive-ish, but essential for off-chain auditability of the ed25519 signature). Indexers should persist:

- `(oclId, provider, subject)` as the tuple.
- `did`, `didHash`, `version`, `tier`.
- `requestHash` and `proof` (the ed25519 bytes) — together these let any client verify Kamu's ed25519 signature.
- `blockNumber` and `transactionHash` for provenance.

### `DidDeactivated`

```solidity
event DidDeactivated(
    bytes32 indexed oclId,
    bytes32 indexed provider,
    bytes32 indexed subject,
    bytes32 didHash,
    uint64 version,
    bytes32 requestId    // the *new* link's requestId that caused the deactivation
);
```

Emitted in the same transaction as the successor `DidLinked` when a DID is rotated.

### Admin events

```solidity
event VerifierSet(bytes32 indexed provider, bytes32 indexed subject, address verifier);
event RelayerUpdated(address indexed oldRelayer, address indexed newRelayer);
event DerivationConfigSet(address indexed derivationConfig);
event KamuAttesterUpdated(address indexed oldAttester, address indexed newAttester);       // on OdfCoAttestVerifier
event MoleculeAttesterUpdated(address indexed oldAttester, address indexed newAttester);   // on OdfCoAttestVerifier
```

Index these to keep runtime configuration caches fresh.

---

## 17. Error Reference

All errors are typed (custom errors). The BE should decode them for diagnostics.

### From `MoleculeOclDidRegistry`

| Error | Meaning | BE action |
|---|---|---|
| `RequestExpired(uint256 deadline, uint256 nowTs)` | Transaction included after `deadline` | Resubmit with a later deadline. |
| `RequestAlreadyUsed(bytes32 requestId)` | `requestId` globally consumed already | Generate a fresh `requestId` and re-sign everything that depends on it. |
| `InvalidOclId(bytes32 oclId)` | Byte 0 or byte 1 is zero | Fix `oclId` packing (see §6). |
| `DerivationConfigNotSet()` | EVM v1 semantic check is required but no derivation config bound | Ops issue — admin must call `setDerivationConfig`. |
| `OclIdTokenAccountBindingMismatch(bytes32 oclId, uint256 tokenId, address packedAccount, address canonicalAccount)` | Packed `(tokenId, address)` does not match `OclDerivationConfig.accountOf(tokenId)` | Rebuild `oclId` from the canonical TBA (§6). |
| `EmptyDid()` | `did` string is empty | Ensure `did` is populated before signing. |
| `NoVerifierConfigured(bytes32 provider, bytes32 subject)` | No verifier registered for this tuple | Ops issue — admin must `setVerifier`. |
| `BatchLengthMismatch(uint256 reqs, uint256 proofs, uint256 attestations)` | Array-length mismatch on `linkDidBatch` | Fix array construction. |
| `BatchEmpty()` | Empty batch | Ensure ≥1 item. |
| `InvalidAdmin(address)` / `InvalidRelayer(address)` / `InvalidVerifier(address)` / `InvalidDerivationConfig(address)` | Admin misconfiguration (zero addresses or non-contracts) | Ops issue. |
| `DerivationConfigAlreadySet()` | `setDerivationConfig` called twice | Ops issue. |

### From `OdfCoAttestVerifier`

| Error | Meaning | BE action |
|---|---|---|
| `InvalidAttestationCount(uint256 count)` | Not exactly 2 attestations | Always provide 2. |
| `VerifierIdMismatch(bytes32 expected, bytes32 actual)` | Wrong `verifierId` on at least one attestation | Use `keccak256("odf/co-attest/v1")`. |
| `MissingAttester(address expected)` | A required attestation did not ecrecover to the expected Kamu or Molecule attester | Most likely: wrong signing method (see §10/§11/§18), wrong domain, wrong digest, wrong byte order, or rotated attester. **Diagnostic note:** the verifier checks Kamu first and reverts on the first missing attester it finds, so when *both* attestations fail to resolve the revert always names `kamuAttester` regardless of which side was actually wrong. If you are confident Kamu's side is valid (local ecrecover passes), suspect the Molecule signature — most commonly a wrong domain, wrong digest (bare struct hash instead of domain-bound `requestHash`), or a rotated `moleculeAttester`. |
| `DuplicateAttester(address attester)` | Both attestations ecrecover to the same address | Two Kamu sigs or two Molecule sigs in the array. |
| `InvalidAttesterAddress(address)` / `AttesterCollision(address)` | Admin-time errors on attester configuration (constructor or attester-rotation paths) | Ops issue. |

### From OpenZeppelin

| Error | Meaning |
|---|---|
| `EnforcedPause()` | Registry is paused. |
| `AccessControlUnauthorizedAccount(address account, bytes32 role)` | Caller lacks `RELAYER_ROLE` (or whichever role is being checked). |
| `ECDSAInvalidSignature()` | `ECDSA.recover` produced `address(0)`. Malformed attestation signature bytes. |
| `ECDSAInvalidSignatureLength(uint256 length)` | Attestation signature is neither 65 nor 64 bytes. This flow expects exactly 65 (`r ‖ s ‖ v`). |
| `ECDSAInvalidSignatureS(bytes32 s)` | Attestation signature has non-canonical `s` in the upper half of the curve order. The signing library did not normalize — see §18 pitfall 13 and the pre-submit checks in §10 and §11. |

---

## 18. Common Integration Pitfalls

Listed in rough order of how frequently they bite.

1. **Kamu attestation signed with `eth_sign`/`personal_sign`.** These prefix `"\x19Ethereum Signed Message:\n32"` to the hash. The contract `ecrecover`s raw — prefixed signatures resolve to a different address. Verify locally before submitting.
2. **Molecule attestation signed under the Registry domain instead of the Verifier domain.** Different `name` and `verifyingContract`; signature recovers to the wrong address. Double-check that `verifyingContract` equals the `OdfCoAttestVerifier` address.
3. **Using the bare struct hash (`structHash`) as `requestHash`.** The registry uses the **domain-bound** EIP-712 digest. A bare struct hash leads to a different digest inside `CoAttestationBinding` and Molecule's sig recovers wrong.
4. **Reusing a `requestId` across batch items or across retries.** `usedRequestId` is global; always fresh.
5. **Reusing one Kamu response across `account` and `data_room` batch items.** Different `subject`/`did` → different `structHash` → Kamu must sign each one separately.
6. **Transforming `proof` bytes** between Kamu's response and the transaction (JSON wrapping, base64 reencoding, etc.). `proofHash` then differs and Kamu's ECDSA attestation fails.
7. **Signature byte order.** Contract expects `r ‖ s ‖ v`. Some libraries return `v ‖ r ‖ s`; reorder.
8. **Encoding `did` as raw bytes in the struct hash.** Dynamic strings must be hashed first (`keccak256(bytes(did))`).
9. **Using the implementation address instead of the proxy** as `verifyingContract` in the Registry domain.
10. **Deadline too tight.** `block.timestamp` is evaluated at inclusion; give at least 15 minutes of headroom, ideally an hour.
11. **Hand-rolled `oclId` packing that disagrees with `OclDerivationConfig.accountOf`.** Reverts with `OclIdTokenAccountBindingMismatch`. Use one of the three methods in §6.
12. **Calling from a non-relayer address.** `linkDid` has `onlyRole(RELAYER_ROLE)`; confirm the signing wallet matches the `did_registry_relayer` address from the deployment manifest.
13. **Non-canonical `s` values in secp256k1 signatures (EIP-2 malleability).** OZ's `ECDSA.recover` (5.x) rejects signatures whose `s` is in the upper half of the curve order, reverting with `ECDSAInvalidSignatureS` — which the verifier bubbles up, surfacing as a cryptic OZ error rather than `MissingAttester`. Modern libraries (ethers v5/v6, viem, web3.js v4) normalize `s` automatically; lower-level primitives (raw libsecp256k1 bindings, certain Go/Rust crypto libs, some HSM/KMS return paths) do not. This applies to **both** attestations — Kamu's raw ECDSA over `proofHash` and Molecule's EIP-712 over `CoAttestationBinding`. The BE should pre-validate locally: length = 65 bytes, `s <= n/2`, and `ecrecover` resolves to the expected attester. See the pre-submit checklists in §10 (Kamu) and §11 (Molecule) for the exact checks.

---

## 19. Reference Implementation

The integration test `test/integration/MoleculeOclDidRegistryFlow.t.sol` implements every step of this flow in Solidity. It is the canonical ground-truth reference. Helpers to cross-reference:

| Helper in the test | What it does |
|---|---|
| `_hashRequest(req)` | Computes the `structHash` per §8. |
| `_domainBoundHash(structHash)` | Applies the Registry domain separator to produce the full `requestHash`. |
| `_signKamu(proofHash)` | Raw ECDSA over `proofHash` (no prefix) — Kamu attestation (§10). |
| `_signMolecule(requestHash, proofHash)` | EIP-712 sign over `CoAttestationBinding` under the Verifier domain (§11). |
| `_buildAttestations(kamuSig, moleculeSig)` | Assembles the `LinkDidAttestation[]` array in `[kamu, molecule]` order. |
| `test_Flow_MintCreateThenBindDid` | Full end-to-end: mint NFT + create account + batch-link account & data_room DIDs. |

BE engineers should write equivalent helpers in their stack and cross-check intermediate hashes against this test's assertions by running the test with `forge test -vvvv --match-test test_Flow_MintCreateThenBindDid`.

---

## 20. Worked Example: OCL ID Packing

Inputs:
```
tbaAddress = 0x1111111111111111111111111111111111111111
tokenId    = 42
```

Applying the formula:
```
version     = 0x01
namespace   = 0x01
tokenIdHex  = 0x0000000000000000002A   (10 bytes, uint80)
addrHex     = 0x1111111111111111111111111111111111111111   (20 bytes, uint160)

oclId = 0x 01 01 0000000000000000002A 1111111111111111111111111111111111111111
      = 0x01010000000000000000002A1111111111111111111111111111111111111111
```

Reverse checks:
- `OclIdLib.version(oclId)` → `1`
- `OclIdLib.namespace(oclId)` → `1`
- `OclIdLib.extractTokenId(oclId)` → `42`
- `OclIdLib.extractAddress(oclId)` → `0x1111...1111`

For real deployments, the BE should always obtain `oclId` from on-chain (§6, methods 1 or 2) rather than packing manually — the canonical TBA address depends on the deterministic ERC-6551 salt derivation, which depends on the configured NFT contract and the canonical chain id, and is not something to reimplement off-chain.

---

## 21. Key Management Note

Two keys are managed by the Molecule BE:

| Key | What it signs |
|---|---|
| **Relayer key** | Ethereum transactions to `linkDid` / `linkDidBatch`. Must match the address holding `RELAYER_ROLE` on the registry. |
| **Molecule attester key** | EIP-712 `CoAttestationBinding` payloads (§11). Must match the address returned by `OdfCoAttestVerifier.moleculeAttester()`. |

These are **separate keys**. The relayer key never signs attestations; the attester key never signs transactions. Key custody strategy (KMS / HSM / env vars / etc.) is out of scope for this document and should be decided with the BE team before implementation.
