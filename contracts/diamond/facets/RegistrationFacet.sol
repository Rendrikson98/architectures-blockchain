// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {LibAppStorage} from "../libraries/LibAppStorage.sol";

/**
 * @title RegistrationFacet
 * @notice Diamond facet implementing Phase 1: Registration.
 *         Functional parity with MasterContract registration logic.
 */
contract RegistrationFacet {
    using LibAppStorage for LibAppStorage.AppStorage;

    event ParticipantRegistered(address indexed account, LibAppStorage.ParticipantRole role, string name, uint256 timestamp);
    event ParticipantDeactivated(address indexed account, uint256 timestamp, string reason);
    event ParticipantRoleChanged(address indexed account, LibAppStorage.ParticipantRole oldRole, LibAppStorage.ParticipantRole newRole, uint256 timestamp);

    modifier onlyAdmin() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.participants[msg.sender].role == LibAppStorage.ParticipantRole.Admin, "RegistrationFacet: not admin");
        require(s.participants[msg.sender].isActive, "RegistrationFacet: not active");
        _;
    }

    modifier inRegistrationState() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.currentState == LibAppStorage.ProcessState.Registration, "RegistrationFacet: not in registration");
        _;
    }

    modifier notClosed() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(!s.isClosed, "RegistrationFacet: process closed");
        require(s.currentState != LibAppStorage.ProcessState.Cancelled, "RegistrationFacet: process cancelled");
        _;
    }

    function registerParticipant(
        address _account,
        LibAppStorage.ParticipantRole _role,
        string calldata _fullName,
        string calldata _organization,
        string calldata _email,
        bytes32 _credentialHash
    ) external onlyAdmin inRegistrationState notClosed {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(_account != address(0), "Registration: invalid address");
        require(s.participants[_account].account == address(0), "Registration: already registered");
        require(s.totalParticipants < s.registrationConfig.maxParticipants, "Registration: max participants reached");
        require(block.timestamp <= s.registrationConfig.registrationDeadline, "Registration: deadline passed");
        require(_role != LibAppStorage.ParticipantRole.None, "Registration: invalid role");
        require(bytes(_fullName).length > 0 && bytes(_fullName).length <= 128, "Registration: invalid name length");
        require(bytes(_organization).length > 0 && bytes(_organization).length <= 128, "Registration: invalid org length");
        require(bytes(_email).length > 0 && bytes(_email).length <= 64, "Registration: invalid email length");
        require(_credentialHash != bytes32(0), "Registration: invalid credential");

        uint256 quota = s.registrationConfig.roleQuotas[_role];
        if (quota > 0) {
            require(s.registrationConfig.roleFilled[_role] < quota, "Registration: role quota exceeded");
        }

        s.participants[_account] = LibAppStorage.Participant({
            account: _account,
            role: _role,
            fullName: _fullName,
            organization: _organization,
            email: _email,
            registeredAt: block.timestamp,
            isActive: true,
            reputationScore: 50,
            participationCount: 0,
            credentialHash: _credentialHash
        });
        s.participantList.push(_account);
        s.totalParticipants++;
        s.registrationConfig.roleFilled[_role]++;

        emit ParticipantRegistered(_account, _role, _fullName, block.timestamp);
    }

    function setRoleQuota(LibAppStorage.ParticipantRole _role, uint256 _quota)
        external onlyAdmin inRegistrationState notClosed
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(_role != LibAppStorage.ParticipantRole.None && _role != LibAppStorage.ParticipantRole.Admin, "Registration: invalid role for quota");
        require(_quota > 0 && _quota <= s.registrationConfig.maxParticipants, "Registration: invalid quota value");
        s.registrationConfig.roleQuotas[_role] = _quota;
    }

    function deactivateParticipant(address _account, string calldata _reason)
        external onlyAdmin notClosed
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.participants[_account].isActive, "Registration: participant already inactive");
        require(_account != s.owner, "Registration: cannot deactivate owner");
        require(bytes(_reason).length > 0, "Registration: reason required");

        s.participants[_account].isActive = false;
        emit ParticipantDeactivated(_account, block.timestamp, _reason);
    }

    function changeParticipantRole(address _account, LibAppStorage.ParticipantRole _newRole)
        external onlyAdmin notClosed
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.participants[_account].isActive, "Registration: participant not active");
        require(_newRole != LibAppStorage.ParticipantRole.None, "Registration: invalid new role");
        require(_account != s.owner, "Registration: cannot change owner role");

        LibAppStorage.ParticipantRole oldRole = s.participants[_account].role;
        require(oldRole != _newRole, "Registration: same role");

        s.registrationConfig.roleFilled[oldRole]--;
        s.registrationConfig.roleFilled[_newRole]++;
        s.participants[_account].role = _newRole;

        emit ParticipantRoleChanged(_account, oldRole, _newRole, block.timestamp);
    }

    function getParticipantDetails(address _account)
        external view returns (
            LibAppStorage.ParticipantRole role, string memory fullName, string memory organization,
            uint256 registeredAt, bool isActive, uint256 reputationScore
        )
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        LibAppStorage.Participant storage p = s.participants[_account];
        return (p.role, p.fullName, p.organization, p.registeredAt, p.isActive, p.reputationScore);
    }

    function getParticipantCount() external view returns (uint256) {
        return LibAppStorage.appStorage().totalParticipants;
    }

    function isRegistered(address _account) external view returns (bool) {
        return LibAppStorage.appStorage().participants[_account].account != address(0);
    }
}
