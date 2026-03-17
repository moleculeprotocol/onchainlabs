# LabNFT V1: ERC721A → Solady ERC721 + UUPS Upgradeability

## Status

Implementation plan for migrating `LabNFT` from ERC721A to Solady ERC721 and making the contract UUPS-upgradeable. This is the V1 scope only — admin minting and cross-chain replay features are deferred to a future V2 upgrade (documented separately in `docs/nft/labnft-crosschain-determinism-guide.md`).

---

## Table of Contents

- [A. Background & Motivation](#a-background--motivation)
- [B. Phased Implementation Plan](#b-phased-implementation-plan)
- [C. File-by-File Change List](#c-file-by-file-change-list)
- [D. TDD Plan](#d-tdd-plan)
- [E. Security Review](#e-security-review)
- [F. Gas / Complexity / Migration Notes](#f-gas--complexity--migration-notes)
- [G. Acceptance Criteria Checklist](#g-acceptance-criteria-checklist)

---

## A. Background & Motivation

### Why Switch from ERC721A to Solady ERC721

The project plans to eventually deploy cross-chain, which will require arbitrary tokenId minting to replicate mainnet's `tokenId → owner` mapping on destination chains. ERC721A's sequential-only storage model makes this impossible — even via its spot minting extension, which partitions the tokenId space and cannot replay low IDs (0, 1, 2, ...) out of order.

The base ERC721 implementation **cannot be changed via a proxy upgrade** — ERC721A and Solady ERC721 use completely incompatible storage layouts (ERC721A: packed sequential ownership via `_packedOwnerships`; Solady: keccak256-computed ownership slots via `_ERC721_MASTER_SLOT_SEED`). Upgrading from one to the other would silently corrupt all existing token ownership data. Therefore, the ERC721 implementation must be chosen at V1 even though cross-chain features are deferred.

Three implementations were evaluated:

| Criteria | Solady ERC721 | OZ ERC721 v5 | ERC721A Spot |
|---|---|---|---|
| Arbitrary tokenId mint | Native | Native | Partitioned only |
| Single mint gas | ~46–48k | ~55–65k | ~52–55k |
| Transfer gas | ~28–32k | ~35–42k | ~50–70k+ |
| Free extra data/token | 96 bits | None | 64 bits |
| Already a dependency | Yes (solady-0.1.26) | Yes | Yes |
| Complexity | Low | Low | High (dual paths) |

**Solady wins on all axes.** Already a project dependency, 5 audits (including Coinbase-commissioned), lowest gas, and natively supports `_mint(address to, uint256 id)` with any tokenId.

Solady ERC721 uses assembly-level computed storage slots (not sequential Solidity storage), so it is inherently safe behind a UUPS proxy — no slot collision risk with the contract's own state variables or OZ Initializable/AccessControl namespaced storage.

### Why UUPS + AccessControl

The project convention (established by `MoleculeOclDidRegistry`) uses:
- **UUPS** (`UUPSUpgradeable`) — lighter than transparent proxy, upgrade logic in the implementation
- **`Initializable`** — constructor cannot initialize proxy storage; `initialize()` replaces it
- **`AccessControl`** — CLAUDE.md mandates AccessControl over Ownable; OZ 5.x `Ownable` requires the owner in the constructor which doesn't work behind a proxy

Making LabNFT upgradeable now ensures that cross-chain admin minting features can be added later via a V2 upgrade without redeploying the identity infrastructure.

### V1 Scope

V1 preserves the existing LabNFT API surface and adds upgradeability. **No new user-facing features** beyond the base migration.

**Included:**
- Solady ERC721 base (replacing ERC721A)
- UUPS upgradeability with `Initializable` + `AccessControl`
- `_nextTokenId` counter + `totalSupply` tracking
- `nextTokenId()` view function
- Mutable base URI for off-chain metadata (`setBaseURI` + `tokenURI`)
- `withdraw()` for ETH recovery (mint is payable)
- Proxy deployment via `ERC1967Proxy`

**Deferred to V2 (cross-chain upgrade):**
- `adminMint(address to, uint256 tokenId)`
- `adminBatchMint(address[] recipients, uint256[] tokenIds)`
- `setNextTokenId(uint256 newNextTokenId)`

---

## B. Phased Implementation Plan

### Phase 0 — New Errors, Events & Roles (Foundation)

**Goal:** Define all new custom errors, events, and role constants.

#### 0.1 New Errors

| Error | Parameters | Purpose |
|-------|-----------|---------|
| `InvalidAdmin(address admin)` | `admin` | Zero address passed as admin during `initialize()` |
| `WithdrawFailed()` | — | ETH transfer in `withdraw()` failed |

Existing errors retained unchanged: `InvalidFactory()`, `InvalidDerivationConfig()`, `DerivationConfigAlreadySet()`.

Note: Solady's `ERC721` reverts with `TokenAlreadyExists()` on duplicate mints and `TransferToZeroAddress()` on zero-address mint. OZ `Initializable` reverts with `InvalidInitialization()` on re-initialization. OZ `AccessControl` reverts with `AccessControlUnauthorizedAccount(address, bytes32)` on unauthorized access.

#### 0.2 New Events

| Event | Indexed Fields | Purpose |
|-------|---------------|---------|
| `Withdrawn(address indexed to, uint256 amount)` | `to` | Emitted when admin withdraws accumulated ETH |

| `BaseURIUpdated(string newBaseURI)` | — (string not indexable) | Emitted when admin updates the base URI |

Existing events retained unchanged: `Mint(address indexed to, uint256 indexed tokenId)`, `DerivationConfigUpdated(address indexed config)`, `OclIdentityCreated(...)`.

#### 0.3 Role Constants

| Constant | Value | Purpose |
|----------|-------|---------|
| `DEFAULT_ADMIN_ROLE` | `0x00` (inherited from AccessControl) | Admin operations: config, withdraw |
| `UPGRADER_ROLE` | `keccak256("UPGRADER_ROLE")` | UUPS upgrade authorization |

Both roles are granted to the `admin` address during `initialize()`. Separation allows revoking upgrade authority independently of operational admin control.

---

### Phase 1 — Contract Migration (Core)

**Goal:** Replace ERC721A + Ownable with Solady ERC721 + Initializable + AccessControl + UUPSUpgradeable. Preserve the existing API surface.

#### 1.1 Replace Base Contract & Add Upgradeability

**Before:**
```solidity
import {ERC721A} from "erc721a-4.3.0/contracts/ERC721A.sol";
import {Ownable} from "@openzeppelin-contracts-5.6.0/access/Ownable.sol";

// aderyn-fp-next-line(contract-locks-ether)
contract LabNFT is ERC721A, Ownable {
    constructor() ERC721A("LabNFT", "LAB") Ownable(msg.sender) {}
```

**After:**
```solidity
import {ERC721} from "solady-0.1.26/src/tokens/ERC721.sol";
import {Initializable} from "@openzeppelin-contracts-5.6.0/proxy/utils/Initializable.sol";
import {AccessControl} from "@openzeppelin-contracts-5.6.0/access/AccessControl.sol";
import {UUPSUpgradeable} from "@openzeppelin-contracts-5.6.0/proxy/utils/UUPSUpgradeable.sol";

// aderyn-fp-next-line(contract-locks-ether)
contract LabNFT is
    Initializable,
    ERC721,
    AccessControl,
    UUPSUpgradeable
{
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }
```

Inheritance order: `Initializable` first (modifier availability), then `ERC721`, then `AccessControl`, then `UUPSUpgradeable`. This order must be preserved in all future upgrades for storage layout compatibility.

#### 1.2 Add `initialize()` Function

```solidity
/// @notice Initializes the LabNFT proxy instance.
/// @dev Can only be called once. Grants DEFAULT_ADMIN_ROLE and UPGRADER_ROLE to admin.
/// @param admin Address granted admin and upgrader roles.
function initialize(address admin) external initializer {
    if (admin == address(0)) revert InvalidAdmin(admin);
    _grantRole(DEFAULT_ADMIN_ROLE, admin);
    _grantRole(UPGRADER_ROLE, admin);
}
```

Called once during proxy deployment via `ERC1967Proxy(implementation, abi.encodeCall(LabNFT.initialize, (admin)))`.

#### 1.3 Add UUPS Authorization Hook & Role Constant

```solidity
bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");

/// @notice UUPS authorization hook for implementation upgrades.
/// @dev Restricted to UPGRADER_ROLE.
function _authorizeUpgrade(address) internal override onlyRole(UPGRADER_ROLE) {}
```

#### 1.4 Implement Solady ERC721 Virtual Overrides

Solady's `ERC721` is abstract and requires three overrides (verified against pinned `solady-0.1.26` — all three are bodyless `virtual` functions):

```solidity
function name() public pure override returns (string memory) {
    return "LabNFT";
}

function symbol() public pure override returns (string memory) {
    return "LAB";
}
```

`name()` and `symbol()` are `pure` — hardcoded, no initialization needed.

`tokenURI()` is overridden separately in section 1.4b below because it reads state.

#### 1.5 Implement Mutable Base URI + `tokenURI()` Override

NFT metadata is stored off-chain and served via HTTPS from the project's backend. The contract needs a mutable base URI so the admin can point it at the correct backend endpoint without a contract upgrade.

```solidity
import {LibString} from "solady-0.1.26/src/utils/LibString.sol";
```

**State variable:**
```solidity
string private _baseTokenURI;
```

**tokenURI override:**
```solidity
/// @notice Returns the metadata URI for a given token.
/// @dev Reverts if the token does not exist. Returns an empty string if _baseTokenURI is not set.
/// @param id The tokenId to query.
function tokenURI(uint256 id) public view override returns (string memory) {
    if (_ownerOf(id) == address(0)) revert TokenDoesNotExist();
    string memory baseURI = _baseTokenURI;
    if (bytes(baseURI).length == 0) return "";
    return string(abi.encodePacked(baseURI, LibString.toString(id)));
}
```

Note: Solady ERC721 does not expose a public `_exists(id)`. The existence check uses `_ownerOf(id) == address(0)` which returns the zero address for unminted tokens. `TokenDoesNotExist()` is a Solady ERC721 custom error — no new error definition needed.

**Admin setter:**
```solidity
/// @notice Updates the base URI for token metadata.
/// @dev Can be called multiple times (not set-once). Passing an empty string disables tokenURI output.
/// @param newBaseURI The new base URI (e.g., "https://api.molecule.to/nft/metadata/").
function setBaseURI(string calldata newBaseURI) external onlyRole(DEFAULT_ADMIN_ROLE) {
    _baseTokenURI = newBaseURI;
    emit BaseURIUpdated(newBaseURI);
}
```

Example: if `_baseTokenURI` is `"https://api.molecule.to/nft/metadata/"` and `id` is `42`, `tokenURI(42)` returns `"https://api.molecule.to/nft/metadata/42"`.

Solady's `LibString.toString(uint256)` is already available in `solady-0.1.26/src/utils/LibString.sol` — no new dependency.

#### 1.6 Resolve `supportsInterface` Conflict

Both Solady `ERC721` and OZ `AccessControl` define `supportsInterface(bytes4)`. An explicit override is required:

```solidity
function supportsInterface(bytes4 interfaceId)
    public
    view
    override(ERC721, AccessControl)
    returns (bool)
{
    return ERC721.supportsInterface(interfaceId)
        || AccessControl.supportsInterface(interfaceId);
}
```

#### 1.7 Add State Variables

```solidity
uint256 private _nextTokenId;
uint256 public totalSupply;
string private _baseTokenURI;
```

- `_nextTokenId`: replaces ERC721A's internal `_currentIndex`. Tracks the next sequential tokenId for public mints.
- `totalSupply`: manual counter — Solady ERC721 does not track supply.
- `_baseTokenURI`: mutable base URI for off-chain metadata. Empty string by default (returns empty `tokenURI`).
- `_nextTokenId` and `totalSupply` start at 0 (Solidity default). `_baseTokenURI` starts empty. No initialization needed.

**Storage layout (slots after inherited contracts):**
```
slot N:   derivationConfig   (IOclDerivationConfig — existing, preserved)
slot N+1: _identityNotified  (mapping — existing, preserved)
slot N+2: _nextTokenId       (uint256 — new)
slot N+3: totalSupply        (uint256 — new)
slot N+4: _baseTokenURI      (string — new, dynamic length)
```

New state variables are **appended after** existing ones. V2 must continue appending, never inserting.

#### 1.8 Add `nextTokenId()` View

```solidity
/// @notice Returns the next tokenId that will be assigned by a public sequential mint.
function nextTokenId() external view returns (uint256) {
    return _nextTokenId;
}
```

#### 1.9 Update `mint()` Function

**Before (ERC721A):**
```solidity
function mint(address to) external payable returns (uint256 tokenId) {
    tokenId = ERC721A._nextTokenId();
    ERC721A._mint(to, 1);
    emit Mint(to, tokenId);
}
```

**After (Solady):**
```solidity
/// @notice Mints a new LabNFT to the provided recipient and returns the minted tokenId.
/// @param to The recipient address that will receive the newly minted NFT.
/// @return tokenId The tokenId that was minted for the recipient.
function mint(address to) external payable returns (uint256 tokenId) {
    tokenId = _nextTokenId++;
    _mint(to, tokenId);
    ++totalSupply;
    emit Mint(to, tokenId);
}
```

#### 1.10 Add `withdraw()` Function

`mint()` is `payable`, so ETH can accumulate in the contract. Provide an admin-governed recovery path.

```solidity
/// @notice Withdraws all ETH held by the contract to the caller.
/// @dev Restricted to DEFAULT_ADMIN_ROLE. Reverts if the ETH transfer fails.
function withdraw() external onlyRole(DEFAULT_ADMIN_ROLE) {
    uint256 balance = address(this).balance;
    (bool success,) = payable(msg.sender).call{value: balance}("");
    if (!success) revert WithdrawFailed();
    emit Withdrawn(msg.sender, balance);
}
```

Sends to `msg.sender` (who must have `DEFAULT_ADMIN_ROLE`), not a hardcoded address.

#### 1.11 Update `setDerivationConfig()` Access Control

```solidity
// Before:
function setDerivationConfig(address newConfig) external onlyOwner {

// After:
function setDerivationConfig(address newConfig) external onlyRole(DEFAULT_ADMIN_ROLE) {
```

No other logic changes. The set-once guard (`DerivationConfigAlreadySet`) and zero-address check (`InvalidDerivationConfig`) are preserved.

#### 1.12 Preserve Unchanged Functions

The following functions require **no logic changes** — they do not depend on ERC721A internals or Ownable:

- `notifyIdentityCreated(uint256 tokenId)` — unchanged
- `accountOf(uint256 tokenId)` — unchanged
- `oclIdOf(uint256 tokenId)` — unchanged

#### 1.13 Remove Dead Code

Remove the commented-out `withdraw()` function (lines 99–102 of current contract). It is replaced by the new admin-gated `withdraw()` in section 1.10.

---

### Phase 2 — Deployment & Integration Updates

**Goal:** Update test base, existing tests, and deployment scripts for proxy-based architecture.

#### 2.1 `ILabNFTMint` in `OnChainLabFactory.sol`

The `mint(address to) external payable returns (uint256 tokenId)` signature is **unchanged**. The factory calls go through the proxy transparently. **No changes required to `ILabNFTMint` or `OnChainLabFactory`.**

#### 2.2 Test Base Deployment (`test/base/OnChainLabTestBase.sol`)

**Before:**
```solidity
labNft = new LabNFT();
```

**After:**
```solidity
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";

LabNFT labNftImpl = new LabNFT();
ERC1967Proxy labNftProxy = new ERC1967Proxy(
    address(labNftImpl),
    abi.encodeCall(LabNFT.initialize, (deployer))
);
labNft = LabNFT(address(labNftProxy));
```

All downstream test code referencing `labNft` continues to work — the proxy delegates all calls.

#### 2.3 Existing Tests with Unconfigured LabNFTs (`test/OclIdentity.t.sol`)

Three tests in `OclIdentity.t.sol` create isolated LabNFT instances via `new LabNFT()` without wiring derivation config:
- `test_RevertWhen_CreateAccountWithMissingDerivationConfig` (line 314)
- `test_RevertWhen_MintAndCreateAccountWithMissingDerivationConfig` (line 338)
- `test_RevertWhen_DerivationConfigRouterMismatch` (line 360)

These must be updated to deploy behind a proxy:
```solidity
// Before:
LabNFT unconfiguredLabNft = new LabNFT();

// After:
LabNFT unconfiguredLabNftImpl = new LabNFT();
LabNFT unconfiguredLabNft = LabNFT(address(
    new ERC1967Proxy(
        address(unconfiguredLabNftImpl),
        abi.encodeCall(LabNFT.initialize, (deployer))
    )
));
```

Additionally, `setDerivationConfig` calls in test `test_RevertWhen_DerivationConfigRouterMismatch` change from `onlyOwner` to `onlyRole(DEFAULT_ADMIN_ROLE)`, but since `deployer` has `DEFAULT_ADMIN_ROLE` after initialization, the test logic is unchanged.

Error selector assertions (e.g., `LabNFT.InvalidFactory.selector`) remain valid — the error names and selectors are preserved.

#### 2.4 Integration Test (`test/integration/MoleculeOclDidRegistryFlow.t.sol`)

This test deploys LabNFT directly in its `setUp`:
```solidity
labNft = new LabNFT();
```

Must be updated to proxy pattern (same as 2.3). The `deployer` prank is already active during setUp, so `initialize(deployer)` works within the existing `vm.startPrank(deployer)` block.

#### 2.5 Invariant Test (`test/invariant/OclId.invariant.t.sol`)

Import path update only. The `OclIdHandler` receives `LabNFT labNft_` which will be the proxy address — no logic changes needed.

#### 2.6 Deployment Script (`script/Lab/DeployOnChainLab_v0.0.1.s.sol`)

The deploy-or-attach pattern must change:

```solidity
// Before:
if (labNftAddress == address(0)) {
    labNft = new LabNFT();
    labNftAddress = address(labNft);
} else {
    require(labNftAddress.code.length > 0, "LabNFT not deployed");
    labNft = LabNFT(labNftAddress);
}

// After:
if (labNftAddress == address(0)) {
    LabNFT labNftImpl = new LabNFT();
    ERC1967Proxy labNftProxy = new ERC1967Proxy(
        address(labNftImpl),
        abi.encodeCall(LabNFT.initialize, (deployerAddress))
    );
    labNft = LabNFT(address(labNftProxy));
    labNftAddress = address(labNft);
} else {
    require(labNftAddress.code.length > 0, "LabNFT not deployed");
    labNft = LabNFT(labNftAddress);
}
```

Record both implementation and proxy addresses in deployment logs. The proxy address is what gets passed to `OclDerivationConfig` and `OnChainLabFactory` as `LAB_NFT`.

---

### Phase 3 — Test Suite

**Goal:** Comprehensive tests following red/green TDD. Write failing tests first, then implement to pass.

#### Testing Approach

- Create `test/LabNFT.t.sol` — dedicated LabNFT test file
- Create `test/mock/MockLabNFTV2.sol` — minimal V2 for upgrade tests
- Isolated LabNFT tests deploy their own proxy (not dependent on full stack)
- Integration tests extend `OnChainLabTestBase` for factory/TBA interaction
- All existing tests must pass (regression)

#### 3.1 Mock: `test/mock/MockLabNFTV2.sol`

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {LabNFT} from "src/NFT/LabNFT.sol";

/// @notice Minimal V2 mock for upgrade tests. Adds a version() function.
contract MockLabNFTV2 is LabNFT {
    function version() external pure returns (uint256) {
        return 2;
    }
}
```

#### 3.2 Test File: `test/LabNFT.t.sol`

**Setup:** Deploy `LabNFT` implementation, wrap in `ERC1967Proxy` with `initialize(admin)`. Create addresses: `admin`, `user1`, `user2`, `nonAdmin`.

##### `initialize()` — Proxy Initialization

| Test Name | Description |
|-----------|-------------|
| `test_Initialize_GrantsAdminRole` | `hasRole(DEFAULT_ADMIN_ROLE, admin)` returns true. |
| `test_Initialize_GrantsUpgraderRole` | `hasRole(UPGRADER_ROLE, admin)` returns true. |
| `test_Initialize_StateStartsClean` | `nextTokenId()` is 0, `totalSupply()` is 0, `derivationConfig()` is `address(0)`, `tokenURI(0)` is `""`. |
| `test_Initialize_MetadataCorrect` | `name()` returns `"LabNFT"`, `symbol()` returns `"LAB"`. |
| `test_RevertWhen_Initialize_ZeroAdmin` | Reverts with `InvalidAdmin(address(0))`. |
| `test_RevertWhen_Initialize_CalledTwice` | Second call reverts with OZ `InvalidInitialization()`. |
| `test_RevertWhen_InitializeImplementationDirectly` | `initialize()` on bare implementation reverts with `InvalidInitialization()` (constructor called `_disableInitializers()`). |

##### `mint()` — Sequential Public Minting

| Test Name | Description |
|-----------|-------------|
| `test_Mint_AssignsSequentialTokenIds` | First mint returns 0, second returns 1, third returns 2. |
| `test_Mint_TransfersOwnership` | `ownerOf(tokenId)` returns `to` after mint. |
| `test_Mint_IncrementsTotalSupply` | `totalSupply` increments by 1 per mint. |
| `test_Mint_AdvancesNextTokenId` | `nextTokenId()` increments by 1 per mint. |
| `test_Mint_EmitsMintEvent` | Emits `Mint(to, tokenId)` with correct indexed values. |
| `test_Mint_EmitsERC721TransferEvent` | Emits `Transfer(address(0), to, tokenId)` per ERC721 spec. |
| `test_Mint_AcceptsEther` | Does not revert when ETH is sent. Contract balance increases. |
| `test_Mint_AnyoneCanCall` | Non-admin can call `mint()` successfully. |
| `test_Mint_MultipleMintsDifferentRecipients` | Mint to user1, user2, user1 — verify ownership and balances correct. |

##### `setBaseURI()` / `tokenURI()` — Metadata

| Test Name | Description |
|-----------|-------------|
| `test_TokenURI_EmptyByDefault` | Before `setBaseURI`, `tokenURI(0)` returns `""`. |
| `test_SetBaseURI_AdminCanSet` | Admin calls `setBaseURI("https://api.example.com/nft/")`. Succeeds. |
| `test_SetBaseURI_EmitsEvent` | Emits `BaseURIUpdated("https://api.example.com/nft/")`. |
| `test_TokenURI_ConcatenatesBaseAndId` | After `setBaseURI("https://api.example.com/nft/")`, `tokenURI(42)` returns `"https://api.example.com/nft/42"`. |
| `test_TokenURI_WorksForTokenIdZero` | `tokenURI(0)` returns `"https://api.example.com/nft/0"`. |
| `test_TokenURI_WorksForLargeTokenId` | `tokenURI(999999)` returns `"https://api.example.com/nft/999999"`. |
| `test_RevertWhen_TokenURI_NonexistentToken` | `tokenURI(12345)` reverts with Solady `TokenDoesNotExist()` if tokenId 12345 was never minted. |
| `test_SetBaseURI_CanUpdateMultipleTimes` | Set to URI A, verify. Set to URI B, verify `tokenURI` reflects B. |
| `test_SetBaseURI_CanClearToEmpty` | Set a URI, then set to `""`. `tokenURI` returns `""` again. |
| `test_RevertWhen_SetBaseURI_NonAdmin` | Reverts with `AccessControlUnauthorizedAccount(caller, DEFAULT_ADMIN_ROLE)`. |

##### `nextTokenId()` — View

| Test Name | Description |
|-----------|-------------|
| `test_NextTokenId_InitiallyZero` | Returns 0 on freshly initialized proxy. |
| `test_NextTokenId_ReflectsPublicMints` | Returns N after N public mints. |

##### `withdraw()` — ETH Recovery

| Test Name | Description |
|-----------|-------------|
| `test_Withdraw_TransfersFullBalance` | Send ETH via payable `mint()`. Admin calls `withdraw()`. Admin receives all ETH. Contract balance is 0. |
| `test_Withdraw_EmitsWithdrawnEvent` | Emits `Withdrawn(msg.sender, amount)`. |
| `test_Withdraw_ZeroBalanceSucceeds` | Zero balance succeeds, emits `Withdrawn(admin, 0)`. |
| `test_Withdraw_MultipleMintsThenWithdraw` | Multiple payable mints accumulate ETH. Single withdraw drains all. |
| `test_RevertWhen_Withdraw_NonAdmin` | Reverts with `AccessControlUnauthorizedAccount(caller, DEFAULT_ADMIN_ROLE)`. |

##### `setDerivationConfig()` — Access Control Migration

| Test Name | Description |
|-----------|-------------|
| `test_SetDerivationConfig_AdminCanSet` | Admin sets derivation config successfully. |
| `test_SetDerivationConfig_EmitsEvent` | Emits `DerivationConfigUpdated(config)`. |
| `test_RevertWhen_SetDerivationConfig_NonAdmin` | Reverts with `AccessControlUnauthorizedAccount(caller, DEFAULT_ADMIN_ROLE)`. |
| `test_RevertWhen_SetDerivationConfig_AlreadySet` | Reverts with `DerivationConfigAlreadySet()`. |
| `test_RevertWhen_SetDerivationConfig_ZeroAddress` | Reverts with `InvalidDerivationConfig()`. |

##### UUPS Upgrade Tests

| Test Name | Description |
|-----------|-------------|
| `test_Upgrade_UpgraderCanUpgrade` | Deploy MockLabNFTV2. Admin calls `upgradeToAndCall`. Proxy delegates to V2. `MockLabNFTV2(proxy).version()` returns 2. |
| `test_Upgrade_PreservesTokenState` | Mint tokens and set base URI before upgrade. After upgrade to V2: `ownerOf`, `balanceOf`, `totalSupply`, `nextTokenId`, `tokenURI` all preserved. |
| `test_Upgrade_PreservesRoles` | After upgrade, admin still has `DEFAULT_ADMIN_ROLE` and `UPGRADER_ROLE`. |
| `test_Upgrade_PreservesDerivationConfig` | Set derivation config before upgrade. After upgrade, `derivationConfig()` returns same address. |
| `test_Upgrade_PreservesIdentityNotified` | Mint + notifyIdentityCreated before upgrade. After upgrade, repeated notify is still a no-op (mapping preserved). |
| `test_RevertWhen_Upgrade_NonUpgrader` | Non-upgrader reverts with `AccessControlUnauthorizedAccount(caller, UPGRADER_ROLE)`. |
| `test_RevertWhen_Upgrade_InvalidImplementation` | Upgrading to a non-UUPS contract reverts. |

##### Role Governance & Lifecycle

| Test Name | Description |
|-----------|-------------|
| `test_RoleAdmin_DefaultAdminControlsUpgraderRole` | `getRoleAdmin(UPGRADER_ROLE)` returns `DEFAULT_ADMIN_ROLE`. |
| `test_GrantRole_DefaultAdminCanGrantUpgrader` | Admin grants `UPGRADER_ROLE` to `upgradeOperator`; `hasRole` returns true. |
| `test_RevertWhen_GrantRole_NonAdmin` | Non-admin `grantRole(UPGRADER_ROLE, account)` reverts with `AccessControlUnauthorizedAccount`. |
| `test_RevokeRole_DefaultAdminCanRevokeUpgrader` | Admin revokes `UPGRADER_ROLE` from `upgradeOperator`; `hasRole` returns false. |
| `test_RevertWhen_Upgrade_AfterUpgraderRoleRevoked` | Previously authorized upgrader can no longer call `upgradeToAndCall` after revocation. |
| `test_RoleSplit_AdminAndUpgraderCanBeDifferent` | Operational admin and upgrader roles can be split; upgrader can upgrade while admin retains config/withdraw authority. |

##### `supportsInterface()` — ERC165

| Test Name | Description |
|-----------|-------------|
| `test_SupportsInterface_ERC721` | `supportsInterface(0x80ac58cd)` returns true. |
| `test_SupportsInterface_ERC165` | `supportsInterface(0x01ffc9a7)` returns true. |
| `test_SupportsInterface_AccessControl` | `supportsInterface(0x7965db0b)` returns true. |
| `test_SupportsInterface_InvalidId` | `supportsInterface(0xffffffff)` returns false. |

##### ERC721 Core Behavior (via Proxy)

| Test Name | Description |
|-----------|-------------|
| `test_TransferFrom_Works` | Mint to user1, transfer to user2. `ownerOf` returns user2. Balances correct. |
| `test_SafeTransferFrom_Works` | Mint to user1, safeTransfer to user2 (EOA). `ownerOf` returns user2. |
| `test_Approve_Works` | Mint to user1, user1 approves user2, user2 can transfer. |
| `test_SetApprovalForAll_Works` | user1 sets operator approval for user2. user2 can transfer user1's token. |
| `test_BalanceOf_TracksCorrectly` | Mint 3 to user1, 1 to user2. `balanceOf(user1)` is 3, `balanceOf(user2)` is 1. |
| `test_RevertWhen_OwnerOf_NonexistentToken` | `ownerOf` for unminted tokenId reverts with Solady `TokenDoesNotExist()`. |

##### Integration: Existing Stack Compatibility (extends `OnChainLabTestBase`)

| Test Name | Description |
|-----------|-------------|
| `test_Mint_CompatibleWithFactoryCreateAccount` | `mint()` via proxy, then `factory.createAccount(tokenId)` succeeds. TBA is created. |
| `test_Mint_CompatibleWithMintAndCreateAccount` | `factory.mintAndCreateAccount(user1)` works end-to-end through proxy. |
| `test_ProxyAddress_UsedInDerivation` | `oclDerivationConfig.LAB_NFT()` matches proxy address (not implementation). |
| `test_NotifyIdentityCreated_WorksThroughProxy` | Full flow: mint → createAccount → verify `OclIdentityCreated` event emitted from proxy address. |

##### Fuzz Tests

| Test Name | Description |
|-----------|-------------|
| `testFuzz_Mint_SequentialIds(uint8 count)` | Mint `count` tokens. Each gets sequential ID. `nextTokenId()` == `count`. `totalSupply` == `count`. |
| `testFuzz_Withdraw_ReceivesExactBalance(uint96 amount)` | Mint with varying ETH amounts. Withdraw returns exact accumulated balance. |
| `testFuzz_BalanceOf_MatchesMintCount(address user, uint8 count)` | Mint `count` tokens to `user`. `balanceOf(user)` == `count`. |

---

## C. File-by-File Change List

| File | Action | Description |
|------|--------|-------------|
| `src/NFT/LabNFT721A.sol` | **Rename → `src/NFT/LabNFT.sol`** | Rename file to drop ERC721A suffix. |
| `src/NFT/LabNFT.sol` | **Modify** | Replace ERC721A + Ownable with Solady ERC721 + Initializable + AccessControl + UUPSUpgradeable. Constructor → `_disableInitializers()`. Add `initialize()`, `UPGRADER_ROLE`, `_authorizeUpgrade()`, `supportsInterface()` override, `_nextTokenId`, `totalSupply`, `_baseTokenURI`, `nextTokenId()`, `setBaseURI()`, `tokenURI()` (mutable), `withdraw()`. Import `LibString`. Implement `name()`, `symbol()`. Change `onlyOwner` → `onlyRole(DEFAULT_ADMIN_ROLE)`. Add `InvalidAdmin`, `WithdrawFailed` errors and `Withdrawn`, `BaseURIUpdated` events. Remove dead `withdraw()` comment. |
| `test/base/OnChainLabTestBase.sol` | **Modify** | Update import path. Deploy LabNFT behind `ERC1967Proxy` with `initialize(deployer)`. Import `ERC1967Proxy`. |
| `test/OclIdentity.t.sol` | **Modify** | Update import path. Update 3 tests that create unconfigured LabNFTs to use proxy deployment pattern. |
| `test/invariant/OclId.invariant.t.sol` | **Modify** | Update import path. |
| `test/integration/MoleculeOclDidRegistryFlow.t.sol` | **Modify** | Update import path. Update `setUp` to deploy LabNFT behind proxy. |
| `script/Lab/DeployOnChainLab_v0.0.1.s.sol` | **Modify** | Update import path. Deploy LabNFT behind `ERC1967Proxy`. Record impl + proxy addresses. |
| `test/LabNFT.t.sol` | **Create** | New dedicated LabNFT test file (see Phase 3). |
| `test/mock/MockLabNFTV2.sol` | **Create** | Minimal V2 mock for upgrade tests. |
| `README.md` | **Modify** | Update LabNFT source path reference from `src/NFT/LabNFT721A.sol` to `src/NFT/LabNFT.sol`. |
| `docs/identity/ocl-id-implementation-architecture.md` | **Modify** | Update LabNFT source path reference from `src/NFT/LabNFT721A.sol` to `src/NFT/LabNFT.sol`. |

**No changes required to:**
- `src/factory/OnChainLabFactory.sol` — `ILabNFTMint` interface and `mint()` signature unchanged
- `src/interfaces/IOclDerivationConfig.sol` — no LabNFT dependency
- `src/core/OclDerivationConfig.sol` — configured with proxy address at deployment time
- `src/utils/OclIdLib.sol` — pure library

---

## D. TDD Plan

### Round 1 — Red: Skeleton + Failing Tests

1. Rename `LabNFT721A.sol` → `LabNFT.sol`.
2. Update all 5 compile-critical import paths (test base, OclIdentity, invariant, integration, deploy script).
3. Update non-compile path references in maintained docs (`README.md`, `docs/identity/ocl-id-implementation-architecture.md`).
4. Create `test/mock/MockLabNFTV2.sol` with V2 stub.
5. Create `test/LabNFT.t.sol` with all test function signatures from Phase 3. Test bodies reference `initialize()`, `UPGRADER_ROLE`, `nextTokenId()`, `totalSupply()`, `setBaseURI()`, `withdraw()`, `upgradeToAndCall()`, `hasRole()`, `supportsInterface()` — none of which exist on the current ERC721A-based LabNFT.
6. Run `forge build` — **compilation fails (red).**

### Round 2 — Green: Minimal Implementation

1. Implement the full contract migration in `src/NFT/LabNFT.sol` as specified in Phase 1 (sections 1.1–1.13).
2. Update `test/base/OnChainLabTestBase.sol` setUp to deploy behind `ERC1967Proxy` (Phase 2.2).
3. Update the 3 unconfigured-LabNFT tests in `test/OclIdentity.t.sol` (Phase 2.3).
4. Update `test/integration/MoleculeOclDidRegistryFlow.t.sol` setUp (Phase 2.4).
5. Write full test implementations in `test/LabNFT.t.sol`.
6. Run `forge build` — **compilation succeeds.**
7. Run `forge test` — **all new tests pass.**
8. Run full test suite — **all existing tests pass (regression).**

### Round 3 — Refactor

1. Run `forge fmt` — format all modified/new files.
2. Run `forge lint` — address any high-severity findings.
3. Review NatSpec completeness on all public/external functions.
4. Run `forge snapshot` to establish gas baseline.

---

## E. Security Review

### Access Control

- `setDerivationConfig`, `setBaseURI`, `withdraw` gated by `onlyRole(DEFAULT_ADMIN_ROLE)`.
- `_authorizeUpgrade` gated by `onlyRole(UPGRADER_ROLE)`.
- Public `mint()` remains open (unchanged).
- `DEFAULT_ADMIN_ROLE` is its own admin (OZ default) — can grant/revoke both roles.
- Role separation: operational admin and upgrade authority can be split post-deployment.

### Upgrade Safety

- `_disableInitializers()` in constructor prevents implementation initialization. Attacker cannot call `initialize()` on the bare implementation to gain roles.
- `_authorizeUpgrade` requires `UPGRADER_ROLE`.
- UUPS `upgradeToAndCall` validates new implementation is UUPS-compatible via `proxiableUUID()`.
- **Storage layout:** Solady ERC721 uses keccak256-computed slots (no collision with sequential storage). OZ Initializable uses ERC-7201 namespaced storage. OZ AccessControl uses sequential mappings. All coexist safely. V2 implementations must preserve the same inheritance order and append-only state variables.

### Initialization Protection

- `initializer` modifier ensures `initialize()` runs exactly once.
- `ERC1967Proxy` constructor requires non-empty `_data`, preventing uninitialized proxy deployment.
- Zero-address admin check prevents ownerless proxy.

### Reentrancy

- Solady's `_mint` does not call `onERC721Received` (only `_safeMint` does). No reentrancy vector.
- `withdraw()` makes a low-level `call` to `msg.sender` — the only external call. All state reads precede the call (CEI). Since `msg.sender` must have `DEFAULT_ADMIN_ROLE`, the attack surface is limited to the admin reentering `withdraw()` with zero balance (no-op).

### Trapped ETH

- `mint()` is `payable`. `withdraw()` provides an admin-governed recovery path via `onlyRole(DEFAULT_ADMIN_ROLE)`. Without it, ETH would be permanently locked.

### State Consistency

- `_nextTokenId` increments monotonically via `mint()`. No external setter in V1.
- `totalSupply` increments on every mint. No burn function in V1.
- Both counters remain in sync: `totalSupply` always equals the number of minted tokens, `_nextTokenId` always equals `totalSupply` in V1 (no gaps without admin mint).
- Proxy state persists across upgrades.

---

## F. Gas / Complexity / Migration Notes

### Gas Comparison

| Operation | ERC721A (current) | Solady ERC721 via proxy (V1) |
|-----------|-------------------|------------------------------|
| `mint()` | ~52–55k | ~50–53k (incl. ~2k proxy overhead) |
| Transfer | ~50–70k+ | ~30–34k |

Proxy delegatecall adds ~2k gas per call — negligible and offset by Solady's transfer savings.

### Migration Complexity

**Medium.** Changes:
- Base contract swap (ERC721A → Solady ERC721)
- Access control model (Ownable → AccessControl)
- Lifecycle model (constructor → initializer)
- Deployment model (direct → ERC1967Proxy)
- Test infrastructure (all LabNFT instantiations → proxy pattern)

The contract itself is small (~103 lines current). The migration surface is well-scoped.

### Breaking Changes

- **File rename:** `LabNFT721A.sol` → `LabNFT.sol`.
- **Ownable → AccessControl:** `owner()` no longer exists. Admin checks use `hasRole(DEFAULT_ADMIN_ROLE, addr)`.
- **Constructor → initializer:** Cannot use `new LabNFT()` directly — must deploy behind `ERC1967Proxy`.
- **ERC721A internals removed:** `_nextTokenId()` (ERC721A internal), `_numberMinted()`, etc. None used externally.
- **Event compatibility:** Solady emits standard `Transfer(from, to, id)` — same signature as ERC721A. No indexer impact.

---

## G. Acceptance Criteria Checklist

### Contract
- [ ] `LabNFT721A.sol` renamed to `LabNFT.sol`
- [ ] All import paths updated (5 files)
- [ ] ERC721A replaced with Solady ERC721
- [ ] `Ownable` replaced with `AccessControl`
- [ ] `Initializable` and `UUPSUpgradeable` added
- [ ] Constructor calls `_disableInitializers()`
- [ ] `initialize(address admin)` with `initializer` modifier
- [ ] `UPGRADER_ROLE` constant defined
- [ ] `_authorizeUpgrade()` with `onlyRole(UPGRADER_ROLE)`
- [ ] `supportsInterface()` resolves ERC721/AccessControl conflict
- [ ] `name()`, `symbol()` pure overrides
- [ ] `tokenURI()` view override using `_baseTokenURI` + `LibString.toString`
- [ ] `_nextTokenId`, `totalSupply`, `_baseTokenURI` state variables
- [ ] `nextTokenId()` view function
- [ ] `setBaseURI()` with `onlyRole(DEFAULT_ADMIN_ROLE)`
- [ ] `mint()` uses Solady `_mint` + counter
- [ ] `withdraw()` with `onlyRole(DEFAULT_ADMIN_ROLE)`
- [ ] `setDerivationConfig()` uses `onlyRole(DEFAULT_ADMIN_ROLE)`
- [ ] `InvalidAdmin`, `WithdrawFailed` errors added
- [ ] `Withdrawn`, `BaseURIUpdated` events added
- [ ] Dead `withdraw()` comment removed

### Test Infrastructure
- [ ] `OnChainLabTestBase` deploys LabNFT behind `ERC1967Proxy`
- [ ] `OclIdentity.t.sol` unconfigured LabNFT tests updated to proxy pattern
- [ ] `MoleculeOclDidRegistryFlow.t.sol` setUp updated to proxy pattern
- [ ] `test/mock/MockLabNFTV2.sol` created

### Documentation & Path References
- [ ] `README.md` updated to reference `src/NFT/LabNFT.sol`
- [ ] `docs/identity/ocl-id-implementation-architecture.md` updated to reference `src/NFT/LabNFT.sol`
- [ ] No maintained docs still reference `src/NFT/LabNFT721A.sol`

### Tests (test/LabNFT.t.sol)
- [ ] Initialization tests (7 tests)
- [ ] `mint()` tests (9 tests)
- [ ] `setBaseURI()` / `tokenURI()` tests (10 tests)
- [ ] `nextTokenId()` tests (2 tests)
- [ ] `withdraw()` tests (5 tests)
- [ ] `setDerivationConfig()` tests (5 tests)
- [ ] UUPS upgrade tests (7 tests)
- [ ] Role governance/lifecycle tests (6 tests)
- [ ] `supportsInterface()` tests (4 tests)
- [ ] ERC721 core behavior tests (6 tests)
- [ ] Integration tests with full stack (4 tests)
- [ ] Fuzz tests (3 tests)
- [ ] All existing tests pass (regression)

### Quality
- [ ] `forge fmt` passes
- [ ] `forge lint` — no new high-severity findings
- [ ] NatSpec complete on all public/external functions
- [ ] Gas snapshot updated
