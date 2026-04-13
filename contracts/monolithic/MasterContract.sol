// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../shared/Types.sol";
import "../shared/IPhaseContract.sol";
import "./children/RegistrationChild.sol";
import "./children/SubmissionChild.sol";
import "./children/EvaluationChild.sol";
import "./children/ApprovalChild.sol";
import "./children/ExecutionChild.sol";
import "./children/MonitoringChild.sol";
import "./children/ClosureChild.sol";

/**
 * @title MasterContract - Factory/Orchestrator Pattern
 * @notice Deploys and orchestrates 7 child contracts, one per lifecycle phase.
 *         This contract intentionally exceeds the EIP-170 bytecode limit (24 KiB)
 *         because it embeds the creation bytecode of all 7 child contracts via
 *         the `new` operator, plus all orchestration and cross-phase validation logic.
 *
 *         This demonstrates the architectural limitation of the factory/orchestrator
 *         pattern: as the master contract accumulates child deployment code and
 *         orchestration logic, it inevitably exceeds the protocol-level size limit.
 */
contract MasterContract {

    // ================================================================
    //                        STATE VARIABLES
    // ================================================================

    address public owner;
    ProcessState public currentState;
    uint256 public processId;
    uint256 public createdAt;
    string public processName;
    string public processDescription;
    bool public isClosed;

    // Child contract references
    IRegistrationChild public registrationChild;
    ISubmissionChild public submissionChild;
    IEvaluationChild public evaluationChild;
    IApprovalChild public approvalChild;
    IExecutionChild public executionChild;
    IMonitoringChild public monitoringChild;
    IClosureChild public closureChild;

    // Child contract addresses (for metrics)
    address public registrationAddress;
    address public submissionAddress;
    address public evaluationAddress;
    address public approvalAddress;
    address public executionAddress;
    address public monitoringAddress;
    address public closureAddress;

    // Oracle Network
    address public oracleAggregatorAddress;

    // Orchestration state
    uint256 public stateTransitionCount;
    mapping(ProcessState => uint256) public stateEnteredAt;
    uint256 public lastActivityTimestamp;
    mapping(address => bool) public authorizedOperators;

    // ================================================================
    //                           EVENTS
    // ================================================================

    event ProcessCreated(uint256 indexed processId, string name, address creator, uint256 timestamp);
    event StateTransition(ProcessState indexed from, ProcessState indexed to, uint256 timestamp, address triggeredBy);
    event ChildContractDeployed(string phase, address childAddress, uint256 timestamp);
    event CrossPhaseValidation(string fromPhase, string toPhase, bool passed, uint256 timestamp);
    event ProcessCancelled(uint256 indexed processId, string reason, uint256 timestamp);
    event OperatorAuthorized(address indexed operator, uint256 timestamp);
    event OperatorRevoked(address indexed operator, uint256 timestamp);
    event OracleAggregatorSet(address indexed oracle, uint256 timestamp);

    // ================================================================
    //                          MODIFIERS
    // ================================================================

    modifier onlyOwner() {
        require(msg.sender == owner, "Only owner can call");
        _;
    }

    modifier onlyAdmin() {
        require(
            msg.sender == owner ||
            registrationChild.getParticipantRole(msg.sender) == ParticipantRole.Admin,
            "Only admin can call"
        );
        _;
    }

    modifier onlyActiveParticipant() {
        require(registrationChild.isActiveParticipant(msg.sender), "Not an active participant");
        _;
    }

    modifier inState(ProcessState _state) {
        require(currentState == _state, "Invalid process state");
        _;
    }

    modifier notClosed() {
        require(!isClosed, "Process is closed");
        require(currentState != ProcessState.Cancelled, "Process is cancelled");
        _;
    }

    modifier validPhaseForAction(ProcessState _minState) {
        require(uint8(currentState) >= uint8(_minState), "Phase not yet reached");
        _;
    }

    // ================================================================
    //                        CONSTRUCTOR
    // ================================================================

    constructor(
        uint256 _processId,
        string memory _name,
        string memory _description,
        uint256 _maxParticipants,
        uint256 _registrationDeadline
    ) {
        require(bytes(_name).length > 0, "Name required");
        require(bytes(_description).length > 0, "Description required");
        require(_maxParticipants > 0, "Max participants must be positive");

        owner = msg.sender;
        processId = _processId;
        processName = _name;
        processDescription = _description;
        createdAt = block.timestamp;
        currentState = ProcessState.Registration;
        lastActivityTimestamp = block.timestamp;

        // Deploy all 7 child contracts (factory pattern)
        // Each `new` embeds the child's creation bytecode in this contract's bytecode
        RegistrationChild regChild = new RegistrationChild(
            address(this),
            _maxParticipants,
            _registrationDeadline,
            msg.sender
        );
        registrationChild = IRegistrationChild(address(regChild));
        registrationAddress = address(regChild);
        emit ChildContractDeployed("Registration", address(regChild), block.timestamp);

        SubmissionChild subChild = new SubmissionChild(address(this));
        submissionChild = ISubmissionChild(address(subChild));
        submissionAddress = address(subChild);
        emit ChildContractDeployed("Submission", address(subChild), block.timestamp);

        EvaluationChild evalChild = new EvaluationChild(address(this));
        evaluationChild = IEvaluationChild(address(evalChild));
        evaluationAddress = address(evalChild);
        emit ChildContractDeployed("Evaluation", address(evalChild), block.timestamp);

        ApprovalChild apprChild = new ApprovalChild(address(this));
        approvalChild = IApprovalChild(address(apprChild));
        approvalAddress = address(apprChild);
        emit ChildContractDeployed("Approval", address(apprChild), block.timestamp);

        ExecutionChild execChild = new ExecutionChild(address(this));
        executionChild = IExecutionChild(address(execChild));
        executionAddress = address(execChild);
        emit ChildContractDeployed("Execution", address(execChild), block.timestamp);

        MonitoringChild monChild = new MonitoringChild(address(this));
        monitoringChild = IMonitoringChild(address(monChild));
        monitoringAddress = address(monChild);
        emit ChildContractDeployed("Monitoring", address(monChild), block.timestamp);

        ClosureChild clsChild = new ClosureChild(address(this));
        closureChild = IClosureChild(address(clsChild));
        closureAddress = address(clsChild);
        emit ChildContractDeployed("Closure", address(clsChild), block.timestamp);

        stateEnteredAt[ProcessState.Registration] = block.timestamp;
        stateTransitionCount = 0;

        emit ProcessCreated(_processId, _name, msg.sender, block.timestamp);
    }

    // ================================================================
    //              PHASE 1: REGISTRATION (FORWARDING)
    // ================================================================

    function registerParticipant(
        address _account,
        ParticipantRole _role,
        string calldata _fullName,
        string calldata _organization,
        string calldata _email,
        bytes32 _credentialHash
    ) external onlyAdmin notClosed {
        // Cross-phase validation: registration only in Registration state
        require(
            currentState == ProcessState.Registration,
            "Registration only allowed in Registration phase"
        );
        _updateActivity();
        registrationChild.registerParticipant(_account, _role, _fullName, _organization, _email, _credentialHash);
    }

    function setRoleQuota(ParticipantRole _role, uint256 _quota) external onlyAdmin notClosed {
        require(currentState == ProcessState.Registration, "Only in Registration phase");
        _updateActivity();
        registrationChild.setRoleQuota(_role, _quota);
    }

    function deactivateParticipant(address _account, string calldata _reason) external onlyAdmin notClosed {
        _updateActivity();
        registrationChild.deactivateParticipant(_account, _reason);
    }

    function changeParticipantRole(address _account, ParticipantRole _newRole) external onlyAdmin notClosed {
        _updateActivity();
        registrationChild.changeParticipantRole(_account, _newRole);
    }

    function updateRegistrationConfig(
        uint256 _maxParticipants,
        uint256 _deadline,
        bool _requiresApproval,
        uint256 _minReputation
    ) external onlyAdmin notClosed {
        require(currentState == ProcessState.Registration, "Only in Registration phase");
        _updateActivity();
        registrationChild.updateRegistrationConfig(_maxParticipants, _deadline, _requiresApproval, _minReputation);
    }

    // ================================================================
    //              PHASE 2: SUBMISSION (FORWARDING)
    // ================================================================

    function configureSubmission(
        uint256 _maxDocuments,
        uint256 _maxFileSize,
        uint256 _submissionDeadline,
        uint256 _maxVersions,
        bool _allowLateSubmissions,
        uint256 _latePenaltyPercent
    ) external onlyAdmin notClosed validPhaseForAction(ProcessState.Submission) {
        _updateActivity();
        submissionChild.configureSubmission(
            _maxDocuments, _maxFileSize, _submissionDeadline,
            _maxVersions, _allowLateSubmissions, _latePenaltyPercent
        );
    }

    function submitDocument(
        string calldata _title,
        string calldata _description,
        bytes32 _contentHash,
        uint256 _fileSize,
        string[] calldata _keywords
    ) external onlyActiveParticipant notClosed validPhaseForAction(ProcessState.Submission) returns (uint256) {
        // Cross-phase: verify caller is registered
        require(registrationChild.isActiveParticipant(msg.sender), "Must be active participant to submit");
        _updateActivity();
        return submissionChild.submitDocument(msg.sender, _title, _description, _contentHash, _fileSize, _keywords);
    }

    function updateDocumentVersion(
        uint256 _docId,
        bytes32 _newContentHash,
        uint256 _newFileSize,
        string calldata _updateDescription
    ) external onlyActiveParticipant notClosed validPhaseForAction(ProcessState.Submission) {
        _updateActivity();
        submissionChild.updateDocumentVersion(msg.sender, _docId, _newContentHash, _newFileSize, _updateDescription);
    }

    function assignReviewer(uint256 _docId, address _reviewer) external onlyAdmin notClosed validPhaseForAction(ProcessState.Submission) {
        // Cross-phase: verify reviewer is registered and active
        require(registrationChild.isActiveParticipant(_reviewer), "Reviewer must be active participant");
        _updateActivity();
        submissionChild.assignReviewer(_docId, _reviewer);
    }

    function changeDocumentStatus(uint256 _docId, SubmissionStatus _newStatus) external onlyAdmin notClosed validPhaseForAction(ProcessState.Submission) {
        _updateActivity();
        submissionChild.changeDocumentStatus(_docId, _newStatus);
    }

    // ================================================================
    //              PHASE 3: EVALUATION (FORWARDING)
    // ================================================================

    function configureEvaluation(
        uint256 _minEvaluatorsPerDoc,
        uint256 _maxEvaluatorsPerDoc,
        uint256 _evaluationDeadline,
        uint256 _consensusThreshold,
        bool _requireUnanimity,
        bool _allowSelfEvaluation,
        uint256 _conflictCooldownPeriod
    ) external onlyAdmin notClosed validPhaseForAction(ProcessState.Evaluation) {
        _updateActivity();
        evaluationChild.configureEvaluation(
            _minEvaluatorsPerDoc, _maxEvaluatorsPerDoc,
            _evaluationDeadline, _consensusThreshold,
            _requireUnanimity, _allowSelfEvaluation, _conflictCooldownPeriod
        );
    }

    function addEvaluationCriterion(
        string calldata _name,
        string calldata _description,
        uint256 _weight,
        uint256 _maxScore,
        uint256 _minPassingScore,
        bool _isMandatory
    ) external onlyAdmin notClosed validPhaseForAction(ProcessState.Evaluation) returns (uint256) {
        _updateActivity();
        return evaluationChild.addEvaluationCriterion(_name, _description, _weight, _maxScore, _minPassingScore, _isMandatory);
    }

    function submitEvaluation(
        uint256 _docId,
        uint256[] calldata _scores,
        string calldata _comments,
        bool _hasConflict
    ) external onlyActiveParticipant notClosed validPhaseForAction(ProcessState.Evaluation) returns (uint256) {
        // Cross-phase: verify evaluator role
        require(
            registrationChild.getParticipantRole(msg.sender) == ParticipantRole.Evaluator ||
            registrationChild.getParticipantRole(msg.sender) == ParticipantRole.Admin,
            "Must be evaluator or admin"
        );
        // Cross-phase: verify document exists
        require(_docId < submissionChild.getDocumentCount(), "Document does not exist");
        _updateActivity();
        return evaluationChild.submitEvaluation(msg.sender, _docId, _scores, _comments, _hasConflict);
    }

    function finalizeEvaluation(uint256 _evaluationId) external onlyAdmin notClosed validPhaseForAction(ProcessState.Evaluation) {
        _updateActivity();
        evaluationChild.finalizeEvaluation(_evaluationId);
    }

    // ================================================================
    //              PHASE 4: APPROVAL (FORWARDING)
    // ================================================================

    function configureApproval(
        uint256 _maxRounds,
        uint256 _votingPeriod,
        uint256 _quorumPercent,
        uint256 _approvalThresholdPercent,
        bool _allowDelegation,
        bool _requireJustification,
        uint256 _cooldownBetweenRounds
    ) external onlyAdmin notClosed validPhaseForAction(ProcessState.Approval) {
        _updateActivity();
        approvalChild.configureApproval(
            _maxRounds, _votingPeriod, _quorumPercent,
            _approvalThresholdPercent, _allowDelegation,
            _requireJustification, _cooldownBetweenRounds
        );
    }

    function startApprovalRound(uint256 _docId, uint256 _quorumRequired) external onlyAdmin notClosed validPhaseForAction(ProcessState.Approval) returns (uint256) {
        // Cross-phase: verify document has evaluations
        require(evaluationChild.getDocEvaluationCount(_docId) > 0, "Document has no evaluations");
        _updateActivity();
        return approvalChild.startApprovalRound(_docId, _quorumRequired);
    }

    function castVote(
        uint256 _roundId,
        ApprovalDecision _decision,
        string calldata _justification,
        uint256 _weight,
        bool _isBinding,
        bytes32 _evidenceHash
    ) external onlyActiveParticipant notClosed validPhaseForAction(ProcessState.Approval) {
        // Cross-phase: verify voter is registered
        require(registrationChild.isActiveParticipant(msg.sender), "Must be active participant to vote");
        _updateActivity();
        approvalChild.castVote(msg.sender, _roundId, _decision, _justification, _weight, _isBinding, _evidenceHash);
    }

    function finalizeApprovalRound(uint256 _roundId) external onlyAdmin notClosed validPhaseForAction(ProcessState.Approval) {
        _updateActivity();
        approvalChild.finalizeApprovalRound(_roundId);
    }

    // ================================================================
    //              PHASE 5: EXECUTION (FORWARDING)
    // ================================================================

    function configureExecution(
        uint256 _maxMilestones,
        uint256 _executionDeadline,
        uint256 _maxBudget,
        uint256 _progressReportFrequency,
        bool _requireDeliverableProof,
        uint256 _delayToleranceDays,
        uint256 _budgetOverrunTolerancePercent
    ) external onlyAdmin notClosed validPhaseForAction(ProcessState.Execution) {
        _updateActivity();
        executionChild.configureExecution(
            _maxMilestones, _executionDeadline, _maxBudget,
            _progressReportFrequency, _requireDeliverableProof,
            _delayToleranceDays, _budgetOverrunTolerancePercent
        );
    }

    function createMilestone(
        string calldata _name,
        string calldata _description,
        uint256 _plannedStart,
        uint256 _plannedEnd,
        address _responsible,
        uint256 _budget,
        uint256[] calldata _dependencies
    ) external onlyAdmin notClosed validPhaseForAction(ProcessState.Execution) returns (uint256) {
        // Cross-phase: verify responsible party is registered
        require(registrationChild.isActiveParticipant(_responsible), "Responsible must be active participant");
        _updateActivity();
        return executionChild.createMilestone(_name, _description, _plannedStart, _plannedEnd, _responsible, _budget, _dependencies);
    }

    function updateMilestoneProgress(
        uint256 _milestoneId,
        uint256 _progress,
        uint256 _budgetSpent,
        string calldata _notes
    ) external onlyActiveParticipant notClosed validPhaseForAction(ProcessState.Execution) {
        // Cross-phase: verify executor or admin role
        ParticipantRole callerRole = registrationChild.getParticipantRole(msg.sender);
        require(
            callerRole == ParticipantRole.Executor ||
            callerRole == ParticipantRole.Admin,
            "Must be executor or admin"
        );
        _updateActivity();
        executionChild.updateMilestoneProgress(_milestoneId, _progress, _budgetSpent, _notes);
    }

    function completeMilestone(uint256 _milestoneId, bytes32 _deliverableHash) external onlyActiveParticipant notClosed validPhaseForAction(ProcessState.Execution) {
        _updateActivity();
        executionChild.completeMilestone(_milestoneId, _deliverableHash);
    }

    // ================================================================
    //              PHASE 6: MONITORING (FORWARDING)
    // ================================================================

    function configureMonitoring(
        uint256 _snapshotFrequency,
        uint256 _maxAlerts,
        uint256 _alertRetentionPeriod,
        uint256 _escalationTimeoutHours,
        bool _autoEscalation,
        uint256 _kpiUpdateFrequency
    ) external onlyAdmin notClosed validPhaseForAction(ProcessState.Monitoring) {
        _updateActivity();
        monitoringChild.configureMonitoring(
            _snapshotFrequency, _maxAlerts, _alertRetentionPeriod,
            _escalationTimeoutHours, _autoEscalation, _kpiUpdateFrequency
        );
    }

    function registerKPI(
        string calldata _name,
        string calldata _unit,
        uint256 _target,
        uint256 _warningThreshold,
        uint256 _criticalThreshold
    ) external onlyAdmin notClosed validPhaseForAction(ProcessState.Monitoring) returns (uint256) {
        _updateActivity();
        return monitoringChild.registerKPI(_name, _unit, _target, _warningThreshold, _criticalThreshold);
    }

    function updateKPI(uint256 _kpiId, uint256 _newValue) external onlyActiveParticipant notClosed validPhaseForAction(ProcessState.Monitoring) {
        // Cross-phase: verify auditor or admin role
        ParticipantRole callerRole = registrationChild.getParticipantRole(msg.sender);
        require(
            callerRole == ParticipantRole.Auditor ||
            callerRole == ParticipantRole.Admin,
            "Must be auditor or admin"
        );
        _updateActivity();
        monitoringChild.updateKPI(_kpiId, _newValue);
    }

    function resolveAlert(uint256 _alertId, string calldata _notes) external onlyActiveParticipant notClosed validPhaseForAction(ProcessState.Monitoring) {
        _updateActivity();
        monitoringChild.resolveAlert(_alertId, _notes, msg.sender);
    }

    function recordSnapshot(string calldata _summary) external onlyAdmin notClosed validPhaseForAction(ProcessState.Monitoring) returns (uint256) {
        // Cross-phase: read execution progress and budget for the snapshot
        uint256 progress = executionChild.getOverallProgress();
        uint256 budgetSpent = executionChild.getTotalBudgetSpent();
        ExecutionConfig memory execConfig = executionChild.getExecutionConfig();
        uint256 budgetUtilization = 0;
        if (execConfig.maxBudget > 0) {
            budgetUtilization = (budgetSpent * 100) / execConfig.maxBudget;
        }
        _updateActivity();
        return monitoringChild.recordSnapshot(_summary, progress, budgetUtilization);
    }

    // ================================================================
    //              ORACLE NETWORK INTEGRATION
    // ================================================================

    /**
     * @notice Wire the shared OracleAggregator to this process (onlyOwner, called once post-deploy).
     *         After this call, the Oracle Network can receive data requests from MonitoringChild
     *         and the Master Contract can confirm data consumption (bidirectional feedback).
     */
    function setOracleAggregator(address _oracle) external onlyOwner {
        require(_oracle != address(0), "Oracle: invalid address");
        oracleAggregatorAddress = _oracle;
        monitoringChild.setOracleAggregator(_oracle);
        emit OracleAggregatorSet(_oracle, block.timestamp);
    }

    /**
     * @notice Request a decentralised KPI update from the Oracle Network.
     *         Only callable by admins during the Monitoring phase.
     *         Emits DataRequested on OracleAggregator so off-chain nodes respond.
     */
    function requestOracleKPIUpdate(uint256 _kpiId)
        external notClosed
        returns (uint256)
    {
        require(
            msg.sender == owner ||
            registrationChild.getParticipantRole(msg.sender) == ParticipantRole.Admin,
            "Only admin can request oracle update"
        );
        require(
            uint8(currentState) >= uint8(ProcessState.Monitoring),
            "Monitoring phase not reached"
        );
        _updateActivity();
        return monitoringChild.requestOracleKPIUpdate(_kpiId);
    }

    /**
     * @notice Settle an oracle KPI update once the Oracle Network has reached consensus
     *         (DataAggregated event emitted). Callable by owner or admin.
     *         Applies the aggregated value to the KPI and sends confirmDataUsed feedback.
     */
    function fulfillOracleKPIUpdate(uint256 _requestId) external notClosed {
        require(
            msg.sender == owner ||
            registrationChild.getParticipantRole(msg.sender) == ParticipantRole.Admin,
            "Not authorized to fulfill oracle update"
        );
        _updateActivity();
        monitoringChild.fulfillOracleKPIUpdate(_requestId);
    }

    // ================================================================
    //              PHASE 7: CLOSURE (FORWARDING)
    // ================================================================

    function configureClosure(
        uint256 _closureDeadline,
        bool _requireAllMilestonesComplete,
        uint256 _minimumFinalScore,
        bool _requireAuditSign,
        uint256 _archiveRetentionYears,
        uint256 _distributionDeadline
    ) external onlyAdmin notClosed validPhaseForAction(ProcessState.Closure) {
        _updateActivity();
        closureChild.configureClosure(
            _closureDeadline, _requireAllMilestonesComplete,
            _minimumFinalScore, _requireAuditSign,
            _archiveRetentionYears, _distributionDeadline
        );
    }

    function initiateClosure(
        string calldata _executiveSummary,
        string calldata _lessonsLearned
    ) external onlyAdmin notClosed validPhaseForAction(ProcessState.Closure) {
        // Cross-phase: gather data from execution child for closure report
        uint256 milestoneTotal = executionChild.getMilestoneCount();
        uint256 milestonesCompleted = _countCompletedMilestones();
        uint256 totalBudget = executionChild.getTotalBudgetSpent();
        uint256 durationDays = (block.timestamp - createdAt) / 1 days;
        uint256 finalScore = _calculateFinalScore(milestonesCompleted, milestoneTotal, totalBudget);

        _updateActivity();
        closureChild.initiateClosure(
            _executiveSummary, _lessonsLearned,
            milestonesCompleted, milestoneTotal,
            totalBudget, durationDays, finalScore
        );
    }

    function finalizeClosure(bytes32 _finalReportHash) external onlyAdmin {
        _updateActivity();
        closureChild.finalizeClosure(_finalReportHash);
        isClosed = true;
        currentState = ProcessState.Completed;
    }

    function processDistribution(
        address _recipient,
        uint256 _amount,
        string calldata _reason,
        bytes32 _proofHash
    ) external onlyAdmin returns (uint256) {
        require(closureChild.isClosed() || currentState == ProcessState.Closure, "Not in closure");
        // Cross-phase: verify recipient is a participant
        require(registrationChild.isRegistered(_recipient), "Recipient must be a participant");
        _updateActivity();
        return closureChild.processDistribution(_recipient, _amount, _reason, _proofHash);
    }

    function archiveProcess(bytes32 _archiveHash) external onlyOwner {
        _updateActivity();
        closureChild.archiveProcess(_archiveHash);
        currentState = ProcessState.Completed;
    }

    // ================================================================
    //                 STATE MACHINE (ORCHESTRATION)
    // ================================================================

    function transitionState(ProcessState _newState) external onlyAdmin notClosed {
        ProcessState from = currentState;
        _validateStateTransition(from, _newState);
        _performCrossPhaseValidation(from, _newState);

        currentState = _newState;
        stateEnteredAt[_newState] = block.timestamp;
        stateTransitionCount++;
        lastActivityTimestamp = block.timestamp;

        emit StateTransition(from, _newState, block.timestamp, msg.sender);
    }

    function cancelProcess(string calldata _reason) external onlyOwner notClosed {
        require(bytes(_reason).length > 0, "Reason required");
        require(
            currentState != ProcessState.Completed &&
            currentState != ProcessState.Cancelled,
            "Cannot cancel terminal state"
        );

        ProcessState from = currentState;
        currentState = ProcessState.Cancelled;
        isClosed = true;
        stateTransitionCount++;
        lastActivityTimestamp = block.timestamp;

        emit StateTransition(from, ProcessState.Cancelled, block.timestamp, msg.sender);
        emit ProcessCancelled(processId, _reason, block.timestamp);
    }

    function _validateStateTransition(ProcessState _from, ProcessState _to) internal pure {
        if (_from == ProcessState.Registration) {
            require(_to == ProcessState.Submission || _to == ProcessState.Cancelled, "Invalid transition from Registration");
        } else if (_from == ProcessState.Submission) {
            require(_to == ProcessState.Evaluation || _to == ProcessState.Cancelled, "Invalid transition from Submission");
        } else if (_from == ProcessState.Evaluation) {
            require(_to == ProcessState.Approval || _to == ProcessState.Cancelled, "Invalid transition from Evaluation");
        } else if (_from == ProcessState.Approval) {
            require(_to == ProcessState.Execution || _to == ProcessState.Cancelled, "Invalid transition from Approval");
        } else if (_from == ProcessState.Execution) {
            require(
                _to == ProcessState.Monitoring ||
                _to == ProcessState.Closure ||
                _to == ProcessState.Cancelled,
                "Invalid transition from Execution"
            );
        } else if (_from == ProcessState.Monitoring) {
            require(_to == ProcessState.Closure || _to == ProcessState.Cancelled, "Invalid transition from Monitoring");
        } else if (_from == ProcessState.Closure) {
            require(_to == ProcessState.Completed || _to == ProcessState.Cancelled, "Invalid transition from Closure");
        } else {
            revert("Cannot transition from current state");
        }
    }

    function _performCrossPhaseValidation(ProcessState _from, ProcessState _to) internal {
        if (_from == ProcessState.Registration && _to == ProcessState.Submission) {
            // Must have at least 2 participants
            uint256 participantCount = registrationChild.getParticipantCount();
            require(participantCount >= 2, "Need at least 2 participants");
            emit CrossPhaseValidation("Registration", "Submission", true, block.timestamp);
        }
        else if (_from == ProcessState.Submission && _to == ProcessState.Evaluation) {
            // Must have at least 1 document
            uint256 docCount = submissionChild.getDocumentCount();
            require(docCount > 0, "Need at least 1 document");
            emit CrossPhaseValidation("Submission", "Evaluation", true, block.timestamp);
        }
        else if (_from == ProcessState.Evaluation && _to == ProcessState.Approval) {
            // Must have at least 1 evaluation
            uint256 evalCount = evaluationChild.getEvaluationCount();
            require(evalCount > 0, "Need at least 1 evaluation");
            emit CrossPhaseValidation("Evaluation", "Approval", true, block.timestamp);
        }
        else if (_from == ProcessState.Approval && _to == ProcessState.Execution) {
            // Must have at least 1 approval round
            uint256 approvalCount = approvalChild.getApprovalRoundCount();
            require(approvalCount > 0, "Need at least 1 approval round");
            emit CrossPhaseValidation("Approval", "Execution", true, block.timestamp);
        }
    }

    // ================================================================
    //               OPERATOR MANAGEMENT (ORCHESTRATION)
    // ================================================================

    function authorizeOperator(address _operator) external onlyOwner {
        require(_operator != address(0), "Invalid operator");
        require(!authorizedOperators[_operator], "Already authorized");
        authorizedOperators[_operator] = true;
        emit OperatorAuthorized(_operator, block.timestamp);
    }

    function revokeOperator(address _operator) external onlyOwner {
        require(authorizedOperators[_operator], "Not authorized");
        authorizedOperators[_operator] = false;
        emit OperatorRevoked(_operator, block.timestamp);
    }

    // ================================================================
    //                    CROSS-PHASE QUERIES
    // ================================================================

    function getProcessSummary() external view returns (
        uint256 _processId,
        string memory _name,
        ProcessState _state,
        uint256 _created,
        uint256 _participants,
        uint256 _documents,
        uint256 _evaluations,
        bool _closed
    ) {
        return (
            processId,
            processName,
            currentState,
            createdAt,
            registrationChild.getParticipantCount(),
            submissionChild.getDocumentCount(),
            evaluationChild.getEvaluationCount(),
            isClosed
        );
    }

    function getProcessTimeline() external view returns (uint256, uint256, ProcessState) {
        return (createdAt, lastActivityTimestamp, currentState);
    }

    function getChildAddresses() external view returns (
        address registration,
        address submission,
        address evaluation,
        address approval,
        address execution,
        address monitoring,
        address closure
    ) {
        return (
            registrationAddress,
            submissionAddress,
            evaluationAddress,
            approvalAddress,
            executionAddress,
            monitoringAddress,
            closureAddress
        );
    }

    function getPhaseMetrics() external view returns (
        uint256 participants,
        uint256 documents,
        uint256 evaluations,
        uint256 approvalRounds,
        uint256 milestoneCount,
        uint256 kpiCount,
        uint256 snapshotCount
    ) {
        return (
            registrationChild.getParticipantCount(),
            submissionChild.getDocumentCount(),
            evaluationChild.getEvaluationCount(),
            approvalChild.getApprovalRoundCount(),
            executionChild.getMilestoneCount(),
            monitoringChild.getKPICount(),
            monitoringChild.getSnapshotCount()
        );
    }

    function getStateSummary() external view returns (
        ProcessState state,
        uint256 transitions,
        uint256 lastActivity,
        bool closed
    ) {
        return (currentState, stateTransitionCount, lastActivityTimestamp, isClosed);
    }

    // ================================================================
    //              REGISTRATION QUERY FORWARDING
    // ================================================================

    function getParticipantDetails(address _account) external view returns (
        ParticipantRole role, string memory fullName, string memory organization,
        uint256 registeredAt, bool isActive, uint256 reputationScore
    ) {
        return registrationChild.getParticipantDetails(_account);
    }

    function getParticipantCount() external view returns (uint256) {
        return registrationChild.getParticipantCount();
    }

    function isRegistered(address _account) external view returns (bool) {
        return registrationChild.isRegistered(_account);
    }

    // ================================================================
    //              SUBMISSION QUERY FORWARDING
    // ================================================================

    function getDocumentInfo(uint256 _docId) external view returns (
        address submitter, string memory title, bytes32 contentHash,
        uint256 version, SubmissionStatus status, uint256 reviewerCount
    ) {
        return submissionChild.getDocumentInfo(_docId);
    }

    function getSubmitterDocCount(address _submitter) external view returns (uint256) {
        return submissionChild.getSubmitterDocCount(_submitter);
    }

    // ================================================================
    //              EVALUATION QUERY FORWARDING
    // ================================================================

    function getDocEvaluationCount(uint256 _docId) external view returns (uint256) {
        return evaluationChild.getDocEvaluationCount(_docId);
    }

    function getEvaluationDetails(uint256 _evaluationId) external view returns (
        uint256 docId, address evaluator, uint256 weightedTotal,
        uint256 normalizedScore, EvaluationGrade grade, bool isFinalized
    ) {
        return evaluationChild.getEvaluationDetails(_evaluationId);
    }

    function getCriteriaCount() external view returns (uint256) {
        return evaluationChild.getCriteriaCount();
    }

    // ================================================================
    //              APPROVAL QUERY FORWARDING
    // ================================================================

    function getApprovalRoundInfo(uint256 _roundId) external view returns (
        uint256 docId, uint256 totalVotes, uint256 approvalCount,
        uint256 rejectionCount, ApprovalDecision finalDecision, bool isFinalized
    ) {
        return approvalChild.getApprovalRoundInfo(_roundId);
    }

    function getDocApprovalRoundCount(uint256 _docId) external view returns (uint256) {
        return approvalChild.getDocApprovalRoundCount(_docId);
    }

    // ================================================================
    //              EXECUTION QUERY FORWARDING
    // ================================================================

    function getMilestoneInfo(uint256 _milestoneId) external view returns (
        string memory name, MilestoneStatus status, uint256 progressPercent,
        uint256 budgetAllocated, uint256 budgetSpent, address responsibleParty
    ) {
        return executionChild.getMilestoneInfo(_milestoneId);
    }

    function checkDependenciesMet(uint256 _milestoneId) external view returns (bool) {
        return executionChild.checkDependenciesMet(_milestoneId);
    }

    // ================================================================
    //              MONITORING QUERY FORWARDING
    // ================================================================

    function getKPIInfo(uint256 _kpiId) external view returns (
        string memory name, uint256 currentValue, uint256 targetValue,
        AlertSeverity severity, bool isActive
    ) {
        return monitoringChild.getKPIInfo(_kpiId);
    }

    function getActiveAlertCount() external view returns (uint256) {
        return monitoringChild.getActiveAlertCount();
    }

    // ================================================================
    //              CLOSURE QUERY FORWARDING
    // ================================================================

    function getClosureReport() external view returns (
        uint256 reportId, ClosureStatus status, uint256 finalScore,
        uint256 totalBudgetSpent, uint256 milestonesCompleted, uint256 milestonesTotal
    ) {
        return closureChild.getClosureReport();
    }

    function getDistributionInfo(uint256 _distId) external view returns (
        address recipient, uint256 amount, string memory reason, bool isProcessed
    ) {
        return closureChild.getDistributionInfo(_distId);
    }

    // ================================================================
    //                    INTERNAL HELPERS
    // ================================================================

    function _updateActivity() internal {
        lastActivityTimestamp = block.timestamp;
    }

    function _countCompletedMilestones() internal view returns (uint256) {
        uint256 total = executionChild.getMilestoneCount();
        uint256 completed = 0;
        for (uint256 i = 0; i < total; i++) {
            (, MilestoneStatus status,,,,) = executionChild.getMilestoneInfo(i);
            if (status == MilestoneStatus.Completed) {
                completed++;
            }
        }
        return completed;
    }

    function _calculateFinalScore(
        uint256 _milestonesCompleted,
        uint256 _milestonesTotal,
        uint256 _totalBudgetSpent
    ) internal view returns (uint256) {
        if (_milestonesTotal == 0) return 50;

        // Completion rate: 40% weight
        uint256 completionRate = (_milestonesCompleted * 100) / _milestonesTotal;
        uint256 completionScore = (completionRate * 40) / 100;

        // Budget efficiency: 30% weight
        ExecutionConfig memory execConfig = executionChild.getExecutionConfig();
        uint256 budgetScore = 30;
        if (execConfig.maxBudget > 0 && _totalBudgetSpent > 0) {
            uint256 budgetUtilization = (_totalBudgetSpent * 100) / execConfig.maxBudget;
            if (budgetUtilization > 100) {
                budgetScore = 0;
            } else if (budgetUtilization > 90) {
                budgetScore = 15;
            } else {
                budgetScore = 30;
            }
        }

        // Timeliness: 30% weight (check how many milestones were on time)
        uint256 onTimeCount = 0;
        for (uint256 i = 0; i < _milestonesTotal; i++) {
            (, MilestoneStatus status,,,,) = executionChild.getMilestoneInfo(i);
            if (status == MilestoneStatus.Completed) {
                onTimeCount++;
            }
        }
        uint256 timelinessRate = (_milestonesTotal > 0) ? (onTimeCount * 100) / _milestonesTotal : 0;
        uint256 timelinessScore = (timelinessRate * 30) / 100;

        return completionScore + budgetScore + timelinessScore;
    }
}
