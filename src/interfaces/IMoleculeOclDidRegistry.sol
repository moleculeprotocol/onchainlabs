// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

interface IMoleculeOclDidRegistry {
    struct OdfDataRoomInfo {
        string accountDid;
        string dataRoomDid;
    }

    struct LinkOdfDataRoomRequest {
        bytes32 oclId;
        OdfDataRoomInfo info;
        bytes32 requestId;
        uint256 deadline;
    }

    struct LinkOdfDataRoomSignatures {
        bytes accountSig;
        bytes dataRoomSig;
    }

    struct DidLinkRecord {
        bool active;
        uint64 version;
        uint64 updatedAt;
    }

    event DidLinked(
        bytes32 indexed oclId,
        bytes32 indexed provider,
        bytes32 indexed subject,
        bytes32 didHash,
        string canonicalDid,
        uint64 version,
        bytes32 requestId
    );

    event DidDeactivated(
        bytes32 indexed oclId,
        bytes32 indexed provider,
        bytes32 indexed subject,
        bytes32 didHash,
        uint64 version,
        bytes32 requestId
    );

    function linkOdfDataRoom(LinkOdfDataRoomRequest calldata req, LinkOdfDataRoomSignatures calldata sigs) external;
}
