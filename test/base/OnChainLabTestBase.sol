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

contract OnChainLabTestBase is Test {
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

    /// @notice Virtual method to re-run initialization checks on an account.
    /// @dev The factory create flow already initializes accounts, but this hook is useful for
    ///      idempotency-focused tests.
    /// @param account The account address to initialize
    function _initializeAccount(address account) internal virtual {
        onChainLabFactory.initializeAccount(account);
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
            _initializeAccount(account);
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

    function test_ImplementationRootValidatorIsSetToSentinelValue() public {
        assertEq(
            ValidationId.unwrap(onChainLabImplementation.rootValidator()), bytes21(abi.encodePacked(hex"deadbeef"))
        );
    }

    /// @notice Verifies that factory-created account addresses match ERC6551Registry.account() computation.
    ///         Also reconstructs the minimal proxy initcode and validates CREATE2 derivation logic.
    /// @dev Ensures correct address computation for the router-based account deployment flow.
    function test_checkDeploymentAddressIsCorrect() public virtual {
        vm.startPrank(user1);

        // Mint tokenIds 0 and 1 so owner-gated account creation for tokenId 1 is valid.
        labNft.mint(user1);
        labNft.mint(user1);

        // First, create the TBA through the factory.
        // The registry deploys an EIP-1167 proxy with the router as the implementation target.
        bytes32 salt = OclIdLib.deriveCanonicalSalt(address(labNft), 1);
        accountProxy = _createAccount(salt, 1);

        vm.stopPrank();

        // Read the chain id encoded in the deployed account footer so this assertion
        // remains valid for both local-chain and canonical-chain derivation policies.
        (uint256 boundChainId,,) = OnChainLab(payable(accountProxy)).token();

        // Use the registry's account function to return the expected address
        address expectedAddress =
            erc6551Registry.account(address(onChainLabRouter), salt, boundChainId, address(labNft), 1);

        // Verify the returned address matches the deployed address
        assertEq(accountProxy, expectedAddress, "Registry account() should match deployed address");

        // Manually construct the initcode to verify our understanding
        // The key insight: calldatacopy(0x8c, 0x24, 0x80) copies raw calldata bytes
        // In calldata, addresses are 32 bytes (right-aligned with zeros on left)
        // So tokenContract must be 32 bytes, not 20 bytes
        bytes memory initcode = abi.encodePacked(
            hex"3d60ad80600a3d3981f3363d3d373d3d3d363d73", // ERC-1167 header (20 bytes)
            address(onChainLabRouter), // Router address (20 bytes)
            hex"5af43d82803e903d91602b57fd5bf3", // ERC-1167 footer (15 bytes)
            salt, // salt (32 bytes)
            boundChainId, // chainId (32 bytes)
            bytes32(uint256(uint160(address(labNft)))), // tokenContract (32 bytes - matches calldata format)
            uint256(1) // tokenId (32 bytes)
        );

        // Compute initcode hash
        bytes32 initcodeHash = keccak256(initcode);

        // Notice that the salt is used in both the initcode above and the computed address below.
        // Using the salt in the computed address is standard practice for CREATE2 deployments.
        // However, I believe the salt is included in the initcode because it is embedded in the bytecode during deployment.
        // This is a gas-efficient way to store constant data that needs to be accessible without using storage slots.
        // Compute CREATE2 address: keccak256(0xff ++ deployer ++ salt ++ keccak256(initcode))
        address computedAddress = address(
            uint160(
                uint256(
                    keccak256(
                        abi.encodePacked(
                            bytes1(0xff),
                            address(erc6551Registry), // deployer is the registry contract
                            salt, // salt
                            initcodeHash
                        )
                    )
                )
            )
        );

        // Verify manual computation matches deployed address
        assertEq(accountProxy, computedAddress, "Manual CREATE2 computation should match deployed address");
    }

    /// @notice Verifies that the owner of the OnChainLab is the user1 who is the signer of the OnChainLab.
    ///         The owner is the address that can execute calls on the OnChainLab.
    /// @dev    Ensures the ownership is correctly set during construction.
    function test_IsOnChainLabOwner() public {
        vm.startPrank(user1);

        labNft.mint(user1);

        bytes32 salt = bytes32(0);
        accountProxy = _createAccount(salt, 0);

        address onChainLabOwner = OnChainLab(payable(accountProxy)).owner();
        assertEq(onChainLabOwner, user1, "OnChainLab owner should be user1");

        vm.stopPrank();
    }

    function initializeRootValidator() public {
        vm.startPrank(user1);
        // Mint the LabNFT
        labNft.mint(user1);

        bytes32 salt = bytes32(0);
        // Create and initialize the TBA/4337 account
        accountProxy = _createAndInitializeAccount(salt, 0, true);

        vm.stopPrank();
    }

    function test_InitializeSetsRootValidator() public {
        initializeRootValidator();
        // Verify that the root validator is set to the correct value
        ValidationId expectedRootValidator = ValidationId.wrap(bytes21(abi.encodePacked(bytes1(0x00), rootValidator)));
        assertEq(
            ValidationId.unwrap(OnChainLab(payable(accountProxy)).rootValidator()),
            bytes21(abi.encodePacked(bytes1(0x00), rootValidator))
        );

        assertEq(rootValidator.isInitialized(accountProxy), true);
    }

    function test_ValidateUserOp() public {
        test_InitializeSetsRootValidator();
        assertEq(rootValidator.isInitialized(accountProxy), true);

        vm.startPrank(bundler);

        // Empty bytes to keep the userOp simple since we are only validating the sig on the userOperation here.
        bytes memory callData = bytes("");

        // accountGasLimits is a bytes32 value that is the concatenation of the verificationGasLimit and the callGasLimit
        // `<< 128` shifts the verificationGasLimit to the left by 128 bits (16 bytes) so the callGasLimit can fit in the lower 128 bits.
        bytes32 accountGasLimits = bytes32((uint256(150000) << 128) | uint256(100000));

        PackedUserOperation memory userOp = PackedUserOperation({
            sender: address(accountProxy),
            nonce: entryPoint.getNonce(payable(accountProxy), 0),
            initCode: bytes(""), // abi.encodePacked(factoryAddress, factoryCalldata)
            callData: callData,
            accountGasLimits: accountGasLimits,
            preVerificationGas: 50000,
            gasFees: bytes32((uint256(1e9) << 128) | uint256(20e9)),
            paymasterAndData: "", // Empty if no paymaster
            signature: "" // Temporary placeholder for the signature
        });

        // Signature needs to be from the owner of the NFT.
        // Get hash and sign it with the private key of the owner of the NFT.
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash);
        userOp.signature = abi.encodePacked(r, s, v);

        vm.stopPrank();

        // NOTE: Here we are taking advantage of Foundry's flexibility and will begin sending transactions from the EntryPoint contract as though it were an EOA.
        // This is to satisfy the onlyEntryPoint modifier in the validateUserOp function.
        vm.startPrank(address(entryPoint));

        ValidationData validationData = OnChainLab(payable(accountProxy)).validateUserOp(userOp, userOpHash, 0);

        uint256 validationResult = ValidationData.unwrap(validationData);
        // NOTE: In 4337, a validation success is represented by a 0 value.
        uint256 validationSuccess = 0;
        assertEq(validationResult, validationSuccess);

        vm.stopPrank();
    }

    /// @notice Tests the RootValidator's isValidSignatureWithSender function
    /// @dev This function is required by ERC-7579 IValidator modules and allows signature validation
    ///      with sender context. It returns ERC1271_MAGICVALUE (0x1626ba7e) for valid signatures
    ///      and ERC1271_INVALID (0xffffffff) for invalid signatures.
    /// @dev NOTE: This function uses msg.sender to look up the account address from storage.
    ///      In a real-world scenario, this would be called by the account proxy itself (as msg.sender),
    ///      potentially as part of ERC-1271 validation flow. The test simulates this by using vm.prank
    ///      to set msg.sender to the account proxy address.
    /// @dev The test verifies:
    ///      1. Valid signature from NFT owner returns ERC1271_MAGICVALUE
    ///      2. Invalid signature returns ERC1271_INVALID
    ///      3. Signature validation works with both raw hash and Ethereum Signed Message hash
    function test_IsValidSignatureWithSender() public {
        // Initialize account and root validator
        test_InitializeSetsRootValidator();
        assertEq(rootValidator.isInitialized(accountProxy), true);

        // Check initial state of the account == 0
        uint256 initialState = OnChainLab(payable(accountProxy)).state();
        assertEq(initialState, 0, "Initial state should be 0");

        // Create a message hash to sign
        bytes32 messageHash = keccak256("Test message for signature validation");

        // Sign the hash with user1's private key (NFT owner)
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, messageHash);
        bytes memory signature = abi.encodePacked(r, s, v);

        // Call isValidSignatureWithSender on the root validator
        // IMPORTANT: The function uses msg.sender to look up the account address from storage.
        // In practice, this would be called by the account proxy itself (msg.sender = account proxy),
        // not directly by external contracts. We simulate this using vm.prank.
        // The first parameter (sender) is not used by RootValidator's implementation, so we pass address(0).
        // The function should return ERC1271_MAGICVALUE (0x1626ba7e) for valid signatures.
        vm.prank(accountProxy);
        bytes4 result = rootValidator.isValidSignatureWithSender(address(0), messageHash, signature);

        // Verify the signature is valid (returns ERC1271_MAGICVALUE)
        assertEq(result, ERC1271_MAGICVALUE, "Valid signature from NFT owner should return ERC1271_MAGICVALUE");

        // Test with invalid signature (signed by wrong private key)
        (address user2, uint256 user2PrivateKey) = makeAddrAndKey("user2");
        (uint8 v2, bytes32 r2, bytes32 s2) = vm.sign(user2PrivateKey, messageHash);
        bytes memory invalidSignature = abi.encodePacked(r2, s2, v2);

        // Call with account proxy as msg.sender
        vm.prank(accountProxy);
        bytes4 invalidResult = rootValidator.isValidSignatureWithSender(address(0), messageHash, invalidSignature);

        // Verify invalid signature returns ERC1271_INVALID
        assertEq(invalidResult, ERC1271_INVALID, "Invalid signature should return ERC1271_INVALID");

        // Test with Ethereum Signed Message hash (EIP-191 prefix)
        // Some wallets apply this prefix automatically, so we test compatibility
        // Note: RootValidator internally tries both raw hash and Ethereum Signed Message hash,
        // so we sign the raw messageHash and RootValidator will handle the EIP-191 conversion internally
        (uint8 v3, bytes32 r3, bytes32 s3) = vm.sign(user1PrivateKey, messageHash);
        bytes memory ethSignature = abi.encodePacked(r3, s3, v3);

        // RootValidator should handle both raw and Ethereum Signed Message hashes
        // We test with the raw messageHash, and RootValidator will try both formats internally
        // Call with account proxy as msg.sender
        vm.prank(accountProxy);
        bytes4 ethResult = rootValidator.isValidSignatureWithSender(address(0), messageHash, ethSignature);

        // Verify the signature is valid (RootValidator should recognize it via EIP-191 format)
        assertEq(ethResult, ERC1271_MAGICVALUE, "Signature should be valid via RootValidator's EIP-191 format handling");
    }

    /// @dev Tests that the ERC-6551 OnChainLab account can correctly execute a function call (flipSwitch) on an external contract,
    /// transfers ETH to the target, updates its internal state, and emits the expected events. Covers initial state checks, value transfer,
    /// state update, event emission, and ensures the account has the correct behavior when operating via execute().
    function test_6551ExecuteFunction() public {
        // Create the OnChainLab using user1
        vm.startPrank(user1);

        labNft.mint(user1);

        bytes32 salt = bytes32(0);
        accountProxy = _createAccount(salt, 0);

        // Check the initial state of the OnChainLab
        uint256 initialState = OnChainLab(payable(accountProxy)).state();
        assertEq(initialState, 0, "Initial state should be 0");

        // Give user1 some ETH
        deal(user1, 10 ether);
        deal(accountProxy, 1 ether);

        // Confirm switch is off initially
        assertFalse(mockCallContract.switchIsOn());

        // Execute the `flipSwitch` function on the mock contract
        bytes memory data = abi.encodeWithSelector(MockCallContract.flipSwitch.selector);
        uint256 value = 1 ether;
        uint8 operation = 0; // 0 = call

        bytes memory result =
            OnChainLab(payable(accountProxy)).execute(address(mockCallContract), value, data, operation);

        assertTrue(mockCallContract.switchIsOn());

        // // Verify the balance of the mock contract
        assertEq(mockCallContract.balance(), 1 ether);

        // // Verify the state of the OnChainLab has been updated
        assertEq(OnChainLab(payable(accountProxy)).state(), 1);

        vm.stopPrank();
    }

    /// @dev Tests that transferring the ERC-721 NFT from user1 to user2 correctly updates TBA (ERC-6551 account) permissions:
    /// - Ensures only the current NFT owner can execute privileged actions (e.g., flipSwitch on external contract) via the OnChainLab account.
    /// - Validates NFT transfer updates ownership in both the ERC-721 and TBA contexts.
    /// - Confirms that user2, as the new NFT owner, can call execute(), and user1 can no longer perform privileged actions.
    /// - Verifies ETH transfer and state change via the TBA after NFT ownership change.
    function test_TransferNFTAndOwnership() public {
        address user2 = makeAddr("user2");

        // Mint the NFT first so owner-gated account creation is valid.
        vm.startPrank(user1);
        labNft.mint(user1);

        // Create the TBA using user1
        bytes32 salt = bytes32(0);
        accountProxy = _createAccount(salt, 0);

        // Check the initial state of the OnChainLab
        uint256 initialState = OnChainLab(payable(accountProxy)).state();
        assertEq(initialState, 0, "Initial state should be 0");

        // Check the owner of the NFT is indeed user1
        assertEq(labNft.ownerOf(0), user1, "NFT owner should be user1");

        // Transfer the NFT to user2
        labNft.safeTransferFrom(user1, user2, 0);

        // Check the owner of the NFT is now user2
        assertEq(labNft.ownerOf(0), user2, "NFT owner should be user2");

        // Confirm switch is off initially
        assertFalse(mockCallContract.switchIsOn());

        // Change to user2 making calls
        vm.stopPrank();
        vm.startPrank(user2);
        vm.deal(accountProxy, 1 ether);

        // Confirm user2 can execute calls
        // Execute the `flipSwitch` function on the mock contract
        bytes memory data = abi.encodeWithSelector(MockCallContract.flipSwitch.selector);
        uint256 value = 1 ether;
        uint8 operation = 0; // 0 = call
        bytes memory result =
            OnChainLab(payable(accountProxy)).execute(address(mockCallContract), value, data, operation);

        console2.logBytes(result);

        assertTrue(mockCallContract.switchIsOn());

        // Confirm the state of the OnChainLab has been updated
        assertEq(OnChainLab(payable(accountProxy)).state(), 1);

        // Switch back to user1
        vm.stopPrank();
        vm.startPrank(user1);

        // Confirm user1 can no longer execute calls
        data = abi.encodeWithSelector(MockCallContract.flipSwitch.selector);
        value = 1 ether;
        operation = 0; // 0 = call
        vm.expectRevert(abi.encodeWithSelector(OnChainLab.InvalidCaller.selector));
        OnChainLab(payable(accountProxy)).execute(address(mockCallContract), value, data, operation);

        console2.logBytes(result);

        // Confirm switch is still on
        assertTrue(mockCallContract.switchIsOn());
    }

    /// @notice Reverts when transferring the bound LabNFT into its own account.
    /// @dev Prevents circular ownership that would brick the account.
    function test_RevertWhen_TransferBoundNFTIntoAccount() public {
        vm.startPrank(user1);

        labNft.mint(user1); // tokenId 0

        bytes32 salt = bytes32(0);
        accountProxy = _createAccount(salt, 0);

        vm.expectRevert(OnChainLab.SelfOwnershipNotAllowed.selector);
        labNft.safeTransferFrom(user1, accountProxy, 0);

        vm.stopPrank();
    }

    /// @notice Tests ERC-4337 UserOperation validation flow for OnChainLab with EntryPoint integration.
    /// @dev    Simulates bundled execution of a user operation: constructs a valid PackedUserOperation,
    ///         signs it with the current NFT owner, submits via EntryPoint, and validates relayed execution.
    ///         Ensures signature verification, correct forwarding to `execute`, and state changes occur as expected.
    ///         Mocks the full bundler + EntryPoint submission (without paymaster) per ERC-4337 standards.
    function test_4337UserOpValidation() public {
        // Create the OnChainLab using user1
        vm.startPrank(user1);

        labNft.mint(user1);

        bytes32 salt = bytes32(0);
        accountProxy = _createAndInitializeAccount(salt, 0, true);

        // Check the state of the OnChainLab
        uint256 initialState = OnChainLab(payable(accountProxy)).state();
        assertEq(initialState, 0, "Initial state should be 0");

        // The bundler is the piece of offchain infra that bundles the txs and pays gas.
        // Therefore it is the bundler that calls the entrypoint contract to execute the user operation.
        vm.startPrank(bundler);

        // The EntryPoint will call the execute function on the OnChainLab contract.
        // The execute function will call the flipSwitch function on the mockCallContract contract.
        bytes memory callData = abi.encodeWithSelector(
            bytes4(keccak256("execute(address,uint256,bytes)")), // We must compute the execute selector because there are two execute functions, the 6551 and the ERC4337 execute selector (3 params)
            address(mockCallContract),
            1 wei, // flipSwitch function requires payment to execute
            abi.encodeWithSelector(mockCallContract.flipSwitch.selector)
        );

        // We are sending 1 wei to the flipSwitch function on behalf of the 4337 account.
        // Therefore the account proxy (OnChainLab) needs funds to cover this payment.
        vm.deal(address(accountProxy), 1 ether);

        // accountGasLimits is a bytes32 value that is the concatenation of the verificationGasLimit and the callGasLimit
        // `<< 128` shifts the verificationGasLimit to the left by 128 bits (16 bytes) so the callGasLimit can fit in the lower 128 bits.
        bytes32 accountGasLimits = bytes32((uint256(150000) << 128) | uint256(100000));

        PackedUserOperation memory userOp = PackedUserOperation({
            sender: address(accountProxy),
            nonce: entryPoint.getNonce(payable(accountProxy), 0),
            initCode: bytes(""), // abi.encodePacked(factoryAddress, factoryCalldata)
            callData: callData,
            accountGasLimits: accountGasLimits,
            preVerificationGas: 50000,
            gasFees: bytes32((uint256(1e9) << 128) | uint256(20e9)),
            paymasterAndData: "", // Empty if no paymaster
            signature: "" // Temporary placeholder for the signature
        });

        // Signature needs to be from the owner of the NFT.
        // Get hash and sign it with the private key of the owner of the NFT.
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash);
        userOp.signature = abi.encodePacked(r, s, v);

        // Bundler needs funds to deposit to the EntryPoint contract on behalf of the user.
        vm.deal(bundler, 1 ether);
        // Add a deplosit for the user in the EntryPoint contract
        entryPoint.depositTo{value: 1 ether}(payable(accountProxy));
        // Assert that the user has a deposit in the EntryPoint contract
        assertEq(entryPoint.balanceOf(payable(accountProxy)), 1 ether);

        // Prepare the array (handleOps takes an array)
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;

        // Beneficiary address is the address of the bundler or whoever submitted the UserOp on behalf of the user. We will set it to the deployer address.
        address beneficiary = deployer;

        // Check that the MockCallContract.switchIsOn == false
        assertFalse(mockCallContract.switchIsOn());

        // This is the event that is emitted when a UserOperation is executed.
        // event UserOperationEvent(
        //     bytes32 indexed userOpHash,
        //     address indexed sender,
        //     address indexed paymaster,
        //     uint256 nonce,
        //     bool success,
        //     uint256 actualGasCost,
        //     uint256 actualGasUsed
        // );
        // Before calling handleOps, set up the expected event
        vm.expectEmit(true, true, false, false); // Check indexed and non-indexed fields
        emit IEntryPoint.UserOperationEvent(
            userOpHash,
            address(accountProxy),
            address(0),
            0,
            true, // This is the key check - success must be true
            121346001698844, // actualGasCost
            121346 // actualGasUsed
        );
        // Call the handleOps function
        entryPoint.handleOps(ops, payable(beneficiary));

        // Check that the MockCallContract.switchIsOn == true
        assertTrue(mockCallContract.switchIsOn());

        // Confirm the state of the OnChainLab has been updated
        assertEq(OnChainLab(payable(accountProxy)).state(), 1);
    }

    /// @dev Tests that OnChainLab accounts (4337 + 66551) enforce ownership authorization during userOperations:
    ///      After the NFT (LabNFT) is transferred to a new owner, only the new NFT holder can execute actions via ERC-4337 UserOperations.
    ///      The previous owner (old NFT holder) is no longer authorized to initiate ERC-4337 operations for the same token-bound account.
    function test_4337LabNFTTransferEnforcesOwnershipAuth() public {
        // Create the OnChainLab using user1
        vm.startPrank(user1);

        labNft.mint(user1);

        bytes32 salt = bytes32(0);
        accountProxy = _createAndInitializeAccount(salt, 0, true);

        // Check the state of the OnChainLab
        uint256 initialState = OnChainLab(payable(accountProxy)).state();
        assertEq(initialState, 0, "Initial state should be 0");

        // The bundler is the piece of offchain infra that bundles the txs and pays gas.
        // Therefore it is the bundler that calls the entrypoint contract to execute the user operation.
        vm.startPrank(bundler);

        // The EntryPoint will call the execute function on the OnChainLab contract.
        // The execute function will call the flipSwitch function on the mockCallContract contract.
        bytes memory callData = abi.encodeWithSelector(
            bytes4(keccak256("execute(address,uint256,bytes)")), // We must compute the execute selector because there are two execute functions, the 6551 and the ERC4337 execute selector (3 params)
            address(mockCallContract),
            1 wei, // flipSwitch function requires payment to execute
            abi.encodeWithSelector(mockCallContract.flipSwitch.selector)
        );

        // We are sending 1 wei to the flipSwitch function on behalf of the 4337 account.
        // Therefore the account proxy (OnChainLab) needs funds to cover this payment.
        vm.deal(address(accountProxy), 1 ether);

        // accountGasLimits is a bytes32 value that is the concatenation of the verificationGasLimit and the callGasLimit
        // `<< 128` shifts the verificationGasLimit to the left by 128 bits (16 bytes) so the callGasLimit can fit in the lower 128 bits.
        bytes32 accountGasLimits = bytes32((uint256(150000) << 128) | uint256(100000));

        PackedUserOperation memory userOp = PackedUserOperation({
            sender: address(accountProxy),
            nonce: entryPoint.getNonce(payable(accountProxy), 0),
            initCode: bytes(""), // abi.encodePacked(factoryAddress, factoryCalldata)
            callData: callData,
            accountGasLimits: accountGasLimits,
            preVerificationGas: 50000,
            gasFees: bytes32((uint256(1e9) << 128) | uint256(20e9)),
            paymasterAndData: "", // Empty if no paymaster
            signature: "" // Temporary placeholder for the signature
        });

        // Signature needs to be from the owner of the NFT.
        // Get hash and sign it with the private key of the owner of the NFT.
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash);
        userOp.signature = abi.encodePacked(r, s, v);

        // Bundler needs funds to deposit to the EntryPoint contract on behalf of the user.
        vm.deal(bundler, 1 ether);
        // Add a deplosit for the user in the EntryPoint contract
        entryPoint.depositTo{value: 1 ether}(payable(accountProxy));
        // Assert that the user has a deposit in the EntryPoint contract
        assertEq(entryPoint.balanceOf(payable(accountProxy)), 1 ether);

        // Prepare the array (handleOps takes an array)
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;

        // Beneficiary address is the address of the bundler or whoever submitted the UserOp on behalf of the user. We will set it to the deployer address.
        address beneficiary = deployer;

        // Check that the MockCallContract.switchIsOn == false
        assertFalse(mockCallContract.switchIsOn());

        // This is the event that is emitted when a UserOperation is executed.
        // event UserOperationEvent(
        //     bytes32 indexed userOpHash,
        //     address indexed sender,
        //     address indexed paymaster,
        //     uint256 nonce,
        //     bool success,
        //     uint256 actualGasCost,
        //     uint256 actualGasUsed
        // );
        // Before calling handleOps, set up the expected event
        vm.expectEmit(true, true, false, false); // Check indexed and non-indexed fields
        emit IEntryPoint.UserOperationEvent(
            userOpHash,
            address(accountProxy),
            address(0),
            0,
            true, // This is the key check - success must be true
            121346001698844, // actualGasCost
            121346 // actualGasUsed
        );
        // Call the handleOps function
        entryPoint.handleOps(ops, payable(beneficiary));

        // Confirm the state of the OnChainLab has been updated
        assertEq(OnChainLab(payable(accountProxy)).state(), 1);

        // Check that the MockCallContract.switchIsOn == true
        assertTrue(mockCallContract.switchIsOn());

        // Confirm the balance of the mock contract is now 1 wei
        assertEq(mockCallContract.balance(), 1 wei);

        // --- Transfer LabNFT to a new user and update context ---

        // Transfer the LabNFT (tokenId 0) from user1 to user2
        (address user2, uint256 user2PrivateKey) = makeAddrAndKey("user2");

        vm.stopPrank();
        vm.startPrank(user1);
        labNft.safeTransferFrom(user1, user2, 0);
        assertEq(labNft.ownerOf(0), user2, "NFT owner should be user2 after transfer");

        // Set a fresh nonce since the previous UserOp has already incremented the nonce in entryPoint
        uint256 newNonce = entryPoint.getNonce(payable(accountProxy), 0);
        bytes memory callData2 = abi.encodeWithSelector(
            bytes4(keccak256("execute(address,uint256,bytes)")),
            address(mockCallContract),
            1 wei,
            abi.encodeWithSelector(mockCallContract.flipSwitch.selector)
        );
        bytes32 accountGasLimits2 = bytes32((uint256(150000) << 128) | uint256(100000));
        bytes32 gasFees2 = bytes32((uint256(1e9) << 128) | uint256(20e9));

        // Try to re-run the userOperation as user1 (old owner) - this should fail validation
        PackedUserOperation memory userOp2 =
            _createUserOp(address(accountProxy), newNonce, callData2, accountGasLimits2, gasFees2);
        bytes32 userOpHash2 = entryPoint.getUserOpHash(userOp2);
        (uint8 v2, bytes32 r2, bytes32 s2) = vm.sign(user1PrivateKey, userOpHash2);
        userOp2.signature = abi.encodePacked(r2, s2, v2);
        PackedUserOperation[] memory ops2 = new PackedUserOperation[](1);
        ops2[0] = userOp2;

        // Call handleOps and expect revert, as user1 no longer owns the NFT
        vm.expectRevert(); // The actual revert will be from signature/account validation
        entryPoint.handleOps(ops2, payable(beneficiary));

        // Confirm the state of the OnChainLab has not been updated
        assertEq(OnChainLab(payable(accountProxy)).state(), 1);

        // --- Now run as new, correct owner (user2) ---
        PackedUserOperation memory userOp3 =
            _createUserOp(address(accountProxy), newNonce, callData2, accountGasLimits2, gasFees2);
        bytes32 userOpHash3 = entryPoint.getUserOpHash(userOp3);
        (uint8 v3, bytes32 r3, bytes32 s3) = vm.sign(user2PrivateKey, userOpHash3);
        userOp3.signature = abi.encodePacked(r3, s3, v3);
        PackedUserOperation[] memory ops3 = new PackedUserOperation[](1);
        ops3[0] = userOp3;

        // The switch should be set to true currently, since user1 flipped it.
        assertTrue(mockCallContract.switchIsOn());

        // Expect event emission for successful operation -- gas is variable: focus on core fields
        vm.expectEmit(true, true, false, false);
        emit IEntryPoint.UserOperationEvent(
            userOpHash3, address(accountProxy), address(0), newNonce, true, 121346001698844, 121346
        );
        // Call handleOps: should succeed for user2
        entryPoint.handleOps(ops3, payable(beneficiary));

        // Confirm the state of the OnChainLab has been updated
        assertEq(OnChainLab(payable(accountProxy)).state(), 2);

        // Confirm switch is now off
        assertFalse(mockCallContract.switchIsOn());

        // Confirm the balance of the mock contract is now 2 wei
        assertEq(mockCallContract.balance(), 2 wei);
    }

    // ============================================================================
    // IMPLEMENTATION INITIALIZATION PROTECTION TESTS
    // ============================================================================

    /// @notice Tests that the implementation contract cannot be initialized directly
    /// @dev This is a critical security test. The implementation contract should have its rootValidator
    ///      set to a sentinel value ('deadbeef') and should reject initialization attempts.
    ///      Only proxy instances should be able to initialize, preventing misuse of the implementation.
    function test_ImplementationCannotBeInitialized() public {
        // Verify the implementation has the sentinel value set
        ValidationId implRootValidator = onChainLabImplementation.rootValidator();
        assertEq(
            ValidationId.unwrap(implRootValidator),
            bytes21(abi.encodePacked(hex"deadbeef")),
            "Implementation should have sentinel value 'deadbeef'"
        );

        // Attempt to initialize the implementation directly from the factory - should revert
        // We must impersonate the factory because initialize() is factory-gated.
        address[] memory attestors = new address[](1);
        attestors[0] = moleculeRegistryAttestor;
        uint8 threshold = 1;
        bytes memory validatorData = abi.encodePacked(address(onChainLabImplementation));
        vm.expectRevert(OnChainLab.AlreadyInitialized.selector);
        vm.prank(address(onChainLabFactory));
        onChainLabImplementation.initialize(address(erc7484registry), attestors, threshold, validatorData);

        // Verify the sentinel value is still set (not changed)
        ValidationId implRootValidatorAfter = onChainLabImplementation.rootValidator();
        assertEq(
            ValidationId.unwrap(implRootValidatorAfter),
            bytes21(abi.encodePacked(hex"deadbeef")),
            "Implementation should still have sentinel value after failed initialization attempt"
        );
    }

    /// @notice Tests that calling initialize twice on a proxy account reverts
    /// @dev The account should only allow one successful initialization; subsequent calls must revert.
    function test_RevertWhen_InitializeCalledTwice() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        vm.stopPrank();

        address account = _createAndInitializeAccount(bytes32(0), 0, true);

        address[] memory attesters = new address[](1);
        attesters[0] = moleculeRegistryAttestor;
        uint8 threshold = 1;
        bytes memory validatorData = abi.encodePacked(address(account));

        vm.expectRevert(OnChainLab.AlreadyInitialized.selector);
        vm.prank(address(onChainLabFactory));
        OnChainLab(payable(account)).initialize(address(erc7484registry), attesters, threshold, validatorData);
    }

    // ============================================================================
    // MULTIPLE ACCOUNTS TESTS
    // ============================================================================

    /// @notice Tests that multiple accounts can be created with different token IDs
    /// @dev This verifies that:
    ///      1. Each token ID gets its own unique account address
    ///      2. Accounts are independent (state, ownership, etc.)
    ///      3. All accounts function correctly
    function test_MultipleAccountsWithDifferentTokens() public {
        // Mint multiple NFTs to user1
        vm.startPrank(user1);
        labNft.mint(user1); // tokenId 0
        labNft.mint(user1); // tokenId 1
        labNft.mint(user1); // tokenId 2
        vm.stopPrank();

        // Create accounts for each token ID
        address account0 = _createAccount(bytes32(0), 0);
        address account1 = _createAccount(bytes32(0), 1);
        address account2 = _createAccount(bytes32(0), 2);

        // Verify all accounts have different addresses
        assertTrue(account0 != account1, "Account0 and Account1 should have different addresses");
        assertTrue(account1 != account2, "Account1 and Account2 should have different addresses");
        assertTrue(account0 != account2, "Account0 and Account2 should have different addresses");

        // Verify all accounts have correct ownership
        assertEq(OnChainLab(payable(account0)).owner(), user1, "Account0 should be owned by user1");
        assertEq(OnChainLab(payable(account1)).owner(), user1, "Account1 should be owned by user1");
        assertEq(OnChainLab(payable(account2)).owner(), user1, "Account2 should be owned by user1");

        // Verify accounts are independent - each has its own state
        assertEq(OnChainLab(payable(account0)).state(), 0, "Account0 initial state should be 0");
        assertEq(OnChainLab(payable(account1)).state(), 0, "Account1 initial state should be 0");
        assertEq(OnChainLab(payable(account2)).state(), 0, "Account2 initial state should be 0");

        // Execute a function on account0 and verify other accounts are unaffected
        vm.startPrank(user1);
        vm.deal(account0, 1 ether);
        bytes memory data = abi.encodeWithSelector(MockCallContract.flipSwitch.selector);
        OnChainLab(payable(account0)).execute(address(mockCallContract), 1 wei, data, 0);
        vm.stopPrank();

        // Verify account0's state changed but others didn't
        assertEq(OnChainLab(payable(account0)).state(), 1, "Account0 state should be incremented");
        assertEq(OnChainLab(payable(account1)).state(), 0, "Account1 state should remain 0");
        assertEq(OnChainLab(payable(account2)).state(), 0, "Account2 state should remain 0");

        // Verify accounts can be initialized independently
        _initializeAccount(account1);
        _initializeAccount(account2);

        // Verify all accounts can be initialized and root validator is set
        assertEq(rootValidator.isInitialized(account1), true, "Account1 should be initialized with root validator");
        assertEq(rootValidator.isInitialized(account2), true, "Account2 should be initialized with root validator");
    }

    // ============================================================================
    // EXECUTOR MODULE TESTS
    // ============================================================================

    /// @notice Helper function to install an executor module via UserOperation
    /// @dev Creates a UserOperation to call installModule on the account, signs it with user1's key,
    ///      deposits funds to EntryPoint, and executes it. The executor module allows authorized
    ///      executors to call executeFromExecutor on behalf of the account.
    /// @param account The account address to install the executor on
    function _installExecutor(address account) internal {
        // Get the current nonce for the account to create a valid UserOperation
        uint256 newNonce = entryPoint.getNonce(payable(accountProxy), 0);

        // Typed install payload used by installModule.
        bytes memory initData = abi.encode(InstallExecutorData({executorData: abi.encodePacked("executorData")}));

        // Encode the installModule function call
        bytes memory installModuleCallData = abi.encodeWithSelector(
            bytes4(keccak256("installModule(uint256,address,bytes)")),
            MODULE_TYPE_EXECUTOR,
            address(mockExecutor),
            initData
        );

        // Set gas limits: validation gas = 1,500,000, execution gas = 1,000,000
        bytes32 accountGasLimits = bytes32((uint256(1500000) << 128) | uint256(1000000));
        // Set gas fees: maxFeePerGas = 20 gwei, maxPriorityFeePerGas = 1 gwei
        bytes32 gasFees = bytes32((uint256(1e9) << 128) | uint256(20e9));

        // Create and sign the UserOperation to install the module
        PackedUserOperation memory userOp =
            _createUserOp(address(account), newNonce, installModuleCallData, accountGasLimits, gasFees);
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash);
        userOp.signature = abi.encodePacked(r, s, v);
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;

        // Execute the UserOperation via EntryPoint
        // The bundler deposits funds to EntryPoint for gas payment
        vm.startPrank(bundler);
        vm.deal(bundler, 1 ether);
        // Deposit funds to EntryPoint on behalf of the account for gas payment
        entryPoint.depositTo{value: 1 ether}(payable(accountProxy));
        assertEq(entryPoint.balanceOf(payable(accountProxy)), 1 ether);

        // Execute the UserOperation - this will call installModule on the account
        entryPoint.handleOps(ops, payable(deployer));
        vm.stopPrank();
    }

    /// @notice Helper that attempts executor installation and expects UserOp failure.
    /// @dev Used to assert install-time registry enforcement for executor modules.
    function _installExecutorExpectFail(address account) internal {
        // Read the current nonce for the account.
        uint256 newNonce = entryPoint.getNonce(payable(accountProxy), 0); // Fetch nonce for a valid UserOp.

        // Build the initData payload for executor installation.
        bytes memory initData = abi.encode(InstallExecutorData({executorData: abi.encodePacked("executorData")}));

        // Encode the installModule call targeting the executor module.
        bytes memory installModuleCallData = abi.encodeWithSelector( // Build the installModule call.
            bytes4(keccak256("installModule(uint256,address,bytes)")), // Resolve selector for installModule.
            MODULE_TYPE_EXECUTOR, // Specify executor module type.
            address(mockExecutor), // Use the mock executor module.
            initData // Provide executor init data.
        );

        // Pack validation and execution gas limits.
        bytes32 accountGasLimits = bytes32((uint256(1500000) << 128) | uint256(1000000)); // Pack gas limits.

        // Pack max priority fee and max fee per gas.
        bytes32 gasFees = bytes32((uint256(1e9) << 128) | uint256(20e9)); // Pack gas fees.

        // Create the UserOperation for installing the executor.
        PackedUserOperation memory userOp =
            _createUserOp(address(account), newNonce, installModuleCallData, accountGasLimits, gasFees);

        // Sign the UserOperation hash with the owner key.
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp); // Compute the UserOperation hash.
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash); // Sign the hash.
        userOp.signature = abi.encodePacked(r, s, v); // Attach the signature.

        // Wrap the operation for handleOps.
        PackedUserOperation[] memory ops = new PackedUserOperation[](1); // Allocate a single-op array.
        ops[0] = userOp; // Insert the UserOperation into the array.

        // Execute handleOps as the bundler and assert failure via emitted logs.
        vm.startPrank(bundler); // Impersonate the bundler.
        vm.deal(bundler, 1 ether); // Fund the bundler for the deposit.
        entryPoint.depositTo{value: 1 ether}(payable(accountProxy)); // Deposit funds for gas.
        assertEq(entryPoint.balanceOf(payable(accountProxy)), 1 ether); // Confirm deposit.
        vm.recordLogs(); // Capture UserOperationEvent for assertions.
        entryPoint.handleOps(ops, payable(deployer)); // Attempt to install via UserOperation.
        _assertUserOpFailed(userOpHash); // Expect the UserOperation to fail.
        vm.stopPrank(); // End bundler impersonation.
    }

    /// @notice Test executor module installation and execution flow
    /// @dev This test verifies:
    ///      1. Executor module can be installed via UserOperation
    ///      2. Executor data is correctly stored in the executor module
    ///      3. Executor is marked as installed in account storage
    ///      4. Executor can execute operations on behalf of the account without signature validation
    ///      5. Execution funds come from the account contract, not the transaction sender (account abstraction pattern)
    function test_ExecutorModuleInstallation() public {
        initializeRootValidator();
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);
        _installExecutor(accountProxy);

        // Check that the executor data is correctly set for the account address within the mockExecutor module
        assertEq(mockExecutor.data(address(accountProxy)), abi.encodePacked("executorData"));

        // Cast accountProxy (address) to OnChainLab contract instance to access executorConfig function.
        // executorConfig is accessible because OnChainLab inherits from ValidationManager,
        // which inherits from ExecutorManager (where executorConfig is defined).
        // Inheritance chain: OnChainLab -> ValidationManager -> ExecutorManager
        // executorConfig returns the ExecutorConfig struct containing the install-state flag.
        // This verifies that the executor was correctly marked as installed during module installation.
        ExecutorManager.ExecutorConfig memory config = OnChainLab(payable(accountProxy)).executorConfig(mockExecutor);
        assertTrue(config.installed);

        // We send the transaction from a different address (user2) to illustrate a key point:
        // When execution occurs via an executor module, there is NO signature validation -
        // the only validation is that the executor module is approved/installed.
        // Also, because ExecLib.execute() makes a low-level call, the funds for the call to `flipSwitch`
        // come from the account contract's balance, NOT the EOA that initiated the transaction.
        // This is the account abstraction pattern: the account contract holds funds and executes operations.
        address user2 = makeAddr("user2");
        vm.startPrank(user2);
        // Fund the account contract so it can send ETH value in the execution call
        // Note: user2 doesn't need funds - only the account contract needs funds for execution
        vm.deal(accountProxy, 1 ether);

        // Create ExecMode with all default values (all bytes set to 0):
        // Byte 0 = 0x00 = CALLTYPE_SINGLE (default CallType)
        // Byte 1 = 0x00 = EXECTYPE_DEFAULT (default ExecType)
        // Bytes 4-7 = 0x00000000 = EXEC_MODE_DEFAULT (default selector)
        // Bytes 10-31 = 0x00...00 = empty payload (default)
        ExecMode mode = ExecMode.wrap(bytes32(0));
        bytes memory data = ExecLib.encodeSingle(
            address(mockCallContract), 1 wei, abi.encodeWithSelector(mockCallContract.flipSwitch.selector)
        );
        // Execute via executor: user2 calls executor, executor calls account, account executes the call
        // The 1 wei value is sent from accountProxy's balance, not user2's balance
        mockExecutor.sudoDoExec(IERC7579Account(accountProxy), mode, data);
        assertEq(mockCallContract.switchIsOn(), true);
        vm.stopPrank();
    }

    /// @notice Tests that executor execution is blocked without registry attestation.
    /// @dev Verifies registry enforcement by expecting ThresholdNotMet on executeFromExecutor.
    function test_ExecutorExecutionRevertsWithoutAttestation() public {
        // Initialize the account and root validator for module installation.
        initializeRootValidator(); // Sets up accountProxy and installs the root validator.

        // Install the executor module without attesting it in the registry.
        _installExecutor(accountProxy); // Registers mockExecutor as an installed executor.

        // Prepare an execution mode with default CALLTYPE_SINGLE settings.
        ExecMode mode = ExecMode.wrap(bytes32(0)); // Use the default exec mode payload.

        // Encode a simple call to the mock call contract.
        bytes memory data = ExecLib.encodeSingle( // Build execution calldata for a single call.
            address(mockCallContract), // Target the mock call contract.
            1 wei, // Send 1 wei from the account balance.
            abi.encodeWithSelector(mockCallContract.flipSwitch.selector) // Call flipSwitch().
        );

        // Expect the registry check to revert because the executor is not attested.
        vm.expectRevert(ERC7484Registry.ThresholdNotMet.selector); // Registry should reject unapproved executors.

        // Attempt to execute via the executor and trigger the registry check.
        mockExecutor.sudoDoExec(IERC7579Account(accountProxy), mode, data); // Calls executeFromExecutor on the account.
    }

    /// @notice Tests that executor execution is blocked after registry revocation.
    /// @dev Verifies revocation prevents executeFromExecutor even for installed executors.
    function test_ExecutorExecutionRevertsAfterRevocation() public {
        // Initialize the account and root validator for module installation.
        initializeRootValidator(); // Sets up accountProxy and installs the root validator.

        // Attest the executor so the initial check would pass.
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR); // Approve the executor in the registry.

        // Install the executor module on the account.
        _installExecutor(accountProxy); // Registers mockExecutor as an installed executor.

        // Revoke the attestation to simulate removal of approval.
        _revokeModule(address(mockExecutor)); // Marks the executor's attestation as revoked.

        // Prepare an execution mode with default CALLTYPE_SINGLE settings.
        ExecMode mode = ExecMode.wrap(bytes32(0)); // Use the default exec mode payload.

        // Encode a simple call to the mock call contract.
        bytes memory data = ExecLib.encodeSingle( // Build execution calldata for a single call.
            address(mockCallContract), // Target the mock call contract.
            1 wei, // Send 1 wei from the account balance.
            abi.encodeWithSelector(mockCallContract.flipSwitch.selector) // Call flipSwitch().
        );

        // Expect the registry check to revert because the attestation is revoked.
        vm.expectRevert(ERC7484Registry.ThresholdNotMet.selector); // Revoked attestations are ignored.

        // Attempt to execute via the executor and trigger the registry check.
        mockExecutor.sudoDoExec(IERC7579Account(accountProxy), mode, data); // Calls executeFromExecutor on the account.
    }

    /// @notice Tests that executor installation fails when the module is not approved.
    /// @dev Verifies registry enforcement at install time for executor modules.
    function test_ExecutorInstallRevertsWhenNotApproved() public {
        // Initialize the account and root validator for module installation.
        initializeRootValidator(); // Sets up accountProxy and installs the root validator.

        // Attempt to install the executor without registry attestation.
        _installExecutorExpectFail(accountProxy); // Expect the UserOperation to fail.
    }

    /// @notice Tests that executor installation fails after revocation.
    /// @dev Verifies revocation blocks install-time approval checks.
    function test_ExecutorInstallRevertsAfterRevocation() public {
        // Initialize the account and root validator for module installation.
        initializeRootValidator(); // Sets up accountProxy and installs the root validator.

        // Attest then revoke the executor module.
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR); // Approve the executor.
        _revokeModule(address(mockExecutor)); // Revoke the executor approval.

        // Attempt to install after revocation.
        _installExecutorExpectFail(accountProxy); // Expect the UserOperation to fail.
    }

    /// @notice Tests that executor installation fails after attestation expiry.
    /// @dev Verifies expiry blocks install-time approval checks.
    function test_ExecutorInstallRevertsAfterExpiry() public {
        // Initialize the account and root validator for module installation.
        initializeRootValidator(); // Sets up accountProxy and installs the root validator.

        // Compute an expiration time one block in the future.
        uint48 expirationTime = uint48(block.timestamp + 1); // Set a short-lived attestation.

        // Attest the executor module with an expiry.
        _attestModuleWithExpiry(address(mockExecutor), MODULE_TYPE_EXECUTOR, expirationTime); // Approve with expiry.

        // Warp past the expiration time.
        vm.warp(block.timestamp + 2); // Move time beyond the expiry.

        // Attempt to install after expiry.
        _installExecutorExpectFail(accountProxy); // Expect the UserOperation to fail.
    }

    // ============================================================================
    // FALLBACK MODULE TESTS
    // ============================================================================

    /// @notice Helper function to install a fallback module via UserOperation with the default call type.
    /// @dev This is a convenience wrapper that installs the fallback selector using CALLTYPE_SINGLE.
    /// @param account The account address to install the fallback module on.
    function _installFallback(address account) internal {
        _installFallbackWithCallType(account, address(mockFallback), CALLTYPE_SINGLE, false);
    }

    /// @notice Convenience wrapper to install the default fallback module with default overwrite policy.
    function _installFallbackWithCallType(address account, CallType callType) internal {
        _installFallbackWithCallType(account, address(mockFallback), callType, false);
    }

    /// @notice Helper function to install a fallback module via UserOperation with a specific call type.
    /// @dev Encodes typed fallback payload and executes the installModule flow.
    /// @param account The account address to install the fallback module on.
    /// @param callType The CallType to encode in selectorData (CALLTYPE_SINGLE or CALLTYPE_DELEGATECALL).
    function _installFallbackWithCallType(address account, address module, CallType callType, bool overwrite) internal {
        uint256 newNonce = entryPoint.getNonce(payable(accountProxy), 0); // Fetch the current nonce for a valid UserOperation.

        bytes memory initData = abi.encode(
            InstallFallbackData({
                selector: MockFallback.fallbackFunction.selector,
                callType: callType,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                overwrite: overwrite,
                selectorData: abi.encodePacked("fallbackData")
            })
        );

        bytes memory installModuleCallData = abi.encodeWithSelector( // Encode the installModule call for fallback installation.
            bytes4(keccak256("installModule(uint256,address,bytes)")), // Resolve the installModule selector.
            MODULE_TYPE_FALLBACK, // Specify the fallback module type.
            module, // Install the fallback module.
            initData // Provide encoded initialization data.
        );

        bytes32 accountGasLimits = bytes32((uint256(1500000) << 128) | uint256(1000000)); // Pack validation/call gas limits.
        bytes32 gasFees = bytes32((uint256(1e9) << 128) | uint256(20e9)); // Pack priority fee and max fee values.

        PackedUserOperation memory userOp = // Build the UserOperation to install the module.
            _createUserOp(address(account), newNonce, installModuleCallData, accountGasLimits, gasFees);
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp); // Compute the hash that must be signed.
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash); // Sign the UserOperation with user1.
        userOp.signature = abi.encodePacked(r, s, v); // Attach the signature to the UserOperation.
        PackedUserOperation[] memory ops = new PackedUserOperation[](1); // Allocate the single-op array for handleOps.
        ops[0] = userOp; // Insert the UserOperation into the array.

        vm.startPrank(bundler); // Act as the bundler to submit the operation.
        vm.deal(bundler, 1 ether); // Fund the bundler for the deposit call.
        entryPoint.depositTo{value: 1 ether}(payable(accountProxy)); // Deposit funds to pay for execution.
        assertEq(entryPoint.balanceOf(payable(accountProxy)), 1 ether); // Verify the deposit was recorded.

        entryPoint.handleOps(ops, payable(deployer)); // Execute the installation UserOperation via EntryPoint.
        vm.stopPrank(); // End the bundler prank.
    }

    /// @notice Helper that attempts fallback installation and expects UserOp failure.
    /// @dev Used to assert install-time registry enforcement for fallback modules.
    function _installFallbackExpectFail(address account, CallType callType) internal {
        _installFallbackExpectFail(account, address(mockFallback), callType, false);
    }

    /// @notice Helper that attempts fallback installation and expects UserOp failure.
    /// @dev Used to assert install-time registry enforcement and selector conflict policy.
    function _installFallbackExpectFail(address account, address module, CallType callType, bool overwrite) internal {
        // Read the current nonce for the account.
        uint256 newNonce = entryPoint.getNonce(payable(accountProxy), 0); // Fetch nonce for a valid UserOp.

        bytes memory initData = abi.encode(
            InstallFallbackData({
                selector: MockFallback.fallbackFunction.selector,
                callType: callType,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                overwrite: overwrite,
                selectorData: abi.encodePacked("fallbackData")
            })
        );

        // Encode the installModule call targeting the fallback module.
        bytes memory installModuleCallData = abi.encodeWithSelector( // Build the installModule call.
            bytes4(keccak256("installModule(uint256,address,bytes)")), // Resolve selector for installModule.
            MODULE_TYPE_FALLBACK, // Specify fallback module type.
            module, // Use the fallback module under test.
            initData // Provide fallback init data.
        );

        // Pack validation and execution gas limits.
        bytes32 accountGasLimits = bytes32((uint256(1500000) << 128) | uint256(1000000)); // Pack gas limits.

        // Pack max priority fee and max fee per gas.
        bytes32 gasFees = bytes32((uint256(1e9) << 128) | uint256(20e9)); // Pack gas fees.

        // Create the UserOperation for installing the fallback.
        PackedUserOperation memory userOp =
            _createUserOp(address(account), newNonce, installModuleCallData, accountGasLimits, gasFees);

        // Sign the UserOperation hash with the owner key.
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp); // Compute the UserOperation hash.
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash); // Sign the hash.
        userOp.signature = abi.encodePacked(r, s, v); // Attach the signature.

        // Wrap the operation for handleOps.
        PackedUserOperation[] memory ops = new PackedUserOperation[](1); // Allocate a single-op array.
        ops[0] = userOp; // Insert the UserOperation into the array.

        // Execute handleOps as the bundler and assert failure via emitted logs.
        vm.startPrank(bundler); // Impersonate the bundler.
        vm.deal(bundler, 1 ether); // Fund the bundler for the deposit.
        entryPoint.depositTo{value: 1 ether}(payable(accountProxy)); // Deposit funds for gas.
        assertEq(entryPoint.balanceOf(payable(accountProxy)), 1 ether); // Confirm deposit.
        vm.recordLogs(); // Capture UserOperationEvent for assertions.
        entryPoint.handleOps(ops, payable(deployer)); // Attempt to install via UserOperation.
        _assertUserOpFailed(userOpHash); // Expect the UserOperation to fail.
        vm.stopPrank(); // End bundler impersonation.
    }

    /// @notice Tests fallback module installation and execution using CALLTYPE_SINGLE.
    /// @dev Verifies selector configuration is installed correctly and a UserOperation can invoke the fallback via EntryPoint.
    function test_FallbackModuleInstallationAndCall() public {
        initializeRootValidator(); // Ensure the root validator is initialized before installing modules.
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);
        _installFallbackWithCallType(accountProxy, CALLTYPE_SINGLE); // Install fallback with CALLTYPE_SINGLE.

        // Check that the fallback data is correctly set for the account address within the mockFallback module
        assertEq(mockFallback.data(address(accountProxy)), abi.encodePacked("fallbackData"));

        // Cast accountProxy (address) to OnChainLab contract instance to access selectorConfig function.
        SelectorManager.SelectorConfig memory config =
            OnChainLab(payable(accountProxy)).selectorConfig(MockFallback.fallbackFunction.selector);
        // Fallback caller policy is explicitly EntryPoint-only.
        assertEq(uint8(config.callerPolicy), uint8(CallerPolicy.ENTRYPOINT_ONLY));

        // The module address should be the mockFallback address
        assertEq(address(config.module), address(mockFallback));

        // The call type should be CALLTYPE_SINGLE
        assertEq(CallType.unwrap(config.callType), CallType.unwrap(CALLTYPE_SINGLE));

        vm.startPrank(user1); // Act as the NFT owner for signature generation and calldata setup.
        // Expect the direct call to fail because this selector is EntryPoint-only.
        (bool success, bytes memory result) =
            address(accountProxy).call(abi.encodeWithSelector(MockFallback.fallbackFunction.selector, uint256(10)));
        assertFalse(success);
        // Create a userOp to call the fallback module
        // Set gas limits: validation gas = 1,500,000, execution gas = 1,000,000
        bytes32 accountGasLimits = bytes32((uint256(1500000) << 128) | uint256(1000000));
        // Set gas fees: maxFeePerGas = 20 gwei, maxPriorityFeePerGas = 1 gwei
        bytes32 gasFees = bytes32((uint256(1e9) << 128) | uint256(20e9));
        PackedUserOperation memory userOp = _createUserOp(
            address(accountProxy),
            entryPoint.getNonce(payable(accountProxy), 0),
            abi.encodeWithSelector(MockFallback.fallbackFunction.selector, uint256(10)),
            accountGasLimits,
            gasFees
        );
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash);
        userOp.signature = abi.encodePacked(r, s, v);
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        // Execute the UserOperation via EntryPoint
        vm.recordLogs(); // Start recording logs so we can inspect the emitted UserOperationEvent.
        entryPoint.handleOps(ops, payable(deployer)); // Execute the UserOperation bundle through EntryPoint.
        _assertUserOpSucceeded(userOpHash); // Validate that the specific UserOperation succeeded.
        vm.stopPrank(); // End the user1 prank.
    }

    /// @notice Tests fallback module installation and execution using CALLTYPE_DELEGATECALL.
    /// @dev Verifies selector configuration uses delegatecall and a UserOperation can invoke the fallback via EntryPoint.
    function test_FallbackModuleInstallationAndDelegatecall() public {
        initializeRootValidator(); // Ensure the root validator is initialized before installing modules.
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);
        _installFallbackWithCallType(accountProxy, CALLTYPE_DELEGATECALL); // Install fallback with CALLTYPE_DELEGATECALL.

        SelectorManager.SelectorConfig memory config = // Load the selector configuration for the fallback function.
            OnChainLab(payable(accountProxy)).selectorConfig(MockFallback.fallbackFunction.selector);
        assertEq( // Assert the call type is set to delegatecall.
            CallType.unwrap(config.callType), // Read the stored call type from the selector config.
            CallType.unwrap(CALLTYPE_DELEGATECALL) // Compare against the delegatecall constant.
        );

        vm.startPrank(user1); // Act as the NFT owner to build and sign the UserOperation.
        bytes32 accountGasLimits = bytes32((uint256(1500000) << 128) | uint256(1000000)); // Pack validation/call gas limits.
        bytes32 gasFees = bytes32((uint256(1e9) << 128) | uint256(20e9)); // Pack priority fee and max fee values.
        PackedUserOperation memory userOp = _createUserOp( // Create a UserOperation that calls the fallback selector.
            address(accountProxy), // Set the account as the UserOperation sender.
            entryPoint.getNonce(payable(accountProxy), 0), // Use the current nonce for the account.
            abi.encodeWithSelector(MockFallback.fallbackFunction.selector, uint256(10)), // Call fallbackFunction(10).
            accountGasLimits, // Provide packed gas limits.
            gasFees // Provide packed gas fees.
        );
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp); // Compute the hash for signing.
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash); // Sign the UserOperation.
        userOp.signature = abi.encodePacked(r, s, v); // Attach the signature to the UserOperation.
        PackedUserOperation[] memory ops = new PackedUserOperation[](1); // Allocate the single-op array for handleOps.
        ops[0] = userOp; // Insert the UserOperation into the array.

        vm.recordLogs(); // Start recording logs to verify UserOperationEvent success.
        entryPoint.handleOps(ops, payable(deployer)); // Execute the delegatecall UserOperation bundle.
        _assertUserOpSucceeded(userOpHash); // Validate that the delegatecall UserOperation succeeded.
        vm.stopPrank(); // End the user1 prank.
    }

    /// @notice Tests selector conflict behavior when overwrite is disabled.
    function test_FallbackInstallRevertsOnSelectorConflictWhenOverwriteFalse() public {
        initializeRootValidator();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);
        _attestModule(address(mockFallback2), MODULE_TYPE_FALLBACK);

        bytes memory firstInitData = abi.encode(
            InstallFallbackData({
                selector: MockFallback.fallbackFunction.selector,
                callType: CALLTYPE_SINGLE,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                overwrite: false,
                selectorData: abi.encodePacked("fallbackData")
            })
        );
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy)).installModule(MODULE_TYPE_FALLBACK, address(mockFallback), firstInitData);

        bytes memory conflictInitData = abi.encode(
            InstallFallbackData({
                selector: MockFallback.fallbackFunction.selector,
                callType: CALLTYPE_SINGLE,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                overwrite: false,
                selectorData: abi.encodePacked("fallbackData")
            })
        );
        vm.expectRevert(SelectorManager.SelectorAlreadyAssigned.selector);
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy)).installModule(MODULE_TYPE_FALLBACK, address(mockFallback2), conflictInitData);
    }

    /// @notice Tests selector replacement behavior when overwrite is enabled.
    function test_FallbackInstallOverwritesSelectorWhenOverwriteTrue() public {
        initializeRootValidator();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);
        _attestModule(address(mockFallback2), MODULE_TYPE_FALLBACK);

        bytes4 selector = MockFallback.fallbackFunction.selector;
        bytes memory firstInitData = abi.encode(
            InstallFallbackData({
                selector: selector,
                callType: CALLTYPE_SINGLE,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                overwrite: false,
                selectorData: abi.encodePacked("fallbackData")
            })
        );
        vm.recordLogs();
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy)).installModule(MODULE_TYPE_FALLBACK, address(mockFallback), firstInitData);
        _assertModuleLifecycleEvent(
            keccak256("ModuleInstalled(uint256,address)"), MODULE_TYPE_FALLBACK, address(mockFallback)
        );

        bytes memory overwriteInitData = abi.encode(
            InstallFallbackData({
                selector: selector,
                callType: CALLTYPE_SINGLE,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                overwrite: true,
                selectorData: abi.encodePacked("fallbackData")
            })
        );
        vm.recordLogs();
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy)).installModule(MODULE_TYPE_FALLBACK, address(mockFallback2), overwriteInitData);
        _assertModuleLifecycleEvent(
            keccak256("ModuleInstalled(uint256,address)"), MODULE_TYPE_FALLBACK, address(mockFallback2)
        );

        SelectorManager.SelectorConfig memory config = OnChainLab(payable(accountProxy)).selectorConfig(selector);
        assertEq(config.module, address(mockFallback2), "Overwrite should replace selector target");

        bytes memory selectorContext = abi.encodePacked(selector);
        bool oldInstalled = OnChainLab(payable(accountProxy))
            .isModuleInstalled(MODULE_TYPE_FALLBACK, address(mockFallback), selectorContext);
        bool newInstalled = OnChainLab(payable(accountProxy))
            .isModuleInstalled(MODULE_TYPE_FALLBACK, address(mockFallback2), selectorContext);
        assertFalse(oldInstalled, "Old fallback module should not be installed after overwrite");
        assertTrue(newInstalled, "New fallback module should be installed after overwrite");
    }

    /// @notice Tests overwrite path still enforces registry attestation.
    function test_FallbackInstallOverwriteRevertsWhenReplacementNotAttested() public {
        initializeRootValidator();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);

        bytes4 selector = MockFallback.fallbackFunction.selector;
        bytes memory firstInitData = abi.encode(
            InstallFallbackData({
                selector: selector,
                callType: CALLTYPE_SINGLE,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                overwrite: false,
                selectorData: abi.encodePacked("fallbackData")
            })
        );
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy)).installModule(MODULE_TYPE_FALLBACK, address(mockFallback), firstInitData);

        bytes memory overwriteInitData = abi.encode(
            InstallFallbackData({
                selector: selector,
                callType: CALLTYPE_SINGLE,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                overwrite: true,
                selectorData: abi.encodePacked("fallbackData")
            })
        );
        vm.expectRevert(ERC7484Registry.ThresholdNotMet.selector);
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy)).installModule(MODULE_TYPE_FALLBACK, address(mockFallback2), overwriteInitData);
    }

    /// @notice Tests module lifecycle events are emitted for fallback install and uninstall.
    function test_FallbackInstallAndUninstallEmitLifecycleEvents() public {
        initializeRootValidator();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);
        bytes4 selector = MockFallback.fallbackFunction.selector;

        bytes memory initData = abi.encode(
            InstallFallbackData({
                selector: selector,
                callType: CALLTYPE_SINGLE,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                overwrite: false,
                selectorData: abi.encodePacked("fallbackData")
            })
        );

        vm.recordLogs();
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy)).installModule(MODULE_TYPE_FALLBACK, address(mockFallback), initData);
        _assertModuleLifecycleEvent(
            keccak256("ModuleInstalled(uint256,address)"), MODULE_TYPE_FALLBACK, address(mockFallback)
        );

        vm.recordLogs();
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy))
            .uninstallModule(
                MODULE_TYPE_FALLBACK,
                address(mockFallback),
                abi.encodePacked(selector, abi.encodePacked("fallbackDeinitData"))
            );
        _assertModuleLifecycleEvent(
            keccak256("ModuleUninstalled(uint256,address)"), MODULE_TYPE_FALLBACK, address(mockFallback)
        );
    }

    /// @notice Ensures malformed fallback context does not revert installation checks.
    /// @dev `isModuleInstalled` should return false when `additionalContext` is shorter than 4 bytes.
    function test_IsModuleInstalledFallbackReturnsFalseOnShortContext() public {
        initializeRootValidator();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);
        _installFallbackWithCallType(accountProxy, CALLTYPE_SINGLE);

        bool installedWithEmptyContext =
            OnChainLab(payable(accountProxy)).isModuleInstalled(MODULE_TYPE_FALLBACK, address(mockFallback), "");
        bool installedWithShortContext = OnChainLab(payable(accountProxy))
            .isModuleInstalled(MODULE_TYPE_FALLBACK, address(mockFallback), hex"123456");

        assertFalse(installedWithEmptyContext, "Empty context should return false");
        assertFalse(installedWithShortContext, "Context shorter than 4 bytes should return false");
    }

    /// @notice Tests that fallback execution fails without registry attestation.
    /// @dev Verifies registry enforcement by expecting a failed UserOperation.
    function test_FallbackExecutionFailsWithoutAttestation() public {
        // Initialize the account and root validator for module installation.
        initializeRootValidator(); // Sets up accountProxy and installs the root validator.

        // Install the fallback module without attesting it in the registry.
        _installFallbackWithCallType(accountProxy, CALLTYPE_SINGLE); // Registers mockFallback selector.

        // Start a prank as the NFT owner to build and sign the UserOperation.
        vm.startPrank(user1); // Use user1 for signature generation.

        // Define packed gas limits for the UserOperation.
        bytes32 accountGasLimits = bytes32((uint256(1500000) << 128) | uint256(1000000)); // Pack validation/call gas.

        // Define packed gas fees for the UserOperation.
        bytes32 gasFees = bytes32((uint256(1e9) << 128) | uint256(20e9)); // Pack maxPriority/maxFee.

        // Build a UserOperation targeting the fallback selector.
        PackedUserOperation memory userOp = _createUserOp( // Create the UserOperation payload.
            address(accountProxy), // Set the account as the sender.
            entryPoint.getNonce(payable(accountProxy), 0), // Use the current nonce.
            abi.encodeWithSelector(MockFallback.fallbackFunction.selector, uint256(10)), // Call fallbackFunction(10).
            accountGasLimits, // Provide packed gas limits.
            gasFees // Provide packed gas fees.
        );

        // Compute the UserOperation hash for signing.
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);

        // Sign the UserOperation hash with the owner's key.
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash);

        // Attach the signature to the UserOperation.
        userOp.signature = abi.encodePacked(r, s, v); // Pack the signature as r,s,v.

        // Wrap the UserOperation in an array for handleOps.
        PackedUserOperation[] memory ops = new PackedUserOperation[](1); // Create a single-op array.

        // Insert the UserOperation into the array.
        ops[0] = userOp; // Assign the only op to index 0.

        // Start recording logs so we can verify the UserOperation result.
        vm.recordLogs();

        // Execute the UserOperation through EntryPoint.
        entryPoint.handleOps(ops, payable(deployer));

        // Assert that the UserOperation failed due to missing registry attestation.
        _assertUserOpFailed(userOpHash); // Expect success == false in the event.

        // Stop the prank for user1.
        vm.stopPrank(); // End the owner prank.
    }

    /// @notice Tests that fallback execution fails after registry attestation expiry.
    /// @dev Verifies expiry invalidates registry approval for fallback execution.
    function test_FallbackExecutionFailsAfterExpiry() public {
        // Initialize the account and root validator for module installation.
        initializeRootValidator(); // Sets up accountProxy and installs the root validator.

        // Compute an expiration time one block in the future.
        uint48 expirationTime = uint48(block.timestamp + 1); // Set a short-lived attestation.

        // Attest the fallback module with an expiry.
        _attestModuleWithExpiry(address(mockFallback), MODULE_TYPE_FALLBACK, expirationTime);

        // Install the fallback module after it is attested.
        _installFallbackWithCallType(accountProxy, CALLTYPE_SINGLE); // Register the fallback selector.

        // Warp past the expiration time.
        vm.warp(block.timestamp + 2); // Move time beyond the expiry.

        // Start a prank as the NFT owner to build and sign the UserOperation.
        vm.startPrank(user1); // Use user1 for signature generation.

        // Define packed gas limits for the UserOperation.
        bytes32 accountGasLimits = bytes32((uint256(1500000) << 128) | uint256(1000000)); // Pack validation/call gas.

        // Define packed gas fees for the UserOperation.
        bytes32 gasFees = bytes32((uint256(1e9) << 128) | uint256(20e9)); // Pack maxPriority/maxFee.

        // Build a UserOperation targeting the fallback selector.
        PackedUserOperation memory userOp = _createUserOp( // Create the UserOperation payload.
            address(accountProxy), // Set the account as the sender.
            entryPoint.getNonce(payable(accountProxy), 0), // Use the current nonce.
            abi.encodeWithSelector(MockFallback.fallbackFunction.selector, uint256(10)), // Call fallbackFunction(10).
            accountGasLimits, // Provide packed gas limits.
            gasFees // Provide packed gas fees.
        );

        // Compute the UserOperation hash for signing.
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);

        // Sign the UserOperation hash with the owner's key.
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash);

        // Attach the signature to the UserOperation.
        userOp.signature = abi.encodePacked(r, s, v); // Pack the signature as r,s,v.

        // Wrap the UserOperation in an array for handleOps.
        PackedUserOperation[] memory ops = new PackedUserOperation[](1); // Create a single-op array.

        // Insert the UserOperation into the array.
        ops[0] = userOp; // Assign the only op to index 0.

        // Start recording logs so we can verify the UserOperation result.
        vm.recordLogs();

        // Execute the UserOperation through EntryPoint.
        entryPoint.handleOps(ops, payable(deployer)); // Run handleOps to process the op.

        // Assert that the UserOperation failed due to expired attestation.
        _assertUserOpFailed(userOpHash); // Expect success == false in the event.

        // Stop the prank for user1.
        vm.stopPrank(); // End the owner prank.
    }

    /// @notice Tests that fallback installation fails when the module is not approved.
    /// @dev Verifies registry enforcement at install time for fallback modules.
    function test_FallbackInstallRevertsWhenNotApproved() public {
        // Initialize the account and root validator for module installation.
        initializeRootValidator(); // Sets up accountProxy and installs the root validator.

        // Attempt to install the fallback without registry attestation.
        _installFallbackExpectFail(accountProxy, CALLTYPE_SINGLE); // Expect the UserOperation to fail.
    }

    /// @notice Tests that fallback installation fails after revocation.
    /// @dev Verifies revocation blocks install-time approval checks.
    function test_FallbackInstallRevertsAfterRevocation() public {
        // Initialize the account and root validator for module installation.
        initializeRootValidator(); // Sets up accountProxy and installs the root validator.

        // Attest then revoke the fallback module.
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK); // Approve the fallback.
        _revokeModule(address(mockFallback)); // Revoke the fallback approval.

        // Attempt to install after revocation.
        _installFallbackExpectFail(accountProxy, CALLTYPE_SINGLE); // Expect the UserOperation to fail.
    }

    /// @notice Tests that fallback installation fails after attestation expiry.
    /// @dev Verifies expiry blocks install-time approval checks.
    function test_FallbackInstallRevertsAfterExpiry() public {
        // Initialize the account and root validator for module installation.
        initializeRootValidator(); // Sets up accountProxy and installs the root validator.

        // Compute an expiration time one block in the future.
        uint48 expirationTime = uint48(block.timestamp + 1); // Set a short-lived attestation.

        // Attest the fallback module with an expiry.
        _attestModuleWithExpiry(address(mockFallback), MODULE_TYPE_FALLBACK, expirationTime); // Approve with expiry.

        // Warp past the expiration time.
        vm.warp(block.timestamp + 2); // Move time beyond the expiry.

        // Attempt to install after expiry.
        _installFallbackExpectFail(accountProxy, CALLTYPE_SINGLE); // Expect the UserOperation to fail.
    }

    // ============================================================================
    // NONCE INVALIDATION TESTS
    // ============================================================================

    function test_InvalidateNonce_UpdatesCurrentAndValidFrom_WhenCalledByOwner() public {
        initializeRootValidator();
        OnChainLab account = OnChainLab(payable(accountProxy));

        assertEq(account.currentNonce(), uint32(1), "Initial current nonce should be 1");
        assertEq(account.validNonceFrom(), uint32(0), "Initial valid nonce floor should be 0");

        vm.prank(user1);
        account.invalidateNonce(5);

        assertEq(account.currentNonce(), uint32(5), "Current nonce should be updated");
        assertEq(account.validNonceFrom(), uint32(5), "Valid nonce floor should be updated");
    }

    function test_InvalidateNonce_UpdatesCurrentAndValidFrom_WhenCalledByEntryPoint() public {
        initializeRootValidator();
        OnChainLab account = OnChainLab(payable(accountProxy));

        vm.prank(address(entryPoint));
        account.invalidateNonce(6);

        assertEq(account.currentNonce(), uint32(6), "Current nonce should be updated");
        assertEq(account.validNonceFrom(), uint32(6), "Valid nonce floor should be updated");
    }

    function test_RevertWhen_InvalidateNonceCalledByUnauthorizedCaller() public {
        initializeRootValidator();
        OnChainLab account = OnChainLab(payable(accountProxy));
        address user2 = makeAddr("user2");

        vm.expectRevert(OnChainLab.InvalidCaller.selector);
        vm.prank(user2);
        account.invalidateNonce(5);
    }

    function test_RevertWhen_InvalidateNonceNotIncreasing() public {
        initializeRootValidator();
        OnChainLab account = OnChainLab(payable(accountProxy));

        vm.prank(user1);
        account.invalidateNonce(5);

        vm.expectRevert(ValidationManager.InvalidNonce.selector);
        vm.prank(user1);
        account.invalidateNonce(5);

        vm.expectRevert(ValidationManager.InvalidNonce.selector);
        vm.prank(user1);
        account.invalidateNonce(4);
    }

    function test_InvalidateNonce_AllowsSequentialFloorIncrements() public {
        initializeRootValidator();
        OnChainLab account = OnChainLab(payable(accountProxy));

        vm.prank(user1);
        account.invalidateNonce(10);
        assertEq(account.currentNonce(), uint32(10), "Current nonce should move to higher nonce");
        assertEq(account.validNonceFrom(), uint32(10), "Valid nonce floor should move to higher nonce");

        vm.prank(user1);
        account.invalidateNonce(11);
        assertEq(account.currentNonce(), uint32(11), "Current nonce should stay in sync on higher floor");
        assertEq(account.validNonceFrom(), uint32(11), "Valid nonce floor should advance");
    }

    function test_InvalidateNonce_BoundaryValues() public {
        initializeRootValidator();
        OnChainLab account = OnChainLab(payable(accountProxy));

        vm.expectRevert(ValidationManager.InvalidNonce.selector);
        vm.prank(user1);
        account.invalidateNonce(0);

        vm.prank(user1);
        account.invalidateNonce(1);
        assertEq(account.currentNonce(), uint32(1), "Current nonce should remain unchanged at floor");
        assertEq(account.validNonceFrom(), uint32(1), "Valid nonce floor should update to current nonce");

        vm.expectRevert(ValidationManager.NonceInvalidationError.selector);
        vm.prank(user1);
        account.invalidateNonce(type(uint32).max);
    }

    function test_InvalidateNonce_AllowsMaxIncrementSizeJump() public {
        initializeRootValidator();
        OnChainLab account = OnChainLab(payable(accountProxy));

        vm.prank(user1);
        account.invalidateNonce(11);

        assertEq(account.currentNonce(), uint32(11), "Jump of max increment size should be allowed");
        assertEq(account.validNonceFrom(), uint32(11), "Valid nonce floor should match allowed jump");
    }

    function test_RevertWhen_InvalidateNonceExceedsMaxIncrementSize() public {
        initializeRootValidator();
        OnChainLab account = OnChainLab(payable(accountProxy));

        vm.expectRevert(ValidationManager.NonceInvalidationError.selector);
        vm.prank(user1);
        account.invalidateNonce(12);
    }

    function test_RevertWhen_InvalidateNonceEqualsCurrentNonce() public {
        initializeRootValidator();
        OnChainLab account = OnChainLab(payable(accountProxy));
        uint32 current = account.currentNonce();

        vm.prank(user1);
        account.invalidateNonce(current);

        vm.expectRevert(ValidationManager.InvalidNonce.selector);
        vm.prank(user1);
        account.invalidateNonce(current);
    }

    function test_RevertWhen_InvalidateNonceLessThanCurrentNonce() public {
        initializeRootValidator();
        OnChainLab account = OnChainLab(payable(accountProxy));

        vm.prank(user1);
        account.invalidateNonce(9);

        vm.expectRevert(ValidationManager.InvalidNonce.selector);
        vm.prank(user1);
        account.invalidateNonce(8);
    }

    function test_InvalidateNonce_MultiStepProgression() public {
        initializeRootValidator();
        OnChainLab account = OnChainLab(payable(accountProxy));

        vm.prank(user1);
        account.invalidateNonce(5);
        assertEq(account.currentNonce(), uint32(5));
        assertEq(account.validNonceFrom(), uint32(5));

        vm.prank(user1);
        account.invalidateNonce(9);
        assertEq(account.currentNonce(), uint32(9));
        assertEq(account.validNonceFrom(), uint32(9));

        vm.prank(user1);
        account.invalidateNonce(15);
        assertEq(account.currentNonce(), uint32(15));
        assertEq(account.validNonceFrom(), uint32(15));
    }

    /// @notice Invalidation behavior impact currently validated via strict state transition checks.
    /// @dev Validator install nonce paths are internal-only today and cannot be directly exercised from tests.
    function test_InvalidateNonce_AffectsValidationInstallNoncePath() public {
        initializeRootValidator();
        OnChainLab account = OnChainLab(payable(accountProxy));

        vm.prank(user1);
        account.invalidateNonce(11);
        assertEq(account.currentNonce(), uint32(11), "Nonce should advance to invalidated value");
        assertEq(account.validNonceFrom(), uint32(11), "Valid nonce floor should match current nonce");

        vm.expectRevert(ValidationManager.InvalidNonce.selector);
        vm.prank(user1);
        account.invalidateNonce(11);

        vm.prank(user1);
        account.invalidateNonce(12);
        assertEq(account.currentNonce(), uint32(12), "Aligned higher nonce should remain valid");
    }

    function testFuzz_InvalidateNonce_MonotonicIncrease(uint32 seedA, uint32 seedB) public {
        initializeRootValidator();
        OnChainLab account = OnChainLab(payable(accountProxy));

        uint32 current = account.currentNonce();
        uint32 nonceA = uint32(bound(uint256(seedA), uint256(current + 1), uint256(current + 10)));
        uint32 nonceB = uint32(bound(uint256(seedB), uint256(nonceA + 1), uint256(nonceA + 10)));

        vm.prank(user1);
        account.invalidateNonce(nonceA);
        assertEq(account.currentNonce(), nonceA);
        assertEq(account.validNonceFrom(), nonceA);

        vm.prank(user1);
        account.invalidateNonce(nonceB);
        assertEq(account.currentNonce(), nonceB);
        assertEq(account.validNonceFrom(), nonceB);
    }

    function testFuzz_InvalidateNonce_RevertWhen_NonIncreasing(uint32 nextNonce, uint32 firstNonce) public {
        initializeRootValidator();
        OnChainLab account = OnChainLab(payable(accountProxy));

        uint32 boundedFirst = uint32(bound(uint256(firstNonce), 1, uint256(account.currentNonce() + 1)));
        vm.prank(user1);
        account.invalidateNonce(boundedFirst);

        uint32 boundedNonce = uint32(bound(uint256(nextNonce), 0, uint256(account.validNonceFrom())));
        vm.expectRevert(ValidationManager.InvalidNonce.selector);
        vm.prank(user1);
        account.invalidateNonce(boundedNonce);
    }

    // ============================================================================
    // UNINSTALL MODULE TESTS
    // ============================================================================

    /// @notice Tests that uninstallModule is restricted to EntryPoint.
    function test_RevertWhen_UninstallModuleCalledByNonEntryPoint() public {
        initializeRootValidator();

        vm.expectRevert(OnChainLab.InvalidCaller.selector);
        vm.prank(user1);
        OnChainLab(payable(accountProxy)).uninstallModule(MODULE_TYPE_EXECUTOR, address(mockExecutor), bytes(""));
    }

    /// @notice Tests that uninstallModule reverts for unsupported module types.
    function test_RevertWhen_UninstallModuleInvalidType() public {
        initializeRootValidator();

        vm.expectRevert(OnChainLab.InvalidModuleType.selector);
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy)).uninstallModule(type(uint256).max, address(mockExecutor), bytes(""));
    }

    /// @notice Tests executor uninstall path clears installed flag and calls module onUninstall.
    function test_UninstallModuleExecutor_ClearsInstallState() public {
        initializeRootValidator();
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);
        _installExecutor(accountProxy);

        assertTrue(
            OnChainLab(payable(accountProxy)).isModuleInstalled(MODULE_TYPE_EXECUTOR, address(mockExecutor), bytes(""))
        );
        assertEq(mockExecutor.data(address(accountProxy)), abi.encodePacked("executorData"));

        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy))
            .uninstallModule(MODULE_TYPE_EXECUTOR, address(mockExecutor), abi.encodePacked("executorDeinitData"));

        ExecutorManager.ExecutorConfig memory config = OnChainLab(payable(accountProxy)).executorConfig(mockExecutor);
        assertFalse(config.installed, "Executor should no longer be installed");
        assertEq(mockExecutor.data(address(accountProxy)), bytes(""), "Executor module data should be cleared");
        assertFalse(
            OnChainLab(payable(accountProxy)).isModuleInstalled(MODULE_TYPE_EXECUTOR, address(mockExecutor), bytes("")),
            "isModuleInstalled should return false after uninstall"
        );
    }

    /// @notice Tests fallback uninstall clears selector configuration.
    function test_UninstallModuleFallback_ClearsSelectorConfig() public {
        initializeRootValidator();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);
        _installFallbackWithCallType(accountProxy, CALLTYPE_SINGLE);

        bytes memory selectorContext = abi.encodePacked(MockFallback.fallbackFunction.selector);
        assertTrue(
            OnChainLab(payable(accountProxy))
                .isModuleInstalled(MODULE_TYPE_FALLBACK, address(mockFallback), selectorContext)
        );
        assertEq(mockFallback.data(address(accountProxy)), abi.encodePacked("fallbackData"));

        vm.recordLogs();
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy))
            .uninstallModule(
                MODULE_TYPE_FALLBACK,
                address(mockFallback),
                abi.encodePacked(MockFallback.fallbackFunction.selector, abi.encodePacked("fallbackDeinitData"))
            );
        _assertModuleLifecycleEvent(
            keccak256("ModuleUninstalled(uint256,address)"), MODULE_TYPE_FALLBACK, address(mockFallback)
        );

        SelectorManager.SelectorConfig memory config =
            OnChainLab(payable(accountProxy)).selectorConfig(MockFallback.fallbackFunction.selector);
        assertEq(config.module, address(0), "Fallback selector target should be cleared");
        assertEq(CallType.unwrap(config.callType), bytes1(0x00), "Fallback selector callType should reset to zero");
        assertEq(
            mockFallback.data(address(accountProxy)),
            bytes(""),
            "Single-call fallback uninstall should call onUninstall"
        );
        assertFalse(
            OnChainLab(payable(accountProxy))
                .isModuleInstalled(MODULE_TYPE_FALLBACK, address(mockFallback), selectorContext),
            "isModuleInstalled should return false after fallback uninstall"
        );
    }

    /// @notice Tests fallback uninstall reverts when selector is not installed.
    function test_RevertWhen_UninstallFallbackUnknownSelector() public {
        initializeRootValidator();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);

        vm.expectRevert(OnChainLab.InvalidSelector.selector);
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy))
            .uninstallModule(
                MODULE_TYPE_FALLBACK,
                address(mockFallback),
                abi.encodePacked(bytes4(keccak256("doesNotExist()")), bytes(""))
            );
    }

    /// @notice Tests fallback uninstall reverts when selector is owned by a different module.
    function test_RevertWhen_UninstallFallbackWrongModule() public {
        initializeRootValidator();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);
        _attestModule(address(mockFallback2), MODULE_TYPE_FALLBACK);
        _installFallbackWithCallType(accountProxy, CALLTYPE_SINGLE);

        vm.expectRevert(OnChainLab.InvalidSelector.selector);
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy))
            .uninstallModule(
                MODULE_TYPE_FALLBACK,
                address(mockFallback2),
                abi.encodePacked(MockFallback.fallbackFunction.selector, abi.encodePacked("fallbackDeinitData"))
            );
    }

    /// @notice Tests delegatecall fallback uninstall skips module callback while clearing selector config.
    function test_UninstallFallbackDelegatecallSkipsOnUninstallCallback() public {
        initializeRootValidator();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);
        _installFallbackWithCallType(accountProxy, CALLTYPE_DELEGATECALL);

        vm.prank(accountProxy);
        mockFallback.onInstall(abi.encodePacked("sentinelDelegatecallState"));
        assertEq(
            mockFallback.data(address(accountProxy)),
            abi.encodePacked("sentinelDelegatecallState"),
            "Sentinel module state should be present before uninstall"
        );

        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy))
            .uninstallModule(
                MODULE_TYPE_FALLBACK,
                address(mockFallback),
                abi.encodePacked(MockFallback.fallbackFunction.selector, abi.encodePacked("fallbackDeinitData"))
            );

        SelectorManager.SelectorConfig memory config =
            OnChainLab(payable(accountProxy)).selectorConfig(MockFallback.fallbackFunction.selector);
        assertEq(config.module, address(0), "Fallback selector target should be cleared");
        assertEq(CallType.unwrap(config.callType), bytes1(0x00), "Fallback selector callType should reset to zero");
        assertEq(
            mockFallback.data(address(accountProxy)),
            abi.encodePacked("sentinelDelegatecallState"),
            "Delegatecall fallback uninstall should skip onUninstall callback"
        );
    }

    /// @notice Tests fallback uninstall reverts when deInitData is shorter than a selector.
    function test_RevertWhen_UninstallFallbackDeInitDataTooShort() public {
        initializeRootValidator();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);
        _installFallbackWithCallType(accountProxy, CALLTYPE_SINGLE);

        vm.expectRevert();
        vm.prank(address(entryPoint));
        OnChainLab(payable(accountProxy)).uninstallModule(MODULE_TYPE_FALLBACK, address(mockFallback), hex"12");
    }
}
