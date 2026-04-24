# EIP-712 `LinkDidRequest` — Handoff for Kamu

Quick-start to validate your EIP-712 implementation against our `MoleculeOclDidRegistry`. This is the minimum needed to reproduce a hash and signature end-to-end; for everything else (the other two signatures, proof encoding, error surface, on-chain flow), see:

- [`be-did-linking-implementation-guide.md`](./be-did-linking-implementation-guide.md) — full BE implementation reference
- [`be-did-linking-eip712-fixtures.md`](./be-did-linking-eip712-fixtures.md) — complete hash/signature fixtures with reproduction commands

> **Validation is entirely offline.** Every hash and signature below is reproducible with local `cast keccak` / `cast abi-encode` / `cast wallet sign` / `cast wallet verify` commands. No RPC, no deployed-contract interaction, no testnet funds required. The only optional on-chain call is the EIP-5267 cross-check in §1, purely a nice-to-have.

## 1. EIP-712 domain (Registry)

| Field | Value |
|---|---|
| `name` | `MoleculeOclDidRegistry` |
| `version` | `1` |
| `chainId` | execution chain — `84532` on Base Sepolia, `8453` on Base mainnet |
| `verifyingContract` | registry **proxy** address (NOT implementation) |

**Base Sepolia proxy:** `0x4F161EFABB094cB66791EE70b57ec9558e932230`

**Optional on-chain cross-check.** The registry implements **EIP-5267** — you *can* call `eip712Domain()` on the deployed contract to get `(fields, name, version, chainId, verifyingContract, salt, extensions)` directly and verify our domain values against a live source of truth. Not required to validate your implementation; the offline fixture in §4 is sufficient.

Source: `src/identity/MoleculeOclDidRegistry.sol:111`, `src/types/Constants.sol:71-72`.

## 2. Struct and typehash

```solidity
struct LinkDidRequest {
    bytes32 oclId;
    bytes32 provider;
    bytes32 subject;
    string  did;
    bytes32 requestId;
    uint256 deadline;
}
```

**Type string** (hash with `keccak256` exactly as written — no whitespace changes):

```
LinkDidRequest(bytes32 oclId,bytes32 provider,bytes32 subject,string did,bytes32 requestId,uint256 deadline)
```

**Typehash:** `0x09e47701ab838188e928482aa180fd4e033484c9c4b0b175ef8a5dac5694ef27`

Source: `src/interfaces/IMoleculeOclDidRegistry.sol:12-19`, `src/types/Constants.sol:78-80`.

## 3. Struct hash and EIP-712 digest

From `MoleculeOclDidRegistry._hashRequest` (`src/identity/MoleculeOclDidRegistry.sol:317-329`):

```
structHash = keccak256(abi.encode(
    TYPEHASH,
    req.oclId,
    req.provider,
    req.subject,
    keccak256(bytes(req.did)),   // dynamic string → pre-hashed per EIP-712
    req.requestId,
    req.deadline
))

digest     = keccak256("\x19\x01" ‖ domainSeparator ‖ structHash)
```

Use `abi.encode` (32-byte padded), not `abi.encodePacked`.

## 4. Test fixture — reproduce these values

Inputs:

```
chainId            = 8453
verifyingContract  = 0x00000000000000000000000000000000DeaDBeeF   (synthetic — see note in fixtures doc §2)
oclId              = 0x0101000000000000000000000000000000000000000000000000000000000042
provider           = keccak256("odf")     = 0xd025eab60676ea26fe9a9a945c991e6d0f3f06e3a940bb5123899345a9b2a413
subject            = keccak256("account") = 0xd844bb55167ab332117049e2ccd3d8863d241bcc80f46302310a6d942a90e851
did                = "did:odf:ed25519:z6MkhaXgBZDvotAccount"
requestId          = 0xad68a4a8b76681274554d59f863c35d7abcef09a798c99e9717a2582037764a5
deadline           = 1893456000   (2030-01-01T00:00:00Z)
```

Expected outputs:

| Value | Expected |
|---|---|
| `keccak256(bytes(did))` | `0xb6ed9810fd59a66adb2e17dd7f6142732ea24fd24c9a805d7b5d1eb606750a32` |
| Struct hash | `0x1150be8b733f893e4d086fd0a993433dd43c8d1d056e5a1539221b359dbbf041` |
| Domain separator | `0x9d056bc714b1d8ad38256fe8ba99f3e343766ceff53a0e9eb8c31b93295d1e7e` |
| **EIP-712 digest** | **`0xfc67633d930b129099d4600295c3676b35c191d90dd4b59274fb2dfd70396c9c`** |

Reproduce from a shell:

```bash
cast keccak $(cast abi-encode "f(bytes32,bytes32,bytes32,bytes32,bytes32,bytes32,uint256)" \
  0x09e47701ab838188e928482aa180fd4e033484c9c4b0b175ef8a5dac5694ef27 \
  0x0101000000000000000000000000000000000000000000000000000000000042 \
  0xd025eab60676ea26fe9a9a945c991e6d0f3f06e3a940bb5123899345a9b2a413 \
  0xd844bb55167ab332117049e2ccd3d8863d241bcc80f46302310a6d942a90e851 \
  0xb6ed9810fd59a66adb2e17dd7f6142732ea24fd24c9a805d7b5d1eb606750a32 \
  0xad68a4a8b76681274554d59f863c35d7abcef09a798c99e9717a2582037764a5 \
  1893456000)
# → 0x1150be8b...bf041   (struct hash)
```

## 5. Test private key + expected signature

> ⚠️ **Test keys only** — never use on mainnet. Derived via forge-std's `makeAddrAndKey(label)` (`privateKey = uint256(keccak256(abi.encodePacked(label)))`).

| Role | Label | Private key | Address |
|---|---|---|---|
| Kamu attester | `"kamu-attester"` | `0x42f3bebeb03afa3f14440c6837fa653a84e76bb74d62856227a97f3ee487b601` | `0xcb687F3f6Ae1fF2E65CfA6423c533E0Fc82FB356` |

> **You do not need the Molecule attester or relayer keys for this validation.** Molecule signs the `CoAttestationBinding` (different struct, different domain — see guide §11) and submits the `linkDid` transaction from the relayer (guide §12); neither is Kamu's responsibility. If you later want to simulate Molecule's side locally, the Molecule-attester **test** key can be requested from Phill.

Raw ECDSA sign of the digest `0xfc67633d...6c9c` with the Kamu test key (r‖s‖v, 65 bytes):

```
0xf3073c2f0a3512fc896cb98d9a93c014f25c1dd758dd2c8e27d31aa6d6d2bc4756b739978bf784b52718653a46b9283b10f47359fee686bde8b70882e305eadc1c
```

Reproduce and verify:

```bash
cast wallet sign --no-hash \
  --private-key 0x42f3bebeb03afa3f14440c6837fa653a84e76bb74d62856227a97f3ee487b601 \
  0xfc67633d930b129099d4600295c3676b35c191d90dd4b59274fb2dfd70396c9c

cast wallet verify --address 0xcb687F3f6Ae1fF2E65CfA6423c533E0Fc82FB356 --no-hash \
  0xfc67633d930b129099d4600295c3676b35c191d90dd4b59274fb2dfd70396c9c \
  0xf3073c2f0a3512fc896cb98d9a93c014f25c1dd758dd2c8e27d31aa6d6d2bc4756b739978bf784b52718653a46b9283b10f47359fee686bde8b70882e305eadc1c
```

## 6. Important — this is **not** the Kamu attestation in the real flow

In the production protocol, Kamu's on-chain attestation is **raw ECDSA over `keccak256(proof)` with no EIP-191 prefix** — it does **not** sign the `LinkDidRequest` EIP-712 digest directly. The signature in §5 is only for you to validate EIP-712 domain/struct/digest construction against `LinkDidRequest`.

For the real Kamu attestation signature (what goes into the `attestations[]` array), see `be-did-linking-implementation-guide.md §10` and `be-did-linking-eip712-fixtures.md §3.2`.

## 7. If your digest matches `0xfc67633d...6c9c`

Your EIP-712 implementation is correct. Ping us and we'll walk through the remaining two signatures together.
