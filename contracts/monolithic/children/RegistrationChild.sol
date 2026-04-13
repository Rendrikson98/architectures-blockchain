// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../../shared/Types.sol";
import "../../shared/IPhaseContract.sol";

/**
 * @title RegistrationChild - Phase 1: Participant Registration
 * @notice Standalone child contract with dense registration logic.
 *         Called by the MasterContract orchestrator.
 */
contract RegistrationChild is IRegistrationChild {

    address public master;
    address public owner;

    // --- Storage ---
    struct RegistrationConfig {
        uint256 maxParticipants;
        uint256 registrationDeadline;
        bool requiresApproval;
        uint256 minimumReputation;
        mapping(ParticipantRole => uint256) roleQuotas;
        mapping(ParticipantRole => uint256) roleFilled;
    }

    mapping(address => Participant) public participants;
    address[] public participantList;
    RegistrationConfig public registrationConfig;
    uint256 public totalParticipants;

    modifier onlyMaster() {
        require(msg.sender == master, "Only master can call");
        _;
    }

    modifier onlyMasterOrOwner() {
        require(msg.sender == master || msg.sender == owner, "Not authorized");
        _;
    }

    constructor(
        address _master,
        uint256 _maxParticipants,
        uint256 _registrationDeadline,
        address _initialAdmin
    ) {
        master = _master;
        owner = _initialAdmin;
        registrationConfig.maxParticipants = _maxParticipants;
        registrationConfig.registrationDeadline = _registrationDeadline;
        registrationConfig.requiresApproval = true;
        registrationConfig.minimumReputation = 0;

        // Register the initial admin
        Participant storage p = participants[_initialAdmin];
        p.account = _initialAdmin;
        p.role = ParticipantRole.Admin;
        p.fullName = "Process Owner";
        p.organization = "System";
        p.email = "admin@system.local";
        p.registeredAt = block.timestamp;
        p.isActive = true;
        p.reputationScore = 100;
        p.participationCount = 0;
        p.credentialHash = bytes32(0);
        participantList.push(_initialAdmin);
        totalParticipants = 1;
        registrationConfig.roleFilled[ParticipantRole.Admin] = 1;

        emit ParticipantRegistered(_initialAdmin, ParticipantRole.Admin, "Process Owner", block.timestamp);
    }

    function registerParticipant(
        address _account,
        ParticipantRole _role,
        string calldata _fullName,
        string calldata _organization,
        string calldata _email,
        bytes32 _credentialHash
    ) external override onlyMaster {
        require(_account != address(0), "Invalid address");
        require(!participants[_account].isActive, "Already registered");
        require(participants[_account].registeredAt == 0, "Account previously used");
        require(_role != ParticipantRole.None, "Invalid role");
        require(bytes(_fullName).length > 0 && bytes(_fullName).length <= 128, "Invalid name length");
        require(bytes(_organization).length > 0 && bytes(_organization).length <= 128, "Invalid org length");
        require(bytes(_email).length > 0 && bytes(_email).length <= 128, "Invalid email length");
        require(totalParticipants < registrationConfig.maxParticipants, "Max participants reached");

        if (registrationConfig.registrationDeadline > 0) {
            require(block.timestamp <= registrationConfig.registrationDeadline, "Registration closed");
        }

        // Check role quota
        uint256 quota = registrationConfig.roleQuotas[_role];
        if (quota > 0) {
            require(registrationConfig.roleFilled[_role] < quota, "Role quota exceeded");
        }

        Participant storage p = participants[_account];
        p.account = _account;
        p.role = _role;
        p.fullName = _fullName;
        p.organization = _organization;
        p.email = _email;
        p.registeredAt = block.timestamp;
        p.isActive = true;
        p.reputationScore = 50;
        p.participationCount = 0;
        p.credentialHash = _credentialHash;

        participantList.push(_account);
        totalParticipants++;
        registrationConfig.roleFilled[_role]++;

        emit ParticipantRegistered(_account, _role, _fullName, block.timestamp);
    }

    function setRoleQuota(ParticipantRole _role, uint256 _quota) external override onlyMaster {
        require(_role != ParticipantRole.None, "Cannot set quota for None");
        require(_quota > 0, "Quota must be positive");
        require(_quota >= registrationConfig.roleFilled[_role], "Quota below current filled count");
        registrationConfig.roleQuotas[_role] = _quota;
    }

    function deactivateParticipant(address _account, string calldata _reason) external override onlyMaster {
        require(participants[_account].isActive, "Not active");
        require(bytes(_reason).length > 0, "Reason required");
        require(bytes(_reason).length <= 256, "Reason too long");
        require(_account != owner, "Cannot deactivate owner");

        participants[_account].isActive = false;
        registrationConfig.roleFilled[participants[_account].role]--;
        totalParticipants--;

        emit ParticipantDeactivated(_account, block.timestamp, _reason);
    }

    function changeParticipantRole(address _account, ParticipantRole _newRole) external override onlyMaster {
        require(participants[_account].isActive, "Not active");
        require(_newRole != ParticipantRole.None, "Invalid new role");
        ParticipantRole oldRole = participants[_account].role;
        require(oldRole != _newRole, "Same role");

        // Check quota for new role
        uint256 quota = registrationConfig.roleQuotas[_newRole];
        if (quota > 0) {
            require(registrationConfig.roleFilled[_newRole] < quota, "New role quota exceeded");
        }

        registrationConfig.roleFilled[oldRole]--;
        registrationConfig.roleFilled[_newRole]++;
        participants[_account].role = _newRole;

        emit ParticipantRoleChanged(_account, oldRole, _newRole, block.timestamp);
    }

    function updateRegistrationConfig(
        uint256 _maxParticipants,
        uint256 _deadline,
        bool _requiresApproval,
        uint256 _minReputation
    ) external override onlyMaster {
        require(_maxParticipants >= totalParticipants, "Max below current count");
        registrationConfig.maxParticipants = _maxParticipants;
        registrationConfig.registrationDeadline = _deadline;
        registrationConfig.requiresApproval = _requiresApproval;
        registrationConfig.minimumReputation = _minReputation;
    }

    function getParticipantDetails(address _account) external view override returns (
        ParticipantRole role, string memory fullName, string memory organization,
        uint256 registeredAt, bool isActive, uint256 reputationScore
    ) {
        Participant storage p = participants[_account];
        return (p.role, p.fullName, p.organization, p.registeredAt, p.isActive, p.reputationScore);
    }

    function getParticipantCount() external view override returns (uint256) {
        return totalParticipants;
    }

    function isRegistered(address _account) external view override returns (bool) {
        return participants[_account].registeredAt > 0;
    }

    function isActiveParticipant(address _account) external view override returns (bool) {
        return participants[_account].isActive;
    }

    function getParticipantRole(address _account) external view override returns (ParticipantRole) {
        return participants[_account].role;
    }
}
