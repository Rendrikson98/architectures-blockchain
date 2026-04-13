// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {LibAppStorage} from "../libraries/LibAppStorage.sol";

/**
 * @title ExecutionFacet
 * @notice Diamond facet implementing Phase 5: Execution.
 */
contract ExecutionFacet {

    event MilestoneCreated(uint256 indexed milestoneId, string name, address responsible, uint256 budget, uint256 timestamp);
    event MilestoneStatusUpdated(uint256 indexed milestoneId, LibAppStorage.MilestoneStatus oldStatus, LibAppStorage.MilestoneStatus newStatus, uint256 progress, uint256 timestamp);
    event MilestoneCompleted(uint256 indexed milestoneId, bytes32 deliverableHash, uint256 actualEnd, uint256 timestamp);
    event BudgetUpdated(uint256 indexed milestoneId, uint256 spent, uint256 totalSpent, uint256 timestamp);

    modifier onlyAdmin() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.participants[msg.sender].role == LibAppStorage.ParticipantRole.Admin, "ExecutionFacet: not admin");
        require(s.participants[msg.sender].isActive, "ExecutionFacet: not active");
        _;
    }

    modifier onlyActive() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.participants[msg.sender].isActive, "ExecutionFacet: not active participant");
        _;
    }

    modifier notClosed() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(!s.isClosed, "ExecutionFacet: process closed");
        require(s.currentState != LibAppStorage.ProcessState.Cancelled, "ExecutionFacet: cancelled");
        _;
    }

    function configureExecution(
        uint256 _maxMilestones, uint256 _deadline, uint256 _maxBudget,
        uint256 _reportFrequency, bool _requireDeliverable,
        uint256 _delayTolerance, uint256 _budgetOverrunTolerance
    ) external onlyAdmin notClosed {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(_maxMilestones > 0 && _maxMilestones <= 100, "Execution: invalid max milestones");
        require(_deadline > block.timestamp, "Execution: deadline must be future");
        require(_maxBudget > 0, "Execution: invalid max budget");

        s.executionConfig.maxMilestones = _maxMilestones;
        s.executionConfig.executionDeadline = _deadline;
        s.executionConfig.maxBudget = _maxBudget;
        s.executionConfig.progressReportFrequency = _reportFrequency;
        s.executionConfig.requireDeliverableProof = _requireDeliverable;
        s.executionConfig.delayToleranceDays = _delayTolerance;
        s.executionConfig.budgetOverrunTolerancePercent = _budgetOverrunTolerance;
    }

    function createMilestone(
        string calldata _name, string calldata _description,
        uint256 _plannedStart, uint256 _plannedEnd,
        address _responsible, uint256 _budget, uint256[] calldata _dependencyIds
    ) external onlyAdmin notClosed returns (uint256) {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.currentState == LibAppStorage.ProcessState.Execution, "Execution: not in execution phase");
        require(s.milestoneCount < s.executionConfig.maxMilestones, "Execution: max milestones reached");
        require(bytes(_name).length > 0 && bytes(_name).length <= 128, "Execution: invalid name");
        require(_plannedStart < _plannedEnd, "Execution: start must be before end");
        require(s.participants[_responsible].isActive, "Execution: responsible not active");

        for (uint256 i = 0; i < _dependencyIds.length; i++) {
            require(_dependencyIds[i] < s.milestoneCount, "Execution: invalid dependency");
        }

        uint256 mId = s.milestoneCount++;
        LibAppStorage.Milestone storage m = s.milestones[mId];
        m.milestoneId = mId;
        m.name = _name;
        m.description = _description;
        m.plannedStartDate = _plannedStart;
        m.plannedEndDate = _plannedEnd;
        m.status = LibAppStorage.MilestoneStatus.NotStarted;
        m.responsibleParty = _responsible;
        m.budgetAllocated = _budget;
        m.dependencyIds = _dependencyIds;

        emit MilestoneCreated(mId, _name, _responsible, _budget, block.timestamp);
        return mId;
    }

    function updateMilestoneProgress(
        uint256 _milestoneId, uint256 _progressPercent,
        uint256 _budgetSpent, string calldata _notes
    ) external onlyActive notClosed {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.currentState == LibAppStorage.ProcessState.Execution, "Execution: not in execution phase");
        LibAppStorage.Milestone storage m = s.milestones[_milestoneId];
        require(
            m.responsibleParty == msg.sender || s.participants[msg.sender].role == LibAppStorage.ParticipantRole.Admin,
            "Execution: not responsible"
        );
        require(_progressPercent <= 100 && _progressPercent >= m.progressPercent, "Execution: invalid progress");

        LibAppStorage.MilestoneStatus oldStatus = m.status;
        if (m.status == LibAppStorage.MilestoneStatus.NotStarted && _progressPercent > 0) {
            m.status = LibAppStorage.MilestoneStatus.InProgress;
            m.actualStartDate = block.timestamp;
        }

        m.progressPercent = _progressPercent;
        m.budgetSpent = _budgetSpent;
        m.completionNotes = _notes;

        if (block.timestamp > m.plannedEndDate && _progressPercent < 100) {
            m.status = LibAppStorage.MilestoneStatus.Delayed;
        }

        _recalculateOverallProgress(s);

        emit MilestoneStatusUpdated(_milestoneId, oldStatus, m.status, _progressPercent, block.timestamp);
        emit BudgetUpdated(_milestoneId, _budgetSpent, s.totalBudgetSpent, block.timestamp);
    }

    function completeMilestone(uint256 _milestoneId, bytes32 _deliverableHash)
        external onlyActive notClosed
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.currentState == LibAppStorage.ProcessState.Execution, "Execution: not in execution phase");
        LibAppStorage.Milestone storage m = s.milestones[_milestoneId];
        require(
            m.responsibleParty == msg.sender || s.participants[msg.sender].role == LibAppStorage.ParticipantRole.Admin,
            "Execution: not responsible"
        );
        require(
            m.status == LibAppStorage.MilestoneStatus.InProgress || m.status == LibAppStorage.MilestoneStatus.Delayed,
            "Execution: not in progress"
        );

        if (s.executionConfig.requireDeliverableProof) {
            require(_deliverableHash != bytes32(0), "Execution: deliverable proof required");
        }

        for (uint256 i = 0; i < m.dependencyIds.length; i++) {
            require(s.milestones[m.dependencyIds[i]].status == LibAppStorage.MilestoneStatus.Completed, "Execution: dependency not done");
        }

        m.status = LibAppStorage.MilestoneStatus.Completed;
        m.progressPercent = 100;
        m.actualEndDate = block.timestamp;
        m.deliverableHash = _deliverableHash;
        _recalculateOverallProgress(s);

        emit MilestoneCompleted(_milestoneId, _deliverableHash, block.timestamp, block.timestamp);
    }

    function _recalculateOverallProgress(LibAppStorage.AppStorage storage s) internal {
        if (s.milestoneCount == 0) { s.overallProgress = 0; return; }
        uint256 total = 0;
        for (uint256 i = 0; i < s.milestoneCount; i++) {
            total += s.milestones[i].progressPercent;
        }
        s.overallProgress = total / s.milestoneCount;
    }

    function getMilestoneInfo(uint256 _milestoneId)
        external view returns (
            string memory name, LibAppStorage.MilestoneStatus status, uint256 progress,
            uint256 budgetAllocated, uint256 budgetSpent, address responsible
        )
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        LibAppStorage.Milestone storage m = s.milestones[_milestoneId];
        return (m.name, m.status, m.progressPercent, m.budgetAllocated, m.budgetSpent, m.responsibleParty);
    }

    function checkDependenciesMet(uint256 _milestoneId) external view returns (bool) {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        LibAppStorage.Milestone storage m = s.milestones[_milestoneId];
        for (uint256 i = 0; i < m.dependencyIds.length; i++) {
            if (s.milestones[m.dependencyIds[i]].status != LibAppStorage.MilestoneStatus.Completed) return false;
        }
        return true;
    }
}
