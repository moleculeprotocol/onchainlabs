# Audits

Third-party security audits of the OnChainLab contracts. PDFs in this directory are copies of the auditors' published reports, kept in-repo for provenance.

| Date | Auditor | Report | Scope |
|------|---------|--------|-------|
| 2026-05-12 | [Cyfrin](https://www.cyfrin.io/) | [`2026-05-12-cyfrin-molecule-onchainlab-v2.0.pdf`](./2026-05-12-cyfrin-molecule-onchainlab-v2.0.pdf) | OnChainLab `src/` — fixes merged at tag `audit-2026-04-cyfrin-fixes-merged` (`ca9817e`) |

## Cyfrin — 2026-05-12 (v2.0)

- **Auditor:** Cyfrin
- **Report:** [`2026-05-12-cyfrin-molecule-onchainlab-v2.0.pdf`](./2026-05-12-cyfrin-molecule-onchainlab-v2.0.pdf) — a local copy of the [canonical report](https://github.com/Cyfrin/cyfrin-audit-reports/blob/main/reports/2026-05-12-cyfrin-molecule-onchainlab-v2.0.pdf) in Cyfrin's public audit-reports repository.
- **Scope:** the OnChainLab smart contracts under `src/` — the modular NFT-bound smart-account system (ERC-6551 / ERC-4337 / ERC-7579 / ERC-7484): the account implementation, factory, LabNFT, DID registry, and co-attestation verifier.
- **Resolution:** all fixes were incorporated and merged. The post-fix source is tagged [`audit-2026-04-cyfrin-fixes-merged`](https://github.com/moleculeprotocol/onchainlabs/commit/ca9817e) (`ca9817e`, 2026-05-12).
- **Deployment correspondence:** the OnChainLab **v0.1.0** contracts on **Base mainnet (8453)** were deployed from this audited code — `src/` is unchanged since the tag (see [`../deployments/base-mainnet-v0.1.0.md`](../deployments/base-mainnet-v0.1.0.md)). The Basescan-verified on-chain bytecode therefore corresponds to the audited-and-fixed source.
