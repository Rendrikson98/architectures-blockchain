// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../shared/Types.sol";

/**
 * @title IPhaseContract - Interfaces for all child phase contracts
 * @notice Defines the external API of each lifecycle phase contract.
 *         The MasterContract calls these interfaces to orchestrate the process.
 */

interface IRegistrationChild {
    // Events
    event ParticipantRegistered(address indexed account, ParticipantRole role, string name, uint256 timestamp);
    event ParticipantDeactivated(address indexed account, uint256 timestamp, string reason);
    event ParticipantRoleChanged(address indexed account, ParticipantRole oldRole, ParticipantRole newRole, uint256 timestamp);

    function registerParticipant(
        address _account,
        ParticipantRole _role,
        string calldata _fullName,
        string calldata _organization,
        string calldata _email,
        bytes32 _credentialHash
    ) external;

    function setRoleQuota(ParticipantRole _role, uint256 _quota) external;
    function deactivateParticipant(address _account, string calldata _reason) external;
    function changeParticipantRole(address _account, ParticipantRole _newRole) external;
    function updateRegistrationConfig(uint256 _maxParticipants, uint256 _deadline, bool _requiresApproval, uint256 _minReputation) external;

    function getParticipantDetails(address _account) external view returns (
        ParticipantRole role, string memory fullName, string memory organization,
        uint256 registeredAt, bool isActive, uint256 reputationScore
    );
    function getParticipantCount() external view returns (uint256);
    function isRegistered(address _account) external view returns (bool);
    function isActiveParticipant(address _account) external view returns (bool);
    function getParticipantRole(address _account) external view returns (ParticipantRole);
}

interface ISubmissionChild {
    // Events
    event DocumentSubmitted(uint256 indexed docId, address indexed submitter, string title, bytes32 contentHash, uint256 timestamp);
    event DocumentStatusChanged(uint256 indexed docId, SubmissionStatus oldStatus, SubmissionStatus newStatus, uint256 timestamp);
    event DocumentVersionUpdated(uint256 indexed docId, uint256 newVersion, bytes32 newContentHash, uint256 timestamp);
    event ReviewerAssigned(uint256 indexed docId, address indexed reviewer, uint256 timestamp);

    function configureSubmission(
        uint256 _maxDocuments, uint256 _maxFileSize, uint256 _submissionDeadline,
        uint256 _maxVersions, bool _allowLateSubmissions, uint256 _latePenaltyPercent
    ) external;

    function submitDocument(
        address _submitter,
        string calldata _title, string calldata _description,
        bytes32 _contentHash, uint256 _fileSize, string[] calldata _keywords
    ) external returns (uint256);

    function updateDocumentVersion(
        address _submitter,
        uint256 _docId, bytes32 _newContentHash, uint256 _newFileSize, string calldata _updateDescription
    ) external;

    function assignReviewer(uint256 _docId, address _reviewer) external;
    function changeDocumentStatus(uint256 _docId, SubmissionStatus _newStatus) external;

    function getDocumentInfo(uint256 _docId) external view returns (
        address submitter, string memory title, bytes32 contentHash,
        uint256 version, SubmissionStatus status, uint256 reviewerCount
    );
    function getSubmitterDocCount(address _submitter) external view returns (uint256);
    function getDocumentCount() external view returns (uint256);
}

interface IEvaluationChild {
    // Events
    event EvaluationSubmitted(uint256 indexed evaluationId, uint256 indexed docId, address indexed evaluator, uint256 weightedTotal, uint256 timestamp);
    event EvaluationFinalized(uint256 indexed evaluationId, EvaluationGrade grade, uint256 normalizedScore, uint256 timestamp);
    event CriterionAdded(uint256 indexed criterionId, string name, uint256 weight, uint256 timestamp);

    function configureEvaluation(
        uint256 _minEvaluatorsPerDoc, uint256 _maxEvaluatorsPerDoc,
        uint256 _evaluationDeadline, uint256 _consensusThreshold,
        bool _requireUnanimity, bool _allowSelfEvaluation, uint256 _conflictCooldownPeriod
    ) external;

    function addEvaluationCriterion(
        string calldata _name, string calldata _description,
        uint256 _weight, uint256 _maxScore, uint256 _minPassingScore, bool _isMandatory
    ) external returns (uint256);

    function submitEvaluation(
        address _evaluator, uint256 _docId,
        uint256[] calldata _scores, string calldata _comments, bool _hasConflict
    ) external returns (uint256);

    function finalizeEvaluation(uint256 _evaluationId) external;

    function getDocEvaluationCount(uint256 _docId) external view returns (uint256);
    function getEvaluationDetails(uint256 _evaluationId) external view returns (
        uint256 docId, address evaluator, uint256 weightedTotal,
        uint256 normalizedScore, EvaluationGrade grade, bool isFinalized
    );
    function getCriteriaCount() external view returns (uint256);
    function getEvaluationCount() external view returns (uint256);
}

interface IApprovalChild {
    // Events
    event ApprovalRoundStarted(uint256 indexed roundId, uint256 indexed docId, uint256 quorum, uint256 deadline, uint256 timestamp);
    event VoteCast(uint256 indexed roundId, address indexed voter, ApprovalDecision decision, uint256 timestamp);
    event ApprovalRoundFinalized(uint256 indexed roundId, ApprovalDecision decision, uint256 approvals, uint256 rejections, uint256 timestamp);

    function configureApproval(
        uint256 _maxRounds, uint256 _votingPeriod, uint256 _quorumPercent,
        uint256 _approvalThresholdPercent, bool _allowDelegation,
        bool _requireJustification, uint256 _cooldownBetweenRounds
    ) external;

    function startApprovalRound(uint256 _docId, uint256 _quorumRequired) external returns (uint256);

    function castVote(
        address _voter, uint256 _roundId,
        ApprovalDecision _decision, string calldata _justification,
        uint256 _weight, bool _isBinding, bytes32 _evidenceHash
    ) external;

    function finalizeApprovalRound(uint256 _roundId) external;

    function getApprovalRoundInfo(uint256 _roundId) external view returns (
        uint256 docId, uint256 totalVotes, uint256 approvalCount,
        uint256 rejectionCount, ApprovalDecision finalDecision, bool isFinalized
    );
    function getDocApprovalRoundCount(uint256 _docId) external view returns (uint256);
    function getApprovalRoundCount() external view returns (uint256);
}

interface IExecutionChild {
    // Events
    event MilestoneCreated(uint256 indexed milestoneId, string name, address responsible, uint256 budget, uint256 timestamp);
    event MilestoneStatusUpdated(uint256 indexed milestoneId, MilestoneStatus oldStatus, MilestoneStatus newStatus, uint256 progress, uint256 timestamp);
    event MilestoneCompleted(uint256 indexed milestoneId, bytes32 deliverableHash, uint256 actualEnd, uint256 timestamp);
    event BudgetUpdated(uint256 indexed milestoneId, uint256 spent, uint256 totalSpent, uint256 timestamp);

    function configureExecution(
        uint256 _maxMilestones, uint256 _executionDeadline, uint256 _maxBudget,
        uint256 _progressReportFrequency, bool _requireDeliverableProof,
        uint256 _delayToleranceDays, uint256 _budgetOverrunTolerancePercent
    ) external;

    function createMilestone(
        string calldata _name, string calldata _description,
        uint256 _plannedStart, uint256 _plannedEnd,
        address _responsible, uint256 _budget, uint256[] calldata _dependencies
    ) external returns (uint256);

    function updateMilestoneProgress(
        uint256 _milestoneId, uint256 _progress, uint256 _budgetSpent, string calldata _notes
    ) external;

    function completeMilestone(uint256 _milestoneId, bytes32 _deliverableHash) external;

    function getMilestoneInfo(uint256 _milestoneId) external view returns (
        string memory name, MilestoneStatus status, uint256 progressPercent,
        uint256 budgetAllocated, uint256 budgetSpent, address responsibleParty
    );
    function checkDependenciesMet(uint256 _milestoneId) external view returns (bool);
    function getMilestoneCount() external view returns (uint256);
    function getOverallProgress() external view returns (uint256);
    function getTotalBudgetSpent() external view returns (uint256);
    function getExecutionConfig() external view returns (ExecutionConfig memory);
}

interface IMonitoringChild {
    // Events
    event KPIRegistered(uint256 indexed kpiId, string name, uint256 target, uint256 warning, uint256 critical, uint256 timestamp);
    event KPIUpdated(uint256 indexed kpiId, uint256 oldValue, uint256 newValue, AlertSeverity severity, uint256 timestamp);
    event AlertTriggered(uint256 indexed alertId, uint256 indexed kpiId, AlertSeverity severity, string message, uint256 timestamp);
    event AlertResolved(uint256 indexed alertId, address resolvedBy, string notes, uint256 timestamp);
    event SnapshotRecorded(uint256 indexed snapshotId, uint256 progress, uint256 budget, uint256 activeAlerts, uint256 timestamp);

    function configureMonitoring(
        uint256 _snapshotFrequency, uint256 _maxAlerts, uint256 _alertRetentionPeriod,
        uint256 _escalationTimeoutHours, bool _autoEscalation, uint256 _kpiUpdateFrequency
    ) external;

    function registerKPI(
        string calldata _name, string calldata _unit,
        uint256 _target, uint256 _warningThreshold, uint256 _criticalThreshold
    ) external returns (uint256);

    function updateKPI(uint256 _kpiId, uint256 _newValue) external;
    function resolveAlert(uint256 _alertId, string calldata _notes, address _resolver) external;
    function recordSnapshot(
        string calldata _summary, uint256 _overallProgress, uint256 _budgetUtilization
    ) external returns (uint256);

    function getKPIInfo(uint256 _kpiId) external view returns (
        string memory name, uint256 currentValue, uint256 targetValue,
        AlertSeverity severity, bool isActive
    );
    function getActiveAlertCount() external view returns (uint256);
    function getKPICount() external view returns (uint256);
    function getSnapshotCount() external view returns (uint256);

    // Oracle Network integration
    function setOracleAggregator(address _oracle) external;
    function requestOracleKPIUpdate(uint256 _kpiId) external returns (uint256 requestId);
    function fulfillOracleKPIUpdate(uint256 _requestId) external;
}

interface IClosureChild {
    // Events
    event ProcessClosed(uint256 indexed reportId, ClosureStatus status, uint256 finalScore, uint256 timestamp);
    event DistributionProcessed(uint256 indexed distId, address indexed recipient, uint256 amount, string reason, uint256 timestamp);
    event ClosureArchived(bytes32 archiveHash, uint256 timestamp);

    function configureClosure(
        uint256 _closureDeadline, bool _requireAllMilestonesComplete,
        uint256 _minimumFinalScore, bool _requireAuditSign,
        uint256 _archiveRetentionYears, uint256 _distributionDeadline
    ) external;

    function initiateClosure(
        string calldata _executiveSummary, string calldata _lessonsLearned,
        uint256 _milestonesCompleted, uint256 _milestonesTotal,
        uint256 _totalBudgetSpent, uint256 _totalDurationDays, uint256 _finalScore
    ) external;

    function finalizeClosure(bytes32 _finalReportHash) external;

    function processDistribution(
        address _recipient, uint256 _amount, string calldata _reason, bytes32 _proofHash
    ) external returns (uint256);

    function archiveProcess(bytes32 _archiveHash) external;

    function getClosureReport() external view returns (
        uint256 reportId, ClosureStatus status, uint256 finalScore,
        uint256 totalBudgetSpent, uint256 milestonesCompleted, uint256 milestonesTotal
    );
    function getDistributionInfo(uint256 _distId) external view returns (
        address recipient, uint256 amount, string memory reason, bool isProcessed
    );
    function getDistributionCount() external view returns (uint256);
    function isClosed() external view returns (bool);
}
