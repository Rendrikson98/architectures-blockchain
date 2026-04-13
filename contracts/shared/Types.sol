// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title Types - Shared type definitions for both Monolithic and Diamond architectures
 * @notice Contains all enums and structs used across lifecycle phases.
 *         Structs containing mappings are storage-only and cannot be passed in memory/calldata.
 */

// ============================================================
//                          ENUMS
// ============================================================

enum ProcessState {
    Inactive,
    Registration,
    Submission,
    Evaluation,
    Approval,
    Execution,
    Monitoring,
    Closure,
    Completed,
    Cancelled
}

enum ParticipantRole {
    None,
    Admin,
    Evaluator,
    Executor,
    Auditor,
    Observer
}

enum SubmissionStatus {
    Draft,
    Submitted,
    UnderReview,
    Accepted,
    Rejected,
    Revised
}

enum EvaluationGrade {
    NotEvaluated,
    Insufficient,
    Satisfactory,
    Good,
    VeryGood,
    Excellent
}

enum ApprovalDecision {
    Pending,
    Approved,
    Rejected,
    Deferred,
    ConditionallyApproved
}

enum MilestoneStatus {
    NotStarted,
    InProgress,
    Completed,
    Delayed,
    Blocked,
    Cancelled
}

enum AlertSeverity {
    Info,
    Low,
    Medium,
    High,
    Critical
}

enum ClosureStatus {
    Open,
    PendingReview,
    UnderReview,
    Closed,
    Archived
}

// ============================================================
//                   REGISTRATION STRUCTS
// ============================================================

struct Participant {
    address account;
    ParticipantRole role;
    string fullName;
    string organization;
    string email;
    uint256 registeredAt;
    bool isActive;
    uint256 reputationScore;
    uint256 participationCount;
    bytes32 credentialHash;
}

// ============================================================
//                   SUBMISSION STRUCTS
// ============================================================

/// @dev Note: The full Document struct with mapping(address => bool) reviewers
///      lives inside each child/facet contract's storage. This is a view-friendly version.
struct DocumentView {
    uint256 docId;
    address submitter;
    string title;
    string description;
    bytes32 contentHash;
    bytes32 previousVersionHash;
    uint256 submittedAt;
    uint256 lastModifiedAt;
    uint256 version;
    uint256 fileSize;
    SubmissionStatus status;
    uint256 reviewerCount;
}

// ============================================================
//                   EVALUATION STRUCTS
// ============================================================

struct EvaluationCriterion {
    uint256 criterionId;
    string name;
    string description;
    uint256 weight;
    uint256 maxScore;
    uint256 minPassingScore;
    bool isMandatory;
}

/// @dev View-friendly version without the criterionScores mapping
struct EvaluationView {
    uint256 evaluationId;
    uint256 docId;
    address evaluator;
    uint256 evaluatedAt;
    EvaluationGrade overallGrade;
    string comments;
    bool hasConflictOfInterest;
    bool isFinalized;
    uint256 weightedTotal;
    uint256 normalizedScore;
}

// ============================================================
//                    APPROVAL STRUCTS
// ============================================================

struct ApprovalVote {
    address voter;
    ApprovalDecision decision;
    string justification;
    uint256 votedAt;
    uint256 weight;
    bool isBinding;
    bytes32 evidenceHash;
}

/// @dev View-friendly version without the votes/hasVoted mappings
struct ApprovalRoundView {
    uint256 roundId;
    uint256 docId;
    uint256 startedAt;
    uint256 deadline;
    uint256 quorumRequired;
    uint256 approvalThreshold;
    uint256 totalVotes;
    uint256 approvalCount;
    uint256 rejectionCount;
    uint256 deferralCount;
    ApprovalDecision finalDecision;
    bool isFinalized;
}

// ============================================================
//                    EXECUTION STRUCTS
// ============================================================

struct Milestone {
    uint256 milestoneId;
    string name;
    string description;
    uint256 plannedStartDate;
    uint256 plannedEndDate;
    uint256 actualStartDate;
    uint256 actualEndDate;
    uint256 progressPercent;
    MilestoneStatus status;
    address responsibleParty;
    uint256 budgetAllocated;
    uint256 budgetSpent;
    uint256[] dependencyIds;
    bytes32 deliverableHash;
    string completionNotes;
}

// ============================================================
//                   MONITORING STRUCTS
// ============================================================

struct KPIIndicator {
    uint256 kpiId;
    string name;
    string unit;
    uint256 targetValue;
    uint256 currentValue;
    uint256 warningThreshold;
    uint256 criticalThreshold;
    uint256 lastUpdated;
    AlertSeverity currentSeverity;
    bool isActive;
}

struct MonitoringSnapshot {
    uint256 snapshotId;
    uint256 timestamp;
    uint256 overallProgress;
    uint256 budgetUtilization;
    uint256 activeAlerts;
    uint256 resolvedAlerts;
    bytes32 stateHash;
    address recordedBy;
    string summary;
}

struct AlertRecord {
    uint256 alertId;
    uint256 kpiId;
    AlertSeverity severity;
    string message;
    uint256 triggeredAt;
    uint256 resolvedAt;
    address resolvedBy;
    bool isResolved;
    string resolutionNotes;
}

// ============================================================
//                    CLOSURE STRUCTS
// ============================================================

struct ClosureReport {
    uint256 reportId;
    uint256 closedAt;
    address closedBy;
    ClosureStatus status;
    string executiveSummary;
    uint256 totalBudgetSpent;
    uint256 totalDurationDays;
    uint256 milestonesCompleted;
    uint256 milestonesTotal;
    uint256 finalScore;
    bytes32 finalReportHash;
    bytes32 archiveHash;
    string lessonsLearned;
}

struct DistributionRecord {
    address recipient;
    uint256 amount;
    string reason;
    uint256 distributedAt;
    bool isProcessed;
    bytes32 proofHash;
}

// ============================================================
//                    CONFIG STRUCTS
// ============================================================

/// @dev RegistrationConfig with mappings lives in-contract storage only.
///      This is the view-friendly version.
struct RegistrationConfigView {
    uint256 maxParticipants;
    uint256 registrationDeadline;
    bool requiresApproval;
    uint256 minimumReputation;
}

struct SubmissionConfigView {
    uint256 maxDocuments;
    uint256 maxFileSize;
    uint256 submissionDeadline;
    uint256 maxVersions;
    bool allowLateSubmissions;
    uint256 latePenaltyPercent;
}

struct EvaluationConfig {
    uint256 minEvaluatorsPerDoc;
    uint256 maxEvaluatorsPerDoc;
    uint256 evaluationDeadline;
    uint256 consensusThreshold;
    bool requireUnanimity;
    bool allowSelfEvaluation;
    uint256 conflictCooldownPeriod;
}

struct ApprovalConfig {
    uint256 maxRounds;
    uint256 votingPeriod;
    uint256 quorumPercent;
    uint256 approvalThresholdPercent;
    bool allowDelegation;
    bool requireJustification;
    uint256 cooldownBetweenRounds;
}

struct ExecutionConfig {
    uint256 maxMilestones;
    uint256 executionDeadline;
    uint256 maxBudget;
    uint256 progressReportFrequency;
    bool requireDeliverableProof;
    uint256 delayToleranceDays;
    uint256 budgetOverrunTolerancePercent;
}

struct MonitoringConfig {
    uint256 snapshotFrequency;
    uint256 maxAlerts;
    uint256 alertRetentionPeriod;
    uint256 escalationTimeoutHours;
    bool autoEscalation;
    uint256 kpiUpdateFrequency;
}

struct ClosureConfig {
    uint256 closureDeadline;
    bool requireAllMilestonesComplete;
    uint256 minimumFinalScore;
    bool requireAuditSign;
    uint256 archiveRetentionYears;
    uint256 distributionDeadline;
}
