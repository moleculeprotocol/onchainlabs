// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Vm} from "forge-std-1.12.0/src/Vm.sol";
import {OnChainLabTestSetup} from "test/base/OnChainLabTestSetup.sol";
import {OnChainLab} from "src/OnChainLab.sol";
import {OnChainLabFactory} from "src/factory/OnChainLabFactory.sol";
import {LabNFT} from "src/NFT/LabNFT.sol";
import {OclDerivationConfig} from "src/core/OclDerivationConfig.sol";
import {OclIdLib} from "src/utils/OclIdLib.sol";

contract OclIdHandler {
    Vm internal constant VM = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    bytes32 internal constant OCL_IDENTITY_CREATED_SIG =
        keccak256("OclIdentityCreated(address,bytes32,uint256,bytes32,uint256)");

    OnChainLabFactory public immutable factory;
    LabNFT public immutable labNft;
    OclDerivationConfig public immutable derivationConfig;
    address public immutable deployer;

    address[] internal _actors;
    uint256[] internal _tokenIds;
    mapping(uint256 tokenId => bool seen) internal _tokenSeen;

    mapping(uint256 tokenId => uint256 count) public identityEventCount;

    constructor(
        OnChainLabFactory factory_,
        LabNFT labNft_,
        OclDerivationConfig derivationConfig_,
        address deployer_,
        address actor0,
        address actor1,
        address actor2
    ) {
        factory = factory_;
        labNft = labNft_;
        derivationConfig = derivationConfig_;
        deployer = deployer_;

        _actors.push(actor0);
        _actors.push(actor1);
        _actors.push(actor2);
    }

    function mintAndCreate(uint256 actorSeed) external {
        address actor = _actors[actorSeed % _actors.length];
        VM.recordLogs();
        VM.prank(actor);
        try factory.mintAndCreateAccount(actor) returns (address, uint256 tokenId) {
            _rememberToken(tokenId);
        } catch {}
        _captureIdentityEvents();
    }

    function createExisting(uint256 tokenSeed) external {
        if (_tokenIds.length == 0) return;
        uint256 tokenId = _tokenIds[tokenSeed % _tokenIds.length];
        address owner = labNft.ownerOf(tokenId);

        VM.recordLogs();
        VM.prank(owner);
        try factory.createAccount(tokenId) returns (address) {} catch {}
        _captureIdentityEvents();
    }

    function transferToken(uint256 tokenSeed, uint256 actorSeed) external {
        if (_tokenIds.length == 0) return;
        uint256 tokenId = _tokenIds[tokenSeed % _tokenIds.length];
        address from = labNft.ownerOf(tokenId);
        address to = _actors[actorSeed % _actors.length];
        if (to == from) {
            to = _actors[(actorSeed + 1) % _actors.length];
        }

        VM.prank(from);
        try labNft.safeTransferFrom(from, to, tokenId) {} catch {}
    }

    function rotateAuthorizedFactory(uint256 mode) external {
        address newFactory = mode % 2 == 0 ? address(factory) : deployer;
        VM.prank(deployer);
        try derivationConfig.setFactory(newFactory) {} catch {}
    }

    function tokenCount() external view returns (uint256) {
        return _tokenIds.length;
    }

    function tokenIdAt(uint256 index) external view returns (uint256) {
        return _tokenIds[index];
    }

    function _captureIdentityEvents() internal {
        Vm.Log[] memory logs = VM.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            if (
                logs[i].emitter != address(labNft) || logs[i].topics.length != 4
                    || logs[i].topics[0] != OCL_IDENTITY_CREATED_SIG
            ) continue;
            uint256 tokenId = uint256(logs[i].topics[3]);
            identityEventCount[tokenId]++;
            _rememberToken(tokenId);
        }
    }

    function _rememberToken(uint256 tokenId) internal {
        if (_tokenSeen[tokenId]) return;
        _tokenSeen[tokenId] = true;
        _tokenIds.push(tokenId);
    }
}

contract OclIdInvariantTest is OnChainLabTestSetup {
    OclIdHandler internal handler;
    address internal user2;
    address internal user3;

    function setUp() public override {
        super.setUp();

        user2 = makeAddr("IdentityInvariantUser2");
        user3 = makeAddr("IdentityInvariantUser3");

        handler = new OclIdHandler(onChainLabFactory, labNft, oclDerivationConfig, deployer, user1, user2, user3);
        targetContract(address(handler));
    }

    /// @notice Ensures all identity read surfaces always agree for every seen token.
    function invariant_OclIdConsistencyAcrossSurfaces() external view {
        uint256 count = handler.tokenCount();
        for (uint256 i = 0; i < count; i++) {
            uint256 tokenId = handler.tokenIdAt(i);

            address accountFromFactory = onChainLabFactory.accountOfToken(tokenId);
            address accountFromLabNft = labNft.accountOf(tokenId);
            address accountFromConfig = oclDerivationConfig.accountOf(tokenId);
            assertEq(accountFromFactory, accountFromLabNft, "account mismatch: factory vs labNft");
            assertEq(accountFromFactory, accountFromConfig, "account mismatch: factory vs config");

            bytes32 expectedOclId = OclIdLib.deriveEvmOclId(accountFromFactory, tokenId);
            assertEq(onChainLabFactory.oclIdOfToken(tokenId), expectedOclId, "factory oclId mismatch");
            assertEq(labNft.oclIdOf(tokenId), expectedOclId, "labNft oclId mismatch");
            assertEq(OnChainLab(payable(accountFromFactory)).oclId(), expectedOclId, "account oclId mismatch");
        }
    }

    /// @notice Ensures deterministic account derivation matches direct registry formula.
    function invariant_AccountDerivationMatchesRegistryFormula() external view {
        uint256 count = handler.tokenCount();
        for (uint256 i = 0; i < count; i++) {
            uint256 tokenId = handler.tokenIdAt(i);
            bytes32 salt = OclIdLib.deriveCanonicalSalt(address(labNft), tokenId);
            address expected = erc6551Registry.account(
                address(onChainLabRouter), salt, oclDerivationConfig.CANONICAL_CHAIN_ID(), address(labNft), tokenId
            );

            assertEq(onChainLabFactory.accountOfToken(tokenId), expected, "registry formula/accountOfToken mismatch");
        }
    }

    /// @notice Ensures identity lifecycle event is emitted at most once per token.
    function invariant_OclIdentityEventAtMostOncePerToken() external view {
        uint256 count = handler.tokenCount();
        for (uint256 i = 0; i < count; i++) {
            uint256 tokenId = handler.tokenIdAt(i);
            assertLe(handler.identityEventCount(tokenId), 1, "identity event emitted more than once");
        }
    }
}
