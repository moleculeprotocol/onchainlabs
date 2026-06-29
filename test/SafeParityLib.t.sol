// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {console2} from "forge-std-1.12.0/src/console2.sol";

import {SafeParityLib, ISafe, ISafeProxyFactory} from "script/lib/SafeParityLib.sol";

/// @notice Wrapper exposing SafeParityLib internal functions via external calls so `vm.expectRevert`
///         can observe library reverts.
contract SafeParityLibHarness {
    function predict(SafeParityLib.SafeConfig memory cfg) external pure returns (address) {
        return SafeParityLib.predict(cfg);
    }

    function computeSafeAddress(SafeParityLib.SafeConfig memory cfg, address singleton)
        external
        pure
        returns (address)
    {
        return SafeParityLib.computeSafeAddress(cfg, singleton);
    }

    function buildInitializer(SafeParityLib.SafeConfig memory cfg) external pure returns (bytes memory) {
        return SafeParityLib.buildInitializer(cfg);
    }

    function validate(SafeParityLib.SafeConfig memory cfg, uint256 expectedCount, uint256 expectedThreshold)
        external
        pure
    {
        SafeParityLib.validate(cfg, expectedCount, expectedThreshold);
    }
}

/// @title SafeParityLibTest
/// @notice Unit + fork tests for SafeParityLib — proving Gnosis Safe v1.4.1 multisigs deploy to an
///         IDENTICAL address on every EVM chain. Golden vectors were produced by the REAL canonical
///         factory (`createProxyWithNonce` via eth_call on Base mainnet), so the literals are
///         authoritative and the prediction tests are not self-referential.
contract SafeParityLibTest is Test {
    // ── Golden vectors (authoritative — from the real SafeProxyFactory v1.4.1) ────────────────────
    // owners [0x11..,0x22..,0x33..,0x44..,0x55..], threshold 3, saltNonce 1, SafeL2 singleton
    address internal constant GOLDEN_G1 = 0x0630CEfaCA86A662bF6D0a3e095860E426C792C6;
    // owners [0x11..,0x22..,0x33..], threshold 2, saltNonce 2, SafeL2 singleton
    address internal constant GOLDEN_G2 = 0x80F440c2f9ed98f55a07B62BedB1DC0A4EeBb77D;
    // same as GOLDEN_G2 inputs but the L1 `Safe` singleton — proves the L1/L2 trap shifts the address
    address internal constant GOLDEN_G2_L1 = 0x33f64f48c728483EFFf1F8F6C3d4eCbD7659f523;
    // same as GOLDEN_G2 inputs but saltNonce 3 — proves saltNonce shifts the address
    address internal constant GOLDEN_G2_N3 = 0xc0CaD5fACe666FAC49E5EBF191BfD9D1Bf4897B4;

    /// @notice The L1 `Safe` v1.4.1 singleton (the Safe{Wallet} mainnet default). Test-only — using it
    ///         on any chain breaks parity with SafeL2-deployed chains.
    address internal constant SINGLETON_L1 = 0x41675C099F32341bf84BFc5382aF534df5C7461a;

    SafeParityLibHarness internal harness;

    function setUp() public {
        harness = new SafeParityLibHarness();
    }

    // ============================================================================
    // GOLDEN-VECTOR PREDICTION (pure, always runs — carries the correctness guarantee)
    // ============================================================================

    /// @notice predict() reproduces the address the real factory produced for the G1-shape config.
    function test_Predict_MatchesGoldenVector_G1() public pure {
        assertEq(SafeParityLib.predict(_g1GoldenConfig()), GOLDEN_G1, "G1 prediction must match real-factory address");
    }

    /// @notice predict() reproduces the address the real factory produced for the G2-shape config.
    function test_Predict_MatchesGoldenVector_G2() public pure {
        assertEq(SafeParityLib.predict(_g2GoldenConfig()), GOLDEN_G2, "G2 prediction must match real-factory address");
    }

    // ============================================================================
    // CROSS-CHAIN PARITY (pure, always runs — the central property)
    // ============================================================================

    /// @notice The G1 prediction is identical on Base (8453) and Ethereum (1) — and equals the golden
    ///         vector on both (so it is not the vacuous 0==0 of a stub).
    function test_CrossChain_SameAddress_G1() public {
        SafeParityLib.SafeConfig memory cfg = _g1GoldenConfig();

        vm.chainId(1);
        address onEth = SafeParityLib.predict(cfg);

        vm.chainId(8453);
        address onBase = SafeParityLib.predict(cfg);

        assertEq(onEth, onBase, "G1 address must be identical across chains");
        assertEq(onBase, GOLDEN_G1, "G1 cross-chain address must equal the golden vector");
    }

    /// @notice Same for G2.
    function test_CrossChain_SameAddress_G2() public {
        SafeParityLib.SafeConfig memory cfg = _g2GoldenConfig();

        vm.chainId(1);
        address onEth = SafeParityLib.predict(cfg);

        vm.chainId(8453);
        address onBase = SafeParityLib.predict(cfg);

        assertEq(onEth, onBase, "G2 address must be identical across chains");
        assertEq(onBase, GOLDEN_G2, "G2 cross-chain address must equal the golden vector");
    }

    /// @notice Canary: the initializer (hence the salt) must not depend on block.chainid. If anyone
    ///         wires a chain-specific term in, this fails.
    function test_Initializer_NoChainIdDependence() public {
        SafeParityLib.SafeConfig memory cfg = _g1GoldenConfig();

        vm.chainId(1);
        bytes32 h1 = keccak256(SafeParityLib.buildInitializer(cfg));

        vm.chainId(8453);
        bytes32 h2 = keccak256(SafeParityLib.buildInitializer(cfg));

        assertEq(h1, h2, "initializer must not depend on chainId");
    }

    // ============================================================================
    // DETERMINISM-INPUT SENSITIVITY (pure — each input is load-bearing)
    // ============================================================================

    /// @notice A different saltNonce produces a different address (and matches the golden N3 vector).
    function test_DistinctSaltNonce_ProducesDistinctAddress() public pure {
        SafeParityLib.SafeConfig memory n2 = _g2GoldenConfig();
        SafeParityLib.SafeConfig memory n3 = _g2GoldenConfig();
        n3.saltNonce = 3;

        assertEq(SafeParityLib.predict(n3), GOLDEN_G2_N3, "saltNonce 3 must match golden N3 vector");
        assertTrue(SafeParityLib.predict(n2) != SafeParityLib.predict(n3), "different saltNonce must differ");
    }

    /// @notice Using the L1 singleton instead of SafeL2 changes the address (documents the trap).
    function test_DifferentSingleton_ProducesDifferentAddress() public pure {
        SafeParityLib.SafeConfig memory cfg = _g2GoldenConfig();

        address withL2 = SafeParityLib.computeSafeAddress(cfg, SafeParityLib.SINGLETON_L2);
        address withL1 = SafeParityLib.computeSafeAddress(cfg, SINGLETON_L1);

        assertEq(withL2, GOLDEN_G2, "L2 singleton must match golden vector");
        assertEq(withL1, GOLDEN_G2_L1, "L1 singleton must match golden L1 vector");
        assertTrue(withL1 != withL2, "L1 vs L2 singleton must produce different addresses");
    }

    /// @notice Owner ordering is load-bearing — reordering the array changes the address.
    function test_OwnerOrder_ChangesAddress() public pure {
        SafeParityLib.SafeConfig memory a = _g2GoldenConfig();

        SafeParityLib.SafeConfig memory b = _g2GoldenConfig();
        (b.owners[0], b.owners[1]) = (b.owners[1], b.owners[0]); // swap first two owners

        assertTrue(SafeParityLib.predict(a) != SafeParityLib.predict(b), "reordered owners must differ");
    }

    /// @notice The OZ Create2-based computation agrees with an independent hand-written CREATE2 formula.
    function test_OZCreate2_AgreesWithRawFormula() public pure {
        SafeParityLib.SafeConfig memory cfg = _g1GoldenConfig();

        address viaLib = SafeParityLib.computeSafeAddress(cfg, SafeParityLib.SINGLETON_L2);

        bytes32 salt = keccak256(abi.encodePacked(keccak256(SafeParityLib.buildInitializer(cfg)), cfg.saltNonce));
        bytes32 initHash = keccak256(
            abi.encodePacked(SafeParityLib.SAFE_PROXY_CREATION_CODE_1_4_1, uint256(uint160(SafeParityLib.SINGLETON_L2)))
        );
        address viaRaw =
            address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), SafeParityLib.FACTORY, salt, initHash)))));

        assertEq(viaLib, viaRaw, "OZ Create2 must agree with the raw CREATE2 formula");
    }

    /// @notice The initializer is the exact Safe.setup(...) calldata with the fixed (zeroed) fields.
    function test_BuildInitializer_EncodesSetupCorrectly() public pure {
        SafeParityLib.SafeConfig memory cfg = _g1GoldenConfig();

        bytes memory expected = abi.encodeWithSelector(
            ISafe.setup.selector,
            cfg.owners,
            cfg.threshold,
            address(0),
            "",
            SafeParityLib.FALLBACK_HANDLER,
            address(0),
            uint256(0),
            payable(address(0))
        );

        assertEq(SafeParityLib.buildInitializer(cfg), expected, "initializer must equal canonical setup() calldata");
    }

    // ============================================================================
    // VALIDATION (revert tests via the harness)
    // ============================================================================

    function test_Validate_AcceptsValidConfig() public view {
        harness.validate(_g1GoldenConfig(), 5, 3);
        harness.validate(_g2GoldenConfig(), 3, 2);
    }

    function test_RevertWhen_OwnerCountMismatch() public {
        SafeParityLib.SafeConfig memory cfg = _g2GoldenConfig(); // 3 owners
        vm.expectRevert(abi.encodeWithSelector(SafeParityLib.OwnerCountMismatch.selector, 5, 3));
        harness.validate(cfg, 5, 2);
    }

    function test_RevertWhen_ThresholdZero() public {
        SafeParityLib.SafeConfig memory cfg = _g2GoldenConfig();
        cfg.threshold = 0;
        vm.expectRevert(abi.encodeWithSelector(SafeParityLib.InvalidThreshold.selector, 0, 3));
        harness.validate(cfg, 3, 0);
    }

    function test_RevertWhen_ThresholdExceedsOwners() public {
        SafeParityLib.SafeConfig memory cfg = _g2GoldenConfig();
        cfg.threshold = 4;
        vm.expectRevert(abi.encodeWithSelector(SafeParityLib.InvalidThreshold.selector, 4, 3));
        harness.validate(cfg, 3, 4);
    }

    function test_RevertWhen_ZeroOwner() public {
        SafeParityLib.SafeConfig memory cfg = _g2GoldenConfig();
        cfg.owners[1] = address(0);
        vm.expectRevert(SafeParityLib.OwnerZeroAddress.selector);
        harness.validate(cfg, 3, 2);
    }

    function test_RevertWhen_SentinelOwner() public {
        SafeParityLib.SafeConfig memory cfg = _g2GoldenConfig();
        cfg.owners[2] = address(0x1); // SENTINEL_OWNERS
        vm.expectRevert(SafeParityLib.OwnerIsSentinel.selector);
        harness.validate(cfg, 3, 2);
    }

    function test_RevertWhen_DuplicateOwner() public {
        SafeParityLib.SafeConfig memory cfg = _g2GoldenConfig();
        cfg.owners[2] = cfg.owners[0]; // duplicate
        vm.expectRevert(abi.encodeWithSelector(SafeParityLib.DuplicateOwner.selector, cfg.owners[0]));
        harness.validate(cfg, 3, 2);
    }

    // ============================================================================
    // FORK LIVENESS (gated, LOUD skip) — deploy via the REAL factory and assert deployed == predict
    // ============================================================================

    /// @notice Base mainnet: real factory deploys G1/G2 fork configs at exactly predict(); proxy
    ///         creation code still matches the pinned constant.
    function testFork_Liveness_BaseMainnet() public {
        _runLiveness("BASE_RPC");
    }

    /// @notice Base Sepolia: same liveness proof on the testnet RPC that is configured by default.
    function testFork_Liveness_BaseSepolia() public {
        _runLiveness("BASE_SEPOLIA_RPC");
    }

    /// @notice Production parity proof: predict() identical on a Base mainnet fork and an Ethereum
    ///         mainnet fork, AND the real factory deploys to the same address on both.
    function testFork_CrossChain_BaseVsEth() public {
        string memory baseRpc = _tryEnv("BASE_RPC");
        string memory ethRpc = _tryEnv("MAINNET_RPC");
        if (bytes(baseRpc).length == 0 || bytes(ethRpc).length == 0) {
            console2.log("SKIPPED testFork_CrossChain_BaseVsEth: BASE_RPC and/or MAINNET_RPC unset");
            return;
        }

        SafeParityLib.SafeConfig memory cfg = _forkConfig();
        address predicted = SafeParityLib.predict(cfg);

        vm.createSelectFork(baseRpc);
        if (!_safeContractsPresent()) {
            console2.log("SKIPPED testFork_CrossChain_BaseVsEth: Safe 1.4.1 not present on Base fork");
            return;
        }
        address deployedBase = _deploy(cfg);

        vm.createSelectFork(ethRpc);
        if (!_safeContractsPresent()) {
            console2.log("SKIPPED testFork_CrossChain_BaseVsEth: Safe 1.4.1 not present on Eth fork");
            return;
        }
        address deployedEth = _deploy(cfg);

        assertEq(deployedBase, predicted, "Base deploy must equal prediction");
        assertEq(deployedEth, predicted, "Eth deploy must equal prediction");
        assertEq(deployedBase, deployedEth, "Base and Eth must deploy to the identical address");
    }

    // ============================================================================
    // INTERNAL HELPERS
    // ============================================================================

    /// @dev Shared fork-liveness body: fork the given RPC, assert canonical contracts + pinned proxy
    ///      creation code, deploy G1 & G2 fork configs via the real factory, assert deployed ==
    ///      predict() and that owners (in order) + threshold round-trip.
    function _runLiveness(string memory envVar) internal {
        string memory rpc = _tryEnv(envVar);
        if (bytes(rpc).length == 0) {
            console2.log(string.concat("SKIPPED ", envVar, " liveness: env var unset"));
            return;
        }
        vm.createSelectFork(rpc);
        if (!_safeContractsPresent()) {
            console2.log(string.concat("SKIPPED ", envVar, " liveness: Safe 1.4.1 not present on this fork"));
            return;
        }

        // The pinned creation code must still match the live factory.
        assertEq(
            keccak256(ISafeProxyFactory(SafeParityLib.FACTORY).proxyCreationCode()),
            keccak256(SafeParityLib.SAFE_PROXY_CREATION_CODE_1_4_1),
            "live proxyCreationCode must match pinned constant"
        );

        _assertDeployMatches(_forkConfig(), 3); // G1-shape (5 owners, threshold 3)
        _assertDeployMatches(_forkConfigG2(), 2); // G2-shape (3 owners, threshold 2)
    }

    function _assertDeployMatches(SafeParityLib.SafeConfig memory cfg, uint256 expectedThreshold) internal {
        address predicted = SafeParityLib.predict(cfg);
        address deployed = _deploy(cfg);

        assertEq(deployed, predicted, "deployed Safe must equal prediction");
        assertTrue(deployed.code.length > 0, "deployed Safe must have code");

        address[] memory got = ISafe(deployed).getOwners();
        assertEq(got.length, cfg.owners.length, "owner count round-trip");
        for (uint256 i = 0; i < got.length; i++) {
            assertEq(got[i], cfg.owners[i], "owner order round-trip");
        }
        assertEq(ISafe(deployed).getThreshold(), expectedThreshold, "threshold round-trip");
    }

    function _deploy(SafeParityLib.SafeConfig memory cfg) internal returns (address) {
        return ISafeProxyFactory(SafeParityLib.FACTORY)
            .createProxyWithNonce(SafeParityLib.SINGLETON_L2, SafeParityLib.buildInitializer(cfg), cfg.saltNonce);
    }

    function _safeContractsPresent() internal view returns (bool) {
        return SafeParityLib.FACTORY.code.length > 0 && SafeParityLib.SINGLETON_L2.code.length > 0
            && SafeParityLib.FALLBACK_HANDLER.code.length > 0;
    }

    function _tryEnv(string memory key) internal view returns (string memory) {
        try vm.envString(key) returns (string memory v) {
            return v;
        } catch {
            return "";
        }
    }

    // Golden config builders (literals must match the on-chain-derived golden vectors above).
    function _g1GoldenConfig() internal pure returns (SafeParityLib.SafeConfig memory cfg) {
        address[] memory owners = new address[](5);
        owners[0] = 0x1111111111111111111111111111111111111111;
        owners[1] = 0x2222222222222222222222222222222222222222;
        owners[2] = 0x3333333333333333333333333333333333333333;
        owners[3] = 0x4444444444444444444444444444444444444444;
        owners[4] = 0x5555555555555555555555555555555555555555;
        cfg = SafeParityLib.SafeConfig({owners: owners, threshold: 3, saltNonce: 1});
    }

    function _g2GoldenConfig() internal pure returns (SafeParityLib.SafeConfig memory cfg) {
        address[] memory owners = new address[](3);
        owners[0] = 0x1111111111111111111111111111111111111111;
        owners[1] = 0x2222222222222222222222222222222222222222;
        owners[2] = 0x3333333333333333333333333333333333333333;
        cfg = SafeParityLib.SafeConfig({owners: owners, threshold: 2, saltNonce: 2});
    }

    // Fork-deploy configs: unique owners + a high saltNonce so they cannot collide with a real Safe.
    function _forkConfig() internal returns (SafeParityLib.SafeConfig memory cfg) {
        address[] memory owners = new address[](5);
        owners[0] = makeAddr("g1-fork-owner-1");
        owners[1] = makeAddr("g1-fork-owner-2");
        owners[2] = makeAddr("g1-fork-owner-3");
        owners[3] = makeAddr("g1-fork-owner-4");
        owners[4] = makeAddr("g1-fork-owner-5");
        cfg =
            SafeParityLib.SafeConfig({owners: owners, threshold: 3, saltNonce: uint256(keccak256("ocl:safe:fork:g1"))});
    }

    function _forkConfigG2() internal returns (SafeParityLib.SafeConfig memory cfg) {
        address[] memory owners = new address[](3);
        owners[0] = makeAddr("g2-fork-owner-1");
        owners[1] = makeAddr("g2-fork-owner-2");
        owners[2] = makeAddr("g2-fork-owner-3");
        cfg =
            SafeParityLib.SafeConfig({owners: owners, threshold: 2, saltNonce: uint256(keccak256("ocl:safe:fork:g2"))});
    }
}
