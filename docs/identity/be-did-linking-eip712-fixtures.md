# BE DID-Linking — EIP-712 Fixture Vectors

Handoff document for the BE agent implementing the **DID-Linking Workstream Phase A** ticket
(`lambda/common/utils/did-registry-constants.ts` + `lambda/common/utils/did-link.ts`).

Every value below was computed against the Solidity source in this repo (`src/identity/MoleculeOclDidRegistry.sol`, `src/identity/OdfCoAttestVerifier.sol`, `src/types/Constants.sol`, `test/integration/MoleculeOclDidRegistryFlow.t.sol`) using `cast keccak` / `cast abi-encode` / `cast wallet sign` — i.e. the same `keccak256` the Solidity compiler emits. The BE helpers must produce byte-identical outputs.

> ⚠️ All 32-byte values are lowercase hex with `0x` prefix. Addresses are shown in EIP-55 checksum form but are hashed case-insensitively (only the 20 raw bytes matter for EIP-712).

---

## 1. Module-level `keccak256` constants

These are `keccak256` of fixed UTF-8 byte strings. Hard-code them in `did-registry-constants.test.ts` and assert equality against the helper module's exports.

| Constant | Preimage (UTF-8 bytes) | Expected value |
|---|---|---|
| `DID_REGISTRY_PROVIDER_ODF` | `odf` | `0xd025eab60676ea26fe9a9a945c991e6d0f3f06e3a940bb5123899345a9b2a413` |
| `DID_REGISTRY_SUBJECT_ACCOUNT` | `account` | `0xd844bb55167ab332117049e2ccd3d8863d241bcc80f46302310a6d942a90e851` |
| `DID_REGISTRY_SUBJECT_DATA_ROOM` | `data_room` | `0xb42e2c316b1929d8b5428d41bfd02d5d9a4210a8fc99f66da438428e38b2010f` |
| `ODF_CO_ATTEST_VERIFIER_ID` | `odf/co-attest/v1` | `0x01cb8434936452e87b1cf5a97922868fa035843f99c375782885d09f1420834b` |
| `DID_REGISTRY_LINK_DID_REQUEST_TYPEHASH` | `LinkDidRequest(bytes32 oclId,bytes32 provider,bytes32 subject,string did,bytes32 requestId,uint256 deadline)` | `0x09e47701ab838188e928482aa180fd4e033484c9c4b0b175ef8a5dac5694ef27` |
| `CO_ATTESTATION_BINDING_TYPEHASH` | `CoAttestationBinding(bytes32 requestHash,bytes32 verifierId,bytes32 proofHash)` | `0x19f44924c5d4e50c8aef02323eea8c329f2225c0c829aab17bc1ec6cd62fc195` |
| `DID_REGISTRY_EIP712_DOMAIN_TYPEHASH` (matches `src/types/Constants.sol`; internal to viem but useful for cross-check) | `EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)` | `0x8b73c3c69bb8fe3d512ecc4cf759cc79239f7b179b0ffacaa9a75d522b39400f` |

Non-hashed string constants:

| Constant | Value |
|---|---|
| `REGISTRY_DOMAIN_NAME` | `"MoleculeOclDidRegistry"` |
| `REGISTRY_DOMAIN_VERSION` | `"1"` |
| `VERIFIER_DOMAIN_NAME` | `"OdfCoAttestVerifier"` |
| `VERIFIER_DOMAIN_VERSION` | `"1"` |

Useful helper intermediates (viem computes these internally; test-only cross-check):

| Value | Expected |
|---|---|
| `keccak256("MoleculeOclDidRegistry")` | `0x8ebb0cc416b5d7e36e3b2db7fba17a45145c34a0b70f67f66237a4dd97fa8b67` |
| `keccak256("OdfCoAttestVerifier")` | `0x2c7cd611e00c76502b505d4cca60a523dc7258c5a26562bdf3557f6ebf6d6656` |
| `keccak256("1")` | `0xc89efdaa54c0f20c7adf612882df0950f5a951637e0307cdcb4c672f298b8bc6` |
| `keccak256("")` (empty-DID test case) | `0xc5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470` |

---

## 2. Primary hash fixture — `did-link.test.ts`

All four primary hash helpers should produce the following outputs for the canonical fixture request. Hard-code these strings as expected values.

> **Note on addresses.** The `verifyingContract` values below (`0x…DeaDBeeF`, `0x…CafeBabe`) and `chainId` (`8453`) are **synthetic**, chosen to exercise hash-construction logic independent of any deployment. They are **not** the live Base Sepolia deployment (chainId `84532`, registry proxy `0x4F161EFABB094cB66791EE70b57ec9558e932230`). To cross-check against the live contracts, substitute the real chainId + proxy address; the construction is identical but the resulting hashes will differ. §4.1 exercises exactly this chainId sensitivity.

### 2.1 Fixture inputs

| Field | Value |
|---|---|
| `chainId` | `8453` (Base) |
| `registryProxyAddress` | `0x00000000000000000000000000000000DeaDBeeF` |
| `verifierAddress` | `0x00000000000000000000000000000000CafeBabe` |
| `oclId` | `0x0101000000000000000000000000000000000000000000000000000000000042` |
| `provider` | `0xd025eab60676ea26fe9a9a945c991e6d0f3f06e3a940bb5123899345a9b2a413` (= `keccak256("odf")`) |
| `subject` | `0xd844bb55167ab332117049e2ccd3d8863d241bcc80f46302310a6d942a90e851` (= `keccak256("account")`) |
| `did` | `"did:odf:ed25519:z6MkhaXgBZDvotAccount"` |
| `requestId` | `0xad68a4a8b76681274554d59f863c35d7abcef09a798c99e9717a2582037764a5` (= `keccak256("flow-req-account")`) |
| `deadline` | `1893456000n` (`2030-01-01T00:00:00Z`, fixed — not `Date.now()`-dependent) |
| `proof` | `0xed2551900aabbcc0` |

### 2.2 Intermediate & final hashes

| Name | Helper | Expected value |
|---|---|---|
| `keccak256(bytes(did))` | n/a (internal) | `0xb6ed9810fd59a66adb2e17dd7f6142732ea24fd24c9a805d7b5d1eb606750a32` |
| `keccak256(proof)` (= `proofHash`) | n/a | `0x0e270ea3c4029b14e3ca5f8c38ada678d9076889d3f3f1b7a8a6a5596124175c` |
| **`hashLinkDidRequest(req)`** (struct hash) | `hashLinkDidRequest` | `0x1150be8b733f893e4d086fd0a993433dd43c8d1d056e5a1539221b359dbbf041` |
| Registry domain separator | n/a | `0x9d056bc714b1d8ad38256fe8ba99f3e343766ceff53a0e9eb8c31b93295d1e7e` |
| **`computeRequestHash(req, 8453, registry)`** (domain-bound) | `computeRequestHash` | `0xfc67633d930b129099d4600295c3676b35c191d90dd4b59274fb2dfd70396c9c` |
| **`hashCoAttestationBinding(reqHash, verifierId, proofHash)`** | `hashCoAttestationBinding` | `0xb8ef35d43d62d0b74d7084dd1d867b404efd97d3c89931f92d05b7542ac6b63c` |
| Verifier domain separator | n/a | `0x4722c737a8b8416b74bf09f286a410ea96ec62c473140d1696f688a1909381ef` |
| **`computeMoleculeAttestationDigest(...)`** | `computeMoleculeAttestationDigest` | `0x8febc071e1635618a403e39665f6edeec8d981c3e689722a8bbfe6f39fd794a9` |

### 2.3 Drop-in TypeScript fixture block

```ts
export const FIXTURE = {
  // Inputs
  chainId: 8453,
  registryProxyAddress: "0x00000000000000000000000000000000DeaDBeeF" as const,
  verifierAddress: "0x00000000000000000000000000000000CafeBabe" as const,
  request: {
    oclId:     "0x0101000000000000000000000000000000000000000000000000000000000042",
    provider:  "0xd025eab60676ea26fe9a9a945c991e6d0f3f06e3a940bb5123899345a9b2a413",
    subject:   "0xd844bb55167ab332117049e2ccd3d8863d241bcc80f46302310a6d942a90e851",
    did:       "did:odf:ed25519:z6MkhaXgBZDvotAccount",
    requestId: "0xad68a4a8b76681274554d59f863c35d7abcef09a798c99e9717a2582037764a5",
    deadline:  1893456000n,
  },
  proof:     "0xed2551900aabbcc0",
  proofHash: "0x0e270ea3c4029b14e3ca5f8c38ada678d9076889d3f3f1b7a8a6a5596124175c",

  // Expected hash outputs (byte-identical to Solidity)
  expected: {
    didHash:                 "0xb6ed9810fd59a66adb2e17dd7f6142732ea24fd24c9a805d7b5d1eb606750a32",
    structHash:              "0x1150be8b733f893e4d086fd0a993433dd43c8d1d056e5a1539221b359dbbf041",
    registryDomainSeparator: "0x9d056bc714b1d8ad38256fe8ba99f3e343766ceff53a0e9eb8c31b93295d1e7e",
    requestHash:             "0xfc67633d930b129099d4600295c3676b35c191d90dd4b59274fb2dfd70396c9c",
    bindingStructHash:       "0xb8ef35d43d62d0b74d7084dd1d867b404efd97d3c89931f92d05b7542ac6b63c",
    verifierDomainSeparator: "0x4722c737a8b8416b74bf09f286a410ea96ec62c473140d1696f688a1909381ef",
    moleculeDigest:          "0x8febc071e1635618a403e39665f6edeec8d981c3e689722a8bbfe6f39fd794a9",
    // Same fixture but with did: "" (see §4.3). Externally derived, not self-referential.
    emptyDidHash:             "0xc5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470",
    emptyDidStructHash:       "0xed7a50e8a7386c874001262352c35268d5a9b03def08d2107b8e6105b207edc8",
    emptyDidRequestHash:      "0xea222cc14a430e09221d8fd5e15dc3adabdc0bd335207fffeb40367bd8e94ad3",
  },
} as const;
```

---

## 3. Signature fixtures — `signMoleculeAttestation` & `verifyKamuAttestation`

Both keys use the same derivation rule as `forge-std`'s `makeAddrAndKey(label)`:
`privateKey = uint256(keccak256(abi.encodePacked(label)))`. This matches the keys used in `MoleculeOclDidRegistryFlow.t.sol`, so running `forge test -vvvv` there will reproduce the same signatures.

### 3.1 Test keys

| Role | Label | Private key | Address |
|---|---|---|---|
| Molecule attester | `"molecule-attester"` | `0xedb51....f16d` | `0x8518db02BB7B40F4a3f1d3FBf20880153C6Dc626` |
| Kamu attester | `"kamu-attester"` | `0x42f3...b601` | `0xcb687F3f6Ae1fF2E65CfA6423c533E0Fc82FB356` |

### 3.2 Expected 65-byte signatures (r‖s‖v)

**Molecule signature** — raw-ECDSA sign of `moleculeDigest` (`0x8febc071...94a9`) with the Molecule key:

```
0x1944face434a285b8f6f8157bb78401f2e1759eda14c9f81cae54920d7d0cfb8474b084884f7b130b46168a4f120f0f05036cbc2c585c6cf154de4ac539132b91b
```

- r = `0x1944face434a285b8f6f8157bb78401f2e1759eda14c9f81cae54920d7d0cfb8`
- s = `0x474b084884f7b130b46168a4f120f0f05036cbc2c585c6cf154de4ac539132b9` (low-s ✓)
- v = `0x1b` (27)

**Kamu signature** — raw-ECDSA sign of `proofHash` (`0x0e270ea3...175c`) with the Kamu key. **No EIP-191 prefix** (see contract guide §10):

```
0x2c135e2f43fe14d8f5027bf91e4bb4207f1aa9edcfc74031f1e4d6945293ca9d55216a0fe19964d2b6420b6c2f4bfd759db55f9bb95850d17f9e0ab8569f5c3f1b
```

- r = `0x2c135e2f43fe14d8f5027bf91e4bb4207f1aa9edcfc74031f1e4d6945293ca9d`
- s = `0x55216a0fe19964d2b6420b6c2f4bfd759db55f9bb95850d17f9e0ab8569f5c3f` (low-s ✓)
- v = `0x1b` (27)

Both verified via `cast wallet verify --no-hash` recovering back to the expected addresses.

### 3.3 "EIP-191 mistake" negative fixture

Same Kamu key signing the same `proofHash` **with** the Ethereum Signed Message prefix (i.e. what you'd get from `signMessage` instead of `sign`):

```
0x5e6b1e5ce77092ba60316e93486225e78998cd18d0b8b638f1527b1f1fb4d99957ae8a4aba7f1a7d09ef0e06aa68a9b8df7ebc71b98d0924aaaf7a1d851448291b
```

Passing this to `verifyKamuAttestation(proofHash, sig, kamuAddr)` **must throw** — recovering it as raw ECDSA against the naked `proofHash` will produce a different (garbage) address, never `0xcb687F3f...B356`. This confirms the contract requirement that Kamu signs raw (no prefix).

---

## 4. Extra negative-path vectors

### 4.1 `chainId` mismatch — `computeRequestHash` on chainId 1 vs 8453

Same struct hash, different `chainId` must yield a different digest.

| chainId | `requestHash` |
|---|---|
| `8453` | `0xfc67633d930b129099d4600295c3676b35c191d90dd4b59274fb2dfd70396c9c` |
| `1` | `0xbf86f86707d2ef758f756511f56e443c4340110d668247435fa4ad84a08ad61d` |

(Registry domain separator on chainId 1 = `0xa562cba2003e313ed92d65bee756a8d665d418fc5dc7582a478a2be94d036dfe`.)

### 4.2 Wrong-domain mismatch — registry struct hash bound under the verifier's domain

`hashLinkDidRequest(req)` → same struct hash `0x1150be8b...bf041` → bound under the **verifier** domain (`OdfCoAttestVerifier`, same chainId, `verifyingContract = 0x...CafeBabe`):

```
0xb8fe346be399244771b6d13955306d96263c34cddd81c4af34affd631d8cb40f
```

This must **not** equal `0xfc67633d...6c9c` — proves `computeRequestHash` and `computeMoleculeAttestationDigest` use different domains.

### 4.3 Empty-DID case — pinned expected hashes

Take the §2.1 fixture verbatim but swap `did: ""`. The BE helper must accept this (contract-level rejection happens in the registry's `_linkDid`, not in the hash helper) and produce the following pinned outputs. These are externally derived via `cast abi-encode` / `cast keccak` — a true cross-check, not a self-referential snapshot.

| Value | Expected |
|---|---|
| `keccak256(bytes(""))` (did-slot) | `0xc5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470` |
| **`hashLinkDidRequest(reqWithEmptyDid)`** | `0xed7a50e8a7386c874001262352c35268d5a9b03def08d2107b8e6105b207edc8` |
| **`computeRequestHash(reqWithEmptyDid, 8453, 0x...DeaDBeeF)`** | `0xea222cc14a430e09221d8fd5e15dc3adabdc0bd335207fffeb40367bd8e94ad3` |

Reproduction:

```bash
# Same preimage as §2 but with didHash = keccak256("") in the 5th slot.
cast keccak $(cast abi-encode "f(bytes32,bytes32,bytes32,bytes32,bytes32,bytes32,uint256)" \
  0x09e47701ab838188e928482aa180fd4e033484c9c4b0b175ef8a5dac5694ef27 \
  0x0101000000000000000000000000000000000000000000000000000000000042 \
  0xd025eab60676ea26fe9a9a945c991e6d0f3f06e3a940bb5123899345a9b2a413 \
  0xd844bb55167ab332117049e2ccd3d8863d241bcc80f46302310a6d942a90e851 \
  0xc5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470 \
  0xad68a4a8b76681274554d59f863c35d7abcef09a798c99e9717a2582037764a5 \
  1893456000)
# → 0xed7a50e8a7386c874001262352c35268d5a9b03def08d2107b8e6105b207edc8
```

Both values must also differ from their §2.2 counterparts (`0x1150be8b...bf041` and `0xfc67633d...6c9c`) — changing the `did` field must change the struct hash.

### 4.4 Signature length & low-s guard

`assertLowSAndLength` thresholds to hard-code in the test:

- `SECP256K1_N_HALF = 0x7fffffffffffffffffffffffffffffff5d576e7357a4501ddfe92f46681b20a0n`
- Valid signature hex length: `132` (i.e. `"0x"` + 65 bytes × 2 = 2 + 130 = 132)
- Crafted high-s: flip any valid `s` to `s' = N - s` where `N = 0xfffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141n` — with matching `v` flip (27↔28). `s'` will be > `N/2`, so the guard must throw.

---

## 5. Reproduction commands (for future drift checks)

Regenerate every value in this document from a shell:

```bash
cast keccak "odf"                   # → 0xd025eab6...2413
cast keccak "account"               # → 0xd844bb55...e851
cast keccak "data_room"             # → 0xb42e2c31...010f
cast keccak "odf/co-attest/v1"      # → 0x01cb8434...834b
cast keccak "LinkDidRequest(bytes32 oclId,bytes32 provider,bytes32 subject,string did,bytes32 requestId,uint256 deadline)"
cast keccak "CoAttestationBinding(bytes32 requestHash,bytes32 verifierId,bytes32 proofHash)"
cast keccak "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"

# struct hash
cast keccak $(cast abi-encode "f(bytes32,bytes32,bytes32,bytes32,bytes32,bytes32,uint256)" \
  0x09e47701ab838188e928482aa180fd4e033484c9c4b0b175ef8a5dac5694ef27 \
  0x0101000000000000000000000000000000000000000000000000000000000042 \
  0xd025eab60676ea26fe9a9a945c991e6d0f3f06e3a940bb5123899345a9b2a413 \
  0xd844bb55167ab332117049e2ccd3d8863d241bcc80f46302310a6d942a90e851 \
  0xb6ed9810fd59a66adb2e17dd7f6142732ea24fd24c9a805d7b5d1eb606750a32 \
  0xad68a4a8b76681274554d59f863c35d7abcef09a798c99e9717a2582037764a5 \
  1893456000)

# sign (raw, no prefix)
cast wallet sign --no-hash \
  --private-key 0xedb511430f19870e6dd52b64df64a375c3c344ebc070f928fd815f6b6d4cf16d \
  0x8febc071e1635618a403e39665f6edeec8d981c3e689722a8bbfe6f39fd794a9
```

Or run the Foundry test directly:

```bash
forge test --match-contract MoleculeOclDidRegistryFlowTest -vvvv
```

---

## 6. References

- `src/types/Constants.sol` — source of truth for all `keccak256` constants
- `src/identity/MoleculeOclDidRegistry.sol::_hashRequest` — struct hash construction
- `src/identity/OdfCoAttestVerifier.sol` — verifier domain, co-attestation binding
- `test/integration/MoleculeOclDidRegistryFlow.t.sol::_hashRequest`, `_domainBoundHash`, `_signMolecule`, `_signKamu` — fixture-generation helpers mirrored above
