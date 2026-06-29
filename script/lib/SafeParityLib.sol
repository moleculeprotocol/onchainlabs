// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Create2} from "@openzeppelin-contracts-5.6.0/utils/Create2.sol";

/// @title ISafe
/// @notice Minimal Gnosis Safe (v1.4.1) interface for deployment tooling only.
interface ISafe {
    /// @notice Initializes the Safe. The full calldata of this call is the proxy `initializer`
    ///         whose keccak256 feeds the CREATE2 salt, so every argument is determinism-critical.
    function setup(
        address[] calldata _owners,
        uint256 _threshold,
        address to,
        bytes calldata data,
        address fallbackHandler,
        address paymentToken,
        uint256 payment,
        address payable paymentReceiver
    ) external;

    /// @notice Returns the current owner set, in linked-list order.
    function getOwners() external view returns (address[] memory);

    /// @notice Returns the current signature threshold.
    function getThreshold() external view returns (uint256);
}

/// @title ISafeProxyFactory
/// @notice Minimal SafeProxyFactory (v1.4.1) interface for deployment tooling only.
interface ISafeProxyFactory {
    /// @notice Deploys a new Safe proxy via CREATE2.
    /// @dev salt = keccak256(abi.encodePacked(keccak256(initializer), saltNonce)); msg.sender is NOT
    ///      part of the salt, so any funded deployer reproduces the same address and is not an owner.
    function createProxyWithNonce(address _singleton, bytes memory initializer, uint256 saltNonce)
        external
        returns (address proxy);

    /// @notice Returns the SafeProxy creation code baked into this factory's bytecode.
    function proxyCreationCode() external pure returns (bytes memory);
}

/// @title SafeParityLib
/// @notice Pure address-math for deploying Gnosis Safe (v1.4.1) multisigs at an IDENTICAL address on
///         every EVM chain via the canonical SafeProxyFactory. Single source of truth for the
///         determinism-critical inputs.
/// @dev The proxy address is a pure function of (factory, singleton, proxy creation code,
///      keccak256(initializer), saltNonce). None of these depend on `block.chainid`, so an identical
///      `SafeConfig` resolves to the same address on every EVM chain. Always use `createProxyWithNonce`
///      (NOT `createChainSpecificProxyWithNonce`, which mixes the chain id into the salt).
library SafeParityLib {
    // ============================================================================
    // ERRORS
    // ============================================================================

    error OwnerCountMismatch(uint256 expected, uint256 actual);
    error InvalidThreshold(uint256 threshold, uint256 ownerCount);
    error OwnerZeroAddress();
    error OwnerIsSentinel();
    error DuplicateOwner(address owner);

    // ============================================================================
    // TYPES
    // ============================================================================

    struct SafeConfig {
        address[] owners;
        uint256 threshold;
        uint256 saltNonce;
    }

    // ============================================================================
    // CONSTANTS (Safe v1.4.1 canonical — identical address & bytecode on every chain)
    // ============================================================================

    /// @notice Canonical SafeProxyFactory v1.4.1.
    address internal constant FACTORY = 0x4e1DCf7AD4e460CfD30791CCC4F9c8a4f820ec67;

    /// @notice Canonical SafeL2 v1.4.1 singleton. MUST be used on EVERY chain — including Ethereum
    ///         mainnet — for cross-chain address parity. The Safe{Wallet} UI defaults to the L1
    ///         `Safe` singleton on mainnet; using it on one chain and SafeL2 on another changes the
    ///         proxy init code and therefore the address. Do NOT "fix" this to the L1 singleton.
    address internal constant SINGLETON_L2 = 0x29fcB43b46531BcA003ddC8FCB67FFE91900C762;

    /// @notice Canonical CompatibilityFallbackHandler v1.4.1 (part of the determinism-critical initializer).
    address internal constant FALLBACK_HANDLER = 0xfd0732Dc9E303f09fCEf3a7388Ad10A83459Ec99;

    /// @notice SafeProxy v1.4.1 creation code (== `SafeProxyFactory.proxyCreationCode()`), identical on
    ///         every chain because the factory bytecode is identical. A fork test asserts the live
    ///         factory still returns this exact value.
    bytes internal constant SAFE_PROXY_CREATION_CODE_1_4_1 =
        hex"608060405234801561001057600080fd5b506040516101e63803806101e68339818101604052602081101561003357600080fd5b8101908080519060200190929190505050600073ffffffffffffffffffffffffffffffffffffffff168173ffffffffffffffffffffffffffffffffffffffff1614156100ca576040517f08c379a00000000000000000000000000000000000000000000000000000000081526004018080602001828103825260228152602001806101c46022913960400191505060405180910390fd5b806000806101000a81548173ffffffffffffffffffffffffffffffffffffffff021916908373ffffffffffffffffffffffffffffffffffffffff1602179055505060ab806101196000396000f3fe608060405273ffffffffffffffffffffffffffffffffffffffff600054167fa619486e0000000000000000000000000000000000000000000000000000000060003514156050578060005260206000f35b3660008037600080366000845af43d6000803e60008114156070573d6000fd5b3d6000f3fea264697066735822122003d1488ee65e08fa41e58e888a9865554c535f2c77126a82cb4c0f917f31441364736f6c63430007060033496e76616c69642073696e676c65746f6e20616464726573732070726f7669646564";

    // ============================================================================
    // FUNCTIONS
    // ============================================================================

    /// @notice Builds the Safe `setup(...)` calldata used as the proxy initializer.
    /// @dev Every field is determinism-critical (it is hashed into the salt). The fixed fields are
    ///      zeroed and the canonical fallback handler is used, matching the Safe{Wallet} default.
    ///      `payment`/`paymentReceiver` are strictly 0 so the setup refund path is never taken.
    /// @param cfg The owners, threshold, and saltNonce.
    /// @return The ABI-encoded `setup(...)` call.
    function buildInitializer(SafeConfig memory cfg) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(
            ISafe.setup.selector,
            cfg.owners,
            cfg.threshold,
            address(0), // to
            "", // data
            FALLBACK_HANDLER,
            address(0), // paymentToken
            uint256(0), // payment
            payable(address(0)) // paymentReceiver
        );
    }

    /// @notice Computes the CREATE2 address of the Safe proxy for `cfg` under a given singleton.
    /// @dev Mirrors `SafeProxyFactory.createProxyWithNonce` exactly:
    ///      salt = keccak256(abi.encodePacked(keccak256(initializer), saltNonce)) and
    ///      initCode = abi.encodePacked(SafeProxy.creationCode, uint256(uint160(singleton))).
    ///      The deployer in the CREATE2 preimage is the factory, not Nick's deployer.
    /// @param cfg The Safe configuration.
    /// @param singleton The Safe singleton appended to the proxy init code (use `SINGLETON_L2`).
    /// @return The predicted proxy address.
    function computeSafeAddress(SafeConfig memory cfg, address singleton) internal pure returns (address) {
        bytes32 salt = keccak256(abi.encodePacked(keccak256(buildInitializer(cfg)), cfg.saltNonce));
        bytes32 initHash = keccak256(abi.encodePacked(SAFE_PROXY_CREATION_CODE_1_4_1, uint256(uint160(singleton))));
        return Create2.computeAddress(salt, initHash, FACTORY);
    }

    /// @notice Predicts the Safe proxy address using the canonical SafeL2 singleton (the only correct
    ///         choice for cross-chain parity).
    /// @param cfg The Safe configuration.
    /// @return The predicted proxy address, identical on every EVM chain.
    function predict(SafeConfig memory cfg) internal pure returns (address) {
        return computeSafeAddress(cfg, SINGLETON_L2);
    }

    /// @notice Validates a config before deployment, failing fast on anything Safe's `setupOwners`
    ///         would reject or that would silently shift the deployed address.
    /// @dev Owner ordering is intentionally NOT normalized: the array is used exactly as given, because
    ///      reordering changes the initializer and therefore the address. Callers must commit a single,
    ///      fixed owner ordering and reuse it on every chain.
    /// @param cfg The Safe configuration.
    /// @param expectedCount The exact required owner count (guards against a truncated config).
    /// @param expectedThreshold The exact required threshold.
    function validate(SafeConfig memory cfg, uint256 expectedCount, uint256 expectedThreshold) internal pure {
        uint256 n = cfg.owners.length;
        if (n != expectedCount) revert OwnerCountMismatch(expectedCount, n);
        if (cfg.threshold != expectedThreshold || cfg.threshold == 0 || cfg.threshold > n) {
            revert InvalidThreshold(cfg.threshold, n);
        }

        for (uint256 i = 0; i < n; i++) {
            address owner = cfg.owners[i];
            if (owner == address(0)) revert OwnerZeroAddress();
            if (owner == address(0x1)) revert OwnerIsSentinel(); // SENTINEL_OWNERS
            for (uint256 j = 0; j < i; j++) {
                if (cfg.owners[j] == owner) revert DuplicateOwner(owner);
            }
        }
    }
}
