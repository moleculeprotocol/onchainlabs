# MoleculeOclDidRegistry Architecture (KPv3)

## Status

- Active architecture spec for KPv3 DID anchoring implementation.
- Scope: pluggable verifier architecture with co-attestation for ODF flows.

## 1. Purpose

Anchor DID links to canonical OCL identities with:

- replay + expiry protection,
- verifier-routed validation per `(provider, subject)`,
- lifecycle-safe DID rotation history,
- direct onchain read path for active DID values.

## 2. Canonical API Surface

Source of truth:

- `src/interfaces/IMoleculeOclDidRegistry.sol`
- `src/interfaces/IDidVerifier.sol`

### `IMoleculeOclDidRegistry`

- `enum VerificationTier { ONCHAIN_VERIFIED, CO_ATTESTED }`
- `struct LinkDidRequest { oclId, provider, subject, did, requestId, deadline }`
- `struct LinkDidAttestation { verifierId, signature }`
- `struct DidLinkRecord { did, active, version, updatedAt, tier, proofHash, proofBlockNumber }`

Functions:

- `linkDid(LinkDidRequest req, bytes proof, LinkDidAttestation[] attestations)`
- `linkDidBatch(LinkDidRequest[] reqs, bytes[] proofs, LinkDidAttestation[][] attestations)`
- `getActiveDid(bytes32 oclId, bytes32 provider, bytes32 subject) returns (string)`
- `setVerifier(bytes32 provider, bytes32 subject, IDidVerifier verifier)`

Events:

- `DidLinked(oclId, provider, subject, did, didHash, version, tier, requestHash, proof, attestations[])`
- `DidDeactivated(oclId, provider, subject, didHash, version, requestId)`
- `VerifierSet(provider, subject, verifier)`

### `IDidVerifier`

```solidity
interface IDidVerifier {
    function verify(
        bytes32 requestHash,
        bytes calldata proof,
        IMoleculeOclDidRegistry.LinkDidAttestation[] calldata attestations
    ) external returns (IMoleculeOclDidRegistry.VerificationTier tier);
}
```

## 3. Registry Responsibilities

`MoleculeOclDidRegistry` is the shared control plane. In `_linkDid`, it enforces before verifier dispatch:

1. `OclIdLib.isStructurallyValid(req.oclId)`
2. `req.deadline >= block.timestamp`
3. `!usedRequestId[req.requestId]`

Then:

4. `requestHash = _hashTypedDataV4(_hashRequest(req))` (full domain-bound EIP-712 digest)
5. Resolve verifier by `verifier[req.provider][req.subject]`
6. Compute `proofHash = keccak256(proof)`
7. Mark replay consumed: `usedRequestId[requestId] = true`
8. Call `tier = verifier.verify(requestHash, proof, attestations)`
9. Upsert DID record + emit events

This preserves CEI ordering for verification and replay semantics.

## 4. Storage Model

```solidity
mapping(bytes32 requestId => bool used) public usedRequestId;
mapping(bytes32 oclId => mapping(bytes32 provider => mapping(bytes32 subject => bytes32 didHash))) public activeDidHash;
mapping(
    bytes32 oclId =>
        mapping(bytes32 provider => mapping(bytes32 subject => mapping(bytes32 didHash => DidLinkRecord record)))
) public didRecord;
mapping(bytes32 provider => mapping(bytes32 subject => IDidVerifier)) public verifier;
```

Key behavior:

- `activeDidHash` points to the current active DID hash for tuple `(oclId, provider, subject)`.
- Historical records remain in `didRecord`; old active DIDs are marked inactive on rotation.
- No-op re-link of same DID is allowed and still consumes `requestId` by design.

## 5. Hashing + Domain Rules

### Request struct hash

```solidity
keccak256(
    abi.encode(
        DID_REGISTRY_LINK_DID_REQUEST_TYPEHASH,
        req.oclId,
        req.provider,
        req.subject,
        keccak256(bytes(req.did)),
        req.requestId,
        req.deadline
    )
)
```

### Domain-bound request hash

The registry does **not** pass the bare struct hash to the verifier. It first applies the registry EIP-712 domain:

```solidity
bytes32 requestHash = _hashTypedDataV4(_hashRequest(req));
```

This binds the request to:

- name = `"MoleculeOclDidRegistry"`
- version = `"1"`
- `block.chainid`
- `address(this)` (the registry proxy)

### Proof hash

- `proofHash = keccak256(proof)` is computed by the registry and stored in `DidLinkRecord`.
- `proof` must be forwarded as exact raw bytes from upstream signer output (no wrapping or re-encoding).

## 6. ODF v1 Verifier (`OdfCoAttestVerifier`)

`src/identity/OdfCoAttestVerifier.sol` implements `IDidVerifier` with asymmetric co-attestation:

- Kamu attestation: raw ECDSA over `proofHash` (no personal-sign prefix).
- Molecule attestation: EIP-712 over
  `CoAttestationBinding(requestHash, verifierId, proofHash)` under verifier domain.
- `verifierId` checked per attestation against immutable `VERIFIER_ID`.
- Signer roles resolved by recovered address, not array position.
- Exactly two attestations required; missing/duplicate signers revert.
- `kamuAttester != moleculeAttester` enforced in constructor and setters.
- Because `requestHash` includes `subject` and `did`, separate `account` and `data_room` links require
  separate request hashes and separate proof/attestation bundles when upstream signing covers the full
  `LinkDidRequest`.

Return value on success:

- `VerificationTier.CO_ATTESTED`

## 7. Batch Semantics

`linkDidBatch` loops `_linkDid` over all items:

- Empty batch reverts (`BatchEmpty`).
- Length mismatch reverts (`BatchLengthMismatch`).
- Duplicate `requestId` in one batch reverts at duplicate item and atomically rolls back the tx.

Operational rule:

- each batch item must use a unique `requestId`.

## 8. Access Control

- `RELAYER_ROLE`: `linkDid`, `linkDidBatch`
- `DEFAULT_ADMIN_ROLE`: `setVerifier`, `pause`, `unpause`
- `UPGRADER_ROLE`: UUPS upgrades (`_authorizeUpgrade`)
- Verifier admin (`DEFAULT_ADMIN_ROLE` on `OdfCoAttestVerifier`): attester rotation

## 9. Deployment Wiring

Canonical v1 wiring:

1. Deploy `MoleculeOclDidRegistry` implementation + proxy and initialize `(admin, relayer)`.
2. Deploy `OdfCoAttestVerifier(kamuAttester, moleculeAttester, verifierAdmin)`.
3. Register verifier for:
   - `(DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_ACCOUNT)`
   - `(DID_REGISTRY_PROVIDER_ODF, DID_REGISTRY_SUBJECT_DATA_ROOM)`
4. Do not register announcements subject in v1.

## 10. Read Path

`getActiveDid(oclId, provider, subject)` resolves:

1. `didHash = activeDidHash[oclId][provider][subject]`
2. `didRecord[oclId][provider][subject][didHash].did`

Returns empty string if no link exists.
