// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {Vm} from "forge-std-1.12.0/src/Vm.sol";
import {OnChainLabTestSetup} from "test/base/OnChainLabTestSetup.sol";
import {OnChainLab} from "src/OnChainLab.sol";
import {IOnChainLab} from "src/interfaces/IOnChainLab.sol";
import {IOnChainLabFactory} from "src/interfaces/IOnChainLabFactory.sol";
import {ILabNFT} from "src/interfaces/ILabNFT.sol";
import {IERC7484Registry} from "src/interfaces/IERC7484Registry.sol";
import {ERC7484Registry} from "src/ERC7484Registry/ERC7484Registry.sol";
import {RootValidator} from "src/modules/validator/RootValidator.sol";
import {OnChainLabFactory} from "src/factory/OnChainLabFactory.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";
import {IERC7579Account} from "src/interfaces/IERC7579Account.sol";
import {MODULE_TYPE_EXECUTOR, MODULE_TYPE_FALLBACK} from "src/types/Constants.sol";
import {InstallExecutorData, InstallFallbackData} from "src/types/Structs.sol";
import {CallType, CallerPolicy} from "src/types/Types.sol";
import {CALLTYPE_SINGLE} from "src/types/Constants.sol";
import {SelectorManager} from "src/core/SelectorManager.sol";
import {IEntryPoint} from "src/interfaces/IEntryPoint.sol";
import {PackedUserOperation} from "src/interfaces/PackedUserOperation.sol";
import {MockFallback} from "test/mock/MockFallback.sol";

/// @notice Minimal contract that rejects ETH transfers (for testing WithdrawFailed).
contract RejectETH {
    receive() external payable {
        revert("no ETH");
    }
}

/// @title DataEventsGettersTest
/// @notice Tests for all frontend related data and events.
contract DataEventsGettersTest is OnChainLabTestSetup {
    // Re-declare events locally for vm.expectEmit
    event AccountProvisioned(
        uint256 indexed tokenId, address indexed account, address indexed initiator, bool mintedInSameTx
    );
    event DerivationConfigBound(address indexed config, address indexed configurator);
    event ModuleAttested(
        address indexed module, address indexed attester, uint256 indexed moduleType, uint48 expirationTime
    );
    event ModuleRevoked(address indexed module, address indexed attester, uint48 revocationTime);
    event AttesterTrustConfigured(address indexed account, uint8 threshold, address[] attesters);
    event WithdrawExecuted(address indexed to, uint256 amount);
    event EntryPointDepositExecuted(uint256 amount);
    event EntryPointWithdrawExecuted(address indexed to, uint256 amount);
    event NonceInvalidated(uint32 newNonce);
    event FallbackSelectorInstalled(
        bytes4 indexed selector, address indexed module, CallType callType, CallerPolicy callerPolicy
    );
    event FallbackSelectorUninstalled(bytes4 indexed selector, address indexed module);
    event RootValidatorUnregistered(address indexed onchainlab);

    function setUp() public override {
        super.setUp();
    }

    // ========================================================================
    // NonceInvalidated event
    // ========================================================================

    function test_InvalidateNonce_EmitsNonceInvalidated() public {
        createOclAccount();
        OnChainLab account = OnChainLab(payable(accountProxy));

        vm.expectEmit(true, true, true, true);
        emit NonceInvalidated(5);

        vm.prank(user1);
        account.invalidateNonce(5);
    }

    function test_InvalidateNonce_EmitsWhenOnlyValidNonceFromChanges() public {
        createOclAccount();
        OnChainLab account = OnChainLab(payable(accountProxy));

        // currentNonce starts at 2 (after install). Set validNonceFrom to 2 (which is <= currentNonce).
        // This should still emit.
        vm.expectEmit(true, true, true, true);
        emit NonceInvalidated(2);

        vm.prank(user1);
        account.invalidateNonce(2);
    }

    // ========================================================================
    // Duplicate ModuleInstalled removal verification
    // ========================================================================

    function test_InstallExecutor_EmitsModuleInstalledOnce() public {
        createOclAccount();
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);

        bytes memory initData = abi.encode(InstallExecutorData({executorData: bytes("")}));
        bytes memory callData = abi.encodeWithSelector(
            OnChainLab.installModule.selector, MODULE_TYPE_EXECUTOR, address(mockExecutor), initData
        );

        PackedUserOperation memory userOp = _buildAndSignUserOp(callData);

        vm.recordLogs();
        _executeUserOp(userOp);

        // Count ModuleInstalled events
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 moduleInstalledSig = keccak256("ModuleInstalled(uint256,address)");
        uint256 count = 0;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == moduleInstalledSig) {
                count++;
            }
        }
        assertEq(count, 1, "ModuleInstalled should be emitted exactly once");
    }

    function test_InstallFallback_EmitsModuleInstalledOnce() public {
        createOclAccount();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);

        bytes4 sel = MockFallback.fallbackFunction.selector;
        bytes memory initData = abi.encode(
            InstallFallbackData({
                selector: sel,
                callType: CALLTYPE_SINGLE,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                selectorData: bytes(""),
                overwrite: false
            })
        );
        bytes memory callData = abi.encodeWithSelector(
            OnChainLab.installModule.selector, MODULE_TYPE_FALLBACK, address(mockFallback), initData
        );

        PackedUserOperation memory userOp = _buildAndSignUserOp(callData);

        vm.recordLogs();
        _executeUserOp(userOp);

        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 moduleInstalledSig = keccak256("ModuleInstalled(uint256,address)");
        uint256 count = 0;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == moduleInstalledSig) {
                count++;
            }
        }
        assertEq(count, 1, "ModuleInstalled should be emitted exactly once for fallback");
    }

    // ========================================================================
    // ERC7484Registry events
    // ========================================================================

    function test_Attest_EmitsModuleAttested() public {
        address module = address(mockExecutor);
        vm.expectEmit(true, true, true, true);
        emit ModuleAttested(module, moleculeRegistryAttestor, MODULE_TYPE_EXECUTOR, 0);

        vm.prank(moleculeRegistryAttestor);
        ERC7484Registry(address(erc7484registry)).attest(module, MODULE_TYPE_EXECUTOR, 0, bytes(""));
    }

    function test_Revoke_EmitsModuleRevoked() public {
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);

        vm.expectEmit(true, true, false, true);
        emit ModuleRevoked(address(mockExecutor), moleculeRegistryAttestor, uint48(block.timestamp));

        vm.prank(moleculeRegistryAttestor);
        ERC7484Registry(address(erc7484registry)).revoke(address(mockExecutor));
    }

    function test_TrustAttesters_EmitsAttesterTrustConfigured() public {
        address acct = makeAddr("testAccount");
        address[] memory attesters = new address[](1);
        attesters[0] = moleculeRegistryAttestor;

        vm.expectEmit(true, true, true, true);
        emit AttesterTrustConfigured(acct, 1, attesters);

        vm.prank(acct);
        ERC7484Registry(address(erc7484registry)).trustAttesters(1, attesters);
    }

    // ========================================================================
    // AccountProvisioned event
    // ========================================================================

    function test_CreateAccount_EmitsAccountProvisioned() public {
        vm.prank(user1);
        labNft.mint(user1);

        uint256 tokenId = 0;
        address expectedAccount = onChainLabFactory.accountOfToken(tokenId);

        vm.expectEmit(true, true, true, true);
        emit AccountProvisioned(tokenId, expectedAccount, user1, false);

        vm.prank(user1);
        onChainLabFactory.createAccount(tokenId);
    }

    function test_MintAndCreateAccount_EmitsAccountProvisioned() public {
        // We can't predict the exact account address ahead of time, so just check indexed params
        vm.expectEmit(true, false, true, false);
        emit AccountProvisioned(0, address(0), user1, true);

        vm.prank(user1);
        onChainLabFactory.mintAndCreateAccount(user1);
    }

    // ========================================================================
    // DerivationConfigBound event
    // ========================================================================

    // Tested implicitly by setUp() calling setDerivationConfig. Explicit test:
    function test_SetDerivationConfig_EmitsDerivationConfigBound() public {
        // Need a fresh factory without derivation config set
        vm.startPrank(deployer);

        // Deploy a fresh LabNFT for this test
        LabNFT freshLabNftImpl = new LabNFT();
        ERC1967Proxy freshLabNftProxy =
            new ERC1967Proxy(address(freshLabNftImpl), abi.encodeCall(LabNFT.initialize, (deployer)));
        LabNFT freshLabNft = LabNFT(address(freshLabNftProxy));

        OnChainLabFactory freshFactory = new OnChainLabFactory(
            address(erc6551Registry),
            address(erc7484registry),
            address(freshLabNft),
            moleculeRegistryAttestor,
            address(entryPoint),
            address(rootValidator),
            deployer,
            deployer
        );

        OclDerivationConfig freshConfig =
            new OclDerivationConfig(address(erc6551Registry), freshFactory.ROUTER(), address(freshLabNft), deployer);
        freshConfig.setFactory(address(freshFactory));
        freshLabNft.setDerivationConfig(address(freshConfig));

        vm.expectEmit(true, true, true, true);
        emit DerivationConfigBound(address(freshConfig), deployer);

        freshFactory.setDerivationConfig(address(freshConfig));
        vm.stopPrank();
    }

    // ========================================================================
    // WithdrawExecuted event + WithdrawFailed revert
    // ========================================================================

    function test_Withdraw_EmitsWithdrawExecuted() public {
        createOclAccount();
        OnChainLab account = OnChainLab(payable(accountProxy));
        vm.deal(accountProxy, 1 ether);

        address recipient = makeAddr("recipient");
        uint256 balanceBefore = recipient.balance;

        vm.expectEmit(true, true, true, true);
        emit WithdrawExecuted(recipient, 0.5 ether);

        vm.prank(user1);
        account.withdraw(recipient, 0.5 ether);

        assertEq(recipient.balance - balanceBefore, 0.5 ether, "Recipient should receive ETH");
    }

    function test_Withdraw_RevertsOnFailedTransfer() public {
        createOclAccount();
        OnChainLab account = OnChainLab(payable(accountProxy));
        vm.deal(accountProxy, 1 ether);

        RejectETH rejecter = new RejectETH();

        vm.expectRevert(IOnChainLab.WithdrawFailed.selector);
        vm.prank(user1);
        account.withdraw(address(rejecter), 0.5 ether);
    }

    // ========================================================================
    // EntryPoint Deposit / Withdraw
    // ========================================================================

    function test_DepositToEntryPoint_IncreasesEntryPointBalance() public {
        createOclAccount();
        OnChainLab account = OnChainLab(payable(accountProxy));
        vm.deal(user1, 1 ether);

        uint256 depositBefore = entryPoint.balanceOf(payable(accountProxy));
        uint256 stateBefore = account.state();

        vm.expectEmit(true, true, true, true);
        emit EntryPointDepositExecuted(0.5 ether);

        vm.prank(user1);
        account.depositToEntryPoint{value: 0.5 ether}();

        assertEq(
            entryPoint.balanceOf(payable(accountProxy)) - depositBefore,
            0.5 ether,
            "EntryPoint balance should increase by msg.value"
        );
        assertEq(account.state(), stateBefore + 1, "state must advance");
    }

    function test_WithdrawFromEntryPoint_DecreasesEntryPointBalanceAndPaysRecipient() public {
        createOclAccount();
        OnChainLab account = OnChainLab(payable(accountProxy));

        // Pre-deposit so there is a balance to withdraw
        vm.deal(user1, 1 ether);
        vm.prank(user1);
        account.depositToEntryPoint{value: 0.5 ether}();

        address payable recipient = payable(makeAddr("epRecipient"));
        uint256 recipientBefore = recipient.balance;
        uint256 depositBefore = entryPoint.balanceOf(payable(accountProxy));
        uint256 stateBefore = account.state();

        vm.expectEmit(true, true, true, true);
        emit EntryPointWithdrawExecuted(recipient, 0.3 ether);

        vm.prank(user1);
        account.withdrawFromEntryPoint(recipient, 0.3 ether);

        assertEq(
            depositBefore - entryPoint.balanceOf(payable(accountProxy)),
            0.3 ether,
            "EntryPoint deposit should decrease by amount"
        );
        assertEq(recipient.balance - recipientBefore, 0.3 ether, "recipient should receive amount");
        assertEq(account.state(), stateBefore + 1, "state must advance");
    }

    function test_RevertWhen_DepositToEntryPoint_NonOwner() public {
        createOclAccount();
        OnChainLab account = OnChainLab(payable(accountProxy));
        address attacker = makeAddr("attacker");
        vm.deal(attacker, 1 ether);

        vm.expectRevert(IOnChainLab.InvalidCaller.selector);
        vm.prank(attacker);
        account.depositToEntryPoint{value: 0.1 ether}();
    }

    function test_RevertWhen_WithdrawFromEntryPoint_NonOwner() public {
        createOclAccount();
        OnChainLab account = OnChainLab(payable(accountProxy));
        address attacker = makeAddr("attacker");

        vm.expectRevert(IOnChainLab.InvalidCaller.selector);
        vm.prank(attacker);
        account.withdrawFromEntryPoint(payable(attacker), 0.1 ether);
    }

    // ========================================================================
    // Selector-granular fallback events
    // ========================================================================

    function test_InstallFallbackModule_EmitsFallbackSelectorInstalled() public {
        createOclAccount();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);

        bytes4 sel = MockFallback.fallbackFunction.selector;
        bytes memory initData = abi.encode(
            InstallFallbackData({
                selector: sel,
                callType: CALLTYPE_SINGLE,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                selectorData: bytes(""),
                overwrite: false
            })
        );
        bytes memory callData = abi.encodeWithSelector(
            OnChainLab.installModule.selector, MODULE_TYPE_FALLBACK, address(mockFallback), initData
        );

        PackedUserOperation memory userOp = _buildAndSignUserOp(callData);

        vm.recordLogs();
        _executeUserOp(userOp);

        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 fallbackInstalledSig = keccak256("FallbackSelectorInstalled(bytes4,address,bytes1,uint8)");
        bool found = false;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == fallbackInstalledSig) {
                found = true;
                break;
            }
        }
        assertTrue(found, "FallbackSelectorInstalled should be emitted");
    }

    function test_UninstallFallbackModule_EmitsFallbackSelectorUninstalled() public {
        createOclAccount();
        _attestModule(address(mockFallback), MODULE_TYPE_FALLBACK);

        // Install first
        bytes4 sel = MockFallback.fallbackFunction.selector;
        bytes memory installData = abi.encode(
            InstallFallbackData({
                selector: sel,
                callType: CALLTYPE_SINGLE,
                callerPolicy: CallerPolicy.ENTRYPOINT_ONLY,
                selectorData: bytes(""),
                overwrite: false
            })
        );
        bytes memory installCall = abi.encodeWithSelector(
            OnChainLab.installModule.selector, MODULE_TYPE_FALLBACK, address(mockFallback), installData
        );
        _executeUserOp(_buildAndSignUserOp(installCall));

        // Uninstall
        bytes memory deInitData = abi.encodePacked(sel, bytes(""));
        bytes memory uninstallCall = abi.encodeWithSelector(
            OnChainLab.uninstallModule.selector, MODULE_TYPE_FALLBACK, address(mockFallback), deInitData
        );

        vm.recordLogs();
        _executeUserOp(_buildAndSignUserOp(uninstallCall));

        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 fallbackUninstalledSig = keccak256("FallbackSelectorUninstalled(bytes4,address)");
        bool found = false;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == fallbackUninstalledSig) {
                found = true;
                break;
            }
        }
        assertTrue(found, "FallbackSelectorUninstalled should be emitted");
    }

    // ========================================================================
    // RootValidatorUnregistered event
    // ========================================================================

    function test_OnUninstall_EmitsRootValidatorUnregistered() public {
        createOclAccount();
        OnChainLab account = OnChainLab(payable(accountProxy));

        vm.expectEmit(true, true, true, true);
        emit RootValidatorUnregistered(accountProxy);

        vm.prank(accountProxy);
        RootValidator(address(rootValidator)).onUninstall(bytes(""));
    }

    // ========================================================================
    // Batch getters
    // ========================================================================

    function test_AccountsOfTokens_ReturnsBatchResults() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        labNft.mint(user1);
        labNft.mint(user1);
        vm.stopPrank();

        uint256[] memory tokenIds = new uint256[](3);
        tokenIds[0] = 0;
        tokenIds[1] = 1;
        tokenIds[2] = 2;

        address[] memory accounts = onChainLabFactory.accountsOfTokens(tokenIds);

        assertEq(accounts.length, 3, "Should return 3 accounts");
        for (uint256 i = 0; i < 3; i++) {
            assertEq(accounts[i], onChainLabFactory.accountOfToken(tokenIds[i]), "Batch result must match individual");
        }
    }

    function test_OclIdsOfTokens_ReturnsBatchResults() public {
        vm.startPrank(user1);
        labNft.mint(user1);
        labNft.mint(user1);
        vm.stopPrank();

        uint256[] memory tokenIds = new uint256[](2);
        tokenIds[0] = 0;
        tokenIds[1] = 1;

        bytes32[] memory ids = onChainLabFactory.oclIdsOfTokens(tokenIds);

        assertEq(ids.length, 2, "Should return 2 ids");
        for (uint256 i = 0; i < 2; i++) {
            assertEq(ids[i], onChainLabFactory.oclIdOfToken(tokenIds[i]), "Batch oclId must match individual");
        }
    }

    function test_AccountsOfTokens_EmptyArray() public {
        uint256[] memory empty = new uint256[](0);
        address[] memory result = onChainLabFactory.accountsOfTokens(empty);
        assertEq(result.length, 0, "Empty input should return empty output");
    }

    function test_AccountsOfTokens_RevertWhen_DerivationConfigNotSet() public {
        OnChainLabFactory unconfiguredFactory = _deployUnconfiguredFactory();

        uint256[] memory tokenIds = new uint256[](1);
        tokenIds[0] = 0;

        vm.expectRevert(IOnChainLabFactory.DerivationConfigNotSet.selector);
        unconfiguredFactory.accountsOfTokens(tokenIds);
    }

    // ========================================================================
    // ERC7484 attestation getters
    // ========================================================================

    function test_GetAttestation_ReturnsRecord() public {
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);

        IERC7484Registry.AttestationRecord memory record =
            ERC7484Registry(address(erc7484registry)).getAttestation(address(mockExecutor), moleculeRegistryAttestor);

        assertEq(record.attester, moleculeRegistryAttestor, "Attester should match");
        assertEq(record.moduleType, MODULE_TYPE_EXECUTOR, "Module type should match");
        assertTrue(record.createdAt > 0, "CreatedAt should be set");
        assertEq(record.revocationTime, 0, "Should not be revoked");
    }

    function test_GetAttestation_ReturnsZeroWhenNotFound() public {
        IERC7484Registry.AttestationRecord memory record =
            ERC7484Registry(address(erc7484registry)).getAttestation(address(mockExecutor), moleculeRegistryAttestor);

        assertEq(record.createdAt, 0, "CreatedAt should be zero");
        assertEq(record.attester, address(0), "Attester should be zero");
    }

    function test_GetAttesterConfig_ReturnsConfig() public {
        address acct = makeAddr("configAccount");
        address[] memory attesters = new address[](1);
        attesters[0] = moleculeRegistryAttestor;

        vm.prank(acct);
        ERC7484Registry(address(erc7484registry)).trustAttesters(1, attesters);

        (address[] memory returnedAttesters, uint256 threshold) =
            ERC7484Registry(address(erc7484registry)).getAttesterConfig(acct);

        assertEq(returnedAttesters.length, 1, "Should have 1 attester");
        assertEq(returnedAttesters[0], moleculeRegistryAttestor, "Attester should match");
        assertEq(threshold, 1, "Threshold should be 1");
    }

    function test_GetAttesterConfig_ReturnsEmptyWhenNotSet() public {
        address acct = makeAddr("unconfigured");
        (address[] memory attesters, uint256 threshold) =
            ERC7484Registry(address(erc7484registry)).getAttesterConfig(acct);

        assertEq(attesters.length, 0, "Should have no attesters");
        assertEq(threshold, 0, "Threshold should be 0");
    }

    function test_IsAttested_ReturnsTrueWhenValid() public {
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);

        address[] memory attesters = new address[](1);
        attesters[0] = moleculeRegistryAttestor;

        bool result = ERC7484Registry(address(erc7484registry)).isAttested(address(mockExecutor), attesters, 1);
        assertTrue(result, "Should return true for valid attestation");
    }

    function test_IsAttested_ReturnsFalseWhenRevoked() public {
        _attestModule(address(mockExecutor), MODULE_TYPE_EXECUTOR);
        _revokeModule(address(mockExecutor));

        address[] memory attesters = new address[](1);
        attesters[0] = moleculeRegistryAttestor;

        bool result = ERC7484Registry(address(erc7484registry)).isAttested(address(mockExecutor), attesters, 1);
        assertFalse(result, "Should return false for revoked attestation");
    }

    function test_IsAttested_ReturnsFalseWhenExpired() public {
        uint48 expirationTime = uint48(block.timestamp + 1);
        _attestModuleWithExpiry(address(mockExecutor), MODULE_TYPE_EXECUTOR, expirationTime);

        vm.warp(block.timestamp + 2);

        address[] memory attesters = new address[](1);
        attesters[0] = moleculeRegistryAttestor;

        bool result = ERC7484Registry(address(erc7484registry)).isAttested(address(mockExecutor), attesters, 1);
        assertFalse(result, "Should return false for expired attestation");
    }

    function test_IsAttested_ReturnsFalseForInvalidInputs() public {
        address[] memory empty = new address[](0);
        assertFalse(
            ERC7484Registry(address(erc7484registry)).isAttested(address(mockExecutor), empty, 1), "Empty attesters"
        );

        address[] memory attesters = new address[](1);
        attesters[0] = moleculeRegistryAttestor;
        assertFalse(
            ERC7484Registry(address(erc7484registry)).isAttested(address(mockExecutor), attesters, 0), "Zero threshold"
        );
        assertFalse(
            ERC7484Registry(address(erc7484registry)).isAttested(address(mockExecutor), attesters, 2),
            "Threshold > length"
        );

        // Unsorted attesters
        address[] memory unsorted = new address[](2);
        unsorted[0] = address(0xBBBB);
        unsorted[1] = address(0xAAAA);
        assertFalse(
            ERC7484Registry(address(erc7484registry)).isAttested(address(mockExecutor), unsorted, 1),
            "Unsorted attesters"
        );
    }

    // ========================================================================
    // Derivation config convenience getter
    // ========================================================================

    function test_GetDerivationConfigDetails_ReturnsCorrectValues() public view {
        (address registry, address router, address labNftAddr, uint256 chainId) =
            onChainLabFactory.getDerivationConfigDetails();

        assertEq(registry, address(erc6551Registry), "Registry should match");
        assertEq(router, onChainLabFactory.ROUTER(), "Router should match");
        assertEq(labNftAddr, address(labNft), "LabNFT should match");
        assertTrue(chainId > 0, "Chain ID should be set");
    }

    function test_GetDerivationConfigDetails_RevertWhen_NotSet() public {
        OnChainLabFactory unconfiguredFactory = _deployUnconfiguredFactory();

        vm.expectRevert(IOnChainLabFactory.DerivationConfigNotSet.selector);
        unconfiguredFactory.getDerivationConfigDetails();
    }

    // ========================================================================
    // Helpers
    // ========================================================================

    function _buildAndSignUserOp(bytes memory callData) internal returns (PackedUserOperation memory userOp) {
        bytes32 accountGasLimits = bytes32((uint256(500000) << 128) | uint256(500000));
        userOp = _createUserOp(
            accountProxy,
            entryPoint.getNonce(payable(accountProxy), 0),
            callData,
            accountGasLimits,
            bytes32((uint256(1e9) << 128) | uint256(20e9))
        );
        bytes32 userOpHash = entryPoint.getUserOpHash(userOp);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(user1PrivateKey, userOpHash);
        userOp.signature = abi.encodePacked(r, s, v);
    }

    /// @notice Deploys a factory without calling setDerivationConfig.
    function _deployUnconfiguredFactory() internal returns (OnChainLabFactory) {
        vm.prank(deployer);
        return new OnChainLabFactory(
            address(erc6551Registry),
            address(erc7484registry),
            address(labNft),
            moleculeRegistryAttestor,
            address(entryPoint),
            address(rootValidator),
            deployer,
            deployer
        );
    }

    function _executeUserOp(PackedUserOperation memory userOp) internal {
        vm.deal(bundler, 1 ether);
        vm.startPrank(bundler);
        entryPoint.depositTo{value: 1 ether}(payable(accountProxy));
        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = userOp;
        entryPoint.handleOps(ops, payable(deployer));
        vm.stopPrank();
    }
}

// Need these imports for the factory test
import {LabNFT} from "src/NFT/LabNFT.sol";
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";
import {OclDerivationConfig} from "src/core/OclDerivationConfig.sol";
