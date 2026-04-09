# desci-infra Migration Guide: IPNFT to OnChainLabs

> Migration guide for updating `desci-infra` to work with the OnChainLabs smart contract system.
> Produced 2026-04-07.

---

## Table of Contents

1. [Executive Summary](#executive-summary)
2. [Identifier Model Change](#identifier-model-change)
3. [Current vs Future Data Flow](#current-vs-future-data-flow)
4. [Migration Scope Overview](#migration-scope-overview)
5. [Required Changes](#required-changes)
   - [Phase 1: GraphQL Schema](#phase-1-graphql-schema)
   - [Phase 2: Kamu GraphQL Queries & Mutations](#phase-2-kamu-graphql-queries--mutations)
   - [Phase 3: KamuClient Service](#phase-3-kamuclient-service)
   - [Phase 4: Kamu Response Mapper](#phase-4-kamu-response-mapper)
   - [Phase 5: DynamoDB Whitelist Client](#phase-5-dynamodb-whitelist-client)
   - [Phase 6: Address Normalizer](#phase-6-address-normalizer)
   - [Phase 7: EVM Tokenization Resolvers](#phase-7-evm-tokenization-resolvers)
   - [Phase 8: Data Room Resolvers](#phase-8-data-room-resolvers)
   - [Phase 9: Database & Prisma Schema](#phase-9-database--prisma-schema)
   - [Phase 10: IPNFT Events Lambda](#phase-10-ipnft-events-lambda)
   - [Phase 11: Generated Types & Codegen](#phase-11-generated-types--codegen)
   - [Phase 12: Tests, Mocks, Fixtures](#phase-12-tests-mocks-fixtures)
6. [Recommended Changes](#recommended-changes)
7. [Migration Sequencing](#migration-sequencing)
8. [Open Questions / External Dependencies](#open-questions--external-dependencies)
9. [Risk Assessment](#risk-assessment)

---

## Executive Summary

The Molecule Protocol is migrating from an IPNFT-based identity model to the OnChainLabs (OCL) identity model. This affects `desci-infra` across two orthogonal identifier axes:

| Current Identifier | Format | Used In | Replacement |
|---|---|---|---|
| `ipnftId` | Numeric string (token ID) | EVM tokenization mutations, IPT terms, file storage paths | `oclId` (bytes32 hex string) |
| `ipnftUid` | `{contractAddress}_{tokenId}` | Labs queries/mutations, data rooms, Kamu API, DynamoDB keys | `oclId` (bytes32 hex string) |
| `ipnftSymbol` | Token ticker string (e.g., `VITA-FAST`) | ProjectV2, ProjectV2Ref, search | TBD by Kamu — may become `oclSymbol` |
| `ipnftAddress` | EVM contract address | ProjectV2, ProjectV2Ref | Extractable from `oclId` (last 20 bytes) |
| `ipnftTokenId` | Numeric string | ProjectV2, ProjectV2Ref | Extractable from `oclId` (bytes 2-11) |

**Key insight:** The `oclId` is a single 32-byte packed identifier that encodes version, namespace, tokenId, and account address. It replaces both `ipnftId` and `ipnftUid` as the canonical project identifier.

### oclId Structure (bytes32)

```
| Version (1B) | Namespace (1B) | TokenId (10B) | Account Address (20B) |
|   0x01        |   0x01 (EVM)   |  uint80        |  address              |
```

**Derivation:** `oclId = (version << 248) | (namespace << 240) | (tokenId << 160) | address`

---

## Identifier Model Change

```mermaid
graph LR
    subgraph "Current Model"
        A[IPNFT Contract] --> B[tokenId]
        A --> C[contractAddress]
        B --> D["ipnftId (numeric)"]
        C --> E["ipnftUid = address_tokenId"]
    end

    subgraph "Future Model"
        F[LabNFT] --> G[tokenId]
        F --> H[OnChainLab Account]
        G --> I["oclId (bytes32)"]
        H --> I
    end

    E -.->|"replaced by"| I
    D -.->|"replaced by"| I
```

### Extraction from oclId

Components can be recovered from an `oclId` without onchain calls:

```typescript
function extractFromOclId(oclId: `0x${string}`) {
  const id = BigInt(oclId);
  const version = Number((id >> 248n) & 0xFFn);
  const namespace = Number((id >> 240n) & 0xFFn);
  const tokenId = (id >> 160n) & ((1n << 80n) - 1n);
  const address = `0x${(id & ((1n << 160n) - 1n)).toString(16).padStart(40, '0')}`;
  return { version, namespace, tokenId, address };
}
```

---

## Current vs Future Data Flow

```mermaid
sequenceDiagram
    participant FE as Frontend
    participant API as desci-infra API
    participant Kamu as Kamu GraphQL

    Note over FE,Kamu: CURRENT FLOW
    FE->>API: query projectV2(ipnftUid)
    API->>Kamu: project(ipnftUid) → ipnftSymbol, ipnftAddress, ipnftTokenId
    Kamu-->>API: ProjectV2 with IPNFT fields
    API-->>FE: ProjectV2 { ipnftUid, ipnftSymbol, ... }

    Note over FE,Kamu: FUTURE FLOW
    FE->>API: query projectV2(oclId)
    API->>Kamu: project(oclId) → account, dataroom, announcements etc.
    Kamu-->>API: ProjectV2 with OCL fields
    API-->>FE: ProjectV2 { oclId, dataroom ... }
```

---

## Migration Scope Overview

| Category | Impact | Effort |
|---|---|---|
| GraphQL schema (`ip-hubs.graphql`, `encryption.graphql`) | **HIGH** — all project-related types and operations | Medium |
| Kamu queries/mutations (`graphql/queries/kamu/`, `graphql/mutations/kamu/`) | **HIGH** — all Kamu API calls use `ipnftUid` | Medium |
| `KamuClient` service | **HIGH** — every method passes `ipnftUid` | Medium |
| `kamu-mapper.ts` | **HIGH** — all response mapping uses IPNFT fields | Medium |
| DynamoDB whitelist client | **HIGH** — partition key is `ipnftUid` | High (data migration) |
| Address normalizer | **MEDIUM** — `normalizeIpnftUid()` needs replacement | Low |
| EVM tokenization resolvers | **MEDIUM** — `ipnftId` in minting/signoff flow | Medium |
| Data room resolvers | **HIGH** — every method takes `ipnftUid` | Medium |
| Prisma/DB schema | **LOW** — `ipnft` model uses generic `id` field; naming is IPNFT-specific | Low |
| IPNFT events lambda | **LOW** — processes chain event args, not `ipnftUid` | Low-Medium |
| Generated types | **AUTO** — regenerated from schema | Auto |
| Announcement event lambda | **MEDIUM** — DynamoDB lookup + share link URL | Medium |
| IPT events lambda | **LOW** — may stay legacy-only | Low |
| Telegram integration | **MEDIUM** — DynamoDB key in dynamo-service | Delay |
| SPL/Solana processor | **TBD** — separate workstream if Solana migrates | Delay |
| Tests & fixtures | **MEDIUM** — mock data uses IPNFT format | Medium |

---

## Required Changes

### Phase 1: GraphQL Schema

**File:** `graphql/schemas/merged-schema.graphql`

#### 1.1 ProjectV2 Type (line 507)

**Current:**
```graphql
type ProjectV2 {
  systemTime: AWSDateTime!
  eventTime: AWSDateTime!
  ipnftSymbol: String!
  ipnftUid: String!
  ipnftAddress: String!
  ipnftTokenId: String!
  account: ProjectAccount!
  dataRoom: DataRoom!
  announcements: [AnnouncementV2]!
  activity(page: Int, perPage: Int, filters: MoleculeProjectActivityFilters): ProjectActivityNodeV2!
}
```

**Must become:**
```graphql
type ProjectV2 {
  systemTime: AWSDateTime!
  eventTime: AWSDateTime!
  oclId: String!
  account: ProjectAccount!
  dataRoom: DataRoom!
  announcements: [AnnouncementV2]!
  activity(page: Int, perPage: Int, filters: MoleculeProjectActivityFilters): ProjectActivityNodeV2!
}
```

**Implementation note:** Remove `ipnftSymbol`, `ipnftUid`, `ipnftAddress`, `ipnftTokenId`. Add `oclId`. If Kamu's new `ProjectV2` type includes additional OCL-related fields beyond `oclId`, add those here too. The exact set of fields depends on the Kamu API update — see [Open Questions](#open-questions--external-dependencies).

**Downstream consumers:** Frontend expects this type. Frontend must update to use `oclId` instead of `ipnftUid`.

#### 1.2 ProjectV2Ref Type (line ~1003)

**Current:**
```graphql
type ProjectV2Ref {
  ipnftUid: String!
  ipnftSymbol: String!
  ipnftAddress: String!
  ipnftTokenId: String!
}
```

**Must become:**
```graphql
type ProjectV2Ref {
  oclId: String!
}
```

**Implementation note:** `ProjectV2Ref` is used in search results, activity feeds, and announcement references. All nested references throughout the schema that use this type will automatically pick up the change.

#### 1.3 Query Parameters (lines 38, 43-48, 49, 57-60)

Every query that takes `ipnftUid` as a parameter must change to `oclId`:

| Line | Current | Must Become |
|---|---|---|
| 38 | `projectWithDataRoomAndFilesV2(ipnftUid: ID!)` | `projectWithDataRoomAndFilesV2(oclId: ID!)` |
| 43-48 | `dataRoomFileV2(ipnftUid: String!, path: String!)` | `dataRoomFileV2(oclId: String!, path: String!)` |
| 49 | `projectActivityV2(ipnftUid: ID!, ...)` | `projectActivityV2(oclId: ID!, ...)` |
| 57-60 | `listProjectOwners(ipnftUid: String!)` | `listProjectOwners(oclId: String!)` |

#### 1.4 Mutation Parameters (lines 1053-1055, 1056, 1062, 1086-1093, 1102-1104, etc.)

| Line | Current | Must Become |
|---|---|---|
| 1053 | `generateImageUploadUrl(..., ipnftId: String!, ...)` | `generateImageUploadUrl(..., oclId: String!, ...)` |
| 1054 | `uploadMetadataWithImageKey(..., ipnftId: String!, ...)` | `uploadMetadataWithImageKey(..., oclId: String!, ...)` |
| 1055 | `signoffMetadata(ipnftId: String!, ...)` | `signoffMetadata(oclId: String!, ...)` |
| 1056 | `createAnnouncementV2(ipnftUid: String!, ...)` | `createAnnouncementV2(oclId: String!, ...)` |
| 1062 | `dataRoomPassphrase(ipnftUid: String!)` | `dataRoomPassphrase(oclId: String!)` |
| 1088 | `initiateCreateOrUpdateFileV2(ipnftUid: String!, ...)` | `initiateCreateOrUpdateFileV2(oclId: String!, ...)` |
| 1104 | `finishCreateOrUpdateFileV2(ipnftUid: String!, ...)` | `finishCreateOrUpdateFileV2(oclId: String!, ...)` |

Also update `deleteDataRoomFileV2`, `moveEntryV2`, and `updateFileMetadataV2` parameters.

#### 1.5 EVM Tokenization Schema

**File:** `graphql/schemas/evm-tokenization.graphql`

All `ipnftId` parameters in this schema (lines 101, 109, 114, 139) must become `oclId`.

#### 1.6 Filter Types

**Current** (in `merged-schema.graphql`):
```graphql
# IPNFTFilterBy has ipnftId: String
# IPTFilterBy has ipnftId: String and ipnft: IPNFTFilterBy
# AgreementFilterBy has ipnftId: String
```

**Must become:** Replace `ipnftId` with `oclId` in all filter types.

#### 1.7 DeleteDataRoomFileResultV2

**Current:** Returns `ipnftUid` in the result type.
**Must become:** Return `oclId`.

#### 1.8 Query: `getIptTermsMessage` ==Check==

**Line 17 current:** `getIptTermsMessage(agreementCid: String!, ipnftId: String!, chainId: Int!)`
**Must become:** `getIptTermsMessage(agreementCid: String!, oclId: String!, chainId: Int!)`

**Implementation note:** The IPT terms message currently includes the literal text `"As an IP token holder of IPNFT #${ipnftId}"`. This human-readable message format must change to reference OCL instead. See [Phase 7](#phase-7-evm-tokenization-resolvers).

---

### Phase 2: Kamu GraphQL Queries & Mutations

These are the queries `desci-infra` sends to the Kamu API. They must align with whatever field names Kamu's updated API uses.

**File:** `graphql/queries/kamu/data-rooms.ts`

#### 2.1 Query Documents

Every query that passes `$ipnftUid` as a variable or selects `ipnftUid/ipnftSymbol/ipnftAddress/ipnftTokenId` fields must be updated.

| Document | Current Variables / Fields | Must Become |
|---|---|---|
| `GetProjectsV2Document` | Selects `ipnftUid, ipnftSymbol, ipnftAddress, ipnftTokenId` | Select `oclId` (+ any new fields Kamu adds) |
| `GetProjectWithDataRoomAndFilesV2Document` | `$ipnftUid: String!`, selects same 4 fields | `$oclId: String!`, select new fields |
| `GetDataRoomFileByIpnftUidAndPathDocument` | `$ipnftUid: String!` | `$oclId: String!` |
| `GetProjectActivityV2Document` | `$ipnftUid: String!`, announcement.project selects 4 fields | `$oclId: String!`, select new fields |
| `GetActivitiesV2Document` | announcement.project selects 4 fields | Select new fields |
| `SearchLabsDocument` | entry.project and announcement.project select 4 fields | Select new fields |
| `GetProjectAnnouncementV2Document` | `$ipnftUid: String!` | `$oclId: String!` |

**Implementation note:** The exact Kamu field names depend on the Kamu API update. If Kamu renames `ipnftUid` to `oclId` in their `molecule.v2.project()` query, these variables update 1:1. The response field names on `MoleculeProjectV2` will also change.

**File:** `graphql/mutations/kamu/data-rooms.ts`

#### 2.2 Mutation Documents

| Document | Current Variable | Must Become |
|---|---|---|
| `StartUploadDocumentV2` | `$ipnftUid: String!` → `project(ipnftUid: $ipnftUid)` | `$oclId: String!` → `project(oclId: $oclId)` |
| `FinishUploadDocumentV2` | Same pattern | Same change |
| `CreateAnnouncementV2Document` | Same pattern | Same change |
| `DeleteV2Document` | Same pattern | Same change |
| `UpdateFileMetadataV2Document` | Same pattern | Same change |
| `MoveEntryV2Document` | Same pattern | Same change |
| `CreateProjectV2Document` | `$ipnftSymbol, $ipnftUid, $ipnftAddress, $ipnftTokenId` | Parameters TBD by Kamu API — likely `$oclId: String!` + whatever creation params Kamu requires |

**Implementation note:** `CreateProjectV2Document` is the most sensitive mutation. In the current model, creating a project requires 4 fields. In the OnChainLabs model, the canonical identity is the `oclId`, so project creation may only need `oclId` (and possibly a symbol). The exact Kamu `createProject` mutation signature must be confirmed.

---

### Phase 3: KamuClient Service

**File:** `lambda/common/services/kamu-client.ts`

#### 3.1 `ProjectParams` Interface (line 67)

**Current:**
```typescript
export interface ProjectParams {
  ipnftSymbol: string;
  ipnftUid: string;
  ipnftAddress: string;
  ipnftTokenId: string;
}
```

**Must become:**
```typescript
export interface ProjectParams {
  oclId: string;
  // Additional params TBD based on Kamu createProject requirements
}
```

**Implementation note:** If Kamu's `createProject` still needs a symbol for display purposes, keep that field. The contract address and tokenId are embedded in `oclId` and can be extracted if Kamu still needs them during a transition period.

#### 3.2 Every Method Signature

All KamuClient methods that accept `ipnftUid: string` must accept `oclId: string` instead:

| Method | Current Param | Must Become |
|---|---|---|
| `getProjectWithDataRoomAndFilesV2` | `ipnftUid: string` | `oclId: string` |
| `getFileByIpnftUidAndPath` | `ipnftUid: string` | `oclId: string` |
| `createAnnouncementV2` | `ipnftUid: string` | `oclId: string` |
| `getProjectActivityV2` | `ipnftUid: string` | `oclId: string` |
| `deleteFileDocumentV2` | `ipnftUid: string` | `oclId: string` |
| `updateFileMetadataV2` | `ipnftUid: string` | `oclId: string` |
| `startCreateOrUpdateFileV2` | `ipnftUid: string` | `oclId: string` |
| `finishCreateOrUpdateFileV2` | `ipnftUid: string` | `oclId: string` |
| `moveEntryV2` | `ipnftUid: string` | `oclId: string` |
| `createProjectV2` | `params: ProjectParams` | Updated `ProjectParams` |

Also update all logger messages and Sentry error context that log `ipnftUid`.

#### 3.3 `getLatestAnnouncementByProjectdatasetId`

**Line 860:** This method fetches announcement data using `latestAnnouncement.ipnft_uid` and passes it to `GetProjectAnnouncementV2Document` as `ipnftUid`. Must use the new field name from the SQL query result.

---

### Phase 4: Kamu Response Mapper

**File:** `lambda/common/utils/kamu-mapper.ts`  
**File:** `lambda/appsync-resolver-labs-lambda/types/kamu.ts`

#### 4.1 `mapToProjectV2Ref` (line 35)

**Current:**
```typescript
export function mapToProjectV2Ref(project: MoleculeProjectV2): ProjectV2Ref {
  return {
    __typename: "ProjectV2Ref",
    ipnftUid: project.ipnftUid,
    ipnftSymbol: project.ipnftSymbol,
    ipnftAddress: project.ipnftAddress,
    ipnftTokenId: project.ipnftTokenId,
  };
}
```

**Must become:**
```typescript
export function mapToProjectV2Ref(project: MoleculeProjectV2): ProjectV2Ref {
  return {
    __typename: "ProjectV2Ref",
    oclId: project.oclId,
  };
}
```

#### 4.2 `mapToProjectV2` (line 45)

Same pattern — replace all 4 IPNFT fields with `oclId`. Remove the logging of `ipnftUid`, `ipnftSymbol`, etc.

#### 4.3 `mapToSearchLabsFileHit` (line 545)

**Current (line 567):**
```typescript
project: {
  __typename: "ProjectV2Ref",
  ipnftUid: entry.project.ipnftUid,
  ipnftSymbol: entry.project.ipnftSymbol,
  ipnftAddress: entry.project.ipnftAddress,
  ipnftTokenId: entry.project.ipnftTokenId,
},
```

**Must become:**
```typescript
project: {
  __typename: "ProjectV2Ref",
  oclId: entry.project.oclId,
},
```

Same change in `mapToSearchLabsAnnouncementHit` (line 625).

#### 4.4 Kamu Types

**File:** `lambda/appsync-resolver-labs-lambda/types/kamu.ts`

The `RawAnnouncement` interface (used by `getAnnouncementsFromResponse`) includes `ipnft_uid` as a required field (line 766-770 of kamu-mapper.ts validation). This must change to whatever field name Kamu uses in the SQL query response.

The `KamuAnnouncementResponse` interface includes `ipnft_uid`. Must update.

---

### Phase 5: DynamoDB Whitelist Client

**File:** `lambda/appsync-resolver-labs-lambda/services/dynamodb-client.ts`

#### 5.1 Partition Key

The DynamoDB whitelist table uses `ipnftUid` as the partition key for storing:
- Passphrases (`getPassphrase`)
- Project owners/admins (`getIpnftsOwners`, `setIpnftOwners`, `isIpnftAdmin`)
- Telegram chat IDs (`getTelegramChatId`)

**Current assumption:** Key format is `{checksumAddress}_{tokenId}` (via `normalizeIpnftUid`).

**Must become:** Key format is the `oclId` hex string (e.g., `0x0101...`).

**Migration risk: HIGH.** Existing DynamoDB records are keyed by `ipnftUid` format. Migrating to `oclId` keys requires:

1. A data migration script that:
   - Reads all existing items
   - For each `{address}_{tokenId}` key, computes the corresponding `oclId` (requires knowing the account address for each tokenId, which must come from the OnChainLabs factory contract)
   - Writes new items with `oclId` as the partition key
   - Optionally keeps old items during a transition period

2. Update all DynamoDB client methods to use `oclId` as the key instead of `ipnftUid`.

3. Remove the `normalizeIpnftUid` call from all DynamoDB methods — `oclId` normalization is simpler (lowercase hex, 66-char `0x`-prefixed string).

**Implementation note:** During transition, you could support dual-key lookup (try `oclId` first, fall back to legacy `ipnftUid`), similar to the existing normalized/non-normalized fallback pattern. Remove fallback after full migration.

---

### Phase 6: Address Normalizer

**File:** `lambda/common/utils/address-normalizer.ts`

#### 6.1 `normalizeIpnftUid` Function (line 196)

**Current behavior:** Splits `{address}_{tokenId}`, checksums the address, validates tokenId is numeric, reconstructs.

**Must become:** Either:
- **Option A (recommended):** Remove `normalizeIpnftUid` entirely. Replace with a `validateOclId(oclId: string): string` function that:
  - Validates the string is a 66-char hex string (`0x` + 64 hex chars)
  - Validates version byte is non-zero
  - Validates namespace byte is non-zero
  - Returns lowercase-normalized hex

- **Option B:** Keep `normalizeIpnftUid` for backward compatibility during transition, add `normalizeOclId` alongside it.

**Downstream consumers:** `DynamoDBWhitelistClient`, `DataRoomResolvers` (for authorization checks).

---

### Phase 7: EVM Tokenization Resolvers ==CHECK==

**File:** `lambda/appsync-resolver-evm-tokenization/resolvers/ipnft-resolvers.ts`

#### 7.1 `handleSignoffMetadata` (line 71)

**Current:** Takes `ipnftId: string`, passes to `cryptoService.signAuthorizationMessage(minter, to, ipnftId, tokenURI)`.

**Must become:** Takes `oclId: string`. The authorization message signature generation must use `oclId`. This changes the signed message format — **frontend must generate matching signatures**.

**Implementation note:** The signoff flow currently creates a signature that authorizes minting. With OnChainLabs, minting goes through the factory (`mintAndCreateAccount`), not through an IPNFT contract. The entire signoff flow may need redesigning depending on how the frontend minting UX changes. Flag this as a design decision.

#### 7.2 `handleGenerateImageUploadUrl` (line 496)

**Current:** Uses `ipnftId` for S3/Filebase folder organization: files stored under `ipnft-{ipnftId}/`.

**Must become:** Uses `oclId` for folder organization: `ocl-{oclId}/` or similar.

**Migration note:** Existing files stored under `ipnft-{id}/` paths in Filebase will remain accessible at their current CIDs. New files will be organized under the new path convention. No migration of existing Filebase content is needed since files are referenced by CID, not path.

#### 7.3 `handleUploadMetadataWithImageKey` (line 556)

Same as above — change folder organization key from `ipnftId` to `oclId`.

#### 7.4 `handleGenerateAssignmentAgreement` (line 341)

**Current (line 391):** Uses `BigInt(parsedProjectData.ipnftId) > MAX_UINT128` to determine if this is a POI-based IPNFT.

**Must become:** The POI detection logic must change. With `oclId`, the identifier is a bytes32, not a numeric token ID. The POI/non-POI distinction may need a different signal (e.g., a flag in the request, or a different derivation).

**Implementation note:** This is a semantic change. The `ipnftId > uint128` check was a convention — `oclId` doesn't have this numeric comparison property. Clarify with the product team how POI vs research projects will be distinguished in the OnChainLabs model.

**File:** `lambda/appsync-resolver-evm-tokenization/resolvers/ipt-resolvers.ts`

#### 7.5 `handleGetIptTermsMessage` (line 251)

**Current (line 272):** Generates message: `"As an IP token holder of IPNFT #${ipnftId}, I accept all terms..."`

**Must become:** Update the message template to reference OCL identity: `"As an IP token holder of OCL #${oclId}, I accept all terms..."` (or whatever the product team decides the human-readable format should be).

**Breaking change:** This changes the EIP-712 / terms message that users sign. The frontend must generate matching messages. Both frontend and backend must update simultaneously.

**File:** `lambda/appsync-resolver-evm-tokenization/index.ts`

#### 7.6 Lambda Handler Switch Cases (lines 304-368)

All `args` destructuring that extracts `ipnftId` must extract `oclId` instead:

```typescript
// Current
case "signoffMetadata": {
  const { ipnftId, tokenURI, chainId, minter, to, termsSignature } = args;
  ...
}

// Must become
case "signoffMetadata": {
  const { oclId, tokenURI, chainId, minter, to, termsSignature } = args;
  ...
}
```

Same for `getIptTermsMessage`, `generateImageUploadUrl`, `uploadMetadataWithImageKey`.

**File:** `lambda/appsync-resolver-evm-tokenization/utils/input-validator.ts`

#### 7.7 Input Validators

All validation schemas that include `ipnftId` must change to `oclId`:
- `validateUploadMetadataWithImageKeyInput` (line 131-133)
- `validateSignoffMetadataInput` (line 141-149)
- `validateGetIptTermsMessageInput` (line 210-213) — `agreementCid` + `ipnftId` + `chainId` → `oclId`
- Assignment agreement data validation (line 296, 304, 312, 322)

Add `oclId` format validation: must be a valid 66-char hex string with non-zero version and namespace bytes.

---

### Phase 8: Data Room Resolvers

**File:** `lambda/appsync-resolver-labs-lambda/resolvers/index.ts`

Every method in `DataRoomResolvers` that accepts `ipnftUid: string` must accept `oclId: string`:

| Method | Current | Must Become |
|---|---|---|
| `handleDataRoomFileV2` | `ipnftUid: string, path: string` | `oclId: string, path: string` |
| `handleDataRoomPassphrase` | `ipnftUid: string` | `oclId: string` |
| `handleDeleteDataRoomFileV2` | `ipnftUid: string, ...` | `oclId: string, ...` |
| `handleInitiateCreateOrUpdateFileV2` | `ipnftUid: string, ...` | `oclId: string, ...` |
| `handleFinishCreateOrUpdateFileV2` | `ipnftUid: string, ...` | `oclId: string, ...` |
| `handleProjectWithDataRoomAndFilesV2` | `ipnftUid: string` | `oclId: string` |
| `handleProjectActivityV2` | `ipnftUid: string, ...` | `oclId: string, ...` |
| `handleCreateAnnouncementV2` | `ipnftUid: string, ...` | `oclId: string, ...` |
| `handleUpdateFileMetadataV2` | `ipnftUid: string, ...` | `oclId: string, ...` |
| `handleAddProjectOwner` | `ipnftUid: string, ...` | `oclId: string, ...` |
| `handleRemoveProjectOwner` | `ipnftUid: string, ...` | `oclId: string, ...` |
| `handleListProjectOwners` | `ipnftUid: string` | `oclId: string` |
| `handleMoveEntryV2` | `ipnftUid: string, ...` | `oclId: string, ...` |

**Implementation note:** These are all pass-through changes — the resolvers pass the identifier to `KamuClient` and `DynamoDBWhitelistClient`. Once those services are updated, these changes are mechanical.

Also update the `DeleteDataRoomFileResultV2` return shape (currently returns `ipnftUid` in the result object at line 160).

**File:** `lambda/appsync-resolver-labs-lambda/index.ts`

The Labs Lambda handler that dispatches to `DataRoomResolvers` methods extracts `ipnftUid` from `event.arguments`. Must extract `oclId` instead.

---

### Phase 9: Database & Prisma Schema

**File:** `prisma/schema.prisma`

#### 9.1 Current State

The `ipnft` model uses a generic `id String @id` primary key. The `id` is an opaque string whose value is determined by the application layer (set in `ipnft-repository.ts` when processing mint events). The `ipt` model references `ipnft` via `ipnft_id String? @unique`, and `agreement` references it via `ipnft_id String`.

**Assessment:** The Prisma schema does not use `ipnftUid` or `tokenId` as named columns — it uses a generic `id`. However:

- The `ipnft` model name itself is IPNFT-specific
- The `ipnft_id` foreign key in `ipt` and `agreement` uses IPNFT naming

**Required change:** Keep the `ipnft` model, add a new model for OCL so OCL events can be tracked.

IGNORE, OLD:
**Required change:** If the token model is being replaced entirely (LabNFT instead of IPNFT), consider:
1. Renaming the `ipnft` model to something neutral (e.g., `nft_token` or `lab_nft`) or keeping `ipnft` and adding a new `lab_nft` model
2. Adding an `ocl_id` column (bytes32 hex string) to the token model for direct lookups

**Implementation note:** The database is used by the `ipnft-events-lambda` to store minting/transfer data. If OnChainLabs events will be processed by a new lambda (or the same one), the schema needs to accommodate the new data. See [Phase 10](#phase-10-ipnft-events-lambda). Review `lambda/common/repositories/ipnft-repository.ts` to understand what value is currently written to the `id` field — that code determines the migration path.

**Migration:** Keep the existing schema and add new columns/models rather than renaming.

IGNORE, OLD:
**Migration:** A Prisma migration to add an `ocl_id` column, or to use `oclId` as the `id` value for new OnChainLabs records. If existing IPNFT data should be preserved alongside new OnChainLabs data, keep the existing schema and add new columns/models rather than renaming.

---

### Phase 10: OCL Events Lambda (New Infrastructure)

#### 10.1 Current IPNFT Events Lambda — No Changes

**File:** `lambda/ipnft-events-lambda/index.ts`

The existing `ipnft-events-lambda` remains unchanged. It processes Alchemy webhook payloads for three IPNFT contract events (`Transfer`, `MetadataUpdate`, `IPNFTMinted`) and will continue to serve existing IPNFT projects.

For reference, `handleNewIpnft()` (in `lambda/common/services/ipnft-service.ts`) performs:
1. Fetches IPNFT metadata from IPFS
2. Writes researcher/user/IPNFT data to the Prisma database
3. Registers the IPNFT in the Sanity CMS

It does **not** create a Kamu project. Kamu project creation is a separate operation triggered by the `createProject` mutation in the AppSync Labs resolver (`lambda/appsync-resolver-labs-lambda/resolvers/index.ts`), which calls `kamuClient.createProjectV2()` after auth and on-chain ownership verification.

#### 10.2 New `ocl-events-lambda` — Required

A new lambda must be created to process OnChainLabs contract events. This is additive infrastructure — it does not modify or replace the existing `ipnft-events-lambda`.

**Responsibilities:**
- Listen for OnChainLabs events via Alchemy webhooks (or equivalent)
- Decode and store event data in the database (new model or extended `ipnft` model)
- Optionally register new OCL identities in the CMS

**Key events to index from OnChainLabs contracts:**

| Event | Contract | Purpose |
|---|---|---|
| `AccountProvisioned(tokenId, account, initiator, mintedInSameTx)` | OnChainLabFactory | New account created |
| `OclIdentityCreated(account, oclId, tokenId, salt, canonicalChainId)` | LabNFT | Canonical oclId assigned — **primary indexing event** |
| `DidLinked(oclId, provider, subject, did, ...)` | MoleculeOclDidRegistry | DID linked to account |
| ERC-721 `Transfer(from, to, tokenId)` | LabNFT | Ownership change |

**Implementation note:** Kamu project creation for OnChainLabs projects will follow the same pattern as today — it is triggered by an explicit `createProject` API call (the AppSync mutation), not by the events lambda. The OCL events lambda's role is limited to persisting event data and optional CMS registration, mirroring the IPNFT events lambda's scope.

**Infrastructure required:**
- New Alchemy webhook configuration targeting OnChainLabs contract addresses (Factory, LabNFT, DID Registry)
- New SQS queue for OCL events
- New CDK stack or extension in `lib/` for the lambda, queue, and webhook integration
- ABI definitions for OnChainLabs event decoding

---

### Phase 11: Generated Types & Codegen

**File:** `graphql/generated/gql/graphql.ts`, `graphql/generated/gql/gql.ts`

These files are auto-generated. This will regenerate:
- `MoleculeProjectV2` type (will have `oclId` instead of IPNFT fields)
- All query/mutation variable types
- All response types
- Filter types

**No manual edits needed** — these files are derived.

---

### Phase 12: Tests, Mocks, Fixtures

#### 12.1 Test Files to Update

All test files that use `ipnftUid` or `ipnftId` in mock data:

| File | What to Change |
|---|---|
| `test/unit/lambda/appsync-resolver-labs/` | Mock `ipnftUid` values → `oclId` hex strings |
| `test/unit/lambda/kamu-mapper.test.ts` | Mock Kamu responses with IPNFT fields → OCL fields |
| `test/unit/lambda/appsync-resolver-evm-tokenization/` | Mock `ipnftId` → `oclId` |
| `test/fixtures/webhook-payloads.ts` | If IPNFT webhook payloads, add OCL equivalents |
| `test/unit/lambda/ipnft-events/` | Keep for legacy, add OCL event tests |

#### 12.2 Mock Data Format Change

**Current mock `ipnftUid`:** `"0xcaD88677CA87a7815728C72D74B4ff4982d54Fc1_3"`

**New mock `oclId`:** `"0x0101000000000000000000030000000000000000000000001234567890abcdef"` (example bytes32)

Tests should use realistic `oclId` values computed with the actual derivation logic (version=0x01, namespace=0x01, tokenId packed in correct byte range, address in lower 20 bytes).

---

### Phase 13: Announcement Event Lambda

**File:** `lambda/announcement-event-lambda/index.ts`

#### 13.1 DynamoDB Lookup by `ipnftUid` (line 78-106)

**Current:** `getIpNftMetadata(ipnftUid)` queries DynamoDB using `ipnftUid` as the partition key.

**Must become:** Query using `oclId` as the key. The `ipnft_uid` field returned by the Kamu client lambda (line 213: `kamuAnnouncement.ipnft_uid`) will become whatever Kamu's new field name is (likely `ocl_id`).

#### 13.2 Share Link Construction (lines 219-238)

**Current:**
```typescript
const ipnftUuid: string = ipnftMetadata.ipnftUid;
const ipnftId = ipnftUuid.split("_")[1];  // extracts tokenId from "{address}_{tokenId}"
const shareLink = `${baseURL}/labs/${ipnftId}/updates${filePath}`;
```

**Must become:** The share link URL format must change. With `oclId`, the URL might use the full `oclId` or a shortened form:
```typescript
const oclId: string = ipnftMetadata.oclId;
const shareLink = `${baseURL}/labs/${oclId}/updates${filePath}`;
```

**Implementation note:** This is a **frontend URL routing change**. The frontend must also update its route patterns to accept `oclId` instead of a numeric `ipnftId` in the URL path. Coordinate with the frontend team on the final URL format.

#### 13.3 Kamu Announcement Response Type

**File:** `lambda/common/types/kamu.ts` (or equivalent)

The `KamuAnnouncementResponse` interface includes `ipnft_uid`. Must update to `ocl_id` (or whatever Kamu uses).

The `RawAnnouncement` interface validated in `kamu-mapper.ts` (line 766) lists `ipnft_uid` as a required field. Must update.

---

### Phase 14: IPT Events Lambda

**File:** `lambda/ipt-events-lambda/index.ts`

#### 14.1 Event Grouping by `ipnftId` (lines 74-104)

**Current:** `extractIpnftId()` reads `decodedEvent.args.ipnftId` from `TokensCreated` and `MoleculesCreated` events. Events are grouped by `ipnftId` via `groupEventsByIpnftId()`.

**Assessment:** This lambda processes events from the current Tokenizer contract, not from OnChainLabs. If IPT tokenization will use a new contract in the OnChainLabs model:
- This lambda may become legacy-only (for existing tokenized projects)
- A new event handler may be needed for OnChainLabs-based tokenization

**Implementation note:** The existing contract remains unchanged for legacy projects, so keep this lambda as-is.

---

### Phase 15: Telegram Integration ==POST LAUNCH?==

**File:** `lambda/telegram-command-lambda/services/dynamo-service.ts`

#### 15.1 DynamoDB Key Reference (line 71)

**Current:** Uses `ipnftUid` as the DynamoDB partition key when updating `telegramChatId`:
```typescript
Key: { ipnftUid: item.ipnftUid }
```

**Must become:** Use `oclId` as the key:
```typescript
Key: { oclId: item.oclId }
```

**Implementation note:** The passphrase GSI (`passphraseIndex`) queries by passphrase and returns items that contain `ipnftUid`. After migration, returned items will contain `oclId` instead. The GSI itself doesn't need restructuring — only the partition key attribute name changes in the returned items.

The `getTelegramChatId` function (line 105) queries by the `telegramChatIdIndex` GSI, which is keyed by `telegramChatId` — this GSI is unaffected by the identifier rename.

---

### Phase 16: SPL/Solana Mollabs Processor ==PS IS DISCONTINUED==

**File:** `lambda/spl-mollabs-processor/index.ts`, `types.ts`, `validation.ts`, `payload-handler.ts`

#### 16.1 Assessment

The SPL processor uses `ipnftUid` extensively but in a **different context** — it generates `ipnftUid` from `{ipnftContractAddress}_{mintAddressAsInteger}` for Solana SPL tokens.

**Key question:** Will Solana-based projects also migrate to the `oclId` model? OnChainLabs is EVM-specific (namespace byte `0x01` = EVM). If Solana projects need similar treatment:
- A Solana namespace (e.g., `0x02`) would need to be defined in the oclId spec
- The SPL processor would derive `oclId` differently (Solana account address, not EVM TBA)

**If Solana stays on `ipnftUid` for now:** No changes needed in this lambda. It operates independently.

**If Solana migrates to `oclId`:** Extensive changes across:
- `generateIpnftUid()` → `deriveOclId()` with Solana-specific derivation
- `ProcessedSPLTokenData` type: `ipnftUid` → `oclId`
- `WhitelistEntry` type
- `validateProjectParams()` in `validation.ts` (line 624)
- All DynamoDB operations using `ipnftUid` as key
- All Kamu project creation calls

**Recommendation:** Treat SPL migration as a **separate workstream**. The EVM migration can proceed independently.

---

## Recommended Changes

These are not strictly required for OnChainLabs compatibility but improve the codebase:

1. **Add an `oclId` utility module** (`lambda/common/utils/ocl-id.ts`) with:
   - `validateOclId(id: string): boolean`
   - `extractTokenId(oclId: string): bigint`
   - `extractAddress(oclId: string): string`
   - `isStructurallyValid(oclId: string): boolean`

2. **Rename `IPNFTResolvers` class** to `TokenizationResolvers` or `OclResolvers` to avoid confusion — the class handles OCL minting, not IPNFT minting.

3. **Update documentation files:**
   - `docs/IPNFT-Programmatic-Minting-Guide.md` → update for OCL minting flow
   - `docs/IPT-Programmatic-Tokenization-Guide.md` → update IPT references
   - Bruno collection files in `/bruno/` → update request examples

4. **Update CDK stack names/descriptions** in `/lib/` if they reference IPNFT specifically.

---

## Migration Sequencing

```mermaid
gantt
    title Migration Sequencing
    dateFormat X
    axisFormat %s

    section Prerequisites
    Kamu API updated with oclId support           :crit, p1, 0, 1
    OnChainLabs contracts deployed to Sepolia      :crit, p2, 0, 1

    section Backend (desci-infra)
    GraphQL schema update                          :b1, 1, 2
    Codegen regeneration                           :b2, 2, 3
    Address normalizer / oclId utility             :b3, 2, 3
    Kamu queries & mutations                       :b4, 3, 4
    KamuClient service                             :b5, 4, 5
    Kamu response mapper                           :b6, 4, 5
    Data room resolvers                            :b7, 5, 6
    EVM tokenization resolvers                     :b8, 5, 6
    DynamoDB key migration                         :b9, 6, 7
    OCL events lambda (new)                        :b10, 5, 7
    Tests & fixtures                               :b11, 7, 8

    section Frontend
    Frontend updates to use oclId                  :f1, 6, 8

    section Data Migration
    DynamoDB data migration script                 :d1, 7, 8
    Verify end-to-end on Sepolia                   :d2, 8, 9
```

### Critical Path

1. **Kamu API must be updated first.** `desci-infra` cannot change its Kamu queries until Kamu's GraphQL schema supports `oclId`.
2. **OnChainLabs must be deployed to Sepolia** before the OCL events lambda can be tested.
3. **Backend and frontend must coordinate** on the terms message format change (Phase 7.5) — both sides must deploy simultaneously or the signoff flow will break.
4. **DynamoDB migration** can be done last, with a dual-key fallback during transition.

---

## Open Questions / External Dependencies

| # | Question | Blocking? | Who Owns |
|---|---|---|---|
| 1 | **What exact fields will Kamu's updated `ProjectV2` / `MoleculeProjectV2` type include?** Will it have just `oclId`, or also keep decomposed fields? | YES — blocks all Phase 2 work | Kamu team |
| 2 | **What will Kamu's `createProject` mutation signature look like?** Does it accept just `oclId`, or does it still need symbol/address/tokenId? | YES — blocks `CreateProjectV2Document` update | Kamu team |
| 3 | **Will `ipnftSymbol` be replaced by an OCL equivalent (e.g., `oclSymbol`)?** Or will there be no symbol field? | Impacts schema and mapper | Kamu team / Product |
| 4 | **How will POI vs Research projects be distinguished without the `ipnftId > uint128` convention?** | Blocks assignment agreement logic | Product team |
| 5 | **What is the human-readable format for the IPT terms message?** Currently `"IPNFT #${id}"`. | Blocks signoff flow update | Product team |
| 6 | **Will Kamu's SQL query interface (`getAnnouncementsWithProject`) also change field names from `ipnft_uid` to `ocl_id`?** | Blocks announcement SQL queries | Kamu team |
| 7 | **Should existing DynamoDB data be migrated or should new projects start with `oclId` keys while legacy projects keep `ipnftUid` keys?** | Impacts DynamoDB migration strategy | Infra/Product |
| 8 | **Will the IPNFT events lambda continue to run for existing IPNFT contracts, or will all projects be migrated to OnChainLabs?** | Impacts whether to maintain both lambdas or deprecate the old one | Product team |
| 9 | **What Alchemy webhook configuration is needed for OnChainLabs contract events?** | Blocks OCL events lambda | Infra team |
| 10 | **Will existing projects (currently identified by `ipnftUid`) receive retroactive `oclId` assignments, or is OCL only for new projects?** | Impacts data migration scope | Product team |
| 11 | **Will Solana/SPL projects also migrate to `oclId`?** The oclId spec currently only defines namespace `0x01` (EVM). | Impacts SPL processor migration | Product / OnChainLabs team |
| 12 | **What is the new frontend URL format for project pages?** Currently `/labs/{tokenId}/...`. Will it become `/labs/{oclId}/...`? | Impacts announcement share links | Frontend team |
| 13 | **Will IPT tokenization use a new contract, or continue using the existing Tokenizer with `oclId` instead of `ipnftId`?** | Impacts IPT events lambda strategy | Smart contracts team |
| 14 | **What is the new Tokenizer contract event ABI?** If `TokensCreated` emits `oclId` instead of `ipnftId`, the IPT events lambda must decode differently. | Impacts IPT events lambda | Smart contracts team |

---

## Risk Assessment

### Highest Risk Areas

1. **DynamoDB partition key migration** — Existing whitelist data is keyed by `ipnftUid`. Migrating keys requires computing `oclId` for every existing project, which requires onchain data (account addresses) that may not exist for legacy IPNFT projects. If legacy projects won't get `oclId`s, a dual-key strategy is needed.

2. **Kamu API dependency** — Every data room operation flows through Kamu. If Kamu's API update is delayed or the field names differ from expectations, all backend work is blocked.

3. **Terms message breaking change** — The EIP-712 terms message format change (Phase 7.5) requires synchronized frontend + backend deployment. A mismatch means users can't sign terms, breaking the minting flow entirely.

4. **Generated types cascade** — The GraphQL codegen output is imported throughout the codebase. A schema change triggers a cascade of type errors that must all be resolved before the code compiles. This is mechanical but time-consuming.

### Biggest Unknowns

1. **Kamu's exact updated API** — Without seeing the actual updated Kamu schema, some details in this guide are necessarily speculative (marked with "TBD by Kamu").

2. **Legacy project handling** — Whether existing IPNFT-based projects will coexist with OCL projects or be migrated determines whether `desci-infra` needs to support both identifier formats simultaneously.

3. **Assignment agreement POI detection** — The current numeric threshold check (`ipnftId > uint128`) doesn't translate to the `oclId` model. A new convention is needed.

4. **Share link URL format** — The announcement-event-lambda constructs Telegram share links as `/labs/{tokenId}/updates{path}`. The new URL structure depends on frontend routing decisions.

5. **Solana integration timeline** — The SPL mollabs processor is a separate system that uses `ipnftUid` in a Solana-specific context. Its migration path is unclear and may be deferred.
