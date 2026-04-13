// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../../shared/Types.sol";
import "../../shared/IPhaseContract.sol";

/**
 * @title ClosureChild - Phase 7: Process Closure & Archival
 * @notice Standalone child contract with dense closure logic.
 */
contract ClosureChild is IClosureChild {

    address public master;

    // --- Storage ---
    ClosureReport public closureReport;
    mapping(uint256 => DistributionRecord) public distributions;
    uint256 public distributionCount;
    ClosureConfig public closureConfig;
    bool public closed;

    modifier onlyMaster() {
        require(msg.sender == master, "Only master can call");
        _;
    }

    constructor(address _master) {
        master = _master;
        // Default config
        closureConfig.requireAllMilestonesComplete = true;
        closureConfig.minimumFinalScore = 50;
        closureConfig.requireAuditSign = false;
        closureConfig.archiveRetentionYears = 5;
    }

    function configureClosure(
        uint256 _closureDeadline,
        bool _requireAllMilestonesComplete,
        uint256 _minimumFinalScore,
        bool _requireAuditSign,
        uint256 _archiveRetentionYears,
        uint256 _distributionDeadline
    ) external override onlyMaster {
        require(_minimumFinalScore <= 100, "Score cannot exceed 100");
        require(_archiveRetentionYears > 0, "Retention must be positive");

        closureConfig.closureDeadline = _closureDeadline;
        closureConfig.requireAllMilestonesComplete = _requireAllMilestonesComplete;
        closureConfig.minimumFinalScore = _minimumFinalScore;
        closureConfig.requireAuditSign = _requireAuditSign;
        closureConfig.archiveRetentionYears = _archiveRetentionYears;
        closureConfig.distributionDeadline = _distributionDeadline;
    }

    function initiateClosure(
        string calldata _executiveSummary,
        string calldata _lessonsLearned,
        uint256 _milestonesCompleted,
        uint256 _milestonesTotal,
        uint256 _totalBudgetSpent,
        uint256 _totalDurationDays,
        uint256 _finalScore
    ) external override onlyMaster {
        require(!closed, "Already closed");
        require(bytes(_executiveSummary).length > 0 && bytes(_executiveSummary).length <= 2048, "Invalid summary");
        require(bytes(_lessonsLearned).length > 0 && bytes(_lessonsLearned).length <= 2048, "Invalid lessons");
        require(_finalScore <= 100, "Score cannot exceed 100");
        require(_finalScore >= closureConfig.minimumFinalScore, "Score below minimum");

        if (closureConfig.closureDeadline > 0) {
            require(block.timestamp <= closureConfig.closureDeadline, "Closure deadline passed");
        }

        closureReport.reportId = 1;
        closureReport.closedAt = block.timestamp;
        closureReport.closedBy = tx.origin;
        closureReport.status = ClosureStatus.PendingReview;
        closureReport.executiveSummary = _executiveSummary;
        closureReport.totalBudgetSpent = _totalBudgetSpent;
        closureReport.totalDurationDays = _totalDurationDays;
        closureReport.milestonesCompleted = _milestonesCompleted;
        closureReport.milestonesTotal = _milestonesTotal;
        closureReport.finalScore = _finalScore;
        closureReport.lessonsLearned = _lessonsLearned;

        emit ProcessClosed(1, ClosureStatus.PendingReview, _finalScore, block.timestamp);
    }

    function finalizeClosure(bytes32 _finalReportHash) external override onlyMaster {
        require(closureReport.reportId > 0, "Closure not initiated");
        require(
            closureReport.status == ClosureStatus.PendingReview ||
            closureReport.status == ClosureStatus.UnderReview,
            "Invalid closure status"
        );
        require(_finalReportHash != bytes32(0), "Report hash required");

        closureReport.status = ClosureStatus.Closed;
        closureReport.finalReportHash = _finalReportHash;
        closed = true;

        emit ProcessClosed(closureReport.reportId, ClosureStatus.Closed, closureReport.finalScore, block.timestamp);
    }

    function processDistribution(
        address _recipient,
        uint256 _amount,
        string calldata _reason,
        bytes32 _proofHash
    ) external override onlyMaster returns (uint256) {
        require(closureReport.reportId > 0, "Closure not initiated");
        require(_recipient != address(0), "Invalid recipient");
        require(_amount > 0, "Amount must be positive");
        require(bytes(_reason).length > 0 && bytes(_reason).length <= 256, "Invalid reason");

        if (closureConfig.distributionDeadline > 0) {
            require(block.timestamp <= closureConfig.distributionDeadline, "Distribution deadline passed");
        }

        uint256 distId = distributionCount;
        DistributionRecord storage dist = distributions[distId];
        dist.recipient = _recipient;
        dist.amount = _amount;
        dist.reason = _reason;
        dist.distributedAt = block.timestamp;
        dist.isProcessed = true;
        dist.proofHash = _proofHash;

        distributionCount++;

        emit DistributionProcessed(distId, _recipient, _amount, _reason, block.timestamp);
        return distId;
    }

    function archiveProcess(bytes32 _archiveHash) external override onlyMaster {
        require(closed, "Process not closed");
        require(closureReport.status == ClosureStatus.Closed, "Not in closed status");
        require(_archiveHash != bytes32(0), "Archive hash required");

        closureReport.status = ClosureStatus.Archived;
        closureReport.archiveHash = _archiveHash;

        emit ClosureArchived(_archiveHash, block.timestamp);
    }

    function getClosureReport() external view override returns (
        uint256 reportId, ClosureStatus status, uint256 finalScore,
        uint256 totalBudgetSpent, uint256 milestonesCompleted, uint256 milestonesTotal
    ) {
        return (
            closureReport.reportId, closureReport.status, closureReport.finalScore,
            closureReport.totalBudgetSpent, closureReport.milestonesCompleted, closureReport.milestonesTotal
        );
    }

    function getDistributionInfo(uint256 _distId) external view override returns (
        address recipient, uint256 amount, string memory reason, bool isProcessed
    ) {
        require(_distId < distributionCount, "Distribution does not exist");
        DistributionRecord storage dist = distributions[_distId];
        return (dist.recipient, dist.amount, dist.reason, dist.isProcessed);
    }

    function getDistributionCount() external view override returns (uint256) {
        return distributionCount;
    }

    function isClosed() external view override returns (bool) {
        return closed;
    }
}
