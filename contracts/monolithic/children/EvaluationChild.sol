// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../../shared/Types.sol";
import "../../shared/IPhaseContract.sol";

/**
 * @title EvaluationChild - Phase 3: Multi-Criteria Evaluation
 * @notice Standalone child contract with dense evaluation logic.
 */
contract EvaluationChild is IEvaluationChild {

    address public master;

    // --- Storage ---
    struct EvaluationRecord {
        uint256 evaluationId;
        uint256 docId;
        address evaluator;
        uint256 evaluatedAt;
        EvaluationGrade overallGrade;
        string comments;
        bool hasConflictOfInterest;
        bool isFinalized;
        mapping(uint256 => uint256) criterionScores;
        uint256 weightedTotal;
        uint256 normalizedScore;
    }

    EvaluationCriterion[] public evaluationCriteria;
    mapping(uint256 => EvaluationRecord) internal evaluations;
    uint256 public evaluationCount;
    EvaluationConfig public evaluationConfig;
    mapping(uint256 => uint256[]) public docEvaluations;
    mapping(address => mapping(uint256 => bool)) public hasEvaluated;

    modifier onlyMaster() {
        require(msg.sender == master, "Only master can call");
        _;
    }

    constructor(address _master) {
        master = _master;
        // Default config
        evaluationConfig.minEvaluatorsPerDoc = 1;
        evaluationConfig.maxEvaluatorsPerDoc = 5;
        evaluationConfig.consensusThreshold = 70;
        evaluationConfig.requireUnanimity = false;
        evaluationConfig.allowSelfEvaluation = false;
        evaluationConfig.conflictCooldownPeriod = 1 days;
    }

    function configureEvaluation(
        uint256 _minEvaluatorsPerDoc,
        uint256 _maxEvaluatorsPerDoc,
        uint256 _evaluationDeadline,
        uint256 _consensusThreshold,
        bool _requireUnanimity,
        bool _allowSelfEvaluation,
        uint256 _conflictCooldownPeriod
    ) external override onlyMaster {
        require(_minEvaluatorsPerDoc > 0, "Min evaluators must be positive");
        require(_maxEvaluatorsPerDoc >= _minEvaluatorsPerDoc, "Max must be >= min");
        require(_consensusThreshold > 0 && _consensusThreshold <= 100, "Invalid threshold");

        evaluationConfig.minEvaluatorsPerDoc = _minEvaluatorsPerDoc;
        evaluationConfig.maxEvaluatorsPerDoc = _maxEvaluatorsPerDoc;
        evaluationConfig.evaluationDeadline = _evaluationDeadline;
        evaluationConfig.consensusThreshold = _consensusThreshold;
        evaluationConfig.requireUnanimity = _requireUnanimity;
        evaluationConfig.allowSelfEvaluation = _allowSelfEvaluation;
        evaluationConfig.conflictCooldownPeriod = _conflictCooldownPeriod;
    }

    function addEvaluationCriterion(
        string calldata _name,
        string calldata _description,
        uint256 _weight,
        uint256 _maxScore,
        uint256 _minPassingScore,
        bool _isMandatory
    ) external override onlyMaster returns (uint256) {
        require(bytes(_name).length > 0 && bytes(_name).length <= 128, "Invalid name");
        require(bytes(_description).length > 0 && bytes(_description).length <= 512, "Invalid description");
        require(_weight > 0 && _weight <= 100, "Invalid weight");
        require(_maxScore > 0, "Max score must be positive");
        require(_minPassingScore <= _maxScore, "Min passing > max score");

        uint256 criterionId = evaluationCriteria.length;
        evaluationCriteria.push(EvaluationCriterion({
            criterionId: criterionId,
            name: _name,
            description: _description,
            weight: _weight,
            maxScore: _maxScore,
            minPassingScore: _minPassingScore,
            isMandatory: _isMandatory
        }));

        emit CriterionAdded(criterionId, _name, _weight, block.timestamp);
        return criterionId;
    }

    function submitEvaluation(
        address _evaluator,
        uint256 _docId,
        uint256[] calldata _scores,
        string calldata _comments,
        bool _hasConflict
    ) external override onlyMaster returns (uint256) {
        require(_scores.length == evaluationCriteria.length, "Score count mismatch");
        require(bytes(_comments).length > 0 && bytes(_comments).length <= 2048, "Invalid comments");
        require(!hasEvaluated[_evaluator][_docId], "Already evaluated this doc");
        require(docEvaluations[_docId].length < evaluationConfig.maxEvaluatorsPerDoc, "Max evaluators reached");

        if (evaluationConfig.evaluationDeadline > 0) {
            require(block.timestamp <= evaluationConfig.evaluationDeadline, "Evaluation deadline passed");
        }

        uint256 evalId = evaluationCount;
        EvaluationRecord storage eval_ = evaluations[evalId];
        eval_.evaluationId = evalId;
        eval_.docId = _docId;
        eval_.evaluator = _evaluator;
        eval_.evaluatedAt = block.timestamp;
        eval_.comments = _comments;
        eval_.hasConflictOfInterest = _hasConflict;
        eval_.isFinalized = false;

        // Score each criterion and compute weighted total
        uint256 weightedTotal = 0;
        uint256 totalWeight = 0;
        uint256 maxWeightedScore = 0;

        for (uint256 i = 0; i < evaluationCriteria.length; i++) {
            EvaluationCriterion storage criterion = evaluationCriteria[i];
            require(_scores[i] <= criterion.maxScore, "Score exceeds max");

            if (criterion.isMandatory) {
                require(_scores[i] >= criterion.minPassingScore, "Mandatory criterion not met");
            }

            eval_.criterionScores[i] = _scores[i];
            weightedTotal += _scores[i] * criterion.weight;
            totalWeight += criterion.weight;
            maxWeightedScore += criterion.maxScore * criterion.weight;
        }

        eval_.weightedTotal = weightedTotal;
        if (maxWeightedScore > 0) {
            eval_.normalizedScore = (weightedTotal * 100) / maxWeightedScore;
        }
        eval_.overallGrade = _calculateGrade(eval_.normalizedScore);

        hasEvaluated[_evaluator][_docId] = true;
        docEvaluations[_docId].push(evalId);
        evaluationCount++;

        emit EvaluationSubmitted(evalId, _docId, _evaluator, weightedTotal, block.timestamp);
        return evalId;
    }

    function finalizeEvaluation(uint256 _evaluationId) external override onlyMaster {
        require(_evaluationId < evaluationCount, "Evaluation does not exist");
        EvaluationRecord storage eval_ = evaluations[_evaluationId];
        require(!eval_.isFinalized, "Already finalized");

        eval_.isFinalized = true;

        emit EvaluationFinalized(_evaluationId, eval_.overallGrade, eval_.normalizedScore, block.timestamp);
    }

    function _calculateGrade(uint256 _normalizedScore) internal pure returns (EvaluationGrade) {
        if (_normalizedScore >= 90) return EvaluationGrade.Excellent;
        if (_normalizedScore >= 75) return EvaluationGrade.VeryGood;
        if (_normalizedScore >= 60) return EvaluationGrade.Good;
        if (_normalizedScore >= 45) return EvaluationGrade.Satisfactory;
        if (_normalizedScore >= 25) return EvaluationGrade.Insufficient;
        return EvaluationGrade.NotEvaluated;
    }

    function getDocEvaluationCount(uint256 _docId) external view override returns (uint256) {
        return docEvaluations[_docId].length;
    }

    function getEvaluationDetails(uint256 _evaluationId) external view override returns (
        uint256 docId, address evaluator, uint256 weightedTotal,
        uint256 normalizedScore, EvaluationGrade grade, bool isFinalized
    ) {
        require(_evaluationId < evaluationCount, "Evaluation does not exist");
        EvaluationRecord storage eval_ = evaluations[_evaluationId];
        return (eval_.docId, eval_.evaluator, eval_.weightedTotal, eval_.normalizedScore, eval_.overallGrade, eval_.isFinalized);
    }

    function getCriteriaCount() external view override returns (uint256) {
        return evaluationCriteria.length;
    }

    function getEvaluationCount() external view override returns (uint256) {
        return evaluationCount;
    }
}
