# OnChainLab v0.1.0 — Base Mainnet Deployment

- **Chain:** Base mainnet (`8453`)
- **Script:** `script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy`
- **Deploy commit:** `678286a` (`chore(deploy): Base mainnet governance Safes, [8453] config, V2 verify`). Deployed bytecode is the audited code (`src/` unchanged since the audit tag `audit-2026-04-cyfrin-fixes-merged` = `ca9817e`); this commit only adds the `[8453]` config, the determinism-neutral deployer-key patch, and the Basescan V2 verify config.
- **Date:** 2026-06-30
- **Deployer (gas only, no on-chain privilege):** `0x9665804FDF68a3821963c345743288Ef52A79110`
- **Custody model:** Production multisigs (addresses deliberately differ from Base Sepolia; cross-mainnet parity is preserved by reusing identical role params on each chain).
- **Status:** ✅ Deployed + verified + fully wired + go-live complete (all post-deploy steps executed; minting and DID linking live).

## Deployed addresses

All 12 contracts deployed via CREATE2 (Nick's deployer `0x4e59…956c`) and **verified on Basescan**. The factory's internal impl/beacon/router are created inside the factory's deploy tx (RLP nonces 1/2/3).

| Contract | Address | Deploy tx |
|---|---|---|
| ERC7484Registry | `0x1Ab5Ba4300613F7346835b2BE7E2D10Ce6125eF5` | `0xab08a187295dd6c9e236c61a8ff772bc2fa36d2d74e0a79af78467e3f7d13a30` |
| RootValidator | `0xb31d39ECc0cb26478E258C8f7e9C906115f494f6` | `0xa6b70b6b676d662de6e143b6c975b372f0b3e4adb886e4240086431e16fd0106` |
| LabNFT (impl) | `0xDaE24Bd3EB4C26758540938f41889BEE5bE5d6C0` | `0x3712b7d070c00b049ae6a262aa0008824e9402eda22f9a9b6aa758c047425886` |
| LabNFT (proxy) | `0x9F96027eeAFb9ad5F2b5d7043B36Ee96B2EeBE92` | `0xdca1ce538a32f29662bdff8771749e280d1e5828df31d90e692e2236d414fa4b` |
| OnChainLabFactory | `0xECdF4f05384056507485C90aeAb0a83268760D6E` | `0x7103c237aaea5d5884735c18b9e5f8af03523db7b2f86ce0d1d3a05456fd10ba` |
| └─ OnChainLab implementation (factory nonce 1) | `0x92EC7636Dc0994a1c686025362a5B98bb142fA01` | *(internal to factory tx)* |
| └─ OnChainLabBeacon (factory nonce 2) | `0x45C763FD90bB835952856bEA6D7DBdc685f68cBc` | *(internal to factory tx)* |
| └─ OnChainLabRouter (factory nonce 3) | `0x1e3787bC9B2E6D7763de1DcCF10E9d062f3b43bF` | *(internal to factory tx)* |
| OclDerivationConfig | `0x7878be3FF512fB3BfEcF6050020fBFaf442d9cdf` | `0xf346b40cf464becef3af485125b7182199706cd46eae459fd7986871d232a3a1` |
| MoleculeOclDidRegistry (impl) | `0x84E6B35A09ddf57B739F1e955ECCF2CD0b95Aa87` | `0x8a63f2dd24b3c6ea2d2dd2dafaac69f5b30743cffcb18c8488f6d45b309c0537` |
| MoleculeOclDidRegistry (proxy) | `0x6cd3Cf3c34a18Bf48F90590c3a57708F175b2eE3` | `0x0aca55505bed3f982b940ab5c9adf7fea21bb1f7b6629c0d60c6f551e8a11b1a` |
| OdfCoAttestVerifier | `0x5a7a22bbad7B8B3c91EdB7FC2Af2DE5de9060D8B` | `0x3b28f729160debe05162d75cf706e6d3e4ef0865ecd27a097f6f2534d6439851` |

> Param-independent contracts (ERC7484Registry, RootValidator, LabNFT impl, DID registry impl — no constructor args) share their Base Sepolia addresses; everything embedding a role param differs.

## External singletons (validated on-chain, not deployed)

| Contract | Address |
|---|---|
| ERC-4337 EntryPoint **v0.8** | `0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108` |
| ERC-6551 Registry | `0x000000006551c19487814612e58FE06813775758` |
| Deterministic CREATE2 deployer (Nick's) | `0x4e59b44847b379578588920cA78FbF26c0B4956C` |

## Governance multisigs (Gnosis Safe v1.4.1, cross-chain parity)

Deployed via `script/Lab/DeployParitySafes_v0.1.0.s.sol` (canonical SafeProxyFactory `0x4e1D…ec67`, SafeL2 singleton `0x29fc…C762`, fallback handler `0xfd07…Ec99`). Identical addresses on every EVM chain. Rehearsed on Base Sepolia first (same addresses).

| Safe | Address | Threshold | Owners | Deploy tx |
|---|---|---|---|---|
| **G1 — Upgrade Authority** | `0x80aCcBEA9aA2977C6239cdE4aad366E30bD71fFc` | **3-of-5** | Phill `0xab95…9Ad1`, Kevin `0x2753…1e92`, Manu `0x2d0C…7F83`, Lale `0x1592…af34`, Elena `0x83ea…E90e` | `0xc2562db3f657113401863bd281c32f8c61a0bf86f12a6d1bcc858abb75e525ad` |
| **G2 — Ops Admin** | `0xC01df1290FfE2E285C7dc5fdA5F6aC58eF8084E2` | **2-of-3** | Phill, Kevin, Manu | `0xc2f9f7560b68fa059da4b23f51202dbaee8fc52bbb3dc1f48af34e7c830625b0` |

## Role addresses (`[8453]`)

| Role | Holder | Address |
|---|---|---|
| `beacon_owner` | G1 | `0x80aCcBEA9aA2977C6239cdE4aad366E30bD71fFc` |
| `lab_nft_admin` | G1 | `0x80aCcBEA9aA2977C6239cdE4aad366E30bD71fFc` |
| `molecule_ocl_did_registry_admin` | G1 | `0x80aCcBEA9aA2977C6239cdE4aad366E30bD71fFc` |
| `odf_co_attest_verifier_admin` | G2 | `0xC01df1290FfE2E285C7dc5fdA5F6aC58eF8084E2` |
| `molecule_registry_attestor` | G2 | `0xC01df1290FfE2E285C7dc5fdA5F6aC58eF8084E2` |
| `factory_configurator` | O1 (persistent ops EOA) | `0xefC744549415827a8BE0E06940a3B572238e751c` |
| `derivation_config_owner` | O1 | `0xefC744549415827a8BE0E06940a3B572238e751c` |
| `odf_molecule_attester` | M-att EOA (KMS `molecule-attester-production`) | `0x326318b5D15C6d49D5a6b272193fA76858300CA8` |
| `odf_kamu_attester` | **placeholder (baked-in)** → real Kamu `0x3b124Cf4793b2e689587e66eFF055040f6F469B0` set post-deploy via `setKamuAttester` ✅ (executed 2026-07-07) | `0x6Dd613056Def68cc1dbde369b62Be9FbBeE742a2` (placeholder) |
| `molecule_ocl_did_registry_relayer` | **temp EOA** (baked-in) → Alchemy smart account post-deploy | `0x5b7862a5289C235801b95C07909300BcFd134335` |

**Operational relayer (to be granted `RELAYER_ROLE` post-deploy):** Alchemy ModularAccountV2 smart account `0xba37CfCD624f23a59476c090CbeF11129e0Ee330` (owner `0x2B9285797B87f5569737Da577940b9F643a5091B`, KMS `alchemy-relayer-owner-production`).

## Wiring transactions (in execution order)

| # | Action | Signer | Tx |
|---|---|---|---|
| 1 | `OclDerivationConfig.setFactory(factory)` | O1 | `0x8ad2a3e8ff7687aaf1f87b3e052f32addfe4a0bd921a67882186849bc9a9d53d` |
| 2 | **G1 batch** — `LabNFT.setDerivationConfig` + `DID.setDerivationConfig` + `setVerifier(ODF,account)` + `setVerifier(ODF,data_room)` | G1 Safe (3-of-5) | `0x4a227df7113b03f47d5f6e8ab3fae4f747035a42406a85ebede3b047cb342af0` |
| 3 | `OnChainLabFactory.setDerivationConfig(cfg)` | O1 | `0x1550b503fbabc5f50a6f65c6ba656de18c89eda0c0b73dbde57cf724eddec87f` |

**Verified wired state (all 6 pointers):** `OclDerivationConfig.factory` = factory; `LabNFT`/`OnChainLabFactory`/`MoleculeOclDidRegistry`.`derivationConfig` = `0x7878…9cdf`; `DID.verifier(ODF,account)` = `DID.verifier(ODF,data_room)` = `0x5a7a…0D8B`. The factory's `setDerivationConfig` succeeding confirms config↔factory↔LabNFT are mutually consistent.

## Baked-in config (verified)

- LabNFT `name` = `"LabNFT"`, `symbol` = `"LAB"`, `mintFeeWei` = `0.0022 ETH` (2200000000000000), admin = G1.
- DID registry EIP-712 domain: name `"MoleculeOclDidRegistry"`, version `"1"`, **chainId 8453**, verifyingContract = DID proxy. admin = G1; `RELAYER_ROLE` = temp relayer.
- OdfCoAttestVerifier: `kamuAttester` = placeholder (since rotated to real Kamu — see go-live), `moleculeAttester` = M-att, admin = G2.
- Beacon owner = G1; trusted-attester set = `[G2]`, threshold 1.

## Verification

✅ All 12 contracts verified on Basescan (inline `--verify` via Etherscan V2 unified API, `url = https://api.etherscan.io/v2/api?chainid=8453`).

## Generated artifacts

- `deployments/out/deployments.generated.json` (chain 8453) + timestamped copies.
- `deployments/out/safe-parity.generated.json` (G1/G2 Safe record).
- `broadcast/DeployOnChainLab_v0.1.0.s.sol/8453/` and `broadcast/DeployParitySafes_v0.1.0.s.sol/8453/` (per-run tx logs; gitignored).

## Post-deploy go-live

**G1 batch — EXECUTED & verified on-chain ✅** (one 3-of-5 Safe batch; source `deployments/tx/8453-g1-go-live-batch.json`):

1. ✅ **Relayer rotated** to the Alchemy smart account `0xba37CfCD624f23a59476c090CbeF11129e0Ee330` (SDK-verified) via `setRelayer(0x5b7862a5289C235801b95C07909300BcFd134335, 0xba37…Ee330)` — temp relayer revoked, Alchemy granted. Confirmed: Alchemy holds `RELAYER_ROLE`, temp does not.
2. ✅ **Base URI set** via `setBaseURI("https://production.api.molecule.xyz/metadata/labnft/")` — on-chain `_baseTokenURI` verified byte-for-byte; `tokenURI(id)` = base URI + decimal id.
4. ✅ **Mint fee set to `0`** via `setMintFee(0)` (free public mints; was `0.0022 ETH`). `mintFeeWei == 0` confirmed.

**Remaining go-live steps — ALL COMPLETE ✅** (verified on-chain):

3. ✅ **Kamu attester swapped to real** `0x3b124Cf4793b2e689587e66eFF055040f6F469B0` via **G2** `setKamuAttester(...)` (2-of-3; batch `deployments/tx/8453-g2-kamu-attester.json`) — executed 2026-07-07, tx `0xc3e493405b6ec79141dec482a048023560e78ee32af8ddc12a6ff1ae3f56da2a`. On-chain `kamuAttester()` confirmed; distinct from Molecule attester `0x3263…0CA8` ✓. Base Sepolia rotated to the same value (see `deployments/base-sepolia-v0.1.0.md`).
5. ✅ **BE/Kamu signing pipeline live against chainId 8453** — evidenced by co-attested `DidLinked` events on the mainnet registry (100 as of 2026-07-13), which require valid Kamu + Molecule signatures over the mainnet EIP-712 domain.
6. ✅ **End-to-end flow live in production:** 51 LabNFTs minted, `tokenURI(0)` resolves to the production base URI, token 0's OCL account is deployed on-chain, and DID links are being created (see #5).
