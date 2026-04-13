// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {LibAppStorage} from "../libraries/LibAppStorage.sol";

/**
 * @title ClosureFacet
 * @notice Diamond facet implementing Phase 7: Closure.
 */
contract ClosureFacet {

    event ProcessClosed(uint256 indexed reportId, LibAppStorage.ClosureStatus status, uint256 finalScore, uint256 timestamp);
    event DistributionProcessed(uint256 indexed distId, address indexed recipient, uint256 amount, string reason, uint256 timestamp);
    event ClosureArchived(bytes32 archiveHash, uint256 timestamp);
    event StateTransition(LibAppStorage.ProcessState indexed from, LibAppStorage.ProcessState indexed to, uint256 timestamp, address triggeredBy);

    modifier onlyAdmin() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.participants[msg.sender].role == LibAppStorage.ParticipantRole.Admin, "ClosureFacet: not admin");
        require(s.participants[msg.sender].isActive, "ClosureFacet: not active");
        _;
    }

    modifier notClosed() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(!s.isClosed, "ClosureFacet: process closed");
        require(s.currentState != LibAppStorage.ProcessState.Cancelled, "ClosureFacet: cancelled");
        _;
    }

    function configureClosure(
        uint256 _deadline, bool _requireAllMilestones, uint256 _minFinalScore,
        bool _requireAuditSign, uint256 _archiveRetentionYears, uint256 _distDeadline
    ) external onlyAdmin notClosed {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(_deadline > block.timestamp, "Closure: deadline must be future");
        require(_minFinalScore <= 100, "Closure: invalid minimum score");

        s.closureConfig.closureDeadline = _deadline;
        s.closureConfig.requireAllMilestonesComplete = _requireAllMilestones;
        s.closureConfig.minimumFinalScore = _minFinalScore;
        s.closureConfig.requireAuditSign = _requireAuditSign;
        s.closureConfig.archiveRetentionYears = _archiveRetentionYears;
        s.closureConfig.distributionDeadline = _distDeadline;
    }

    function initiateClosure(string calldata _executiveSummary, string calldata _lessonsLearned)
        external onlyAdmin notClosed
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.currentState == LibAppStorage.ProcessState.Closure, "Closure: not in closure phase");
        require(block.timestamp <= s.closureConfig.closureDeadline, "Closure: deadline passed");
        require(bytes(_executiveSummary).length > 0 && bytes(_executiveSummary).length <= 8192, "Closure: invalid summary");
        require(s.closureReport.closedAt == 0, "Closure: already initiated");

        if (s.closureConfig.requireAllMilestonesComplete) {
            for (uint256 i = 0; i < s.milestoneCount; i++) {
                require(
                    s.milestones[i].status == LibAppStorage.MilestoneStatus.Completed ||
                    s.milestones[i].status == LibAppStorage.MilestoneStatus.Cancelled,
                    "Closure: not all milestones done"
                );
            }
        }

        uint256 completedCount = 0;
        for (uint256 i = 0; i < s.milestoneCount; i++) {
            if (s.milestones[i].status == LibAppStorage.MilestoneStatus.Completed) completedCount++;
        }

        uint256 durationDays = (block.timestamp - s.createdAt) / 1 days;
        uint256 finalScore = _calculateFinalScore(s, completedCount);
        require(finalScore >= s.closureConfig.minimumFinalScore, "Closure: score below minimum");

        bytes32 reportHash = keccak256(abi.encodePacked(s.processId, msg.sender, finalScore, s.totalBudgetSpent, block.timestamp));

        s.closureReport = LibAppStorage.ClosureReport({
            reportId: 1,
            closedAt: block.timestamp,
            closedBy: msg.sender,
            status: LibAppStorage.ClosureStatus.PendingReview,
            executiveSummary: _executiveSummary,
            totalBudgetSpent: s.totalBudgetSpent,
            totalDurationDays: durationDays,
            milestonesCompleted: completedCount,
            milestonesTotal: s.milestoneCount,
            finalScore: finalScore,
            finalReportHash: reportHash,
            archiveHash: bytes32(0),
            lessonsLearned: _lessonsLearned
        });

        emit ProcessClosed(1, LibAppStorage.ClosureStatus.PendingReview, finalScore, block.timestamp);
    }

    function _calculateFinalScore(LibAppStorage.AppStorage storage s, uint256 _completed) internal view returns (uint256) {
        if (s.milestoneCount == 0) return 0;
        uint256 completionRate = (_completed * 40) / s.milestoneCount;
        uint256 budgetEff = 0;
        if (s.executionConfig.maxBudget > 0) {
            uint256 usage = (s.totalBudgetSpent * 100) / s.executionConfig.maxBudget;
            if (usage <= 80) budgetEff = 30;
            else if (usage <= 100) budgetEff = 20;
            else if (usage <= 120) budgetEff = 10;
        }
        uint256 onTime = 0;
        for (uint256 i = 0; i < s.milestoneCount; i++) {
            if (s.milestones[i].status == LibAppStorage.MilestoneStatus.Completed &&
                s.milestones[i].actualEndDate <= s.milestones[i].plannedEndDate) {
                onTime++;
            }
        }
        uint256 timeScore = (onTime * 30) / s.milestoneCount;
        return completionRate + budgetEff + timeScore;
    }

    function finalizeClosure(bytes32 _archiveHash) external onlyAdmin {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.closureReport.closedAt > 0, "Closure: not initiated");
        require(
            s.closureReport.status == LibAppStorage.ClosureStatus.PendingReview ||
            s.closureReport.status == LibAppStorage.ClosureStatus.UnderReview,
            "Closure: invalid status"
        );
        require(_archiveHash != bytes32(0), "Closure: invalid archive hash");

        s.closureReport.status = LibAppStorage.ClosureStatus.Closed;
        s.closureReport.archiveHash = _archiveHash;
        s.isClosed = true;
        s.currentState = LibAppStorage.ProcessState.Completed;

        emit ClosureArchived(_archiveHash, block.timestamp);
        emit StateTransition(LibAppStorage.ProcessState.Closure, LibAppStorage.ProcessState.Completed, block.timestamp, msg.sender);
    }

    function processDistribution(
        address _recipient, uint256 _amount, string calldata _reason, bytes32 _proofHash
    ) external onlyAdmin returns (uint256) {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.closureReport.closedAt > 0, "Closure: not initiated");
        require(block.timestamp <= s.closureConfig.distributionDeadline, "Closure: dist deadline passed");
        require(_recipient != address(0) && _amount > 0, "Closure: invalid params");
        require(bytes(_reason).length > 0 && bytes(_reason).length <= 512, "Closure: invalid reason");

        uint256 distId = s.distributionCount++;
        s.distributions[distId] = LibAppStorage.DistributionRecord({
            recipient: _recipient,
            amount: _amount,
            reason: _reason,
            distributedAt: block.timestamp,
            isProcessed: true,
            proofHash: _proofHash
        });

        emit DistributionProcessed(distId, _recipient, _amount, _reason, block.timestamp);
        return distId;
    }

    function getClosureReport()
        external view returns (
            uint256 closedAt, LibAppStorage.ClosureStatus status, uint256 totalBudget,
            uint256 milestonesCompleted, uint256 milestonesTotal, uint256 finalScore
        )
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        return (
            s.closureReport.closedAt, s.closureReport.status, s.closureReport.totalBudgetSpent,
            s.closureReport.milestonesCompleted, s.closureReport.milestonesTotal, s.closureReport.finalScore
        );
    }

    function getDistributionInfo(uint256 _distId)
        external view returns (address recipient, uint256 amount, string memory reason, bool isProcessed)
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        LibAppStorage.DistributionRecord storage d = s.distributions[_distId];
        return (d.recipient, d.amount, d.reason, d.isProcessed);
    }
}
