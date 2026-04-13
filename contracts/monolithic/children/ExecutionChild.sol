// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../../shared/Types.sol";
import "../../shared/IPhaseContract.sol";

/**
 * @title ExecutionChild - Phase 5: Milestone Execution
 * @notice Standalone child contract with dense execution/milestone logic.
 */
contract ExecutionChild is IExecutionChild {

    address public master;

    // --- Storage ---
    mapping(uint256 => Milestone) public milestones;
    uint256 public milestoneCount;
    ExecutionConfig public executionConfig;
    uint256 public totalBudgetSpent;
    uint256 public overallProgress;

    modifier onlyMaster() {
        require(msg.sender == master, "Only master can call");
        _;
    }

    constructor(address _master) {
        master = _master;
        // Default config
        executionConfig.maxMilestones = 50;
        executionConfig.maxBudget = 1000 ether;
        executionConfig.progressReportFrequency = 7 days;
        executionConfig.requireDeliverableProof = true;
        executionConfig.delayToleranceDays = 30;
        executionConfig.budgetOverrunTolerancePercent = 20;
    }

    function configureExecution(
        uint256 _maxMilestones,
        uint256 _executionDeadline,
        uint256 _maxBudget,
        uint256 _progressReportFrequency,
        bool _requireDeliverableProof,
        uint256 _delayToleranceDays,
        uint256 _budgetOverrunTolerancePercent
    ) external override onlyMaster {
        require(_maxMilestones > 0, "Max milestones must be positive");
        require(_maxBudget > 0, "Max budget must be positive");
        require(_budgetOverrunTolerancePercent <= 100, "Overrun tolerance too high");

        executionConfig.maxMilestones = _maxMilestones;
        executionConfig.executionDeadline = _executionDeadline;
        executionConfig.maxBudget = _maxBudget;
        executionConfig.progressReportFrequency = _progressReportFrequency;
        executionConfig.requireDeliverableProof = _requireDeliverableProof;
        executionConfig.delayToleranceDays = _delayToleranceDays;
        executionConfig.budgetOverrunTolerancePercent = _budgetOverrunTolerancePercent;
    }

    function createMilestone(
        string calldata _name,
        string calldata _description,
        uint256 _plannedStart,
        uint256 _plannedEnd,
        address _responsible,
        uint256 _budget,
        uint256[] calldata _dependencies
    ) external override onlyMaster returns (uint256) {
        require(milestoneCount < executionConfig.maxMilestones, "Max milestones reached");
        require(bytes(_name).length > 0 && bytes(_name).length <= 128, "Invalid name");
        require(bytes(_description).length > 0 && bytes(_description).length <= 512, "Invalid description");
        require(_plannedEnd > _plannedStart, "End must be after start");
        require(_responsible != address(0), "Invalid responsible");
        require(_budget > 0, "Budget must be positive");

        // Validate total budget
        uint256 totalAllocated = 0;
        for (uint256 i = 0; i < milestoneCount; i++) {
            totalAllocated += milestones[i].budgetAllocated;
        }
        require(totalAllocated + _budget <= executionConfig.maxBudget, "Exceeds max budget");

        // Validate dependencies exist
        for (uint256 i = 0; i < _dependencies.length; i++) {
            require(_dependencies[i] < milestoneCount, "Invalid dependency");
        }

        uint256 mid = milestoneCount;
        Milestone storage m = milestones[mid];
        m.milestoneId = mid;
        m.name = _name;
        m.description = _description;
        m.plannedStartDate = _plannedStart;
        m.plannedEndDate = _plannedEnd;
        m.status = MilestoneStatus.NotStarted;
        m.responsibleParty = _responsible;
        m.budgetAllocated = _budget;
        m.dependencyIds = _dependencies;

        milestoneCount++;

        emit MilestoneCreated(mid, _name, _responsible, _budget, block.timestamp);
        return mid;
    }

    function updateMilestoneProgress(
        uint256 _milestoneId,
        uint256 _progress,
        uint256 _budgetSpent,
        string calldata _notes
    ) external override onlyMaster {
        require(_milestoneId < milestoneCount, "Milestone does not exist");
        Milestone storage m = milestones[_milestoneId];
        require(
            m.status == MilestoneStatus.NotStarted ||
            m.status == MilestoneStatus.InProgress ||
            m.status == MilestoneStatus.Delayed,
            "Cannot update in current status"
        );
        require(_progress <= 100, "Progress cannot exceed 100%");
        require(bytes(_notes).length > 0 && bytes(_notes).length <= 512, "Invalid notes");

        MilestoneStatus oldStatus = m.status;

        // Start milestone if not started
        if (m.status == MilestoneStatus.NotStarted && _progress > 0) {
            m.actualStartDate = block.timestamp;
            m.status = MilestoneStatus.InProgress;
        }

        // Check for delays
        if (block.timestamp > m.plannedEndDate && m.status == MilestoneStatus.InProgress) {
            uint256 delayDays = (block.timestamp - m.plannedEndDate) / 1 days;
            if (delayDays > executionConfig.delayToleranceDays) {
                m.status = MilestoneStatus.Delayed;
            }
        }

        // Update budget
        totalBudgetSpent = totalBudgetSpent - m.budgetSpent + _budgetSpent;
        m.budgetSpent = _budgetSpent;
        m.progressPercent = _progress;
        m.completionNotes = _notes;

        // Check budget overrun tolerance
        if (m.budgetAllocated > 0) {
            uint256 overrunPercent = 0;
            if (_budgetSpent > m.budgetAllocated) {
                overrunPercent = ((_budgetSpent - m.budgetAllocated) * 100) / m.budgetAllocated;
            }
            require(overrunPercent <= executionConfig.budgetOverrunTolerancePercent, "Budget overrun exceeded");
        }

        _recalculateOverallProgress();

        if (m.status != oldStatus) {
            emit MilestoneStatusUpdated(_milestoneId, oldStatus, m.status, _progress, block.timestamp);
        }
        emit BudgetUpdated(_milestoneId, _budgetSpent, totalBudgetSpent, block.timestamp);
    }

    function completeMilestone(uint256 _milestoneId, bytes32 _deliverableHash) external override onlyMaster {
        require(_milestoneId < milestoneCount, "Milestone does not exist");
        Milestone storage m = milestones[_milestoneId];
        require(
            m.status == MilestoneStatus.InProgress || m.status == MilestoneStatus.Delayed,
            "Cannot complete in current status"
        );

        if (executionConfig.requireDeliverableProof) {
            require(_deliverableHash != bytes32(0), "Deliverable proof required");
        }

        // Check dependencies
        for (uint256 i = 0; i < m.dependencyIds.length; i++) {
            require(
                milestones[m.dependencyIds[i]].status == MilestoneStatus.Completed,
                "Dependency not completed"
            );
        }

        MilestoneStatus oldStatus = m.status;
        m.status = MilestoneStatus.Completed;
        m.progressPercent = 100;
        m.actualEndDate = block.timestamp;
        m.deliverableHash = _deliverableHash;

        _recalculateOverallProgress();

        emit MilestoneStatusUpdated(_milestoneId, oldStatus, MilestoneStatus.Completed, 100, block.timestamp);
        emit MilestoneCompleted(_milestoneId, _deliverableHash, block.timestamp, block.timestamp);
    }

    function _recalculateOverallProgress() internal {
        if (milestoneCount == 0) {
            overallProgress = 0;
            return;
        }
        uint256 totalProgress = 0;
        for (uint256 i = 0; i < milestoneCount; i++) {
            totalProgress += milestones[i].progressPercent;
        }
        overallProgress = totalProgress / milestoneCount;
    }

    function getMilestoneInfo(uint256 _milestoneId) external view override returns (
        string memory name, MilestoneStatus status, uint256 progressPercent,
        uint256 budgetAllocated, uint256 budgetSpent, address responsibleParty
    ) {
        require(_milestoneId < milestoneCount, "Milestone does not exist");
        Milestone storage m = milestones[_milestoneId];
        return (m.name, m.status, m.progressPercent, m.budgetAllocated, m.budgetSpent, m.responsibleParty);
    }

    function checkDependenciesMet(uint256 _milestoneId) external view override returns (bool) {
        require(_milestoneId < milestoneCount, "Milestone does not exist");
        Milestone storage m = milestones[_milestoneId];
        for (uint256 i = 0; i < m.dependencyIds.length; i++) {
            if (milestones[m.dependencyIds[i]].status != MilestoneStatus.Completed) {
                return false;
            }
        }
        return true;
    }

    function getMilestoneCount() external view override returns (uint256) {
        return milestoneCount;
    }

    function getOverallProgress() external view override returns (uint256) {
        return overallProgress;
    }

    function getTotalBudgetSpent() external view override returns (uint256) {
        return totalBudgetSpent;
    }

    function getExecutionConfig() external view override returns (ExecutionConfig memory) {
        return executionConfig;
    }
}
