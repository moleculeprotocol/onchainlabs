# OnChainLab v0.1.0 — Base Sepolia Deployment

- **Chain:** Base Sepolia (`84532`)
- **Script:** `script/Lab/DeployOnChainLab_v0.1.0.s.sol:Deploy`
- **Commit:** `ca9817e` (post-audit; matches pinned `deployments/determinism-manifest.json`)
- **Deployer:** `0x67d1a4d3E7Ab9857739EEd6b61A8f1f8b8E74dc8`
- **Status:** ✅ ONCHAIN EXECUTION COMPLETE & SUCCESSFUL — 15/15 txs confirmed
- **Total paid:** 0.000078063984 ETH (13,010,664 gas @ avg 0.006 gwei)

## Deployed addresses

All addresses match the pre-computed expected (CREATE2 deterministic) addresses pinned in `deployments/determinism-manifest.json`.

| Contract | Address |
|---|---|
| ERC7484Registry | `0x1Ab5Ba4300613F7346835b2BE7E2D10Ce6125eF5` |
| RootValidator | `0xb31d39ECc0cb26478E258C8f7e9C906115f494f6` |
| LabNFT (impl) | `0xDaE24Bd3EB4C26758540938f41889BEE5bE5d6C0` |
| LabNFT (proxy) | `0x13Ff210695fdb54A7F928ECcc28BC3486c05BB28` |
| OnChainLabFactory | `0xd629FE2310b4309a212495F10A47f8436dcEfD90` |
| └─ OnChainLab implementation (factory nonce 1) | `0x0e079fE48675f45a4FA79A771C31E163E8059B00` |
| └─ OnChainLabBeacon (factory nonce 2) | `0xDc6F135D582Ca13D2fD46bEFaA491ddC8de429a3` |
| └─ OnChainLabRouter (factory nonce 3) | `0x0c413cbD4dd3515760bFecd81aA93201011DC2E7` |
| OclDerivationConfig | `0x5A1A427dc74E1D20E9Edf4Bc357cFD64AC8ba3AD` |
| MoleculeOclDidRegistry (impl) | `0x84E6B35A09ddf57B739F1e955ECCF2CD0b95Aa87` |
| MoleculeOclDidRegistry (proxy) | `0x8A23622967Cf7e3BB3219217ff685a5E4830C617` |
| OdfCoAttestVerifier | `0x8c1BD0120CDe6102E60F547F5c898b82F6075541` |

## External singletons (validated, not deployed)

| Contract | Address |
|---|---|
| ERC-4337 EntryPoint v0.7 | `0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108` |
| ERC-6551 Registry | `0x000000006551c19487814612e58FE06813775758` |

## Role addresses (determinism-critical)

| Role | Address |
|---|---|
| `labNftAdmin` | `0x1b1931bc85642dAD70F6c9eBDc2546348Ee1F1E6` |
| `factoryConfigurator` | `0xBA47f7a5ffC2Febfc3800c4E46d493DeC04C4aA8` |
| `moleculeRegistryAttestor` | `0x67d1a4d3E7Ab9857739EEd6b61A8f1f8b8E74dc8` |
| `beaconOwner` | `0x67d1a4d3E7Ab9857739EEd6b61A8f1f8b8E74dc8` |
| `derivationConfigOwner` | `0x8B4CC629419161913ebd1987914B23fc722c020E` |
| `didRegistryAdmin` | `0xc60B3c17e6b7008Ba4121097A0F789fcB0377eD1` |
| `didRegistryRelayer` | `0x44a1aA4D42d2b44948dCeAddb3ecee2Cce7a64Af` |
| `didVerifierAdmin` | `0x67d1a4d3E7Ab9857739EEd6b61A8f1f8b8E74dc8` |
| `kamuAttester` | `0x4F28C344853CAc9dD6C397404c2D3d17A4cC3AED` (deploy-time) — **rotated post-deploy → `0xcb687F3f6Ae1fF2E65CfA6423c533E0Fc82FB356` (temp) → `0x3b124Cf4793b2e689587e66eFF055040f6F469B0`** (current live value, set via `setKamuAttester` 2026-07; real Kamu-held attester, same value queued for Base mainnet; this is the key that must match Kamu co-attestation signatures) |
| `moleculeAttester` | `0x5313923aD84C07D572cf2C3ac4F52a893C2e4a4F` |

## Transactions (in execution order)

### Deploy stage (CREATE2 via Nick's deployer `0x4e59…956c`)

| # | Block | Action | Gas | Tx hash |
|---|---|---|---|---|
| 1 | 41449107 | Deploy ERC7484Registry | 1,219,918 | `0x69b6746304574afe109d58304a8c9f6641ce1a95d3df799b93e0f7d86d4ac6b6` |
| 2 | 41449108 | Deploy RootValidator | 420,563 | `0x8bc98a8fdc340616fdb256930323e56872a4b6a75c38c5f0c5263d7334c60e1c` |
| 3 | 41449109 | Deploy LabNFT (impl) | 1,816,374 | `0x42dcb47c97479699cb2d29ef7286275df48d23a7f6259d6ff8b3f95114ba05af` |
| 4 | 41449110 | Deploy LabNFT (proxy) | 215,460 | `0x664439d6506698b1b7cbfeb3aacd416643e6c6c973a84a452eb58e57e1564e53` |
| 5 | 41449111 | Deploy OnChainLabFactory (incl. impl/beacon/router via internal CREATEs) | 5,217,291 | `0xd4e00028e54504ac3f1e65fc24d9ba75d12fca60285d1e5b384dc3c9d3a499ba` |
| 6 | 41449112 | Deploy OclDerivationConfig | 393,525 | `0xd38e389bc6c0be1c0a50c7f111cf990790b9cb9a8b568eebe54a584d6d86a8a5` |
| 7 | 41449113 | Deploy MoleculeOclDidRegistry (impl) | 2,129,492 | `0x8e3df63fcad71801c59d55eb838695ddf30ad0ed1a15aac58ae883178ea08c43` |
| 8 | 41449114 | Deploy MoleculeOclDidRegistry (proxy) | 217,173 | `0x1eaad712ec412b14182db013de9c0fff15dc87e7d556b6079969dd741d2d897f` |
| 9 | 41449115 | Deploy OdfCoAttestVerifier | 1,053,380 | `0xf6a109f4dd040d3ec1fba8a3c4b467e8ff9d2b4a280183e7e6686bc1a1b08120` |

### Wiring stage

| # | Block | Action | Signer | Gas | Tx hash |
|---|---|---|---|---|---|
| 10 | 41449116 | `OclDerivationConfig.setFactory` | `derivationConfigOwner` | 47,139 | `0xb1ca62c279ddec6cd5c76353a74ceb338bad1129951e1d6728b0d3a1b4bd1d8e` |
| 11 | 41449117 | `LabNFT.setDerivationConfig` | `labNftAdmin` | 54,743 | `0x31f826884c481f2f34fca3ebc2841b95574fb01dabf32c68200a3b8fd9eb34a6` |
| 12 | 41449118 | `OnChainLabFactory.setDerivationConfig` | `factoryConfigurator` | 63,103 | `0x9f5afa0de6b2c0ed75a9cf499b275914be1db6fd371cdb97a56e67d19fa616cb` |
| 13 | 41449119 | `MoleculeOclDidRegistry.setDerivationConfig` | `didRegistryAdmin` | 54,693 | `0x453a633b2020ef9bfc749fc91b1e701cb62fe3777193162ef69fef9d5e2d12cb` |
| 14 | 41449120 | `MoleculeOclDidRegistry.setVerifier(ODF, ACCOUNT)` | `didRegistryAdmin` | 53,905 | `0x5791aa4d65754f8becaddc499d385480c65a23b19fe3fbdb1d50b9b5f7253046` |
| 15 | 41449121 | `MoleculeOclDidRegistry.setVerifier(ODF, DATA_ROOM)` | `didRegistryAdmin` | 53,905 | `0x8265a739180ea1d29769f7deb84fd52c1f260076a677597e9fcae90037fbc95f` |

## Generated artifacts

- Transactions: `broadcast/DeployOnChainLab_v0.1.0.s.sol/84532/run-latest.json`
- Sensitive cache: `cache/DeployOnChainLab_v0.1.0.s.sol/84532/run-latest.json`
- Deployment JSON (script-emitted): `deployments/out/deployments.generated.json` and timestamped copy in `deployments/out/`

## Follow-up actions

1. **Update `deployments.toml` `[84532]` section.** The script does not write back into `deployments.toml`; the previous Base Sepolia values there are now orphaned. Replace with:

   ```toml
   erc7484_registry = "0x1Ab5Ba4300613F7346835b2BE7E2D10Ce6125eF5"
   lab_nft          = "0x13Ff210695fdb54A7F928ECcc28BC3486c05BB28"
   root_validator   = "0xb31d39ECc0cb26478E258C8f7e9C906115f494f6"
   factory          = "0xd629FE2310b4309a212495F10A47f8436dcEfD90"
   implementation   = "0x0e079fE48675f45a4FA79A771C31E163E8059B00"
   router           = "0x0c413cbD4dd3515760bFecd81aA93201011DC2E7"
   beacon           = "0xDc6F135D582Ca13D2fD46bEFaA491ddC8de429a3"
   deployer         = "0x67d1a4d3E7Ab9857739EEd6b61A8f1f8b8E74dc8"
   ```

2. **Verify contracts on Basescan.** The broadcast ran without `--verify` (the URL passed in the command did not include verification flags). Re-run with `--verify` + Basescan API key, or use `forge verify-contract` per contract.

3. **Orphaned previous deployment.** The prior Base Sepolia addresses (e.g. old factory `0xeFDa69c3…`, old lab_nft `0xfE1Deaa8…`) remain on-chain but are unwired and should be considered abandoned. Update any subgraph / frontend / off-chain config still pointing at them.

4. **Archive the timestamped deployment JSON** in `deployments/out/` (the unsuffixed file gets overwritten on every run).
