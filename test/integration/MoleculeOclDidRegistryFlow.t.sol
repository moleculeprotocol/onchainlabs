// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std-1.12.0/src/Test.sol";
import {Strings} from "@openzeppelin-contracts-5.6.0/utils/Strings.sol";
import {ERC1967Proxy} from "@openzeppelin-contracts-5.6.0/proxy/ERC1967/ERC1967Proxy.sol";

import {LabNFT} from "src/NFT/LabNFT721A.sol";
import {ERC6551Registry} from "src/core/ERC6551Registry.sol";
import {ERC7484Registry} from "src/ERC7484Registry/ERC7484Registry.sol";
import {RootValidator} from "src/modules/validator/RootValidator.sol";
import {OnChainLabFactory} from "src/factory/OnChainLabFactory.sol";
import {OnChainLab} from "src/OnChainLab.sol";
import {OclDerivationConfig} from "src/core/OclDerivationConfig.sol";

import {IMoleculeOclDidRegistry} from "src/interfaces/IMoleculeOclDidRegistry.sol";
import {MoleculeOclDidRegistry} from "src/identity/MoleculeOclDidRegistry.sol";
import {
    DID_REGISTRY_ODF_DATA_ROOM_INFO_TYPEHASH,
    DID_REGISTRY_LINK_ODF_DATA_ROOM_REQUEST_TYPEHASH,
    DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
    DID_REGISTRY_PROVIDER_KAMU,
    DID_REGISTRY_SUBJECT_ACCOUNT,
    DID_REGISTRY_SUBJECT_DATA_ROOM,
    MOLECULE_OCL_DID_REGISTRY_EIP712_NAME,
    MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION
} from "src/types/Constants.sol";

contract MockEntryPoint {
    // No-op code-bearing contract used to satisfy factory constructor code-length checks.
}

contract MoleculeOclDidRegistryFlowTest is Test {
    address internal deployer;
    address internal user;
    address internal relayer;
    address internal moleculeRegistryAttestor;

    uint256 internal accountDidKey;
    address internal accountDidSigner;
    uint256 internal dataRoomDidKey;
    address internal dataRoomDidSigner;

    LabNFT internal labNft;
    ERC6551Registry internal erc6551Registry;
    ERC7484Registry internal erc7484Registry;
    RootValidator internal rootValidator;
    OnChainLabFactory internal onChainLabFactory;
    OclDerivationConfig internal oclDerivationConfig;
    MoleculeOclDidRegistry internal didRegistry;

    function setUp() public {
        deployer = makeAddr("deployer");
        user = makeAddr("user");
        relayer = makeAddr("relayer");
        moleculeRegistryAttestor = makeAddr("moleculeRegistryAttestor");

        (accountDidSigner, accountDidKey) = makeAddrAndKey("account-did-signer");
        (dataRoomDidSigner, dataRoomDidKey) = makeAddrAndKey("dataroom-did-signer");

        vm.startPrank(deployer);
        labNft = new LabNFT();
        erc6551Registry = new ERC6551Registry();
        erc7484Registry = new ERC7484Registry();
        rootValidator = new RootValidator();

        MockEntryPoint entryPoint = new MockEntryPoint();
        onChainLabFactory = new OnChainLabFactory(
            address(erc6551Registry),
            address(erc7484Registry),
            address(labNft),
            moleculeRegistryAttestor,
            address(entryPoint),
            address(rootValidator),
            deployer
        );

        oclDerivationConfig = new OclDerivationConfig(
            address(erc6551Registry), onChainLabFactory.ROUTER(), address(labNft), deployer
        );
        oclDerivationConfig.setFactory(address(onChainLabFactory));
        labNft.setDerivationConfig(address(oclDerivationConfig));
        onChainLabFactory.setDerivationConfig(address(oclDerivationConfig));

        MoleculeOclDidRegistry implementation = new MoleculeOclDidRegistry();
        bytes memory initData = abi.encodeCall(MoleculeOclDidRegistry.initialize, (deployer, relayer));
        ERC1967Proxy proxy = new ERC1967Proxy(address(implementation), initData);
        didRegistry = MoleculeOclDidRegistry(address(proxy));
        vm.stopPrank();
    }

    function _signRequest(IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req)
        internal
        view
        returns (IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs)
    {
        bytes32 digest = _digestForVerifier(req, address(didRegistry));
        (uint8 va, bytes32 ra, bytes32 sa) = vm.sign(accountDidKey, digest);
        (uint8 vd, bytes32 rd, bytes32 sd) = vm.sign(dataRoomDidKey, digest);
        sigs.accountSig = abi.encodePacked(ra, sa, va);
        sigs.dataRoomSig = abi.encodePacked(rd, sd, vd);
    }

    function _digestForVerifier(IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req, address verifyingContract)
        internal
        view
        returns (bytes32)
    {
        bytes32 structHash = keccak256(
            abi.encode(
                DID_REGISTRY_LINK_ODF_DATA_ROOM_REQUEST_TYPEHASH,
                req.oclId,
                keccak256(
                    abi.encode(
                        DID_REGISTRY_ODF_DATA_ROOM_INFO_TYPEHASH,
                        keccak256(bytes(req.info.accountDid)),
                        keccak256(bytes(req.info.dataRoomDid))
                    )
                ),
                req.requestId,
                req.deadline
            )
        );
        bytes32 domainSeparator = keccak256(
            abi.encode(
                DID_REGISTRY_EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_NAME)),
                keccak256(bytes(MOLECULE_OCL_DID_REGISTRY_EIP712_VERSION)),
                block.chainid,
                verifyingContract
            )
        );
        return keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash));
    }

    function _didFromAddress(address signer) internal view returns (string memory) {
        return string.concat("did:pkh:eip155:", vm.toString(block.chainid), ":", Strings.toChecksumHexString(signer));
    }

    function test_Flow_MintCreateThenBindDid() public {
        vm.prank(user);
        (address account,) = onChainLabFactory.mintAndCreateAccount(user);
        bytes32 oclId = OnChainLab(payable(account)).oclId();

        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = IMoleculeOclDidRegistry.LinkOdfDataRoomRequest({
            oclId: oclId,
            info: IMoleculeOclDidRegistry.OdfDataRoomInfo({
                accountDid: _didFromAddress(accountDidSigner),
                dataRoomDid: _didFromAddress(dataRoomDidSigner)
            }),
            requestId: keccak256("flow-request-1"),
            deadline: block.timestamp + 1 days
        });
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs = _signRequest(req);

        vm.prank(relayer);
        didRegistry.linkOdfDataRoom(req, sigs);

        bytes32 expectedAccountHash = keccak256(bytes(req.info.accountDid));
        bytes32 expectedDataRoomHash = keccak256(bytes(req.info.dataRoomDid));
        assertEq(
            didRegistry.activeDidHash(oclId, DID_REGISTRY_PROVIDER_KAMU, DID_REGISTRY_SUBJECT_ACCOUNT),
            expectedAccountHash,
            "account did hash mismatch"
        );
        assertEq(
            didRegistry.activeDidHash(oclId, DID_REGISTRY_PROVIDER_KAMU, DID_REGISTRY_SUBJECT_DATA_ROOM),
            expectedDataRoomHash,
            "data room did hash mismatch"
        );
        assertTrue(didRegistry.usedRequestId(req.requestId), "request id should be consumed");
    }

    function test_RevertWhen_FlowUsesWrongDomainVerifier() public {
        vm.prank(user);
        (address account,) = onChainLabFactory.mintAndCreateAccount(user);
        bytes32 oclId = OnChainLab(payable(account)).oclId();

        IMoleculeOclDidRegistry.LinkOdfDataRoomRequest memory req = IMoleculeOclDidRegistry.LinkOdfDataRoomRequest({
            oclId: oclId,
            info: IMoleculeOclDidRegistry.OdfDataRoomInfo({
                accountDid: _didFromAddress(accountDidSigner),
                dataRoomDid: _didFromAddress(dataRoomDidSigner)
            }),
            requestId: keccak256("flow-request-invalid-domain"),
            deadline: block.timestamp + 1 days
        });
        bytes32 badDigest = _digestForVerifier(req, address(0xBEEF));
        (uint8 va, bytes32 ra, bytes32 sa) = vm.sign(accountDidKey, badDigest);
        (uint8 vd, bytes32 rd, bytes32 sd) = vm.sign(dataRoomDidKey, badDigest);
        IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures memory sigs =
            IMoleculeOclDidRegistry.LinkOdfDataRoomSignatures({accountSig: abi.encodePacked(ra, sa, va), dataRoomSig: abi.encodePacked(rd, sd, vd)});

        vm.expectRevert();
        vm.prank(relayer);
        didRegistry.linkOdfDataRoom(req, sigs);
    }
}
