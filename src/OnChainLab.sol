// This is the implementation of the OnChainLab

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

// 6551 Imports
import {IERC165} from "@openzeppelin-contracts-5.6.0/interfaces/IERC165.sol";
import {IERC721} from "@openzeppelin-contracts-5.6.0/interfaces/IERC721.sol";
import {IERC1271} from "@openzeppelin-contracts-5.6.0/interfaces/IERC1271.sol";
import {IERC6551Account} from "src/interfaces/IERC6551Account.sol";
import {IERC6551Executable} from "src/interfaces/IERC6551Executable.sol";

// 4337 Imports
import {SignatureChecker} from "@openzeppelin-contracts-5.6.0/utils/cryptography/SignatureChecker.sol";
import {EIP712} from "@openzeppelin-contracts-5.6.0/utils/cryptography/EIP712.sol";
import {ERC7739} from "@openzeppelin-contracts-5.6.0/utils/cryptography/signers/draft-ERC7739.sol";
import {AbstractSigner} from "@openzeppelin-contracts-5.6.0/utils/cryptography/signers/AbstractSigner.sol";
import {MessageHashUtils} from "@openzeppelin-contracts-5.6.0/utils/cryptography/MessageHashUtils.sol";
import {IAccount as ERC4337Account} from "src/interfaces/IERC4337Account.sol";
import {IERC7579Account} from "src/interfaces/IERC7579Account.sol";
import {IEntryPoint} from "src/interfaces/IEntryPoint.sol";
import {ECDSA} from "@openzeppelin-contracts-5.6.0/utils/cryptography/ECDSA.sol";

import {PackedUserOperation} from "src/interfaces/PackedUserOperation.sol";
import {IExecutor} from "src/interfaces/IERC7579Modules.sol";
//  7579 Imports
import {ValidationManager} from "src/core/ValidationManager.sol";
import {ExecutorManager} from "src/core/ExecutorManager.sol";
import {ExecLib} from "src/utils/ExecLib.sol";
import {ValidatorLib} from "src/utils/ValidationTypeLib.sol";
import {ModuleLib} from "src/utils/ModuleLib.sol";
import {
    ValidationType,
    ValidationId,
    ValidationData,
    ExecMode,
    ExecType,
    ExecModeSelector,
    ExecModePayload,
    CallType,
    CallerPolicy
} from "src/types/Types.sol";
import {
    VALIDATION_TYPE_ROOT,
    CALLTYPE_SINGLE,
    CANONICAL_CHAIN_ID,
    EXECTYPE_DEFAULT,
    EXECTYPE_TRY,
    EXEC_MODE_DEFAULT,
    MODULE_TYPE_EXECUTOR,
    MODULE_TYPE_FALLBACK,
    ERC1271_INVALID,
    MODULE_TYPE_VALIDATOR
} from "src/types/Constants.sol";
import {InstallExecutorData, InstallFallbackData} from "src/types/Structs.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";

// ERC7484 Registry Imports
import {ERC7484RegistryAdapter} from "src/ERC7484Registry/ERC7484RegistryAdapter.sol";
import {IERC7484Registry} from "src/interfaces/IERC7484Registry.sol";
import {IOnChainLab} from "src/interfaces/IOnChainLab.sol";
import {IOnChainLabBeacon} from "src/interfaces/IOnChainLabBeacon.sol";

import {SafeTransferLib} from "solady-0.1.26/src/utils/SafeTransferLib.sol";

/// @title OnChainLab
/// @notice ERC-6551/4337/7579 compatible account with modular execution and validation.
/// @dev Uses ERC-7739 for signature verification with an ECDSA fallback.
contract OnChainLab is

    ERC4337Account, // Base: provides AbstractSigner
    EIP712, // Independent: needed by ERC7739
    ERC7739, // Uses AbstractSigner (from Account) and EIP712
    IERC165, // Interfaces (order doesn't matter)
    // IERC1271, // Interfaces COMMENT OUT
    IERC6551Account, // Interfaces
    IERC6551Executable, // Interfaces
    IERC7579Account,
    ValidationManager,
    ERC7484RegistryAdapter,
    IOnChainLab
{
    /// @notice The factory address that deployed this account
    ///      It ensures the account can only be initialized by the factory that deployed it.
    address public immutable FACTORY;

    /// @notice Default root validator id used during initialization.
    /// @dev This root validator is the default validator that is used to validate the user operations
    /// @dev Derived from the constructor-provided validator address.
    ValidationId public immutable DEFAULT_ROOT_VALIDATOR;

    /// @notice ERC-4337 EntryPoint used for validation and execution.
    /// @dev Treated as a trusted singleton.
    IEntryPoint public immutable ENTRYPOINT;

    /// @dev Set to address(this) at construction. Used by the receive/fallback guards to
    ///      reject any direct interaction with the implementation; the contract is only ever
    ///      meant to execute via delegatecall through an EIP-1167 account proxy. When invoked
    ///      under delegatecall, address(this) is the caller proxy's address (not SELF), so
    ///      legitimate proxy traffic flows through unimpeded.
    address private immutable SELF;

    /// @notice Beacon address that supplies the trusted-attester set used
    ///         when this account performs ERC-7484 attestation checks.
    /// @dev    Set once at implementation deployment by the factory. The
    ///         beacon owner is the only entity that can rotate the set,
    ///         so the account itself cannot influence which attesters its
    ///         registry checks consult.
    address public immutable BEACON;

    /// @notice State counter that tracks the number of executions performed by this account
    /// @dev This variable is incremented with each execution to track state changes
    ///      It can be used to prevent users from modifying the state of the account before a transfer of ownership
    ///      For example, reverting the transfer if the state doesn't match the expected value
    /// @dev Example attack scenario this prevents:
    ///      - user1 lists LabNft on marketplace
    ///      - user2 buys the LabNft
    ///      - user1 frontruns the transfer and moves all assets out of the OCL before the transfer completes
    ///      - With state tracking, user2 can verify the state hasn't changed between listing and purchase
    /// @dev The state is public, making it easy for external contracts to query and verify the account's state
    uint256 public state;

    /// @dev Reserved storage to allow future state additions without disturbing slot
    ///      derivations across beacon-driven implementation swaps. Subtract from this
    ///      gap when introducing new state; do not reorder existing variables.
    uint256[50] private __gap;

    // ============================================================================
    // MODIFIERS
    // ============================================================================
    /// @notice Modifier that ensures only the ERC-4337 EntryPoint contract can execute the modified function
    /// @dev Reverts with InvalidCaller error if the caller is not the EntryPoint.
    ///      This enforces that certain functions are only accessible by the singleton EntryPoint contract,
    ///      which manages validation and execution of UserOperations.
    modifier onlyEntryPoint() {
        if (msg.sender != address(ENTRYPOINT)) revert InvalidCaller();
        _;
    }

    /// @notice Restricts access to the EntryPoint or the current NFT owner.
    /// @dev Reverts with InvalidCaller if neither the EntryPoint nor signer() calls.
    modifier onlyEntryPointOrOwner() {
        if (msg.sender != address(ENTRYPOINT) && msg.sender != signer()) revert InvalidCaller();
        _;
    }

    /// @notice Restricts access to operations that require the account to be initialized.
    /// @dev Reverts with NotInitialized when the root validator slot is unset, which is
    ///      the canonical signal that initialize() has not run on this account.
    modifier whenInitialized() {
        if (ValidationId.unwrap(_validationStorage().rootValidator) == bytes21(0)) {
            revert NotInitialized();
        }
        _;
    }

    // ============================================================================
    // CONSTRUCTOR
    // ============================================================================

    /// @notice Initializes immutable config and the EIP-712 domain.
    /// @param _entrypoint ERC-4337 EntryPoint used for validation/execution.
    /// @param _rootValidator Root validator address encoded into ValidationId.
    /// @param _beacon Beacon address that supplies the trusted-attester set
    ///        for registry checks. The beacon's owner governs this set.
    /// @dev Also marks the implementation storage with a sentinel root validator.
    constructor(IEntryPoint _entrypoint, address _rootValidator, address _beacon)
        EIP712("Molecule OnChainLab", "0.0.1")
    {
        FACTORY = msg.sender;
        DEFAULT_ROOT_VALIDATOR = ValidationId.wrap(bytes21(abi.encodePacked(bytes1(0x00), _rootValidator)));
        ENTRYPOINT = _entrypoint;
        SELF = address(this);
        BEACON = _beacon;
        /// @notice Set the root validator of the implementation contract's storage to a sentinel value, "deadbeef"
        ///         This marks that the constructor ran, but there is no real validator associated with the implementation contract's storage.
        ///         The implementation storage is not used in a proxy pattern, so this prevents misuse of the implementation.
        _validationStorage().rootValidator = ValidationId.wrap(bytes21(abi.encodePacked(hex"deadbeef")));
    }

    /// @notice Initializes registry configuration and installs the root validator.
    /// @param _registry ERC-7484 registry address.
    /// @param validatorData Initialization data for the root validator.
    /// @dev Callable only once by the factory. The trusted-attester set used
    ///      by registry checks is sourced from BEACON at call time and is
    ///      not stored on the account.
    function initialize(address _registry, bytes calldata validatorData) external {
        // Only the factory can initialize the account
        if (msg.sender != FACTORY) {
            revert InvalidFactory();
        }
        // Configure the ERC-7484 attestation registry and trusted attesters.
        setRegistry(IERC7484Registry(_registry));
        // Create a pointer to the validation storage
        ValidationStorage storage vs = _validationStorage();
        // Check if the root validator is already set
        if (ValidationId.unwrap(vs.rootValidator) != bytes21(0)) {
            revert AlreadyInitialized();
        }
        // Extract the type of the root validator
        ValidationType vType = ValidatorLib.getType(DEFAULT_ROOT_VALIDATOR);
        // Check if the type is valid
        if (vType != VALIDATION_TYPE_ROOT) {
            revert InvalidValidationType();
        }
        // Bind the account to its root validator. The slot is one-shot: the
        // AlreadyInitialized guard above prevents any later reassignment.
        vs.rootValidator = DEFAULT_ROOT_VALIDATOR;

        // Install the root validator
        _installValidation(DEFAULT_ROOT_VALIDATOR, validatorData);
    }

    // ============================================================================
    // RECEIVE / FALLBACK
    // ============================================================================

    /// @notice Accepts plain ETH transfers when invoked via the account proxy delegatecall chain.
    /// @dev Empty calldata transfers hit receive, not fallback. Direct invocation of the
    ///      implementation contract is rejected so ETH cannot get stuck on the bare impl.
    receive() external payable {
        if (address(this) == SELF) revert DirectCallNotAllowed();
    }

    /// @notice Dispatches fallback calls via registered selector modules.
    /// @dev Enforces selector policy and registry checks before executing. Direct invocation of
    ///      the implementation contract is rejected before any state mutation.
    fallback() external payable {
        if (address(this) == SELF) revert DirectCallNotAllowed();
        // Increment the state counter to track the number of executions performed by this account to prevent fraud.
        state++;
        emit StateUpdated(state);
        // Use the built-in msg.sig property of the tx to get the function selector, then use it to get the selector config
        SelectorConfig memory config = _selectorConfig(msg.sig);

        // First decode execMode to get the callType
        bool success;
        bytes memory result;

        if (config.module == address(0)) {
            // Revert if there is no module installed for this selector
            revert InvalidSelector();
        }
        // Exhaustive over CallerPolicy values today; the else is a defense-in-depth tripwire
        // against extending the enum without updating dispatch in lockstep with _installSelector.
        if (config.callerPolicy == CallerPolicy.ENTRYPOINT_ONLY) {
            if (msg.sender != address(ENTRYPOINT)) {
                revert InvalidCaller();
            }
        } else {
            revert InvalidCallerPolicy();
        }

        // Use the selectorConfig to get the fallback module address
        address fallbackModule = config.module;
        // Check that the fallback module is approved by the registry,
        // sourcing the trusted attesters from the beacon so the account
        // cannot influence which attesters its checks consult.
        (address[] memory beaconAttesters, uint256 beaconThreshold) = _trustedAttesters();
        registry.check(fallbackModule, MODULE_TYPE_FALLBACK, beaconAttesters, beaconThreshold);

        if (config.callType == CALLTYPE_SINGLE) {
            (success, result) = ExecLib.doFallback2771Call(config.module);
        } else {
            revert UnsupportedCallType();
        }

        if (!success) {
            // Bubble up the revert if the call reverts.
            assembly {
                revert(add(result, 0x20), mload(result))
            }
        }
        // Return the result of the call
        // Use of assembly here avoids copying the result to memory, saving gas.
        assembly {
            return(add(result, 0x20), mload(result))
        }
    }

    // ============================================================================
    // EXTERNAL FUNCTIONS
    // ============================================================================

    /// @notice ERC-6551 execute function - allows the account to execute arbitrary calls on behalf of the NFT owner
    /// @dev This function implements the IERC6551Executable interface, which is part of the Token Bound Account (TBA) standard.
    ///      ERC-6551 enables NFTs to own assets and interact with contracts, making NFTs "smart wallets"
    /// @param to The target address to call
    /// @param value The amount of native token (ETH) to send with the call
    /// @param data The calldata to send to the target contract
    /// @param operation The operation type (0 = CALL, 1 = DELEGATECALL)
    /// @return result The return data from the external call
    /// @dev Only CALL operations (operation == 0) are currentlysupported for security reasons
    ///      DELEGATECALL operations are disabled to prevent storage slot conflicts and security vulnerabilities
    /// @dev This function is marked as virtual to allow for future extensions or overrides
    /// @dev The function increments the state variable to track executions, which helps prevent front-running attacks
    function execute(address to, uint256 value, bytes calldata data, uint8 operation)
        external
        payable
        virtual
        onlyEntryPointOrOwner
        whenInitialized
        returns (bytes memory result)
    {
        if (operation != 0) revert InvalidOperation();

        state++;
        emit StateUpdated(state);

        // In 6551, operation == 0 (Call) is equivalent to CALLTYPE_SINGLE, EXECTYPE_DEFAULT, EXEC_MODE_DEFAULT in ExecMode.
        result = ExecLib.execute(to, value, data);
    }

    /// @notice ERC-4337 execute entrypoint — dispatches a single call from the account.
    /// @param to Target address to call.
    /// @param value Amount of native token (wei) to forward.
    /// @param data Calldata to send to the target.
    /// @return result Return data from the inner call. Direct NFT-owner callers can inspect it;
    ///         EntryPoint-mediated callers see it discarded by the EntryPoint.
    function execute(address to, uint256 value, bytes calldata data)
        external
        payable
        onlyEntryPointOrOwner
        whenInitialized
        returns (bytes memory result)
    {
        state++;
        emit StateUpdated(state);
        result = ExecLib.execute(to, value, data);
    }

    /// @notice ERC-7579 execution entrypoint for UserOperations.
    /// @dev This is the required `IERC7579Account.execute` function that tooling expects for modular smart accounts.
    ///      The EntryPoint calls this function with `ExecMode`-encoded calldata, and the account
    ///      dispatches the execution via `ExecLib.execute`. Keeping this path EntryPoint-only
    ///      enforces that ERC-7579 execution is mediated by ERC-4337 validation.
    /// @dev Returns nothing by design: the EntryPoint is the only caller and does not propagate
    ///      execute's return data, so plumbing a return value through would be cosmetic. The
    ///      signature also matches the canonical IERC7579Account interface shape; surfacing
    ///      return data would diverge from that spec.
    /// @param execMode Encoded execution mode (call type, exec type, selector, payload).
    /// @param executionCalldata Encoded target/value/calldata per the ERC-7579 mode.
    function execute(ExecMode execMode, bytes calldata executionCalldata)
        external
        payable
        onlyEntryPoint
        whenInitialized
    {
        state++;
        emit StateUpdated(state);
        ExecLib.execute(execMode, executionCalldata);
    }

    /// @notice Sends ETH from the account to a recipient.
    /// @param to Recipient address.
    /// @param amount Amount of ETH to transfer.
    /// @dev Uses solady's SafeTransferLib so the recipient cannot inflate caller memory
    ///      by returning a large payload — the call site never copies returndata. Reverts
    ///      with SafeTransferLib.ETHTransferFailed if the recipient rejects the transfer.
    function withdraw(address to, uint256 amount) external onlyEntryPointOrOwner whenInitialized {
        state++;
        emit StateUpdated(state);
        SafeTransferLib.safeTransferETH(to, amount);
        emit WithdrawExecuted(to, amount);
    }

    /// @notice Tops up the account's deposit at the ERC-4337 EntryPoint.
    /// @dev Forwards `msg.value` via `EntryPoint.depositTo(address(this))`. Restricted to the
    ///      EntryPoint or the current NFT owner. Advances `state` so off-chain observers can
    ///      detect the treasury mutation in the same way as `withdraw`. Guarded by
    ///      `whenInitialized` for parity with `withdraw` / `execute` / `installModule` and the
    ///      other state-mutating entrypoints — an uninitialized OCL must not be reachable on
    ///      any path that mutates account state.
    function depositToEntryPoint() external payable onlyEntryPointOrOwner whenInitialized {
        state++;
        emit StateUpdated(state);
        ENTRYPOINT.depositTo{value: msg.value}(address(this));
        emit EntryPointDepositExecuted(msg.value);
    }

    /// @notice Withdraws ETH from the account's EntryPoint deposit to a recipient.
    /// @dev Forwards to `EntryPoint.withdrawTo(to, amount)`. The EntryPoint's deposit ledger
    ///      is keyed on `msg.sender`, so this is the only path by which the account can reclaim
    ///      its own prefunded balance. Restricted to the EntryPoint or the current NFT owner.
    ///      Guarded by `whenInitialized` so the LabNFT owner of an uninitialized OCL cannot
    ///      drain ETH that any party may have deposited under this address via the
    ///      permissionless `EntryPoint.depositTo(thisOCL)` external entrypoint.
    /// @param to Recipient of the withdrawn ETH.
    /// @param amount Amount of ETH to withdraw from the EntryPoint deposit.
    function withdrawFromEntryPoint(address payable to, uint256 amount) external onlyEntryPointOrOwner whenInitialized {
        state++;
        emit StateUpdated(state);
        ENTRYPOINT.withdrawTo(to, amount);
        emit EntryPointWithdrawExecuted(to, amount);
    }

    /// @notice ERC-6551 interface check for signer validity.
    /// @dev This function is required by the IERC6551Account interface and is used by external contracts
    ///      (like marketplaces or registries) to verify if an address has permission to sign for this account
    /// @param _signerAddr The address to check for signer validity
    /// @dev The second calldata parameter is unused but required by the interface signature.
    /// @return bytes4 The function selector if valid (IERC6551Account.isValidSigner.selector), or bytes4(0) if invalid
    // Required by IERC6551Account interface
    function isValidSigner(address _signerAddr, bytes calldata) external view returns (bytes4) {
        if (_isValidSigner(_signerAddr)) {
            return IERC6551Account.isValidSigner.selector;
        }

        return bytes4(0);
    }

    /// @notice Validates a UserOperation via the root validator.
    /// @param userOp Packed ERC-4337 UserOperation.
    /// @param userOpHash UserOperation hash supplied by EntryPoint.
    /// @param missingAccountFunds Prefund amount required by EntryPoint.
    /// @return validationData Packed validation result for EntryPoint.
    function validateUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash, uint256 missingAccountFunds)
        external
        payable
        override
        onlyEntryPoint
        whenInitialized
        returns (ValidationData validationData)
    {
        validationData = ValidationManager._validateUserOp(DEFAULT_ROOT_VALIDATOR, userOp, userOpHash);

        // Inline assembly block to refund excess ETH to the EntryPoint (caller) if missingAccountFunds > 0.
        // This is an ERC-4337 pattern: EntryPoint sends funds to the account for validation costs,
        // and the account should return any excess using a low-level call.
        // - Checks if missingAccountFunds is non-zero.
        // - If so, sends that amount back to caller() (the EntryPoint) with all gas.
        // - Uses pop(call(...)) so the account ignores the call result (success/failure).
        //   The EntryPoint will handle verification of the refund.
        // - The calldata-related parameters are set to zero because no calldata is required.
        //   This avoids reading arbitrary memory and makes the call deterministic.
        // This keeps the account logic minimal and gas-efficient.
        assembly {
            if missingAccountFunds {
                pop(call(gas(), caller(), missingAccountFunds, 0, 0, 0, 0))
                //ignore failure (its EntryPoint's job to verify, not account.)
            }
        }
    }

    /// @notice Installs an executor or fallback module.
    /// @param moduleType Module type id (executor or fallback).
    /// @param module Module address to install.
    /// @param initData Module-specific initialization data.
    /// @dev Requires registry approval for the module.
    /// @dev Increments `state` so that integrators tracking this counter
    ///      observe every substantive mutation of the account.
    function installModule(uint256 moduleType, address module, bytes calldata initData)
        external
        payable
        override
        onlyEntryPoint
        whenInitialized
    {
        // Bump the state counter before any module-type branching so the
        // counter advances on every accepted install regardless of which
        // module path is taken.
        state++;
        emit StateUpdated(state);

        // Source the trusted attesters once for whichever module branch runs.
        (address[] memory beaconAttesters, uint256 beaconThreshold) = _trustedAttesters();

        if (moduleType == MODULE_TYPE_EXECUTOR) {
            if (initData.length == 0) revert InvalidModuleInitData();
            // Enforce registry approval before installation using attesters
            // from the beacon, not from the account's per-account slot.
            registry.check(module, MODULE_TYPE_EXECUTOR, beaconAttesters, beaconThreshold);
            InstallExecutorData memory data = abi.decode(initData, (InstallExecutorData));
            // Capture the current bound NFT owner alongside the installation
            // so the dispatch path can later compare the recorded value
            // against signer() and refuse calls after an ownership change.
            _installExecutor(IExecutor(module), signer(), data.executorData);
        } else if (moduleType == MODULE_TYPE_FALLBACK) {
            if (initData.length == 0) revert InvalidModuleInitData();
            // Enforce registry approval before installation using attesters
            // from the beacon, not from the account's per-account slot.
            registry.check(module, MODULE_TYPE_FALLBACK, beaconAttesters, beaconThreshold);
            InstallFallbackData memory data = abi.decode(initData, (InstallFallbackData));
            _installSelector(data.selector, module, data.callType, data.callerPolicy, data.selectorData, data.overwrite);
        } else {
            revert InvalidModuleType();
        }

        emit IERC7579Account.ModuleInstalled(moduleType, module);
    }

    /// @notice Uninstalls a module
    /// @param moduleType Module type id.
    /// @param module Module address to uninstall.
    /// @param deInitData Module-specific deinitialization data.
    /// @dev Increments `state` so that integrators tracking this counter
    ///      observe every substantive mutation of the account.
    function uninstallModule(uint256 moduleType, address module, bytes calldata deInitData)
        external
        payable
        override
        onlyEntryPoint
        whenInitialized
    {
        // Bump the state counter before module-type branching so the
        // counter advances on every accepted uninstall regardless of the
        // module path taken.
        state++;
        emit StateUpdated(state);

        bool shouldCallOnUninstall = true;
        if (moduleType == MODULE_TYPE_EXECUTOR) {
            if (!_executorConfig(IExecutor(module)).installed) {
                revert InvalidExecutor();
            }
            _clearExecutorData(IExecutor(module));
        } else if (moduleType == MODULE_TYPE_FALLBACK) {
            if (deInitData.length < 4) {
                revert InvalidModuleInitData();
            }
            bytes4 selector = bytes4(deInitData[0:4]);
            (address target, CallType callType) = _clearSelectorData(selector);
            if (target == address(0) || target != module) {
                revert InvalidSelector();
            }
            deInitData = deInitData[4:];
            if (callType != CALLTYPE_SINGLE) {
                shouldCallOnUninstall = false;
            }
        } else {
            revert InvalidModuleType();
        }
        // Call module's onUninstall function
        if (shouldCallOnUninstall) {
            ModuleLib.uninstallModule(module, deInitData);
        }
        emit ModuleUninstalled(moduleType, module);
    }

    /// @notice Executes via an installed executor module.
    /// @param execMode Encoded execution mode.
    /// @param executionCalldata Encoded execution payload.
    /// @return returnData Array of call return data.
    /// @dev Increments `state` so that integrators tracking this counter
    ///      observe every substantive mutation of the account.
    function executeFromExecutor(ExecMode execMode, bytes calldata executionCalldata)
        external
        payable
        whenInitialized
        returns (bytes[] memory returnData)
    {
        // Bump the state counter before performing any work so the counter
        // advances on every accepted executor dispatch.
        state++;
        emit StateUpdated(state);

        // Check if the executor module (msg.sender) is approved by the registry
        // First decode execMode to get the callType
        (CallType callType,,,) = ExecLib.decode(execMode);
        if (callType == CALLTYPE_SINGLE) {
            // Check if the executor module is approved by the registry,
            // sourcing the trusted attesters from the beacon.
            (address[] memory beaconAttesters, uint256 beaconThreshold) = _trustedAttesters();
            registry.check(msg.sender, MODULE_TYPE_EXECUTOR, beaconAttesters, beaconThreshold);
        } else {
            // Currently only single call type is supported
            revert UnsupportedCallType();
        }

        // Check if the executor module is installed in the account. No modifier needed, checking if msg.sender is a registered executor will replace the modifier
        ExecutorManager.ExecutorConfig storage cfg = _executorConfig(IExecutor(msg.sender));
        if (!cfg.installed) {
            revert InvalidExecutor();
        }
        // Refuse the dispatch if the bound NFT owner has changed since the
        // executor was installed. Reinstalling the executor under a new
        // owner refreshes ownerAtInstall and re-enables the dispatch.
        if (signer() != cfg.ownerAtInstall) {
            revert ExecutorOwnerMismatch();
        }
        returnData = ExecLib.execute(execMode, executionCalldata);
    }

    /// @notice Checks if a module typeId is supported by the account.
    /// @dev The account currently supports Executor and Fallback module types installable via
    ///      installModule(). Validators are not externally installable — the root validator is
    ///      bound at initialize() and sealed for the account's lifetime.
    /// @param moduleTypeId The module type identifier to check for support.
    /// @return bool True if the moduleTypeId is supported, false otherwise.
    function supportsModule(uint256 moduleTypeId) external pure override returns (bool) {
        return moduleTypeId == MODULE_TYPE_EXECUTOR || moduleTypeId == MODULE_TYPE_FALLBACK;
    }

    /// @notice ERC-7579 support check for encoded execution modes.
    /// @dev Used by tooling and other contracts to query which ExecMode encodings are supported.
    /// @param mode Encoded execution mode to check.
    /// @return True if the mode is supported.
    function supportsExecutionMode(ExecMode mode) external pure override returns (bool) {
        // Decode the mode into its components (call type, exec type, selector, payload).
        (CallType callType, ExecType execType, ExecModeSelector selector, ExecModePayload payload) =
            ExecLib.decode(mode);

        // Only CALLTYPE_SINGLE is supported by ExecLib.execute today.
        if (callType != CALLTYPE_SINGLE) {
            return false;
        }

        // ExecType: DEFAULT reverts on failure; TRY captures failures and emits TryExecuteUnsuccessful.
        if (
            ExecType.unwrap(execType) != ExecType.unwrap(EXECTYPE_DEFAULT)
                && ExecType.unwrap(execType) != ExecType.unwrap(EXECTYPE_TRY)
        ) {
            return false;
        }

        // Selector: only EXEC_MODE_DEFAULT (no custom execution mode) is supported.
        if (ExecModeSelector.unwrap(selector) != ExecModeSelector.unwrap(EXEC_MODE_DEFAULT)) {
            return false;
        }

        // Payload: must be zero for the default mode (no extra mode-specific data).
        if (ExecModePayload.unwrap(payload) != bytes22(0)) {
            return false;
        }

        return true;
    }

    /// @notice Checks whether a module is installed.
    /// @param moduleTypeId Module type id.
    /// @param module Module address to check.
    /// @param additionalContext Module-specific context (e.g., selector).
    /// @return True if the module is installed.
    function isModuleInstalled(uint256 moduleTypeId, address module, bytes calldata additionalContext)
        external
        view
        returns (bool)
    {
        if (moduleTypeId == MODULE_TYPE_EXECUTOR) {
            return _executorConfig(IExecutor(module)).installed;
        } else if (moduleTypeId == MODULE_TYPE_FALLBACK) {
            if (additionalContext.length < 4) {
                return false;
            }
            return _selectorConfig(bytes4(additionalContext[0:4])).module == module;
        } else if (moduleTypeId == MODULE_TYPE_VALIDATOR) {
            // Guard the uninitialized case: an unset rootValidator slot extracts to address(0),
            // which would otherwise falsely match queries for module == address(0).
            ValidationId vId = _validationStorage().rootValidator;
            if (ValidationId.unwrap(vId) == bytes21(0)) return false;
            return module == address(ValidatorLib.getValidator(vId));
        } else {
            return false;
        }
    }

    /// @notice Returns the account implementation ID string
    /// @dev Used to uniquely identify the version/type of account implementation
    /// @return accountImplementationId The implementation identifier for this OnChainLab account.
    function accountId() external view override returns (string memory accountImplementationId) {
        return "onchainlab.v0.0.1";
    }

    /// @notice ERC-165 interface support detection.
    /// @dev Confirms if a specific interface is implemented by this contract.
    /// @param interfaceId The 4-byte interface identifier (function selector of the interface).
    /// @return bool True if the interface is supported, false otherwise.
    function supportsInterface(bytes4 interfaceId) external pure virtual returns (bool) {
        return interfaceId == type(IERC165).interfaceId || interfaceId == type(IERC6551Account).interfaceId
            || interfaceId == type(IERC6551Executable).interfaceId || interfaceId == type(IERC7579Account).interfaceId
            || interfaceId == type(ERC4337Account).interfaceId || interfaceId == type(IERC1271).interfaceId;
    }

    /// @notice ERC-721 receiver hook to accept safe transfers.
    /// @dev Reverts if the bound LabNft is transferred into this account, which would self-own and brick the account by creating a circular dependency.
    ///      Returning the selector signals support for ERC-721 safeTransferFrom.
    function onERC721Received(address, address, uint256 receivedTokenId, bytes calldata)
        external
        view
        returns (bytes4)
    {
        // Prevents circular ownership by preventing the LabNft from being transferred into this account.
        (uint256 chainId, address tokenContract, uint256 tokenId) = token();
        if (msg.sender == tokenContract && receivedTokenId == tokenId) {
            revert SelfOwnershipNotAllowed();
        }
        return this.onERC721Received.selector;
    }

    /// @notice ERC-1155 receiver hook to accept single-token transfers.
    /// @dev Returning the selector signals support for ERC-1155 safe transfers.
    function onERC1155Received(address, address, uint256, uint256, bytes calldata) external pure returns (bytes4) {
        return this.onERC1155Received.selector;
    }

    /// @notice ERC-1155 receiver hook to accept batch transfers.
    /// @dev Returning the selector signals support for ERC-1155 safe batch transfers.
    function onERC1155BatchReceived(address, address, uint256[] calldata, uint256[] calldata, bytes calldata)
        external
        pure
        returns (bytes4)
    {
        return this.onERC1155BatchReceived.selector;
    }

    // ============================================================================
    // PUBLIC FUNCTIONS
    // ============================================================================

    /// @notice Returns the canonical OCL identity derived from this account and bound tokenId.
    /// @dev Computed on read to avoid persistent storage writes during initialization.
    function oclId() public view returns (bytes32) {
        (,, uint256 tokenId) = token();
        return OclIdLib.deriveEvmOclId(address(this), tokenId);
    }

    /// @notice Returns the address that is authorized to sign transactions for this account
    /// @dev Returns the current NFT owner; ownership is dynamic and follows LabNft token ownership
    /// @return The address of the current owner of the associated LabNFT
    /// @dev The dynamic nature means that if the NFT is transferred, the new owner automatically
    ///      becomes the authorized signer without any contract upgrades or migrations
    /// @dev This creates a tight coupling between NFT ownership and account control, which is the
    ///      core design of the OnChainLab account.
    function signer() public view returns (address) {
        return owner();
    }

    /// @notice Returns the current owner of the associated LabNFT
    /// @dev This function determines ownership by querying the ERC-721 contract for the current owner
    ///      of the token that this account is bound to. The ownership is dynamic - if the NFT is
    ///      transferred, this function will return the new owner automatically.
    /// @return The address of the current owner of the LabNFT
    /// @dev Reverts with WrongChain when invoked on an account whose bytecode-bound chainId
    ///      differs from CANONICAL_CHAIN_ID, so authorization-bearing surfaces that consume
    ///      this value (signer, ERC-1271, ERC-6551 isValidSigner, the onlyEntryPointOrOwner
    ///      modifier, ERC-4337 validation) fail loudly rather than silently returning a
    ///      sentinel that could be conflated with a real signer.
    /// @dev The function calls token() to get the token binding information, then queries the ERC-721
    ///      contract's ownerOf() function to get the current owner
    /// @dev This creates a direct link between NFT ownership and account control:
    ///      - When you own the NFT, you control the account
    ///      - When you transfer the NFT, the new owner gains control
    ///      - No separate key management or migration needed
    function owner() public view virtual returns (address) {
        (uint256 chainId, address tokenContract, uint256 tokenId) = token();
        if (chainId != CANONICAL_CHAIN_ID) revert WrongChain(chainId, CANONICAL_CHAIN_ID);

        return IERC721(tokenContract).ownerOf(tokenId);
    }

    /// @notice Retrieves the token information (chainId, tokenContract, tokenId) from the contract's bytecode
    /// @dev This function implements the ERC-6551 standard method for storing token binding information
    ///      The token information is stored in the contract's bytecode at a specific offset (0x4d)
    /// @return A tuple containing:
    ///         - uint256: The chain ID where the token exists
    ///         - address: The address of the ERC-721 token contract
    ///         - uint256: The token ID of the NFT that owns this account
    /// @dev This uses a clever technique: the token information is appended to the contract's bytecode
    ///      during deployment by the ERC-6551 Registry. The registry clones a minimal proxy and
    ///      appends the token data to the bytecode.
    /// @dev The assembly code uses extcodecopy to read the contract's own bytecode:
    ///      - address() is the address of this contract
    ///      - add(footer, 0x20) is the memory location to write to (skip 32 bytes for length)
    ///      - 0x4d is the bytecode offset where the token data starts
    ///      - 0x60 (96 bytes) is the length to read (3 * 32 bytes for the three values)
    /// @dev This approach is gas-efficient and doesn't require storage slots, but the data is immutable
    ///      The token binding is set at deployment time and cannot be changed
    function token() public view virtual returns (uint256, address, uint256) {
        bytes memory footer = new bytes(0x60);

        assembly {
            extcodecopy(address(), add(footer, 0x20), 0x4d, 0x60)
        }

        return abi.decode(footer, (uint256, address, uint256));
    }

    /// @notice EIP-712 domain separator for this account.
    /// @dev Equivalent to `_domainSeparatorV4()`. Encodes (name, version, chainId, verifyingContract)
    ///      so off-chain signers can produce the same digest the ECDSA-fallback branch of
    ///      `isValidSignature` verifies, and ERC-1271 consumers can read the canonical value
    ///      directly without reconstructing it from `eip712Domain()`.
    /// @return The EIP-712 domain separator scoped to this account on this chain.
    function DOMAIN_SEPARATOR() external view returns (bytes32) {
        return _domainSeparatorV4();
    }

    /// @notice ERC-1271 signature validation function with ERC-7739 support and ECDSA fallback
    /// @dev This function implements the ERC-1271 standard for signature validation in smart contracts
    ///      It allows contracts to verify signatures on behalf of the account, enabling meta-transactions
    /// @param hash The message hash that was signed (typically keccak256 of the message)
    /// @param signature The signature bytes to validate
    /// @return magicValue The magic value indicating validation result:
    ///         - IERC1271.isValidSignature.selector (0x1626ba7e) if valid
    ///         - ERC1271_INVALID (0xffffffff) if invalid
    ///         - 0x77390001 if ERC-7739 format detected (for cross-chain replay protection)
    /// @dev This function implements a two-tier validation strategy:
    ///      1. First tries ERC-7739 validation (nested EIP-712 with enhanced cross-chain protection).
    ///         ERC-7739 wraps the input in a nested EIP-712 structure that embeds this contract's
    ///         EIP-712 domain (chainId, verifyingContract, name, version), scoping the signature to this verifying
    ///         contract on this chain and defending against cross-account and cross-chain replay.
    ///      2. Falls back to ECDSA recovery over the digest produced by wrapping the input hash with
    ///         this account's EIP-712 domain separator (canonical `\x19\x01 ‖ domain ‖ hash` form).
    ///         Both branches therefore bind the verified material to (chainId, verifyingContract,
    ///         name, version), keeping per-account isolation under a single signer key that controls
    ///         multiple sibling accounts.
    /// @dev ERC-7739 magic value 0x77390001 indicates the signature format was detected but validation failed.
    ///      This allows callers to distinguish between "invalid signature" and "wrong format".
    /// @dev The function is public and view-only, making it safe for external contracts to call.
    /// @dev This override is necessary because ERC7739 also implements isValidSignature, and we need
    ///      to provide the fallback logic while maintaining ERC-7739's enhanced security features.
    function isValidSignature(bytes32 hash, bytes calldata signature)
        public
        view
        override(ERC7739, IERC7579Account)
        returns (bytes4 magicValue)
    {
        // Try ERC-7739's nested EIP-712 validation first (for security)
        // 7739 provides enhanced crosschain replay protection, which is key for crosschain Labs.
        bytes4 erc7739Result = ERC7739.isValidSignature(hash, signature);

        // If ERC-7739 rejects the signature with the canonical EIP-1271 invalid
        // sentinel, fall back to ECDSA recovery over a digest bound to this
        // account's EIP-712 domain (chainId + verifyingContract + name + version)
        // using the same domain separator ERC-7739 uses. This scopes the signature
        // to this verifying contract on this chain, so a single signer key
        // controlling multiple sibling accounts cannot have one signature validate
        // across them.
        if (erc7739Result == ERC1271_INVALID) {
            bytes32 accountBoundDigest = MessageHashUtils.toTypedDataHash(_domainSeparatorV4(), hash);
            bool isValid = SignatureChecker.isValidSignatureNow(owner(), accountBoundDigest, signature);
            // Reuse erc7739Result (== ERC1271_INVALID) on the failure branch so
            // both validation paths surface the same canonical invalid sentinel.
            return isValid ? IERC1271.isValidSignature.selector : erc7739Result;
        }

        // Return ERC7739's result (valid, invalid, or detection magic value 0x77390001)
        return erc7739Result;
    }

    // ============================================================================
    // INTERNAL FUNCTIONS
    // ============================================================================

    /// @notice Loads the trusted-attester set used by registry checks.
    /// @dev    The set is held on the beacon and queried at call time, so
    ///         every install and executor dispatch reflects the latest
    ///         beacon-owner configuration. The account itself has no
    ///         storage of its own that would let it influence this set.
    /// @return attesters Sorted, unique attester addresses.
    /// @return threshold Minimum valid attestations required for a check.
    function _trustedAttesters() internal view returns (address[] memory attesters, uint256 threshold) {
        return IOnChainLabBeacon(BEACON).getTrustedAttesters();
    }

    /// @notice Internal helper function that checks if an address is a valid signer for this account
    /// @dev This function encapsulates the signer validation logic, making it reusable across the contract
    ///      Currently, only the NFT owner is considered a valid signer, but this can be extended in
    ///      derived contracts to support role-based access, or other authorization models
    /// @param _signer The address to check for signer validity
    /// @return bool True if the address is a valid signer (currently only the owner), false otherwise
    /// @dev This function is used by isValidSigner() to perform the actual validation check
    /// @dev The function is marked as internal and virtual, allowing derived contracts to override
    ///      the validation logic without exposing it as a public function
    /// @dev In a basic implementation, only the owner can sign, but this could be extended to:
    ///      - Multi-sig wallets (require N of M signatures)
    ///      - Role-based access (different permissions for different addresses)
    ///      - Time-based permissions (temporary signers)
    ///      - Delegation (owner can delegate signing rights to other addresses)
    function _isValidSigner(address _signer) internal view virtual returns (bool) {
        return _signer == owner();
    }

    /// @notice Low-level signature validation used by ERC-7739 nested EIP-712 verification
    /// @dev Validates the recovered signer against the current NFT owner
    /// @param hash The message hash that was signed
    /// @param signature The signature bytes to validate
    /// @return bool True if the signature is valid, false otherwise
    /// @dev The function is internal and view-only, as it only performs validation without state changes
    /// @dev This is used by ERC-7739 via ERC-1271 to validate nested typed-data signatures
    function _rawSignatureValidation(bytes32 hash, bytes calldata signature)
        internal
        view
        override(AbstractSigner)
        returns (bool)
    {
        (address recovered, ECDSA.RecoverError err,) = ECDSA.tryRecover(hash, signature);
        return signer() == recovered && err == ECDSA.RecoverError.NoError;
    }
}
