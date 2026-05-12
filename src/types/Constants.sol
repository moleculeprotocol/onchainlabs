// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {CallType, ExecType, ExecModeSelector, ValidationType} from "./Types.sol";

// --- ERC7579 calltypes ---
// Default CallType
CallType constant CALLTYPE_SINGLE = CallType.wrap(0x00);
// Batched CallType
CallType constant CALLTYPE_BATCH = CallType.wrap(0x01);
CallType constant CALLTYPE_STATIC = CallType.wrap(0xFE);
// @dev Implementing delegatecall is OPTIONAL!
// implement delegatecall with extreme care.
CallType constant CALLTYPE_DELEGATECALL = CallType.wrap(0xFF);

// --- ERC7579 exectypes ---
// @dev default behavior is to revert on failure
// To allow very simple accounts to use mode encoding, the default behavior is to revert on failure
// Since this is value 0x00, no additional encoding is required for simple accounts
ExecType constant EXECTYPE_DEFAULT = ExecType.wrap(0x00);
// @dev account may elect to change execution behavior. For example "try exec" / "allow fail"
ExecType constant EXECTYPE_TRY = ExecType.wrap(0x01);

// --- ERC7579 mode selector ---
ExecModeSelector constant EXEC_MODE_DEFAULT = ExecModeSelector.wrap(bytes4(0x00000000));

// --- Validation types ---
ValidationType constant VALIDATION_TYPE_ROOT = ValidationType.wrap(0x00);
ValidationType constant VALIDATION_TYPE_VALIDATOR = ValidationType.wrap(0x01);
ValidationType constant VALIDATION_TYPE_PERMISSION = ValidationType.wrap(0x02);

// --- storage slots ---
// bytes32(uint256(keccak256('onchainlab.v1.validation')) - 1)
bytes32 constant VALIDATION_MANAGER_STORAGE_SLOT = 0x4ebba8fb5478254e141d0418ec317833c5f64aba39a643ed1f17ffab847e7353;
// bytes32(uint256(keccak256('onchainlab.v1.executor')) - 1)
bytes32 constant EXECUTOR_MANAGER_STORAGE_SLOT = 0xf79816b10defba0ebcc3235f90a1ccbff5791950838aabecc9d69c7a9c4174d8;
// bytes32(uint256(keccak256('onchainlab.v1.selector')) - 1)
bytes32 constant SELECTOR_MANAGER_STORAGE_SLOT = 0x43f7d121375fa1f945293d1b1a003926121933b265a580882d1058093d43c0b6;

// ERC4337 constants
uint256 constant SIG_VALIDATION_FAILED_UINT = 1;
uint256 constant SIG_VALIDATION_SUCCESS_UINT = 0;
// ValidationData constant SIG_VALIDATION_FAILED = ValidationData.wrap(SIG_VALIDATION_FAILED_UINT);

// ERC-1271 constants
bytes4 constant ERC1271_MAGICVALUE = 0x1626ba7e;
bytes4 constant ERC1271_INVALID = 0xffffffff;

// ---7579 module type ids---
uint256 constant MODULE_TYPE_VALIDATOR = 1;
uint256 constant MODULE_TYPE_EXECUTOR = 2;
uint256 constant MODULE_TYPE_FALLBACK = 3;
uint256 constant MODULE_TYPE_POLICY = 5;
uint256 constant MODULE_TYPE_SIGNER = 6;

// Validation nonce invalidation policy
uint32 constant MAX_NONCE_INCREMENT_SIZE = 10;

// --- OCL identity constants ---
uint256 constant CANONICAL_CHAIN_ID = 8453;
uint8 constant OCL_ID_VERSION_1 = 0x01;
uint8 constant OCL_ID_NAMESPACE_EVM = 0x01;
uint8 constant OCL_ID_NAMESPACE_SVM = 0x02;
bytes32 constant OCL_CANONICAL_SALT_DOMAIN = keccak256("ocl:1|evm|canonical-salt:v1");

// --- common crypto constants ---
uint256 constant SECP256K1_ORDER = 115792089237316195423570985008687907852837564279074904382605163141518161494337;

// --- DID registry constants ---
string constant DID_PKH_EIP155_PREFIX = "did:pkh:eip155:";

// EIP-712 domain `name` for the DID registry. Must remain at most 31 UTF-8 bytes so
// OpenZeppelin's `ShortString` representation stores it as an immutable in implementation
// bytecode rather than falling back to runtime storage writes — the fallback would land
// in implementation storage that the proxy never reads, and `eip712Domain()` would
// return empty strings forever.
string constant MOLECULE_OCL_DID_REGISTRY_EIP712_NAME = "MoleculeOclDidRegistry";
// EIP-712 domain `version` for the DID registry. Same 31-byte limit as the name.
string constant MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION = "1";

bytes32 constant DID_REGISTRY_PROVIDER_ODF = keccak256("odf");
bytes32 constant DID_REGISTRY_SUBJECT_ACCOUNT = keccak256("account");
bytes32 constant DID_REGISTRY_SUBJECT_DATA_ROOM = keccak256("data_room");

bytes32 constant DID_REGISTRY_LINK_DID_REQUEST_TYPEHASH = keccak256(
    "LinkDidRequest(bytes32 oclId,bytes32 provider,bytes32 subject,string did,bytes32 requestId,uint256 deadline)"
);

bytes32 constant DID_REGISTRY_EIP712_DOMAIN_TYPEHASH =
    keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");

// --- OdfCoAttestVerifier constants ---
bytes32 constant ODF_CO_ATTEST_VERIFIER_ID = keccak256("odf/co-attest/v1");
bytes32 constant CO_ATTESTATION_BINDING_TYPEHASH =
    keccak256("CoAttestationBinding(bytes32 requestHash,bytes32 verifierId,bytes32 proofHash)");
string constant ODF_CO_ATTEST_VERIFIER_EIP712_NAME = "OdfCoAttestVerifier";
string constant ODF_CO_ATTEST_VERIFIER_EIP712_VERSION = "1";

// --- Deterministic CREATE2 deployment ---
// Nick's deterministic CREATE2 deployer. Present on all major EVM chains.
// See https://github.com/Arachnid/deterministic-deployment-proxy
address constant DETERMINISTIC_CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;

// --- LabNFT mint fee ---
// Initial public-mint fee set at proxy initialization. Approximates $5 at ETH ~= $2,272/ETH.
// Admin can update via LabNFT.setMintFee at any time to track USD value or pause/resume free mints.
uint256 constant INITIAL_LAB_MINT_FEE_WEI = 0.0022 ether;

// Hard upper-bound enforced by LabNFT.setMintFee. Defends against admin
// misconfiguration (e.g. fee set to type(uint256).max) silently bricking mint().
// 1 ether is ~454x the initial fee — broad headroom for ETH price swings while
// preventing values that would be cryptographically unsatisfiable.
uint256 constant MAX_LAB_MINT_FEE_WEI = 1 ether;
