// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {console2} from "forge-std-1.12.0/src/console2.sol";

import {Create2Lib} from "src/utils/Create2Lib.sol";
import {Create2DeployLib} from "script/lib/Create2DeployLib.sol";
import {OnChainLabFactory} from "src/factory/OnChainLabFactory.sol";
import {OclDerivationConfig} from "src/core/OclDerivationConfig.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";
import {DETERMINISTIC_CREATE2_DEPLOYER} from "src/types/Constants.sol";

import {ERC7484Registry} from "src/ERC7484Registry/ERC7484Registry.sol";
import {RootValidator} from "src/modules/validator/RootValidator.sol";
import {LabNFT} from "src/NFT/LabNFT.sol";
import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {OdfCoAttestVerifier} from "src/identity/OdfCoAttestVerifier.sol";
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";

/// @notice Wrapper to expose Create2DeployLib.deployAll via external call for revert testing.
contract DeployAllCaller {
    function deployAll(Create2DeployLib.DeployParams memory params)
        external
        returns (Create2DeployLib.DeployResult memory)
    {
        return Create2DeployLib.deployAll(params);
    }
}

/// @title CrossChainDeterminismTest
/// @notice Validates that the full OnChainLab stack produces identical addresses
///         across different chain IDs when deployed via CREATE2 with identical params.
contract CrossChainDeterminismTest is Test {
    // Nick's factory runtime bytecode
    bytes constant DEPLOYER_CODE =
        hex"7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffe03601600081602082378035828234f58015156039578182fd5b8082525050506014600cf3";

    Create2DeployLib.DeployParams internal defaultParams;

    function setUp() public {
        // Fork Sepolia to get EntryPoint and ERC6551Registry with real code.
        vm.createSelectFork(vm.envString("SEPOLIA_RPC"), 9628905);

        // Etch the CREATE2 deployer at its canonical address.
        vm.etch(DETERMINISTIC_CREATE2_DEPLOYER, DEPLOYER_CODE);

        // Deterministic test addresses — same on every chain by construction.
        defaultParams = Create2DeployLib.DeployParams({
            erc6551Registry: 0x000000006551c19487814612e58FE06813775758,
            entryPoint: 0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108,
            labNftAdmin: makeAddr("labNftAdmin"),
            factoryConfigurator: makeAddr("factoryConfigurator"),
            moleculeRegistryAttestor: makeAddr("moleculeRegistryAttestor"),
            beaconOwner: makeAddr("beaconOwner"),
            derivationConfigOwner: makeAddr("derivationConfigOwner"),
            didRegistryAdmin: makeAddr("didRegistryAdmin"),
            didRegistryRelayer: makeAddr("didRegistryRelayer"),
            didVerifierAdmin: makeAddr("didVerifierAdmin"),
            kamuAttester: makeAddr("kamuAttester"),
            moleculeAttester: makeAddr("moleculeAttester")
        });
    }

    /// @notice All infrastructure addresses are identical when deployed on chainId 1 vs chainId 42161.
    function test_FullStackDeterminism_AcrossChainIds() public {
        // --- Deploy on chain 1 ---
        uint256 snapshot1 = vm.snapshotState();
        vm.chainId(1);
        Create2DeployLib.DeployResult memory result1 = Create2DeployLib.deployAll(defaultParams);

        // --- Revert and deploy on chain 42161 ---
        vm.revertToState(snapshot1);
        vm.chainId(42161);
        // Re-etch deployer since state was reverted.
        vm.etch(DETERMINISTIC_CREATE2_DEPLOYER, DEPLOYER_CODE);
        Create2DeployLib.DeployResult memory result2 = Create2DeployLib.deployAll(defaultParams);

        // --- Assert all addresses match ---
        assertEq(result1.erc7484Registry, result2.erc7484Registry, "erc7484Registry mismatch");
        assertEq(result1.rootValidator, result2.rootValidator, "rootValidator mismatch");
        assertEq(result1.labNftImpl, result2.labNftImpl, "labNftImpl mismatch");
        assertEq(result1.labNftProxy, result2.labNftProxy, "labNftProxy mismatch");
        assertEq(result1.factory, result2.factory, "factory mismatch");
        assertEq(result1.implementation, result2.implementation, "implementation mismatch");
        assertEq(result1.beacon, result2.beacon, "beacon mismatch");
        assertEq(result1.router, result2.router, "router mismatch");
        assertEq(result1.oclDerivationConfig, result2.oclDerivationConfig, "oclDerivationConfig mismatch");
        assertEq(result1.didRegistryImpl, result2.didRegistryImpl, "didRegistryImpl mismatch");
        assertEq(result1.didRegistryProxy, result2.didRegistryProxy, "didRegistryProxy mismatch");
        assertEq(result1.odfVerifier, result2.odfVerifier, "odfVerifier mismatch");
    }

    /// @notice TBA for tokenId N is the same on both chains.
    function test_TbaAddressDeterminism_AcrossChainIds() public {
        // --- Deploy on chain 1 ---
        uint256 snapshot1 = vm.snapshotState();
        vm.chainId(1);
        Create2DeployLib.DeployResult memory result1 = Create2DeployLib.deployAll(defaultParams);
        _wireStack(result1);
        address tba1 = OnChainLabFactory(result1.factory).accountOfToken(0);

        // --- Revert and deploy on chain 42161 ---
        vm.revertToState(snapshot1);
        vm.chainId(42161);
        vm.etch(DETERMINISTIC_CREATE2_DEPLOYER, DEPLOYER_CODE);
        Create2DeployLib.DeployResult memory result2 = Create2DeployLib.deployAll(defaultParams);
        _wireStack(result2);
        address tba2 = OnChainLabFactory(result2.factory).accountOfToken(0);

        assertEq(tba1, tba2, "TBA address must be identical across chains");
    }

    /// @notice OclId derived from deterministic TBA is identical.
    function test_OclIdDeterminism_AcrossChainIds() public {
        // --- Deploy on chain 1 ---
        uint256 snapshot1 = vm.snapshotState();
        vm.chainId(1);
        Create2DeployLib.DeployResult memory result1 = Create2DeployLib.deployAll(defaultParams);
        _wireStack(result1);
        address tba1 = OnChainLabFactory(result1.factory).accountOfToken(0);
        bytes32 oclId1 = OclIdLib.deriveEvmOclId(tba1, 0);

        // --- Revert and deploy on chain 42161 ---
        vm.revertToState(snapshot1);
        vm.chainId(42161);
        vm.etch(DETERMINISTIC_CREATE2_DEPLOYER, DEPLOYER_CODE);
        Create2DeployLib.DeployResult memory result2 = Create2DeployLib.deployAll(defaultParams);
        _wireStack(result2);
        address tba2 = OnChainLabFactory(result2.factory).accountOfToken(0);
        bytes32 oclId2 = OclIdLib.deriveEvmOclId(tba2, 0);

        assertEq(oclId1, oclId2, "OclId must be identical across chains");
    }

    /// @notice Factory internal CREATE addresses (impl, beacon, router) are deterministic
    ///         when the factory address is fixed.
    function test_FactoryInternalCreates_Deterministic() public {
        Create2DeployLib.DeployResult memory result = Create2DeployLib.deployAll(defaultParams);
        OnChainLabFactory factory = OnChainLabFactory(result.factory);

        // Verify internal addresses are derived from factory address + nonces.
        address expectedImpl = vm.computeCreateAddress(result.factory, 1);
        address expectedBeacon = vm.computeCreateAddress(result.factory, 2);
        address expectedRouter = vm.computeCreateAddress(result.factory, 3);

        assertEq(factory.IMPLEMENTATION(), expectedImpl, "implementation must be at factory nonce 1");
        assertEq(factory.BEACON(), expectedBeacon, "beacon must be at factory nonce 2");
        assertEq(factory.ROUTER(), expectedRouter, "router must be at factory nonce 3");
    }

    /// @notice Changing constructor args produces different addresses (creation code safety check).
    function test_DifferentCreationCode_DifferentAddresses() public {
        // Deploy with default params.
        Create2DeployLib.DeployResult memory result1 = Create2DeployLib.deployAll(defaultParams);

        // Change a param (different labNftAdmin = different LabNFT proxy initcode = different address).
        Create2DeployLib.DeployParams memory altParams = defaultParams;
        altParams.labNftAdmin = makeAddr("altLabNftAdmin");

        uint256 snap = vm.snapshotState();
        vm.revertToState(snap);
        vm.etch(DETERMINISTIC_CREATE2_DEPLOYER, DEPLOYER_CODE);
        Create2DeployLib.DeployResult memory result2 = Create2DeployLib.deployAll(altParams);

        // The LabNFT proxy must differ (its initcode includes labNftAdmin).
        assertTrue(
            result1.labNftProxy != result2.labNftProxy, "different labNftAdmin must produce different labNftProxy"
        );
        // The factory must also differ (its initcode includes labNftProxy).
        assertTrue(result1.factory != result2.factory, "different labNftProxy must produce different factory");
    }

    /// @notice Same creation code with different salts produces different addresses.
    function test_DifferentSalt_DifferentAddresses() public {
        bytes memory code = type(ERC7484Registry).creationCode;

        address a = Create2Lib.deploy(keccak256("test:salt:alpha"), code);

        uint256 snap = vm.snapshotState();
        vm.revertToState(snap);
        vm.etch(DETERMINISTIC_CREATE2_DEPLOYER, DEPLOYER_CODE);

        address b = Create2Lib.deploy(keccak256("test:salt:beta"), code);

        assertTrue(a != b, "different salts with same creation code must produce different addresses");
    }

    /// @notice LabNFT proxy creation code does not depend on block.chainid.
    function test_LabNftProxyInitData_ChainAgnostic() public {
        address labNftImpl = Create2Lib.computeAddress(Create2DeployLib.SALT_LAB_NFT_IMPL, type(LabNFT).creationCode);

        vm.chainId(1);
        bytes memory code1 = abi.encodePacked(
            type(ERC1967Proxy).creationCode,
            abi.encode(labNftImpl, abi.encodeCall(LabNFT.initialize, (defaultParams.labNftAdmin)))
        );

        vm.chainId(42161);
        bytes memory code2 = abi.encodePacked(
            type(ERC1967Proxy).creationCode,
            abi.encode(labNftImpl, abi.encodeCall(LabNFT.initialize, (defaultParams.labNftAdmin)))
        );

        assertEq(keccak256(code1), keccak256(code2), "LabNFT proxy creation code must not depend on chainId");
    }

    /// @notice Deployment reverts with Create2DeployerNotFound when deployer has no code.
    function test_RevertWhen_Create2DeployerMissing() public {
        DeployAllCaller caller = new DeployAllCaller();
        vm.etch(DETERMINISTIC_CREATE2_DEPLOYER, "");
        vm.expectRevert(Create2Lib.Create2DeployerNotFound.selector);
        caller.deployAll(defaultParams);
    }

    // =========================================================================
    // FORK-VS-LOCAL SANITY TESTS (Tier 2, always runs with SEPOLIA_RPC)
    // =========================================================================

    /// @notice Full stack on Sepolia fork matches computeAddress predictions.
    function testFork_DeterministicAddresses_SepoliaVsComputed() public {
        Create2DeployLib.DeployResult memory result = Create2DeployLib.deployAll(defaultParams);

        // --- Verify code exists at all deployed addresses ---
        assertTrue(result.erc7484Registry.code.length > 0, "erc7484Registry must have code");
        assertTrue(result.rootValidator.code.length > 0, "rootValidator must have code");
        assertTrue(result.labNftImpl.code.length > 0, "labNftImpl must have code");
        assertTrue(result.labNftProxy.code.length > 0, "labNftProxy must have code");
        assertTrue(result.factory.code.length > 0, "factory must have code");
        assertTrue(result.implementation.code.length > 0, "implementation must have code");
        assertTrue(result.beacon.code.length > 0, "beacon must have code");
        assertTrue(result.router.code.length > 0, "router must have code");
        assertTrue(result.oclDerivationConfig.code.length > 0, "oclDerivationConfig must have code");
        assertTrue(result.didRegistryImpl.code.length > 0, "didRegistryImpl must have code");
        assertTrue(result.didRegistryProxy.code.length > 0, "didRegistryProxy must have code");
        assertTrue(result.odfVerifier.code.length > 0, "odfVerifier must have code");

        // --- Verify deployed addresses match computeAddress predictions ---
        // No-arg contracts: predicted from bare creation code + salt.
        assertEq(
            result.erc7484Registry,
            Create2Lib.computeAddress(Create2DeployLib.SALT_ERC7484_REGISTRY, type(ERC7484Registry).creationCode),
            "erc7484Registry address vs computed"
        );
        assertEq(
            result.rootValidator,
            Create2Lib.computeAddress(Create2DeployLib.SALT_ROOT_VALIDATOR, type(RootValidator).creationCode),
            "rootValidator address vs computed"
        );
        assertEq(
            result.labNftImpl,
            Create2Lib.computeAddress(Create2DeployLib.SALT_LAB_NFT_IMPL, type(LabNFT).creationCode),
            "labNftImpl address vs computed"
        );
        assertEq(
            result.didRegistryImpl,
            Create2Lib.computeAddress(
                Create2DeployLib.SALT_DID_REGISTRY_IMPL, type(MoleculeOclDidRegistry).creationCode
            ),
            "didRegistryImpl address vs computed"
        );

        // Contracts with constructor args: reconstruct exact creation code used in deploy.
        bytes memory labNftProxyCode = abi.encodePacked(
            type(ERC1967Proxy).creationCode,
            abi.encode(result.labNftImpl, abi.encodeCall(LabNFT.initialize, (defaultParams.labNftAdmin)))
        );
        assertEq(
            result.labNftProxy,
            Create2Lib.computeAddress(Create2DeployLib.SALT_LAB_NFT_PROXY, labNftProxyCode),
            "labNftProxy address vs computed"
        );

        bytes memory factoryCode = abi.encodePacked(
            type(OnChainLabFactory).creationCode,
            abi.encode(
                defaultParams.erc6551Registry,
                result.erc7484Registry,
                result.labNftProxy,
                defaultParams.moleculeRegistryAttestor,
                defaultParams.entryPoint,
                result.rootValidator,
                defaultParams.beaconOwner,
                defaultParams.factoryConfigurator
            )
        );
        assertEq(
            result.factory,
            Create2Lib.computeAddress(Create2DeployLib.SALT_FACTORY, factoryCode),
            "factory address vs computed"
        );

        bytes memory derivationConfigCode = abi.encodePacked(
            type(OclDerivationConfig).creationCode,
            abi.encode(
                defaultParams.erc6551Registry, result.router, result.labNftProxy, defaultParams.derivationConfigOwner
            )
        );
        assertEq(
            result.oclDerivationConfig,
            Create2Lib.computeAddress(Create2DeployLib.SALT_DERIVATION_CONFIG, derivationConfigCode),
            "oclDerivationConfig address vs computed"
        );

        bytes memory didRegistryProxyCode = abi.encodePacked(
            type(ERC1967Proxy).creationCode,
            abi.encode(
                result.didRegistryImpl,
                abi.encodeCall(
                    MoleculeOclDidRegistry.initialize,
                    (defaultParams.didRegistryAdmin, defaultParams.didRegistryRelayer)
                )
            )
        );
        assertEq(
            result.didRegistryProxy,
            Create2Lib.computeAddress(Create2DeployLib.SALT_DID_REGISTRY_PROXY, didRegistryProxyCode),
            "didRegistryProxy address vs computed"
        );

        bytes memory odfVerifierCode = abi.encodePacked(
            type(OdfCoAttestVerifier).creationCode,
            abi.encode(defaultParams.kamuAttester, defaultParams.moleculeAttester, defaultParams.didVerifierAdmin)
        );
        assertEq(
            result.odfVerifier,
            Create2Lib.computeAddress(Create2DeployLib.SALT_ODF_VERIFIER, odfVerifierCode),
            "odfVerifier address vs computed"
        );
    }

    /// @notice CREATE2 singleton deployer has code on Sepolia.
    function testFork_Create2DeployerExists_Sepolia() public view {
        assertTrue(DETERMINISTIC_CREATE2_DEPLOYER.code.length > 0, "CREATE2 deployer must have code on Sepolia fork");
    }

    /// @notice EntryPoint and ERC6551Registry have code at expected addresses on Sepolia.
    function testFork_ExternalSingletons_HaveCode_Sepolia() public view {
        assertTrue(defaultParams.entryPoint.code.length > 0, "EntryPoint must have code on Sepolia");
        assertTrue(defaultParams.erc6551Registry.code.length > 0, "ERC6551Registry must have code on Sepolia");
    }

    // =========================================================================
    // FORK-VS-FORK CROSS-CHAIN TESTS (Tier 2, gated by optional env vars)
    // =========================================================================

    /// @notice Pre-prod gate: full stack addresses identical on Sepolia vs Base Sepolia.
    /// @dev Does NOT etch the CREATE2 deployer — validates real per-chain singleton availability.
    function testFork_DeterministicAddresses_SepoliaVsBaseSepolia() public {
        string memory baseRpc;
        try vm.envString("BASE_SEPOLIA_RPC") returns (string memory rpc) {
            baseRpc = rpc;
        } catch {
            return; // env var not set, skip test
        }

        // Deploy on current Sepolia fork (deployer etched in setUp for Tier 1 — re-verify real).
        // Sepolia fork was selected in setUp; deployer was etched there for unit tests.
        // Re-select fork to get clean state without etch.
        vm.createSelectFork(vm.envString("SEPOLIA_RPC"), 9628905);
        require(
            DETERMINISTIC_CREATE2_DEPLOYER.code.length > 0, "CREATE2 deployer missing on Sepolia - cannot run Tier 2"
        );
        Create2DeployLib.DeployResult memory sepoliaResult = Create2DeployLib.deployAll(defaultParams);

        // Switch to Base Sepolia fork — no etch, validate real singleton.
        vm.createSelectFork(baseRpc);
        require(DETERMINISTIC_CREATE2_DEPLOYER.code.length > 0, "CREATE2 deployer missing on Base Sepolia");
        Create2DeployLib.DeployResult memory baseResult = Create2DeployLib.deployAll(defaultParams);

        _assertResultsMatch(sepoliaResult, baseResult, "Sepolia vs Base Sepolia");
    }

    /// @notice Production proof: full stack addresses identical on Mainnet vs Base.
    /// @dev Does NOT etch the CREATE2 deployer — validates real per-chain singleton availability.
    function testFork_DeterministicAddresses_MainnetVsBase() public {
        string memory mainnetRpc;
        string memory baseRpc;
        try vm.envString("MAINNET_RPC") returns (string memory rpc) {
            mainnetRpc = rpc;
        } catch {
            return; // env var not set, skip test
        }
        try vm.envString("BASE_RPC") returns (string memory rpc) {
            baseRpc = rpc;
        } catch {
            return; // env var not set, skip test
        }

        // Deploy on Mainnet fork — no etch, validate real singleton.
        vm.createSelectFork(mainnetRpc);
        require(DETERMINISTIC_CREATE2_DEPLOYER.code.length > 0, "CREATE2 deployer missing on Mainnet");
        Create2DeployLib.DeployResult memory mainnetResult = Create2DeployLib.deployAll(defaultParams);

        // Deploy on Base fork — no etch, validate real singleton.
        vm.createSelectFork(baseRpc);
        require(DETERMINISTIC_CREATE2_DEPLOYER.code.length > 0, "CREATE2 deployer missing on Base");
        Create2DeployLib.DeployResult memory baseResult = Create2DeployLib.deployAll(defaultParams);

        _assertResultsMatch(mainnetResult, baseResult, "Mainnet vs Base");
    }

    // =========================================================================
    // INTERNAL HELPERS
    // =========================================================================

    /// @notice Wires the deployment stack (setFactory, setDerivationConfig, etc.)
    function _wireStack(Create2DeployLib.DeployResult memory result) internal {
        OclDerivationConfig config = OclDerivationConfig(result.oclDerivationConfig);
        OnChainLabFactory factory = OnChainLabFactory(result.factory);

        vm.startPrank(defaultParams.derivationConfigOwner);
        if (config.factory() == address(0)) {
            config.setFactory(result.factory);
        }
        vm.stopPrank();

        vm.startPrank(defaultParams.labNftAdmin);
        // LabNFT proxy admin sets derivation config.
        (bool success,) =
            result.labNftProxy.call(abi.encodeWithSignature("setDerivationConfig(address)", result.oclDerivationConfig));
        require(success, "setDerivationConfig on LabNFT failed");
        vm.stopPrank();

        vm.startPrank(defaultParams.factoryConfigurator);
        if (address(factory.derivationConfig()) == address(0)) {
            factory.setDerivationConfig(result.oclDerivationConfig);
        }
        vm.stopPrank();
    }

    /// @notice Asserts that two DeployResult structs are byte-identical.
    function _assertResultsMatch(
        Create2DeployLib.DeployResult memory a,
        Create2DeployLib.DeployResult memory b,
        string memory label
    ) internal pure {
        assertEq(a.erc7484Registry, b.erc7484Registry, string.concat(label, ": erc7484Registry mismatch"));
        assertEq(a.rootValidator, b.rootValidator, string.concat(label, ": rootValidator mismatch"));
        assertEq(a.labNftImpl, b.labNftImpl, string.concat(label, ": labNftImpl mismatch"));
        assertEq(a.labNftProxy, b.labNftProxy, string.concat(label, ": labNftProxy mismatch"));
        assertEq(a.factory, b.factory, string.concat(label, ": factory mismatch"));
        assertEq(a.implementation, b.implementation, string.concat(label, ": implementation mismatch"));
        assertEq(a.beacon, b.beacon, string.concat(label, ": beacon mismatch"));
        assertEq(a.router, b.router, string.concat(label, ": router mismatch"));
        assertEq(a.oclDerivationConfig, b.oclDerivationConfig, string.concat(label, ": oclDerivationConfig mismatch"));
        assertEq(a.didRegistryImpl, b.didRegistryImpl, string.concat(label, ": didRegistryImpl mismatch"));
        assertEq(a.didRegistryProxy, b.didRegistryProxy, string.concat(label, ": didRegistryProxy mismatch"));
        assertEq(a.odfVerifier, b.odfVerifier, string.concat(label, ": odfVerifier mismatch"));
    }
}
