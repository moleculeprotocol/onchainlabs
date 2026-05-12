// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

/// @title IOnChainLab
/// @notice Supplementary interface exposing OCL-specific functions not covered by existing ERC interfaces.
/// @dev rootValidator() is provided by ValidationManager and is not redeclared here to avoid
///      diamond-inheritance override conflicts.
interface IOnChainLab {
    // ============================================================================
    // EVENTS
    // ============================================================================

    /// @notice Emitted when ETH is successfully withdrawn from the account.
    event WithdrawExecuted(address indexed to, uint256 amount);

    /// @notice Emitted when ETH is deposited from the account into the EntryPoint.
    /// @param amount The amount of ETH deposited.
    event EntryPointDepositExecuted(uint256 amount);

    /// @notice Emitted when ETH is withdrawn from the account's EntryPoint deposit.
    /// @param to The recipient of the withdrawal.
    /// @param amount The amount of ETH withdrawn.
    event EntryPointWithdrawExecuted(address indexed to, uint256 amount);


    /// @notice Emitted when the account state counter is incremented.
    event StateUpdated(uint256 newState);

    // ============================================================================
    // ERRORS
    // ============================================================================

    /// @notice Thrown when msg.sender is not the factory during initialization.
    error InvalidFactory();

    /// @notice Thrown when the account has already been initialized.
    error AlreadyInitialized();

    /// @notice Thrown when the function caller is invalid (e.g., not EntryPoint or owner).
    error InvalidCaller();

    /// @notice Thrown when the module type is invalid during module installation.
    error InvalidModuleType();

    /// @notice Thrown when an unsupported operation is requested.
    error InvalidOperation();

    /// @notice Thrown when the executor is invalid in executeFromExecutor.
    error InvalidExecutor();

    /// @notice Thrown when an installed executor is invoked while the
    ///         current bound NFT owner differs from the address that
    ///         owned the NFT at the time the executor was installed.
    /// @dev    Reinstalling the module captures a fresh owner snapshot.
    error ExecutorOwnerMismatch();

    /// @notice Thrown when the selector is invalid in fallback().
    error InvalidSelector();

    /// @notice Thrown when the call type is not supported in fallback().
    error UnsupportedCallType();

    /// @notice Thrown when the bound LabNFT would be transferred into its own account.
    error SelfOwnershipNotAllowed();

    /// @notice Thrown when the init data is invalid during module installation.
    error InvalidModuleInitData();

    /// @notice Thrown when an account operation is attempted before initialization completes.
    /// @dev Signals that the account proxy exists but has not been initialized through the
    ///      factory's trusted setup, so its root validator slot is still unset.
    error NotInitialized();

    /// @notice Thrown when the implementation contract is invoked directly instead of via a proxy.
    error DirectCallNotAllowed();
    /// @notice Thrown when an authorization-bearing surface is invoked on a chain
    ///         other than the binding chain encoded into the account's bytecode.
    /// @param actual The chainId encoded into the account's bytecode footer.
    /// @param expected The canonical chainId the account is authorized to operate on.
    error WrongChain(uint256 actual, uint256 expected);

    // ============================================================================
    // EXTERNAL FUNCTIONS — State-changing
    // ============================================================================

    /// @notice Initializes registry configuration and installs the root validator.
    /// @param _registry ERC-7484 registry address.
    /// @param validatorData Initialization data for the root validator.
    /// @dev The trusted-attester set used by registry checks is sourced from
    ///      the beacon at call time and is not stored on the account, so it
    ///      is not part of the initialization signature.
    function initialize(address _registry, bytes calldata validatorData) external;

    /// @notice Sends ETH from the account to a recipient.
    /// @param to Recipient address.
    /// @param amount Amount of ETH to transfer.
    function withdraw(address to, uint256 amount) external;

    /// @notice Tops up the account's deposit at the ERC-4337 EntryPoint.
    /// @dev Forwards msg.value via EntryPoint.depositTo. Restricted to EntryPoint or owner.
    function depositToEntryPoint() external payable;

    /// @notice Withdraws ETH from the account's EntryPoint deposit to a recipient.
    /// @dev Forwards to EntryPoint.withdrawTo. Restricted to EntryPoint or owner.
    /// @param to Recipient of the withdrawn ETH.
    /// @param amount Amount of ETH to withdraw from the EntryPoint deposit.
    function withdrawFromEntryPoint(address payable to, uint256 amount) external;


    // ============================================================================
    // EXTERNAL FUNCTIONS — View
    // ============================================================================

    /// @notice Returns the canonical OCL identity derived from this account and bound tokenId.
    function oclId() external view returns (bytes32);

    /// @notice Returns the address authorized to sign transactions for this account.
    function signer() external view returns (address);

    /// @notice Returns the current owner of the associated LabNFT.
    function owner() external view returns (address);
}
