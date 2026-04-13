// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {LibAppStorage} from "./libraries/LibAppStorage.sol";

/**
 * @title DiamondInit
 * @notice Initializer contract called via delegatecall during Diamond deployment.
 *         Sets up initial process state (mirrors MasterContract constructor).
 */
contract DiamondInit {

    event ProcessCreated(uint256 indexed processId, string name, address creator, uint256 timestamp);
    event ParticipantRegistered(address indexed account, LibAppStorage.ParticipantRole role, string name, uint256 timestamp);

    function init(
        uint256 _processId,
        string calldata _name,
        string calldata _description,
        uint256 _maxParticipants,
        uint256 _registrationDeadline
    ) external {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();

        s.owner = msg.sender;
        s.processId = _processId;
        s.processName = _name;
        s.processDescription = _description;
        s.createdAt = block.timestamp;
        s.currentState = LibAppStorage.ProcessState.Registration;

        s.registrationConfig.maxParticipants = _maxParticipants;
        s.registrationConfig.registrationDeadline = _registrationDeadline;
        s.registrationConfig.requiresApproval = true;

        // Register deployer as admin
        s.participants[msg.sender] = LibAppStorage.Participant({
            account: msg.sender,
            role: LibAppStorage.ParticipantRole.Admin,
            fullName: "Process Owner",
            organization: "System",
            email: "",
            registeredAt: block.timestamp,
            isActive: true,
            reputationScore: 100,
            participationCount: 0,
            credentialHash: keccak256(abi.encodePacked(msg.sender, block.timestamp))
        });
        s.participantList.push(msg.sender);
        s.totalParticipants = 1;

        emit ProcessCreated(_processId, _name, msg.sender, block.timestamp);
        emit ParticipantRegistered(msg.sender, LibAppStorage.ParticipantRole.Admin, "Process Owner", block.timestamp);
    }
}
