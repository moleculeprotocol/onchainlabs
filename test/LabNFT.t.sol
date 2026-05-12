// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {Vm} from "forge-std-1.12.0/src/Vm.sol";
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";
import {Initializable} from "@openzeppelin-contracts-5.6.0/proxy/utils/Initializable.sol";
import {IAccessControl} from "@openzeppelin-contracts-5.6.0/access/IAccessControl.sol";
import {ERC1967Utils} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Utils.sol";

import {ERC721} from "solady-0.1.26/src/tokens/ERC721.sol";

import {LabNFT} from "src/NFT/LabNFT.sol";
import {ILabNFT} from "src/interfaces/ILabNFT.sol";
import {INITIAL_LAB_MINT_FEE_WEI, MAX_LAB_MINT_FEE_WEI} from "src/types/Constants.sol";
import {MockLabNFTV2} from "test/mock/MockLabNFTV2.sol";
import {MockOclDerivationConfig} from "test/mock/MockOclDerivationConfig.sol";

import {OnChainLabTestSetup} from "test/base/OnChainLabTestSetup.sol";
import {OnChainLab} from "src/OnChainLab.sol";

// ============================================================================
// ISOLATED UNIT TESTS (no full stack dependency)
// ============================================================================

contract LabNFTTest is Test {
    /// @dev Mirror of INITIAL_LAB_MINT_FEE_WEI — every mint in this suite must forward at least this.
    uint256 internal constant MINT_FEE = 0.0022 ether;

    LabNFT internal labNft;
    LabNFT internal labNftImpl;

    address internal admin;
    address internal user1;
    address internal user2;
    address internal nonAdmin;

    event Mint(address indexed to, uint256 indexed tokenId);
    event Transfer(address indexed from, address indexed to, uint256 indexed id);
    event BaseURIUpdated(string newBaseURI);
    event Withdrawn(address indexed to, uint256 amount);
    event DerivationConfigUpdated(address indexed config);
    event OclTransfer(bytes32 indexed oclId, address indexed from, address indexed to, uint256 tokenId);
    event MintFeeUpdated(uint256 newFee);

    function setUp() public {
        admin = makeAddr("admin");
        user1 = makeAddr("user1");
        user2 = makeAddr("user2");
        nonAdmin = makeAddr("nonAdmin");

        labNftImpl = new LabNFT();
        ERC1967Proxy proxy = new ERC1967Proxy(address(labNftImpl), abi.encodeCall(LabNFT.initialize, (admin)));
        labNft = LabNFT(address(proxy));

        // Fund everyone who mints so that fee-forwarding always has budget.
        vm.deal(address(this), 100 ether);
        vm.deal(user1, 100 ether);
        vm.deal(user2, 100 ether);
        vm.deal(nonAdmin, 100 ether);
    }

    // ========================================================================
    // initialize() — Proxy Initialization
    // ========================================================================

    function test_Initialize_GrantsAdminRole() public view {
        assertTrue(labNft.hasRole(labNft.DEFAULT_ADMIN_ROLE(), admin), "admin should have DEFAULT_ADMIN_ROLE");
    }

    function test_Initialize_GrantsUpgraderRole() public view {
        assertTrue(labNft.hasRole(labNft.UPGRADER_ROLE(), admin), "admin should have UPGRADER_ROLE");
    }

    function test_Initialize_StateStartsClean() public view {
        assertEq(labNft.nextTokenId(), 0, "nextTokenId should be 0");
        assertEq(labNft.totalSupply(), 0, "totalSupply should be 0");
        assertEq(address(labNft.derivationConfig()), address(0), "derivationConfig should be zero");
    }

    function test_Initialize_MetadataCorrect() public view {
        assertEq(labNft.name(), "LabNFT", "name mismatch");
        assertEq(labNft.symbol(), "LAB", "symbol mismatch");
    }

    function test_RevertWhen_Initialize_ZeroAdmin() public {
        LabNFT impl = new LabNFT();
        vm.expectRevert(abi.encodeWithSelector(ILabNFT.InvalidAdmin.selector, address(0)));
        new ERC1967Proxy(address(impl), abi.encodeCall(LabNFT.initialize, (address(0))));
    }

    function test_RevertWhen_Initialize_CalledTwice() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        labNft.initialize(admin);
    }

    function test_RevertWhen_InitializeImplementationDirectly() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        labNftImpl.initialize(admin);
    }

    // ========================================================================
    // mint() — Sequential Public Minting
    // ========================================================================

    function test_Mint_AssignsSequentialTokenIds() public {
        uint256 id0 = labNft.mint{value: MINT_FEE}(user1);
        uint256 id1 = labNft.mint{value: MINT_FEE}(user2);
        uint256 id2 = labNft.mint{value: MINT_FEE}(user1);
        assertEq(id0, 0, "first tokenId should be 0");
        assertEq(id1, 1, "second tokenId should be 1");
        assertEq(id2, 2, "third tokenId should be 2");
    }

    function test_Mint_TransfersOwnership() public {
        uint256 tokenId = labNft.mint{value: MINT_FEE}(user1);
        assertEq(labNft.ownerOf(tokenId), user1, "owner mismatch");
    }

    function test_Mint_IncrementsTotalSupply() public {
        labNft.mint{value: MINT_FEE}(user1);
        assertEq(labNft.totalSupply(), 1, "totalSupply should be 1");
        labNft.mint{value: MINT_FEE}(user2);
        assertEq(labNft.totalSupply(), 2, "totalSupply should be 2");
    }

    function test_Mint_AdvancesNextTokenId() public {
        labNft.mint{value: MINT_FEE}(user1);
        assertEq(labNft.nextTokenId(), 1, "nextTokenId should be 1");
        labNft.mint{value: MINT_FEE}(user2);
        assertEq(labNft.nextTokenId(), 2, "nextTokenId should be 2");
    }

    function test_Mint_EmitsMintEvent() public {
        vm.expectEmit(true, true, false, false, address(labNft));
        emit Mint(user1, 0);
        labNft.mint{value: MINT_FEE}(user1);
    }

    function test_Mint_EmitsERC721TransferEvent() public {
        vm.expectEmit(true, true, true, false, address(labNft));
        emit Transfer(address(0), user1, 0);
        labNft.mint{value: MINT_FEE}(user1);
    }

    function test_Mint_AcceptsEther() public {
        vm.deal(user1, 1 ether);
        vm.prank(user1);
        labNft.mint{value: 0.1 ether}(user1);
        assertEq(address(labNft).balance, 0.1 ether, "contract should hold ETH");
    }

    function test_Mint_AnyoneCanCall() public {
        vm.prank(nonAdmin);
        uint256 tokenId = labNft.mint{value: MINT_FEE}(user1);
        assertEq(labNft.ownerOf(tokenId), user1, "mint should succeed for non-admin caller");
    }

    function test_Mint_MultipleMintsDifferentRecipients() public {
        labNft.mint{value: MINT_FEE}(user1);
        labNft.mint{value: MINT_FEE}(user2);
        labNft.mint{value: MINT_FEE}(user1);
        assertEq(labNft.balanceOf(user1), 2, "user1 balance mismatch");
        assertEq(labNft.balanceOf(user2), 1, "user2 balance mismatch");
        assertEq(labNft.ownerOf(0), user1);
        assertEq(labNft.ownerOf(1), user2);
        assertEq(labNft.ownerOf(2), user1);
    }

    // ========================================================================
    // setBaseURI() / tokenURI() — Metadata
    // ========================================================================

    function test_TokenURI_EmptyByDefault() public {
        labNft.mint{value: MINT_FEE}(user1);
        assertEq(labNft.tokenURI(0), "", "tokenURI should be empty by default");
    }

    function test_SetBaseURI_AdminCanSet() public {
        vm.prank(admin);
        labNft.setBaseURI("https://api.example.com/nft/");
    }

    function test_SetBaseURI_EmitsEvent() public {
        vm.expectEmit(false, false, false, true, address(labNft));
        emit BaseURIUpdated("https://api.example.com/nft/");
        vm.prank(admin);
        labNft.setBaseURI("https://api.example.com/nft/");
    }

    function test_TokenURI_ConcatenatesBaseAndId() public {
        labNft.mint{value: MINT_FEE}(user1);
        // Mint enough tokens to have tokenId 42
        for (uint256 i = 1; i <= 42; i++) {
            labNft.mint{value: MINT_FEE}(user1);
        }
        vm.prank(admin);
        labNft.setBaseURI("https://api.example.com/nft/");
        assertEq(labNft.tokenURI(42), "https://api.example.com/nft/42", "tokenURI concatenation mismatch");
    }

    function test_TokenURI_WorksForTokenIdZero() public {
        labNft.mint{value: MINT_FEE}(user1);
        vm.prank(admin);
        labNft.setBaseURI("https://api.example.com/nft/");
        assertEq(labNft.tokenURI(0), "https://api.example.com/nft/0", "tokenURI for id 0 mismatch");
    }

    function test_TokenURI_WorksForLargeTokenId() public {
        // Mint 1000 tokens so we have a large tokenId to test concatenation.
        for (uint256 i = 0; i < 1000; i++) {
            labNft.mint{value: MINT_FEE}(user1);
        }
        vm.prank(admin);
        labNft.setBaseURI("https://api.example.com/nft/");
        assertEq(labNft.tokenURI(999), "https://api.example.com/nft/999", "large tokenId URI mismatch");
    }

    function test_RevertWhen_TokenURI_NonexistentToken() public {
        vm.expectRevert(ERC721.TokenDoesNotExist.selector);
        labNft.tokenURI(12345);
    }

    function test_SetBaseURI_CanUpdateMultipleTimes() public {
        labNft.mint{value: MINT_FEE}(user1);
        vm.startPrank(admin);
        labNft.setBaseURI("https://a.com/");
        assertEq(labNft.tokenURI(0), "https://a.com/0");
        labNft.setBaseURI("https://b.com/");
        assertEq(labNft.tokenURI(0), "https://b.com/0");
        vm.stopPrank();
    }

    function test_SetBaseURI_CanClearToEmpty() public {
        labNft.mint{value: MINT_FEE}(user1);
        vm.startPrank(admin);
        labNft.setBaseURI("https://api.example.com/nft/");
        assertEq(labNft.tokenURI(0), "https://api.example.com/nft/0");
        labNft.setBaseURI("");
        assertEq(labNft.tokenURI(0), "", "tokenURI should be empty after clearing");
        vm.stopPrank();
    }

    function test_RevertWhen_SetBaseURI_NonAdmin() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, nonAdmin, labNft.DEFAULT_ADMIN_ROLE()
            )
        );
        vm.prank(nonAdmin);
        labNft.setBaseURI("https://evil.com/");
    }

    // ========================================================================
    // nextTokenId() — View
    // ========================================================================

    function test_NextTokenId_InitiallyZero() public view {
        assertEq(labNft.nextTokenId(), 0, "nextTokenId should be 0 initially");
    }

    function test_NextTokenId_ReflectsPublicMints() public {
        labNft.mint{value: MINT_FEE}(user1);
        labNft.mint{value: MINT_FEE}(user2);
        labNft.mint{value: MINT_FEE}(user1);
        assertEq(labNft.nextTokenId(), 3, "nextTokenId should be 3 after 3 mints");
    }

    // ========================================================================
    // withdraw() — ETH Recovery
    // ========================================================================

    function test_Withdraw_TransfersFullBalance() public {
        vm.deal(user1, 1 ether);
        vm.prank(user1);
        labNft.mint{value: 0.5 ether}(user1);

        uint256 adminBalanceBefore = admin.balance;
        vm.prank(admin);
        labNft.withdraw();

        assertEq(address(labNft).balance, 0, "contract balance should be 0");
        assertEq(admin.balance, adminBalanceBefore + 0.5 ether, "admin should receive all ETH");
    }

    function test_Withdraw_EmitsWithdrawnEvent() public {
        vm.deal(user1, 1 ether);
        vm.prank(user1);
        labNft.mint{value: 0.5 ether}(user1);

        vm.expectEmit(true, false, false, true, address(labNft));
        emit Withdrawn(admin, 0.5 ether);
        vm.prank(admin);
        labNft.withdraw();
    }

    function test_Withdraw_ZeroBalanceSucceeds() public {
        vm.expectEmit(true, false, false, true, address(labNft));
        emit Withdrawn(admin, 0);
        vm.prank(admin);
        labNft.withdraw();
    }

    function test_Withdraw_MultipleMintsThenWithdraw() public {
        vm.deal(user1, 10 ether);
        vm.startPrank(user1);
        labNft.mint{value: 0.1 ether}(user1);
        labNft.mint{value: 0.2 ether}(user1);
        labNft.mint{value: 0.3 ether}(user1);
        vm.stopPrank();

        assertEq(address(labNft).balance, 0.6 ether, "accumulated balance mismatch");

        uint256 adminBalanceBefore = admin.balance;
        vm.prank(admin);
        labNft.withdraw();
        assertEq(admin.balance, adminBalanceBefore + 0.6 ether, "admin should receive all accumulated ETH");
        assertEq(address(labNft).balance, 0, "contract balance should be 0 after withdraw");
    }

    function test_RevertWhen_Withdraw_NonAdmin() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, nonAdmin, labNft.DEFAULT_ADMIN_ROLE()
            )
        );
        vm.prank(nonAdmin);
        labNft.withdraw();
    }

    // ========================================================================
    // setDerivationConfig() — Access Control Migration
    // ========================================================================

    function test_SetDerivationConfig_AdminCanSet() public {
        address mockConfig = makeAddr("mockConfig");
        vm.etch(mockConfig, hex"00");
        vm.prank(admin);
        labNft.setDerivationConfig(mockConfig);
        assertEq(address(labNft.derivationConfig()), mockConfig, "derivationConfig mismatch");
    }

    function test_SetDerivationConfig_EmitsEvent() public {
        address mockConfig = makeAddr("mockConfig");
        vm.etch(mockConfig, hex"00");
        vm.expectEmit(true, false, false, false, address(labNft));
        emit DerivationConfigUpdated(mockConfig);
        vm.prank(admin);
        labNft.setDerivationConfig(mockConfig);
    }

    function test_RevertWhen_SetDerivationConfig_NonAdmin() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, nonAdmin, labNft.DEFAULT_ADMIN_ROLE()
            )
        );
        vm.prank(nonAdmin);
        labNft.setDerivationConfig(makeAddr("config"));
    }

    function test_RevertWhen_SetDerivationConfig_AlreadySet() public {
        address mockConfig = makeAddr("mockConfig");
        vm.etch(mockConfig, hex"00");
        vm.prank(admin);
        labNft.setDerivationConfig(mockConfig);

        vm.expectRevert(ILabNFT.DerivationConfigAlreadySet.selector);
        vm.prank(admin);
        labNft.setDerivationConfig(makeAddr("config2"));
    }

    function test_RevertWhen_SetDerivationConfig_ZeroAddress() public {
        vm.expectRevert(abi.encodeWithSelector(ILabNFT.InvalidDerivationConfig.selector, address(0)));
        vm.prank(admin);
        labNft.setDerivationConfig(address(0));
    }

    /// @notice Asserts `setDerivationConfig` rejects an EOA (no contract code at the
    ///         supplied address). Combined with the contract's set-once guard, accepting
    ///         a non-contract address would lock LabNFT to it until UUPS upgrade.
    function test_RevertWhen_SetDerivationConfig_NonContract() public {
        address eoa = makeAddr("eoa-no-code");
        vm.expectRevert(abi.encodeWithSelector(ILabNFT.InvalidDerivationConfig.selector, eoa));
        vm.prank(admin);
        labNft.setDerivationConfig(eoa);
    }

    // ========================================================================
    // UUPS Upgrade Tests
    // ========================================================================

    function test_Upgrade_UpgraderCanUpgrade() public {
        MockLabNFTV2 v2Impl = new MockLabNFTV2();
        vm.prank(admin);
        labNft.upgradeToAndCall(address(v2Impl), "");
        assertEq(MockLabNFTV2(address(labNft)).version(), 2, "upgrade to V2 failed");
    }

    function test_Upgrade_PreservesTokenState() public {
        labNft.mint{value: MINT_FEE}(user1);
        labNft.mint{value: MINT_FEE}(user2);
        vm.prank(admin);
        labNft.setBaseURI("https://api.example.com/nft/");

        MockLabNFTV2 v2Impl = new MockLabNFTV2();
        vm.prank(admin);
        labNft.upgradeToAndCall(address(v2Impl), "");

        assertEq(labNft.ownerOf(0), user1, "ownerOf(0) not preserved");
        assertEq(labNft.ownerOf(1), user2, "ownerOf(1) not preserved");
        assertEq(labNft.balanceOf(user1), 1, "balanceOf(user1) not preserved");
        assertEq(labNft.totalSupply(), 2, "totalSupply not preserved");
        assertEq(labNft.nextTokenId(), 2, "nextTokenId not preserved");
        assertEq(labNft.tokenURI(0), "https://api.example.com/nft/0", "tokenURI not preserved");
    }

    function test_Upgrade_PreservesRoles() public {
        MockLabNFTV2 v2Impl = new MockLabNFTV2();
        vm.prank(admin);
        labNft.upgradeToAndCall(address(v2Impl), "");

        assertTrue(labNft.hasRole(labNft.DEFAULT_ADMIN_ROLE(), admin), "admin role not preserved");
        assertTrue(labNft.hasRole(labNft.UPGRADER_ROLE(), admin), "upgrader role not preserved");
    }

    function test_Upgrade_PreservesDerivationConfig() public {
        address mockConfig = makeAddr("mockConfig");
        vm.etch(mockConfig, hex"00");
        vm.prank(admin);
        labNft.setDerivationConfig(mockConfig);

        MockLabNFTV2 v2Impl = new MockLabNFTV2();
        vm.prank(admin);
        labNft.upgradeToAndCall(address(v2Impl), "");

        assertEq(address(labNft.derivationConfig()), mockConfig, "derivationConfig not preserved");
    }

    function test_RevertWhen_Upgrade_NonUpgrader() public {
        MockLabNFTV2 v2Impl = new MockLabNFTV2();
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, nonAdmin, labNft.UPGRADER_ROLE()
            )
        );
        vm.prank(nonAdmin);
        labNft.upgradeToAndCall(address(v2Impl), "");
    }

    function test_RevertWhen_Upgrade_InvalidImplementation() public {
        // Attempting to upgrade to a non-UUPS contract should revert.
        address notUups = address(new NotUUPS());
        vm.expectRevert();
        vm.prank(admin);
        labNft.upgradeToAndCall(notUups, "");
    }

    // ========================================================================
    // Role Governance & Lifecycle
    // ========================================================================

    function test_RoleAdmin_DefaultAdminControlsUpgraderRole() public view {
        assertEq(
            labNft.getRoleAdmin(labNft.UPGRADER_ROLE()),
            labNft.DEFAULT_ADMIN_ROLE(),
            "UPGRADER_ROLE admin should be DEFAULT_ADMIN_ROLE"
        );
    }

    function test_GrantRole_DefaultAdminCanGrantUpgrader() public {
        address upgradeOperator = makeAddr("upgradeOperator");
        bytes32 upgraderRole = labNft.UPGRADER_ROLE();
        vm.prank(admin);
        labNft.grantRole(upgraderRole, upgradeOperator);
        assertTrue(labNft.hasRole(upgraderRole, upgradeOperator), "upgradeOperator should have UPGRADER_ROLE");
    }

    function test_RevertWhen_GrantRole_NonAdmin() public {
        bytes32 upgraderRole = labNft.UPGRADER_ROLE();
        bytes32 adminRole = labNft.DEFAULT_ADMIN_ROLE();
        vm.expectRevert(
            abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, nonAdmin, adminRole)
        );
        vm.prank(nonAdmin);
        labNft.grantRole(upgraderRole, nonAdmin);
    }

    function test_RevokeRole_DefaultAdminCanRevokeUpgrader() public {
        address upgradeOperator = makeAddr("upgradeOperator");
        vm.startPrank(admin);
        labNft.grantRole(labNft.UPGRADER_ROLE(), upgradeOperator);
        labNft.revokeRole(labNft.UPGRADER_ROLE(), upgradeOperator);
        vm.stopPrank();
        assertFalse(
            labNft.hasRole(labNft.UPGRADER_ROLE(), upgradeOperator), "upgradeOperator should not have UPGRADER_ROLE"
        );
    }

    function test_RevertWhen_Upgrade_AfterUpgraderRoleRevoked() public {
        address upgradeOperator = makeAddr("upgradeOperator");
        vm.startPrank(admin);
        labNft.grantRole(labNft.UPGRADER_ROLE(), upgradeOperator);
        labNft.revokeRole(labNft.UPGRADER_ROLE(), upgradeOperator);
        vm.stopPrank();

        MockLabNFTV2 v2Impl = new MockLabNFTV2();
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, upgradeOperator, labNft.UPGRADER_ROLE()
            )
        );
        vm.prank(upgradeOperator);
        labNft.upgradeToAndCall(address(v2Impl), "");
    }

    function test_RoleSplit_AdminAndUpgraderCanBeDifferent() public {
        address upgradeOperator = makeAddr("upgradeOperator");
        vm.startPrank(admin);
        labNft.grantRole(labNft.UPGRADER_ROLE(), upgradeOperator);
        labNft.revokeRole(labNft.UPGRADER_ROLE(), admin);
        vm.stopPrank();

        // upgradeOperator can upgrade
        MockLabNFTV2 v2Impl = new MockLabNFTV2();
        vm.prank(upgradeOperator);
        labNft.upgradeToAndCall(address(v2Impl), "");
        assertEq(MockLabNFTV2(address(labNft)).version(), 2, "upgradeOperator should upgrade");

        // admin retains config/withdraw authority
        assertTrue(labNft.hasRole(labNft.DEFAULT_ADMIN_ROLE(), admin), "admin should retain DEFAULT_ADMIN_ROLE");
        assertFalse(labNft.hasRole(labNft.UPGRADER_ROLE(), admin), "admin should not have UPGRADER_ROLE");
    }

    // ========================================================================
    // supportsInterface() — ERC165
    // ========================================================================

    function test_SupportsInterface_ERC721() public view {
        assertTrue(labNft.supportsInterface(0x80ac58cd), "should support ERC721");
    }

    function test_SupportsInterface_ERC165() public view {
        assertTrue(labNft.supportsInterface(0x01ffc9a7), "should support ERC165");
    }

    function test_SupportsInterface_AccessControl() public view {
        assertTrue(labNft.supportsInterface(0x7965db0b), "should support AccessControl");
    }

    function test_SupportsInterface_InvalidId() public view {
        assertFalse(labNft.supportsInterface(0xffffffff), "should not support 0xffffffff");
    }

    // ========================================================================
    // ERC721 Core Behavior (via Proxy)
    // ========================================================================

    function test_TransferFrom_Works() public {
        labNft.mint{value: MINT_FEE}(user1);
        vm.prank(user1);
        labNft.transferFrom(user1, user2, 0);
        assertEq(labNft.ownerOf(0), user2, "transfer failed");
        assertEq(labNft.balanceOf(user1), 0, "user1 balance should be 0");
        assertEq(labNft.balanceOf(user2), 1, "user2 balance should be 1");
    }

    function test_TransferFrom_EmitsOclTransferEvent() public {
        MockOclDerivationConfig mockConfig = new MockOclDerivationConfig();
        vm.prank(admin);
        labNft.setDerivationConfig(address(mockConfig));

        labNft.mint{value: MINT_FEE}(user1);
        bytes32 expectedOclId = labNft.oclIdOf(0);

        vm.expectEmit(true, true, true, true, address(labNft));
        emit OclTransfer(expectedOclId, user1, user2, 0);

        vm.prank(user1);
        labNft.transferFrom(user1, user2, 0);
    }

    function test_Mint_EmitsOclTransferEvent_WhenDerivationConfigSet() public {
        MockOclDerivationConfig mockConfig = new MockOclDerivationConfig();
        vm.prank(admin);
        labNft.setDerivationConfig(address(mockConfig));

        bytes32 expectedOclId = labNft.oclIdOf(0);

        vm.expectEmit(true, true, true, true, address(labNft));
        emit OclTransfer(expectedOclId, address(0), user1, 0);

        labNft.mint{value: MINT_FEE}(user1);
    }

    function test_SafeTransferFrom_Works() public {
        labNft.mint{value: MINT_FEE}(user1);
        vm.prank(user1);
        labNft.safeTransferFrom(user1, user2, 0);
        assertEq(labNft.ownerOf(0), user2, "safeTransfer failed");
    }

    function test_Approve_Works() public {
        labNft.mint{value: MINT_FEE}(user1);
        vm.prank(user1);
        labNft.approve(user2, 0);
        vm.prank(user2);
        labNft.transferFrom(user1, user2, 0);
        assertEq(labNft.ownerOf(0), user2, "approved transfer failed");
    }

    function test_SetApprovalForAll_Works() public {
        labNft.mint{value: MINT_FEE}(user1);
        labNft.mint{value: MINT_FEE}(user1);
        vm.prank(user1);
        labNft.setApprovalForAll(user2, true);
        vm.prank(user2);
        labNft.transferFrom(user1, user2, 0);
        assertEq(labNft.ownerOf(0), user2, "operator transfer failed");
    }

    function test_BalanceOf_TracksCorrectly() public {
        labNft.mint{value: MINT_FEE}(user1);
        labNft.mint{value: MINT_FEE}(user1);
        labNft.mint{value: MINT_FEE}(user1);
        labNft.mint{value: MINT_FEE}(user2);
        assertEq(labNft.balanceOf(user1), 3, "user1 balance should be 3");
        assertEq(labNft.balanceOf(user2), 1, "user2 balance should be 1");
    }

    function test_RevertWhen_OwnerOf_NonexistentToken() public {
        vm.expectRevert(ERC721.TokenDoesNotExist.selector);
        labNft.ownerOf(999);
    }

    // ========================================================================
    // Bound-Account Transfer Protection
    // ========================================================================

    function test_RevertWhen_TransferFromToBoundAccount() public {
        MockOclDerivationConfig mockConfig = new MockOclDerivationConfig();
        vm.prank(admin);
        labNft.setDerivationConfig(address(mockConfig));

        address boundAccount = makeAddr("boundAccount");
        mockConfig.setAccount(0, boundAccount);

        labNft.mint{value: MINT_FEE}(user1);

        vm.expectRevert(abi.encodeWithSelector(ILabNFT.TransferToBoundAccountForbidden.selector, 0, boundAccount));
        vm.prank(user1);
        labNft.transferFrom(user1, boundAccount, 0);
    }

    function test_RevertWhen_SafeTransferFromToBoundAccount() public {
        MockOclDerivationConfig mockConfig = new MockOclDerivationConfig();
        vm.prank(admin);
        labNft.setDerivationConfig(address(mockConfig));

        address boundAccount = makeAddr("boundAccount");
        mockConfig.setAccount(0, boundAccount);

        labNft.mint{value: MINT_FEE}(user1);

        vm.expectRevert(abi.encodeWithSelector(ILabNFT.TransferToBoundAccountForbidden.selector, 0, boundAccount));
        vm.prank(user1);
        labNft.safeTransferFrom(user1, boundAccount, 0);
    }

    function test_RevertWhen_MintToBoundAccount() public {
        MockOclDerivationConfig mockConfig = new MockOclDerivationConfig();
        vm.prank(admin);
        labNft.setDerivationConfig(address(mockConfig));

        address boundAccount = makeAddr("boundAccount");
        mockConfig.setAccount(0, boundAccount);

        vm.expectRevert(abi.encodeWithSelector(ILabNFT.TransferToBoundAccountForbidden.selector, 0, boundAccount));
        vm.prank(user1);
        labNft.mint{value: MINT_FEE}(boundAccount);
    }

    function test_TransferFrom_AllowedToNonBoundAddress() public {
        MockOclDerivationConfig mockConfig = new MockOclDerivationConfig();
        vm.prank(admin);
        labNft.setDerivationConfig(address(mockConfig));
        mockConfig.setAccount(0, makeAddr("boundAccount"));

        labNft.mint{value: MINT_FEE}(user1);
        vm.prank(user1);
        labNft.transferFrom(user1, user2, 0);
        assertEq(labNft.ownerOf(0), user2, "non-bound transfer should succeed");
    }

    function test_BoundAccountCheck_NoOpWhenConfigUnset() public {
        // With no derivationConfig set, the pre-hook gracefully skips so deployment-window
        // mints/transfers work. Mirrors the existing _afterTokenTransfer pattern.
        labNft.mint{value: MINT_FEE}(user1);
        address arbitrary = makeAddr("anywhere");
        vm.prank(user1);
        labNft.transferFrom(user1, arbitrary, 0);
        assertEq(labNft.ownerOf(0), arbitrary, "transfer should succeed when config unset");
    }

    // ========================================================================
    // Mint Fee — Configuration & Enforcement
    // ========================================================================

    function test_Initialize_MintFeeDefaultsToInitialConstant() public view {
        assertEq(labNft.mintFeeWei(), INITIAL_LAB_MINT_FEE_WEI, "initial mint fee should match constant");
        assertEq(INITIAL_LAB_MINT_FEE_WEI, 0.0022 ether, "constant should be 0.0022 ether (~$5 at deploy)");
    }

    function test_SetMintFee_AdminCanIncrease() public {
        vm.prank(admin);
        labNft.setMintFee(1 ether);
        assertEq(labNft.mintFeeWei(), 1 ether, "fee should update to new value");
    }

    function test_SetMintFee_CanBeZero() public {
        vm.prank(admin);
        labNft.setMintFee(0);
        assertEq(labNft.mintFeeWei(), 0, "fee should be updatable to zero");
    }

    function test_SetMintFee_EmitsEvent() public {
        vm.expectEmit(false, false, false, true, address(labNft));
        emit MintFeeUpdated(1 ether);
        vm.prank(admin);
        labNft.setMintFee(1 ether);
    }

    function test_RevertWhen_SetMintFee_NonAdmin() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, nonAdmin, labNft.DEFAULT_ADMIN_ROLE()
            )
        );
        vm.prank(nonAdmin);
        labNft.setMintFee(1 ether);
    }

    function test_SetMintFee_AtMaxBoundaryWorks() public {
        vm.prank(admin);
        labNft.setMintFee(MAX_LAB_MINT_FEE_WEI);
        assertEq(labNft.mintFeeWei(), MAX_LAB_MINT_FEE_WEI, "fee at boundary should be accepted");
    }

    function test_RevertWhen_SetMintFee_AboveMaximum() public {
        uint256 tooHigh = MAX_LAB_MINT_FEE_WEI + 1;
        vm.expectRevert(abi.encodeWithSelector(ILabNFT.MintFeeExceedsMaximum.selector, tooHigh, MAX_LAB_MINT_FEE_WEI));
        vm.prank(admin);
        labNft.setMintFee(tooHigh);
    }

    function test_Mint_AcceptsExactFee() public {
        uint256 fee = labNft.mintFeeWei();
        vm.prank(user1);
        uint256 tokenId = labNft.mint{value: fee}(user1);
        assertEq(labNft.ownerOf(tokenId), user1, "owner mismatch");
        assertEq(address(labNft).balance, fee, "contract should retain the full fee");
    }

    function test_Mint_AcceptsOverpayWithoutRefund() public {
        uint256 fee = labNft.mintFeeWei();
        uint256 paid = fee + 0.01 ether;
        uint256 balanceBefore = user1.balance;
        vm.prank(user1);
        labNft.mint{value: paid}(user1);
        assertEq(address(labNft).balance, paid, "contract should retain the full overpayment");
        assertEq(user1.balance, balanceBefore - paid, "caller should not be refunded the excess");
    }

    function test_RevertWhen_Mint_InsufficientFee() public {
        uint256 fee = labNft.mintFeeWei();
        vm.expectRevert(abi.encodeWithSelector(ILabNFT.InsufficientMintFee.selector, fee - 1, fee));
        vm.prank(user1);
        labNft.mint{value: fee - 1}(user1);
    }

    function test_RevertWhen_Mint_ZeroValueAgainstDefaultFee() public {
        uint256 fee = labNft.mintFeeWei();
        vm.expectRevert(abi.encodeWithSelector(ILabNFT.InsufficientMintFee.selector, 0, fee));
        vm.prank(user1);
        labNft.mint(user1);
    }

    function test_Mint_SucceedsWithZeroValueAfterFeeCleared() public {
        vm.prank(admin);
        labNft.setMintFee(0);
        vm.prank(user1);
        uint256 tokenId = labNft.mint(user1);
        assertEq(labNft.ownerOf(tokenId), user1, "owner mismatch");
        assertEq(address(labNft).balance, 0, "contract should hold no ETH after zero-fee mint");
    }

    function test_Mint_RevertsAfterFeeIncreasedBeyondSentValue() public {
        uint256 oldFee = labNft.mintFeeWei();
        vm.prank(admin);
        labNft.setMintFee(oldFee * 10);

        vm.expectRevert(abi.encodeWithSelector(ILabNFT.InsufficientMintFee.selector, oldFee, oldFee * 10));
        vm.prank(user1);
        labNft.mint{value: oldFee}(user1);
    }

    function test_Withdraw_RecoversAccumulatedFees() public {
        uint256 fee = labNft.mintFeeWei();
        vm.prank(user1);
        labNft.mint{value: fee}(user1);
        vm.prank(user2);
        labNft.mint{value: fee + 0.005 ether}(user2);

        uint256 expected = fee + fee + 0.005 ether;
        assertEq(address(labNft).balance, expected, "contract balance should equal sum of fees + overpay");

        uint256 adminBalanceBefore = admin.balance;
        vm.prank(admin);
        labNft.withdraw();
        assertEq(admin.balance, adminBalanceBefore + expected, "admin should receive full accrued fees");
        assertEq(address(labNft).balance, 0, "contract should be drained");
    }

    // ========================================================================
    // Fuzz Tests
    // ========================================================================

    function testFuzz_Mint_SequentialIds(uint8 count) public {
        vm.assume(count > 0);
        for (uint256 i = 0; i < count; i++) {
            uint256 id = labNft.mint{value: MINT_FEE}(user1);
            assertEq(id, i, "tokenId mismatch");
        }
        assertEq(labNft.nextTokenId(), count, "nextTokenId mismatch");
        assertEq(labNft.totalSupply(), count, "totalSupply mismatch");
    }

    function testFuzz_Withdraw_ReceivesExactBalance(uint96 amount) public {
        // Mint is gated by mintFeeWei — ensure the fuzzed amount clears the fee floor.
        amount = uint96(bound(uint256(amount), MINT_FEE, type(uint96).max));
        vm.deal(user1, uint256(amount));
        vm.prank(user1);
        labNft.mint{value: amount}(user1);

        uint256 adminBalanceBefore = admin.balance;
        vm.prank(admin);
        labNft.withdraw();
        assertEq(admin.balance, adminBalanceBefore + amount, "withdraw amount mismatch");
        assertEq(address(labNft).balance, 0, "contract should be drained");
    }

    function testFuzz_BalanceOf_MatchesMintCount(uint8 count) public {
        vm.assume(count > 0);
        // Use a non-zero, non-precompile address
        address fuzzUser = makeAddr("fuzzUser");
        for (uint256 i = 0; i < count; i++) {
            labNft.mint{value: MINT_FEE}(fuzzUser);
        }
        assertEq(labNft.balanceOf(fuzzUser), count, "balanceOf mismatch");
    }

    function testFuzz_RevertWhen_SetMintFee_AboveMaximum(uint256 fee) public {
        fee = bound(fee, MAX_LAB_MINT_FEE_WEI + 1, type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(ILabNFT.MintFeeExceedsMaximum.selector, fee, MAX_LAB_MINT_FEE_WEI));
        vm.prank(admin);
        labNft.setMintFee(fee);
    }

    function testFuzz_TransferFrom_OnlyRevertsAtBoundAddress(address to) public {
        vm.assume(to != address(0));
        address boundAccount = makeAddr("boundAccount");
        vm.assume(to != boundAccount);

        MockOclDerivationConfig mockConfig = new MockOclDerivationConfig();
        vm.prank(admin);
        labNft.setDerivationConfig(address(mockConfig));
        mockConfig.setAccount(0, boundAccount);

        labNft.mint{value: MINT_FEE}(user1);
        vm.prank(user1);
        labNft.transferFrom(user1, to, 0);
        assertEq(labNft.ownerOf(0), to, "any non-bound address should be acceptable");
    }
}

// ============================================================================
// INTEGRATION TESTS (full stack)
// ============================================================================

contract LabNFTIntegrationTest is OnChainLabTestSetup {
    event OclIdentityCreated(
        address indexed account, bytes32 indexed oclId, uint256 indexed tokenId, bytes32 salt, uint256 canonicalChainId
    );

    function test_Mint_CompatibleWithFactoryCreateAccount() public {
        // Shared setup sets mintFeeWei to 0 for integration suites; no fee-forwarding needed.
        vm.prank(user1);
        uint256 tokenId = labNft.mint(user1);

        vm.prank(user1);
        address account = onChainLabFactory.createAccount(tokenId);
        assertTrue(account != address(0), "account should be created");
        assertTrue(account.code.length > 0, "account should have code");
    }

    function test_Mint_CompatibleWithMintAndCreateAccount() public {
        vm.prank(user1);
        (address account, uint256 tokenId) = onChainLabFactory.mintAndCreateAccount(user1);
        assertTrue(account != address(0), "account should be created");
        assertEq(labNft.ownerOf(tokenId), user1, "user1 should own the minted token");
    }

    function test_ProxyAddress_UsedInDerivation() public view {
        assertEq(oclDerivationConfig.LAB_NFT(), address(labNft), "derivation config should use proxy address");
    }

    /// @notice Verifies _identityNotified mapping survives a UUPS upgrade.
    /// @dev Pre-upgrade: mint + createAccount triggers notifyIdentityCreated (sets _identityNotified[tokenId] = true).
    ///      Post-upgrade: a second createAccount call must NOT emit OclIdentityCreated again (idempotency preserved).
    function test_Upgrade_PreservesIdentityNotified() public {
        // Pre-upgrade: mint and create account (triggers notifyIdentityCreated once).
        vm.prank(user1);
        (address account, uint256 tokenId) = onChainLabFactory.mintAndCreateAccount(user1);

        // Upgrade to V2.
        MockLabNFTV2 v2Impl = new MockLabNFTV2();
        vm.prank(deployer);
        labNft.upgradeToAndCall(address(v2Impl), "");

        // Post-upgrade: calling createAccount again should be idempotent — no duplicate identity event.
        vm.recordLogs();
        vm.prank(user1);
        onChainLabFactory.createAccount(tokenId);

        bytes32 eventSig = keccak256("OclIdentityCreated(address,bytes32,uint256,bytes32,uint256)");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 identityEventCount = 0;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(labNft) && logs[i].topics.length > 0 && logs[i].topics[0] == eventSig) {
                identityEventCount++;
            }
        }
        assertEq(identityEventCount, 0, "_identityNotified must survive upgrade - no duplicate event");

        // Verify V2 is active to confirm upgrade actually happened.
        assertEq(MockLabNFTV2(address(labNft)).version(), 2, "upgrade to V2 should be active");
    }

    function test_NotifyIdentityCreated_WorksThroughProxy() public {
        vm.recordLogs();
        vm.prank(user1);
        onChainLabFactory.mintAndCreateAccount(user1);

        bytes32 eventSig = keccak256("OclIdentityCreated(address,bytes32,uint256,bytes32,uint256)");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool found = false;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(labNft) && logs[i].topics.length > 0 && logs[i].topics[0] == eventSig) {
                found = true;
                break;
            }
        }
        assertTrue(found, "OclIdentityCreated should be emitted from proxy");
    }

    function test_RevertWhen_TransferFromLabNftToItsOwnBoundAccount_PoC() public {
        // Full-stack reproduction of the circular-ownership bypass: mint a token, deploy the bound
        // account, then attempt to transfer the token into its own bound account via the unsafe
        // transferFrom path. The pre-transfer hook must reject the transfer at source.
        vm.startPrank(user1);
        labNft.mint(user1);
        address accountProxy = _createAndInitializeAccount(bytes32(0), 0, true);
        vm.stopPrank();

        assertEq(labNft.ownerOf(0), user1, "user1 should own tokenId 0 before attempted transfer");

        vm.expectRevert(abi.encodeWithSelector(ILabNFT.TransferToBoundAccountForbidden.selector, 0, accountProxy));
        vm.prank(user1);
        labNft.transferFrom(user1, accountProxy, 0);

        assertEq(labNft.ownerOf(0), user1, "ownership must be unchanged after rejected transfer");
    }
}

// ============================================================================
// HELPER CONTRACTS
// ============================================================================

/// @notice Minimal non-UUPS contract for testing invalid upgrade targets.
contract NotUUPS {
    uint256 public value;
}
