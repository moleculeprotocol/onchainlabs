// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {Vm, VmSafe} from "forge-std-1.12.0/src/Vm.sol";
import {console2} from "forge-std-1.12.0/src/console2.sol";

import {OnChainLab} from "src/OnChainLab.sol";
import {ERC6551Registry} from "src/core/ERC6551Registry.sol";
import {LabNFT} from "src/NFT/LabNFT.sol";
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";
import {MockCallContract} from "../mock/MockCallContract.sol";
import {MockExecutor} from "../mock/MockExecutor.sol";
import {IEntryPoint} from "src/interfaces/IEntryPoint.sol";
import {RootValidator} from "src/modules/validator/RootValidator.sol";
import {IValidator} from "src/interfaces/IERC7579Modules.sol";
import {ValidationId, ValidationData, CallerPolicy} from "src/types/Types.sol";
import {PackedUserOperation} from "src/interfaces/PackedUserOperation.sol";
import {OnChainLabFactory} from "src/factory/OnChainLabFactory.sol";
import {OnChainLabRouter} from "src/core/OnChainLabRouter.sol";
import {OnChainLabBeacon} from "src/core/OnChainLabBeacon.sol";
import {OclDerivationConfig} from "src/core/OclDerivationConfig.sol";
import {ERC1271_MAGICVALUE, ERC1271_INVALID, MODULE_TYPE_EXECUTOR, MODULE_TYPE_FALLBACK} from "src/types/Constants.sol";
import {ExecMode, CallType} from "src/types/Types.sol";
import {CALLTYPE_SINGLE, CALLTYPE_DELEGATECALL} from "src/types/Constants.sol";
import {InstallExecutorData, InstallFallbackData} from "src/types/Structs.sol";
import {ExecutorManager} from "src/core/ExecutorManager.sol";
import {SelectorManager} from "src/core/SelectorManager.sol";
import {ValidationManager} from "src/core/ValidationManager.sol";
import {IERC7579Account} from "src/interfaces/IERC7579Account.sol";
import {ExecLib} from "src/utils/ExecLib.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";
import {MockFallback} from "../mock/MockFallback.sol";
import {IERC7484Registry} from "src/interfaces/IERC7484Registry.sol";
import {ERC7484Registry} from "src/ERC7484Registry/ERC7484Registry.sol";

/// @title OnChainLabTestSetup
/// @notice Abstract fixture-only base for OnChainLab tests.
///         Contains state variables, setUp(), and helper functions — no test_* functions.
///         Inherit this directly when you need the deployed stack without inheriting unrelated tests.
///         For the full shared test suite, inherit OnChainLabTestBase instead.
abstract contract OnChainLabTestSetup is Test {
    OnChainLab public onChainLabImplementation;
    ERC6551Registry public erc6551Registry;
    IERC7484Registry public erc7484registry;
    LabNFT public labNft;
    IEntryPoint public entryPoint;
    IValidator public rootValidator;
    MockCallContract public mockCallContract;
    MockExecutor public mockExecutor;
    MockFallback public mockFallback;
    MockFallback public mockFallback2;
    address public accountProxy; //<-- this is the OnChainLab address

    // Upgrade infrastructure shared by all accounts in the suite.
    OnChainLabFactory public onChainLabFactory;
    OnChainLabRouter public onChainLabRouter;
    OnChainLabBeacon public onChainLabBeacon;
    OclDerivationConfig public oclDerivationConfig;

    address public deployer;
    address public user1;
    uint256 public user1PrivateKey;
    address public bundler;
    address public moleculeRegistryAttestor;

    uint256 public sepoliaFork;

    function setUp() public virtual {
        // We need the fork to be created before the entrypoint is deployed.
        sepoliaFork = vm.createFork(vm.envString("SEPOLIA_RPC"), 9628905);
        vm.selectFork(sepoliaFork);

        entryPoint = IEntryPoint(payable(0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108));

        assertTrue(address(entryPoint).code.length > 0);

        deployer = makeAddr("Deployer");
        (user1, user1PrivateKey) = makeAddrAndKey("User1");
        bundler = makeAddr("Bundler");
        moleculeRegistryAttestor = makeAddr("MoleculeRegistryAttestor");

        vm.startPrank(deployer);
        LabNFT labNftImpl = new LabNFT();
        ERC1967Proxy labNftProxy = new ERC1967Proxy(address(labNftImpl), abi.encodeCall(LabNFT.initialize, (deployer)));
        labNft = LabNFT(address(labNftProxy));
        erc6551Registry = new ERC6551Registry();
        erc7484registry = new ERC7484Registry();
        rootValidator = new RootValidator();
        _deployFactory();
        mockCallContract = new MockCallContract();
        mockExecutor = new MockExecutor();
        mockFallback = new MockFallback();
        mockFallback2 = new MockFallback();

        vm.stopPrank();
    }

    /// @notice Virtual method to create an account - can be overridden by subclasses.
    /// @dev Default implementation uses the factory path (router+beacon account flow).
    /// @param salt The salt for CREATE2 deployment
    /// @param tokenId The token ID to bind the account to
    /// @return The address of the created account
    function _createAccount(bytes32 salt, uint256 tokenId) internal virtual returns (address) {
        salt; // silence unused param to preserve helper compatibility in existing tests
        // Factory account creation is owner-gated.
        // If no prank is active, impersonate token owner for this call.
        address tokenOwner = labNft.ownerOf(tokenId);
        (VmSafe.CallerMode callerMode,,) = vm.readCallers();
        if (callerMode == VmSafe.CallerMode.None) {
            vm.prank(tokenOwner);
        }
        return onChainLabFactory.createAccount(tokenId);
    }

    /// @notice Virtual method to re-run initialization checks on the canonical account for a tokenId.
    /// @dev The factory create flow already initializes accounts, but this hook is useful for
    ///      idempotency-focused tests.
    /// @param tokenId The LabNFT tokenId whose canonical account should be initialized.
    function _initializeAccount(uint256 tokenId) internal virtual {
        onChainLabFactory.initializeAccount(tokenId);
    }

    /// @notice Helper method to create and optionally re-run initialization checks.
    /// @param salt The salt for CREATE2 deployment
    /// @param tokenId The token ID to bind the account to
    /// @param shouldInitialize Whether to call the idempotent initialize hook after creation
    /// @return The address of the created account
    function _createAndInitializeAccount(bytes32 salt, uint256 tokenId, bool shouldInitialize)
        internal
        returns (address)
    {
        address account = _createAccount(salt, tokenId);
        if (shouldInitialize) {
            _initializeAccount(tokenId);
        }
        return account;
    }

    /// @notice Helper to mint a LabNFT and create its bound account in one transaction.
    /// @dev This uses the factory's mintAndCreateAccount flow and returns the minted tokenId.
    /// @param to The address to mint the LabNFT to.
    /// @param salt The salt for CREATE2 deployment.
    /// @return account The created or existing account address.
    /// @return tokenId The tokenId that was minted and bound to the account.
    function _mintAndCreateAccount(address to, bytes32 salt) internal returns (address account, uint256 tokenId) {
        salt; // silence unused param to preserve helper compatibility in existing tests
        // Call the factory helper so minting and account creation are atomic for the caller.
        (account, tokenId) = onChainLabFactory.mintAndCreateAccount(to);
    }

    /// @notice Attests a module in the ERC7484 registry using the trusted attester.
    /// @dev Mirrors the production flow where the account trusts `moleculeRegistryAttestor`.
    function _attestModule(address module, uint256 moduleType) internal {
        vm.prank(moleculeRegistryAttestor);
        // Use the concrete registry type for attest(), which is not in the ERC-7484 interface.
        ERC7484Registry(address(erc7484registry)).attest(module, moduleType, 0, bytes(""));
    }

    /// @notice Attests a module with an explicit expiration time.
    /// @dev Lets tests exercise expiry behavior without duplicating attest logic.
    function _attestModuleWithExpiry(address module, uint256 moduleType, uint48 expirationTime) internal {
        vm.prank(moleculeRegistryAttestor);
        // Use the concrete registry type for attest(), which is not in the ERC-7484 interface.
        ERC7484Registry(address(erc7484registry)).attest(module, moduleType, expirationTime, bytes(""));
    }

    /// @notice Revokes a module attestation from the trusted attester.
    /// @dev Mirrors the production revocation flow for registry approvals.
    function _revokeModule(address module) internal {
        vm.prank(moleculeRegistryAttestor);
        // Use the concrete registry type for revoke(), which is not in the ERC-7484 interface.
        ERC7484Registry(address(erc7484registry)).revoke(module);
    }

    /// @notice Helper to deploy the factory and implementation for tests.
    /// @dev The factory also deploys the router and beacon used by all accounts in the suite.
    function _deployFactory() internal virtual {
        onChainLabFactory = new OnChainLabFactory(
            address(erc6551Registry),
            address(erc7484registry),
            address(labNft),
            moleculeRegistryAttestor,
            address(entryPoint),
            address(rootValidator),
            deployer,
            deployer
        );
        onChainLabBeacon = OnChainLabBeacon(onChainLabFactory.BEACON());
        onChainLabRouter = OnChainLabRouter(payable(onChainLabFactory.ROUTER()));
        onChainLabImplementation = OnChainLab(payable(onChainLabFactory.IMPLEMENTATION()));
        oclDerivationConfig =
            new OclDerivationConfig(address(erc6551Registry), address(onChainLabRouter), address(labNft), deployer);
        oclDerivationConfig.setFactory(address(onChainLabFactory));
        labNft.setDerivationConfig(address(oclDerivationConfig));
        onChainLabFactory.setDerivationConfig(address(oclDerivationConfig));
        // Zero the mint fee so downstream tests (stack integration, invariants, gas, router) can mint
        // without threading fee payments through every call site. Fee-specific behavior lives in
        // LabNFT.t.sol where the default non-zero fee is exercised directly.
        labNft.setMintFee(0);
    }

    /// @notice Helper to create a PackedUserOperation struct
    /// @dev Reduces stack depth by extracting userOp creation
    function _createUserOp(
        address sender,
        uint256 nonce,
        bytes memory callData,
        bytes32 accountGasLimits,
        bytes32 gasFees
    ) internal pure returns (PackedUserOperation memory) {
        return PackedUserOperation({
            sender: sender,
            nonce: nonce,
            initCode: bytes(""),
            callData: callData,
            accountGasLimits: accountGasLimits,
            preVerificationGas: 50000,
            gasFees: gasFees,
            paymasterAndData: "",
            signature: bytes("")
        });
    }

    /// @notice Assert that a specific UserOperation succeeded by inspecting emitted logs.
    /// @param userOpHash The hash of the UserOperation to validate.
    function _assertUserOpSucceeded(bytes32 userOpHash) internal {
        Vm.Log[] memory logs = vm.getRecordedLogs(); // Fetch all logs recorded since vm.recordLogs().
        bytes32 userOpEventSig = // Compute the event signature hash for UserOperationEvent.
            keccak256("UserOperationEvent(bytes32,address,address,uint256,bool,uint256,uint256)");
        bool foundUserOpEvent = false; // Track whether the matching event was found.
        bool opSuccess = false; // Track whether the matched event indicates success.

        // Iterate through all recorded logs.
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length == 0) {
                // Skip logs without topics (not events).
                continue; // Continue to the next log entry.
            }

            if (logs[i].topics[0] != userOpEventSig) {
                // Ensure this log is UserOperationEvent.
                continue; // Continue if the event signature does not match.
            }

            if (logs[i].topics.length < 2 || logs[i].topics[1] != userOpHash) {
                // Match the userOpHash.
                continue; // Continue if the hash does not match.
            }

            // Decode the non-indexed fields: nonce, success, actualGasCost, actualGasUsed.
            (, opSuccess,,) = abi.decode(logs[i].data, (uint256, bool, uint256, uint256));
            foundUserOpEvent = true; // Mark that the matching event was found.
            break; // Stop once we locate the correct event.
        }

        assertTrue(foundUserOpEvent, "UserOperationEvent not found"); // Ensure the event exists.
        assertTrue(opSuccess, "UserOperation should succeed"); // Ensure the UserOp succeeded.
    }

    /// @notice Assert that a specific UserOperation failed by inspecting emitted logs.
    /// @param userOpHash The hash of the UserOperation to validate.
    function _assertUserOpFailed(bytes32 userOpHash) internal {
        Vm.Log[] memory logs = vm.getRecordedLogs(); // Fetch all logs recorded since vm.recordLogs().
        bytes32 userOpEventSig = // Compute the event signature hash for UserOperationEvent.
            keccak256("UserOperationEvent(bytes32,address,address,uint256,bool,uint256,uint256)");
        bool foundUserOpEvent = false; // Track whether the matching event was found.
        bool opSuccess = true; // Track whether the matched event indicates success.

        // Iterate through all recorded logs.
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length == 0) {
                // Skip logs without topics (not events).
                continue; // Continue to the next log entry.
            }

            if (logs[i].topics[0] != userOpEventSig) {
                // Ensure this log is UserOperationEvent.
                continue; // Continue if the event signature does not match.
            }

            if (logs[i].topics.length < 2 || logs[i].topics[1] != userOpHash) {
                // Match the userOpHash.
                continue; // Continue if the hash does not match.
            }

            // Decode the non-indexed fields: nonce, success, actualGasCost, actualGasUsed.
            (, opSuccess,,) = abi.decode(logs[i].data, (uint256, bool, uint256, uint256));
            foundUserOpEvent = true; // Mark that the matching event was found.
            break; // Stop once we locate the correct event.
        }

        assertTrue(foundUserOpEvent, "UserOperationEvent not found"); // Ensure the event exists.
        assertTrue(!opSuccess, "UserOperation should fail"); // Ensure the UserOp failed.
    }

    /// @notice Assert that the account emitted a module lifecycle event with expected payload.
    function _assertModuleLifecycleEvent(bytes32 eventSig, uint256 expectedModuleType, address expectedModule)
        internal
    {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool found;

        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != accountProxy || logs[i].topics.length == 0) {
                continue;
            }
            if (logs[i].topics[0] != eventSig) {
                continue;
            }
            (uint256 moduleType, address module) = abi.decode(logs[i].data, (uint256, address));
            assertEq(moduleType, expectedModuleType, "Unexpected module type in event");
            assertEq(module, expectedModule, "Unexpected module address in event");
            found = true;
            break;
        }

        assertTrue(found, "Expected module lifecycle event not found");
    }

    /// @notice Helper to mint a LabNFT, create and initialize a TBA account for user1.
    /// @dev Sets `accountProxy` to the created account address.
    function createOclAccount() public {
        vm.startPrank(user1);
        // Mint the LabNFT
        labNft.mint(user1);

        bytes32 salt = bytes32(0);
        // Create and initialize the TBA/4337 account
        accountProxy = _createAndInitializeAccount(salt, 0, true);

        vm.stopPrank();
    }
}
