# OnChainLab v0.1.0 — Base Sepolia **Sandbox** Deployment

A second, fully separate OCL contract set on Base Sepolia (`84532`), deployed alongside the shared staging set recorded in [`base-sepolia-v0.1.0.md`](base-sepolia-v0.1.0.md). Staging is untouched.

- **Chain:** Base Sepolia (`84532`)
- **Script:** `script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy`, with `DEPLOY_CONFIG_PATH=./deployments.sandbox.toml` and `DEPLOY_OUTPUT_PATH=./deployments/out/sandbox.generated.json`
- **Deploy commit:** `f27ffde` on branch `ip-3332-sandbox-deploy-config` (`build: use Etherscan V2 endpoint for base_sepolia verification`). `src/` is identical to the audited code (`git diff 678286a HEAD -- src` is empty); the branch only adds the selectable config/output paths, `deployments.sandbox.toml`, the `evm_version = "prague"` pin and the Basescan V2 verify URL.
- **Compiler:** solc `0.8.33`, optimizer 200 runs, `via_ir`, `evm_version = prague` (same as staging and mainnet)
- **Date:** 2026-10-22
- **Deployer (gas only, no on-chain privilege after wiring):** `0x25549a401f9C04c51d13202f6C87A2c244325A5C`
- **Custody model:** the two existing Base Sepolia testnet Safes (threshold 1), not the production G1/G2 Safes.
- **Ticket:** IP-3332 (SBX-3b)
- **Status:** ✅ Deployed + verified + fully wired (stages a–d). ✅ Go-live batch executed (base URI, mint fee), see [Post-deploy go-live](#post-deploy-go-live). ⏳ Co-attestation smoke test pending.
- **Total cost:** 7,400,892 gas, 0.0000454 ETH (all deploy and wiring transactions, including the Safe batch)

## Deployed addresses

8 contracts were deployed via CREATE2 (Nick's deployer `0x4e59…956c`) and are **verified on Basescan**. The factory's internal impl/beacon/router are created inside the factory's deploy tx (RLP nonces 1/2/3). All addresses match the pre-computed expected addresses printed by the script's dry run.

| Contract | Address | Deploy tx |
|---|---|---|
| LabNFT (proxy) | `0x0FCACD29bE871688EeF853e9fBc6DCEA78343a14` | `0x581277664e8217d873e98a99520b095fb295a01a802477ec3ec0e5f35a2cbd34` |
| OnChainLabFactory | `0x66CCDDbe7d5EF968d0EFD8F6f7B2A3Ee527825DB` | `0xa101a7ed8564b630611f00c1fa6910d599dfab005d043b86b96119f63b4d0136` |
| └─ OnChainLab implementation (factory nonce 1) | `0x91cd747a3104Baf58567890cAA2d08daDFB76Cb9` | *(internal to factory tx)* |
| └─ OnChainLabBeacon (factory nonce 2) | `0x396f10BF4bfd366F08526A256D0eeD146F1Ff57D` | *(internal to factory tx)* |
| └─ OnChainLabRouter (factory nonce 3) | `0x59716A9102196199c5AD943130828199C485ED11` | *(internal to factory tx)* |
| OclDerivationConfig | `0xeC4358Ca5B4f1cC9e36407126408D391959916B0` | `0x1f0a64fe03574ced1a855d25841f84dd782587ecac2de4074b9d7888e2102c37` |
| MoleculeOclDidRegistry (proxy) | `0xFD478b192eA86d38899a0D45a85E0b141A12aE87` | `0xd1bbbad470c04777000a9e4e70094abd306a98c4377cab4b4aba4bcd0b07430a` |
| OdfCoAttestVerifier | `0x0400F5F61B49F8C3E5C9fF72CC83D73375300205` | `0xd6c709de7dddb00088dadde80528e6d1c54a421ca7ae7b71b78ba1dfc05f0ee9` |

All five deploy transactions are in block **48785104** (2026-10-22 14:21 UTC). The factory's deploy block, `48785104`, is the `l2StartBlock` for indexers.

> The deploy tx hashes were assigned from receipt logs, not from the forge broadcast JSON, which lists `hash` and `contractName` in different orders.

### Shared with staging and mainnet (already on-chain, not redeployed)

Param-independent contracts (no constructor args) have the same address on every chain and in every set. The script skips them because they already exist.

| Contract | Address |
|---|---|
| ERC7484Registry | `0x1Ab5Ba4300613F7346835b2BE7E2D10Ce6125eF5` |
| RootValidator | `0xb31d39ECc0cb26478E258C8f7e9C906115f494f6` |
| LabNFT (impl) | `0xDaE24Bd3EB4C26758540938f41889BEE5bE5d6C0` |
| MoleculeOclDidRegistry (impl) | `0x84E6B35A09ddf57B739F1e955ECCF2CD0b95Aa87` |

Everything that embeds a role parameter differs from staging. Staging's live set, for comparison: LabNFT proxy `0x13Ff…05BB28`, factory `0xd629…EfD90`, derivation config `0x5A1A…a3AD`, DID registry proxy `0x8A23…C617`, verifier `0x8c1B…5541`.

## External singletons (not deployed)

| Contract | Address |
|---|---|
| ERC-4337 EntryPoint **v0.8** | `0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108` |
| ERC-6551 Registry | `0x000000006551c19487814612e58FE06813775758` |
| Deterministic CREATE2 deployer (Nick's) | `0x4e59b44847b379578588920cA78FbF26c0B4956C` |

## Custody (Base Sepolia testnet Safes, shared with staging)

| Safe | Address | Threshold | Owners | Prod equivalent |
|---|---|---|---|---|
| **ADMIN Safe** | `0x9d5a6ae551f1117946FF6e0e86ef9A1B20C90Cb0` | 1 | 6 | G1 (Upgrade Authority) |
| **OPS Safe** | `0x84312EE7538CeF68112b2CE07Fb298e436729fa3` | 1 | 20 | G2 (Ops Admin) |

Threshold 1 is intentional for this testnet sandbox.

## Role addresses (`deployments.sandbox.toml` `[84532]`)

| Role | Holder | Address |
|---|---|---|
| `beacon_owner` | ADMIN Safe | `0x9d5a6ae551f1117946FF6e0e86ef9A1B20C90Cb0` |
| `lab_nft_admin` | ADMIN Safe | `0x9d5a6ae551f1117946FF6e0e86ef9A1B20C90Cb0` |
| `molecule_ocl_did_registry_admin` | ADMIN Safe | `0x9d5a6ae551f1117946FF6e0e86ef9A1B20C90Cb0` |
| `odf_co_attest_verifier_admin` | OPS Safe | `0x84312EE7538CeF68112b2CE07Fb298e436729fa3` |
| `molecule_registry_attestor` | OPS Safe | `0x84312EE7538CeF68112b2CE07Fb298e436729fa3` |
| `factory_configurator` | deployer EOA (single-use) | `0x25549a401f9C04c51d13202f6C87A2c244325A5C` |
| `derivation_config_owner` | deployer EOA (single-use) | `0x25549a401f9C04c51d13202f6C87A2c244325A5C` |
| `odf_molecule_attester` | KMS `alias/molecule-attester-sandbox` (`eu-central-2`) | `0x2369b9E0ED74033D82631C19d7b4fc50B515C51f` |
| `odf_kamu_attester` | Kamu (same address as staging and mainnet) | `0x3b124Cf4793b2e689587e66eFF055040f6F469B0` |
| `molecule_ocl_did_registry_relayer` | Alchemy ModularAccountV2 smart account (baked in directly) | `0xf5C6AeD6701E3e98086cC71e2A319177C5bBf727` |

The deployer holds no admin role on the LabNFT or the DID registry; `factory_configurator` and `derivation_config_owner` were single-use (`setFactory` and the factory's `setDerivationConfig`, both one-shot and now spent).

**Relayer.** Unlike mainnet (temp EOA, then rotated), the sandbox bakes the final relayer in at deploy: the Alchemy smart account `0xf5C6…f727`, owner EOA `0x2b14FD02F16B3DA2acfa50C83c98E7A157b90EFe` (KMS `alias/alchemy-relayer-owner-sandbox`, `eu-central-2`). The address is counterfactual: it has no code until its first sponsored UserOp, and it needs to be allowlisted in an Alchemy Gas Manager policy. There is no `setRelayer` step.

## Transactions (in execution order)

| Stage | Action | Signer | Block | Gas | Tx |
|---|---|---|---|---|---|
| a | Deploy (5 top-level txs, see above) | deployer | 48785104 | 7,096,841 | see *Deployed addresses* |
| b | `OclDerivationConfig.setFactory(factory)` | deployer | 48788527 | 47,139 | `0x0030bfd7a0e3ce1502374c3f841a856cc8e96d308c8d056d9e431f7346f833e7` |
| c | **ADMIN Safe batch**: `LabNFT.setDerivationConfig` + `DID.setDerivationConfig` + `DID.setVerifier(ODF, account)` + `DID.setVerifier(ODF, data_room)` | ADMIN Safe (threshold 1) | 48791322 | 193,809 | `0x629ee318d84af2ee3b8ba49be738734324fd07d92a3fefbc4b3d13e16e988600` |
| d | `OnChainLabFactory.setDerivationConfig(cfg)` | deployer | 48791976 | 63,103 | `0x4a0fc57c82a06102c495e130c41dab3137cb1cae1c6256ca2013bd43ad0112a6` |

Stage c is the same order as mainnet (b, c, d), because the factory's `setDerivationConfig` only succeeds once config, factory and LabNFT are mutually consistent. The batch source is `deployments/tx/84532-sandbox-wiring-batch.json` (Safe Transaction Builder format).

**Verified wired state (all 6 pointers), read back on-chain:** `OclDerivationConfig.factory` = factory; `LabNFT` / `OnChainLabFactory` / `MoleculeOclDidRegistry`.`derivationConfig` = `0xeC43…16B0`; `DID.verifier(ODF, account)` = `DID.verifier(ODF, data_room)` = `0x0400…0205`. `OdfCoAttestVerifier.kamuAttester` = `0x3b12…69B0`, `moleculeAttester` = `0x2369…C51f`.

## Baked-in config (read on-chain)

- LabNFT `name` = `"LabNFT"`, `symbol` = `"LAB"`, `mintFeeWei` = `0.0022 ETH` (2200000000000000, the contract default; set to 0 in go-live, see below), admin = ADMIN Safe.
- DID registry EIP-712 domain: name `"MoleculeOclDidRegistry"`, version `"1"`, **chainId 84532**, verifyingContract = DID proxy. Not paused. Admin = ADMIN Safe; `RELAYER_ROLE` = the Alchemy smart account.
- `OclDerivationConfig` canonical chain id = **8453**, the same as mainnet, so OCL ids derive identically.
- Beacon owner = ADMIN Safe; verifier admin = OPS Safe.

## Staging untouched

Checked after the last wiring transaction: staging DID registry `0x8A23622967Cf7e3BB3219217ff685a5E4830C617` still returns its own verifier `0x8c1BD0120CDe6102E60F547F5c898b82F6075541` for both `(ODF, account)` and `(ODF, data_room)`, and its derivation config is still `0x5A1A427dc74E1D20E9Edf4Bc357cFD64AC8ba3AD`. The canonical record `deployments/out/deployments.generated.json` (Base mainnet) is byte-identical to its backup `deployments/base-mainnet-v0.1.0.generated.json`.

## Verification

✅ All 8 deployed contracts verified on Basescan, inline with `--verify` through the Etherscan V2 API (`foundry.toml` `base_sepolia` url `https://api.etherscan.io/v2/api?chainid=84532`).

## Parity vs Base mainnet

Runtime bytecode of the four role-dependent contracts compared against mainnet. Method: take the compiler's `immutableReferences` byte ranges from the local build, zero them in the mainnet code, the sandbox code and the local `deployedBytecode`, and compare.

| Contract | Mainnet | Sandbox | Size | Immutable ranges | Diffs outside ranges |
|---|---|---|---|---|---|
| OnChainLabFactory | `0xECdF4f05384056507485C90aeAb0a83268760D6E` | `0x66CCDDbe7d5EF968d0EFD8F6f7B2A3Ee527825DB` | 5697 B | 11 (352 B) | **0** |
| OnChainLab impl | `0x92EC7636Dc0994a1c686025362a5B98bb142fA01` | `0x91cd747a3104Baf58567890cAA2d08daDFB76Cb9` | 14550 B | 27 (864 B) | **0** |
| OclDerivationConfig | `0x7878be3FF512fB3BfEcF6050020fBFaf442d9cdf` | `0xeC4358Ca5B4f1cC9e36407126408D391959916B0` | 1430 B | 8 (256 B) | **0** |
| OdfCoAttestVerifier | `0x5a7a22bbad7B8B3c91EdB7FC2Af2DE5de9060D8B` | `0x0400F5F61B49F8C3E5C9fF72CC83D73375300205` | 4180 B | 9 (288 B) | **0** |

For all four, masked mainnet == masked sandbox == masked local build. The runtime logic is byte-identical to mainnet; the differences are constructor-time immutables only (role addresses, contract pointers, and the EIP-712 cached domain chain id `0x2105` → `0x014a34`). The four param-free contracts (ERC7484Registry, RootValidator, LabNFT impl, DID impl) sit at the same addresses on mainnet, staging and sandbox, so they need no comparison.

## Generated artifacts

- `deployments/out/sandbox.generated.json` + timestamped copy (script-emitted; `deployments/out/` is gitignored)
- `deployments/tx/84532-sandbox-wiring-batch.json` (stage c Safe batch)
- `broadcast/DeployOnChainLab_v0.1.0.s.sol/84532/` run files (gitignored): `sandbox-stage-a-run.json`, `sandbox-stage-b-run.json`, `sandbox-stage-d-run.json`

## Reproduce / re-run

```shell
set -a; source .env; set +a; unset FOUNDRY_EVM_VERSION
export BASE_SEPOLIA_RPC=https://sepolia.base.org \
       DEPLOY_CONFIG_PATH=./deployments.sandbox.toml \
       DEPLOY_OUTPUT_PATH=./deployments/out/sandbox.generated.json
DEPLOY_STAGE=deploy forge script script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy \
  --rpc-url $BASE_SEPOLIA_RPC --broadcast --verify --etherscan-api-key $BASESCAN_API_KEY
```

⚠️ **Never** run the script for the sandbox against the shared `[84532]` section of `deployments.toml`: it would re-point staging's live DID registry. The script refuses a custom `DEPLOY_CONFIG_PATH` without a non-canonical `DEPLOY_OUTPUT_PATH`, but always select `deployments.sandbox.toml` explicitly. Never use `DEPLOY_STAGE=all` (the admin roles are Safes, so it cannot finish).

## Post-deploy go-live

Items 1–2 are one ADMIN Safe batch, `deployments/tx/84532-sandbox-go-live-batch.json`, executed in tx `0xca099d4a80049ed37f56ca04cad4ebd1eb02549675134e67816f5fc9d3ff2e57` (block 48824245, 2026-10-22 16:31 UTC, sent by the deployer as a Safe owner, status success). Both values were read back: the tx emitted `BaseURIUpdated("https://sandbox.api.molecule.xyz/metadata/labnft/")` and `MintFeeUpdated(0)` on the LabNFT proxy, and `mintFeeWei()` returns `0`.

1. ✅ `LabNFT.setBaseURI("https://sandbox.api.molecule.xyz/metadata/labnft/")`
2. ✅ `LabNFT.setMintFee(0)` (contract default was 0.0022 ETH; staging and mainnet are 0)
3. ✅ Alchemy Gas Manager policy created, relayer smart account `0xf5C6…f727` allowlisted
4. ⏳ Co-attestation pipeline pointed at the sandbox verifier, end-to-end smoke test (blocked until the sandbox backend is deployed)
