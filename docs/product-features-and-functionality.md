# OnChainLabs — Product Features & Functionality

---

## What It Is

OnChainLabs creates NFT-bound smart accounts for the Molecule protocol. Each user gets an NFT that automatically provisions a programmable wallet tied to it. That wallet can hold assets, execute transactions, install extension modules, and link to offchain data (DIDs). Everything deploys to identical addresses across all target EVM chains, and so the protocol is evm crosschain ready from the offset.

---

## What Users Can Do

### 1. Account Creation

- One-step onboarding: mint a LabNft and create a smart account in a single, gas-sponsored transaction (free for the user, paid for by Molecule)
- Account addresses are predictable before creation (deterministic)
- Each account gets a unique, crosschain-stable identity (`oclId`)

```mermaid
flowchart TD
    A[User / Backend] -->|"mintAndCreateAccount(to)"| B[Factory]
    B -->|1. Mint NFT| C[LabNft]
    C -->|Returns tokenId| B
    B -->|2. Deploy account proxy| D[ERC-6551 Registry]
    D -->|Deterministic address| E[New Smart Account]
    B -->|3. Initialize account| E
    E -->|Set trusted attestor + root validator| E
    B -->|4. Notify identity created| C
    C -->|"Emit OclIdentityCreated(account, oclId, tokenId)"| F((Done))
    B -->|"Emit AccountProvisioned"| F

    style A fill:#e1f5fe
    style E fill:#c8e6c9
    style F fill:#fff9c4
```

### 2. Ownership & Transfer

- **NFT = ownership key**: whoever holds the NFT controls the account
- Transferring the NFT instantly transfers account control, no extra steps
- Ownership is always resolved live (not cached), so transfers take effect immediately
- Circular ownership is blocked (an account cannot hold its own LabNft, which would brick the account)

### 3. Transaction Execution

- **Direct execution** by the NFT owner ('normal' transactions)
- **Gasless/sponsored execution** via account abstraction (a relayer or paymaster covers gas)
- **Module-driven execution** by approved extension modules acting on behalf of the account
- Accounts can hold and send ETH and tokens (including ERC-1155)

#### How a transaction flows through the system

Every smart account is a lightweight proxy. When a transaction hits an account, it passes through three layers before reaching the actual logic:

```mermaid
flowchart LR
    A[Caller] -->|"call"| B["Account (Minimal Proxy)"]
    B -->|"delegatecall"| C["Router (Immutable)"]
    C -->|"reads"| D["Beacon\n(Upgrade pointer)"]
    D -->|"returns address"| C
    C -->|"delegatecall"| E["OnChainLab (Implementation)"]
    E -->|"executes in Account context"| F((Result))

    style B fill:#e1f5fe
    style C fill:#f3e5f5
    style D fill:#fff3e0
    style E fill:#c8e6c9
    style F fill:#fff9c4
```

**Why this matters:** The Router is immutable and never changes. The Beacon holds a pointer to the current implementation. To upgrade all accounts, the **Beacon owner** simply updates that pointer — one transaction upgrades every account in the system. This is the most powerful admin action in the protocol (see [Beacon — The Most Important Admin Role](#beacon--the-most-important-admin-role)).

### 4. Signature Validation

- Accounts can sign messages on behalf of users (e.g., for permit approvals, offchain agreements)
- Crosschain replay protection built in

### 5. Extension Modules

Three types of modules can be installed on accounts:

| Type | Purpose | Example use cases |
|------|---------|-------------------|
| **Validators** | Verify transaction signatures | Multi-sig, passkey auth |
| **Executors** | Execute transactions on behalf of the account | Automated treasury strategies, session keys/access permissions |
| **Fallback handlers** | Add new capabilities to the account | New token standards, custom integrations |

- All module installs require **pre-approval** from a trusted attestor (Molecule-controlled) — no unapproved code can run on an account
- Modules can be uninstalled at any time
- Emergency bulk-revocation of validators is supported

### 6. Identity / DID Linking

- Offchain identities (e.g., Kamu datarooms) can be anchored to an onchain account
- Kamu dataroom linking requires **dual approval**: both Kamu and Molecule must co-sign (neither party can act alone, enhancing trust)
- DIDs can be rotated (old identity is deactivated, new one takes its place), and new DIDs added (eg Arweave) at any point in time
- A backend relayer submits DID link transactions — users do not interact with the registry directly
- Batch linking supported (e.g., link account identity + data room identity in one transaction)

---

## Beacon — The Most Important Admin Role

The Beacon is the single upgrade point for **every** smart account in the system. One transaction from the Beacon owner changes the implementation code that all accounts run. There is no delay, no opt-out, and no per-account override.

**What this means in practice:**
- A legitimate upgrade instantly fixes bugs or adds features across all accounts
- A compromised Beacon owner could change all account behaviour in one transaction
- This is the highest-risk role in the entire protocol — it **must** be protected by a multisig and ideally a timelock

The Beacon owner is set at factory deployment and is transferable.

---

## Upgrade Model

| Component                               | How it upgrades                                         | Who authorizes        |
| --------------------------------------- | ------------------------------------------------------- | --------------------- |
| All smart accounts                      | Beacon upgrade — one transaction upgrades every account | Beacon owner          |
| LabNft                                  | Proxy upgrade                                           | LabNft upgrader       |
| DID registry                            | Proxy upgrade                                           | DID registry upgrader |
| Router, module registry, root validator | Not upgradeable (immutable)                             | N/A                   |

---

## Admin Roles & Powers

Ordered by risk level (highest first).

| Role | What they control | Risk level |
|------|-------------------|------------|
| **Beacon owner** | Upgrade logic for *all* accounts at once | **Critical** — affects every account instantly |
| **LabNft upgrader** | Upgrade the NFT contract (could change transfer/mint logic) | High |
| **DID registry admin** | Pause/unpause DID linking, swap verifiers and relayers, set derivation config | High |
| **DID registry upgrader** | Upgrade the DID registry contract | High |
| **Module attestor** | Approve or revoke which modules can be installed | High — gates the entire module ecosystem |
| **LabNft admin** | Token metadata (base URI), ETH withdrawal, grant/revoke LabNft roles | Medium |
| **DID verifier admin** | Rotate Kamu/Molecule signer addresses for co-attestation | Medium |
| **DID registry relayer** | Submit DID link transactions on behalf of users | Medium — cannot forge attestations, but controls submission timing |
| **Factory configurator** | Bind derivation config to factory (one-time, ephemeral) | Low — power is consumed on first use and cannot be re-used |
| **Derivation config owner** | Bind factory to derivation config (one-time, ephemeral) | Low — power is consumed on first use and cannot be re-used |

> **Note on "LabNft admin"**: This is OpenZeppelin's `DEFAULT_ADMIN_ROLE` — a standard role inherited from the AccessControl framework. It can set the base URI, withdraw ETH from the NFT contract, and grant or revoke both the admin and upgrader roles to other addresses. There is no separate custom "admin" role in the LabNft contract.

> **Note on module attestor**: The ERC-7484 registry itself is permissionless — anyone can create attestations. But accounts are configured at creation to only *trust* the Molecule attestor. So in practice, only Molecule-approved modules can be installed.

---

## Current Constraints

| Constraint | Implication | Reason |
|------------|-------------|--------|
| No batch execution | Accounts execute one call at a time (no atomic multi-step transactions) | Feature not needed at launch, can be added post-launch |
| No hook modules | No built-in spending limits or pre/post-execution policy checks | Feature not needed at launch, can be added post-launch |
| Root validator is permanent | The default signature checker cannot be removed from an account | Intentional - the root validator ensures the owner of the LabNft is the controller of the onchainlab account |
| Single attestor model | All accounts trust one Molecule module attestor — accounts can't choose their own | Intentional - ensures only 'approved' modules can be installed. Can be expanded post-launch |
| Relayer-only DID linking | Users can't link DIDs directly; the backend relayer must submit | Intentional - ensures approved data sources are linked (Kamu), and aligns with trust model. Can be expanded post-launch |
| Sequential token IDs only | Crosschain token ID replication requires a future V2 upgrade | When launching on other evm chains (crosschain strategy), a minor upgrade is required to ensure that occupied token IDs are not unintentionally reassigned to new accounts. This is a simple change not implemented for launch to reduce complexity. 
| No onchain mint pricing | Minting is free and public — no price or access controls onchain | ==Need Product input on this==
| No account recovery | If a user loses their LabNft, there is no built-in recovery (would need a custom module) | Intentional.

---

## Test Confidence

~40 test files, ~6,450 lines covering unit, fuzz, invariant, integration, and fork scenarios. High confidence across all core flows (account creation, execution, module lifecycle, DID linking, crosschain determinism).

---

## Decisions Needed Before Sign-off

1. **Mint access policy** — Minting is currently open and free. Should account creation require payment (eg $5 in ETH)? This would prevent a malicious user from griefing the protocol, and creating many accounts. Molecule would have to pay this fee for gas-sponsored txs, but the payment would be sent to our account so in effect it would be free for us.
2. **Beacon governance** — Beacon upgrades affect every account instantly. What governance model? (eg timelocked multisig?)
3. **NFT transfer protections** — Transferring the NFT transfers the account and all assets. Are transfer locks or cooldowns needed?
4. **LabNft name & symbol** — The NFT contract has a permanent name (`"LabNft"`) and symbol (`"LAB"`) baked into the code. These are displayed on NFT marketplaces (OpenSea, Blur, etc.) as the collection name and ticker — e.g., users would see "LabNft" as the collection title and "LAB" next to token listings. If different branding is wanted (e.g., "OnChainLab" / "OCL", or "Molecule" / "MOL"), this needs to be decided before deployment as changing it post-launch requires a contract upgrade.

---

## Important

- **NFT transfer = instant account loss**: no confirmation, no cooldown. If a user is phished for their NFT, they lose everything in the account.
- **One bug affects all accounts**: every account runs the same code. A beacon upgrade is the fix path, but the blast radius is total.
- **Module revocation isn't retroactive**: revoking a module blocks future installs but does *not* force-remove it from accounts that already have it.
- **DID links are permanent**: a DID can be replaced (rotated) but never fully deleted — old records stay onchain in a deactivated state.
