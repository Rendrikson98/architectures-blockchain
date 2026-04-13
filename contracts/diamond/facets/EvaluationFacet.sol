// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {LibAppStorage} from "../libraries/LibAppStorage.sol";

/**
 * @title EvaluationFacet
 * @notice Diamond facet implementing Phase 3: Evaluation.
 */
contract EvaluationFacet {

    event EvaluationSubmitted(uint256 indexed evaluationId, uint256 indexed docId, address indexed evaluator, uint256 weightedTotal, uint256 timestamp);
    event EvaluationFinalized(uint256 indexed evaluationId, LibAppStorage.EvaluationGrade grade, uint256 normalizedScore, uint256 timestamp);
    event CriterionAdded(uint256 indexed criterionId, string name, uint256 weight, uint256 timestamp);

    modifier onlyAdmin() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.participants[msg.sender].role == LibAppStorage.ParticipantRole.Admin, "EvaluationFacet: not admin");
        require(s.participants[msg.sender].isActive, "EvaluationFacet: not active");
        _;
    }

    modifier onlyEvaluator() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.participants[msg.sender].role == LibAppStorage.ParticipantRole.Evaluator, "EvaluationFacet: not evaluator");
        require(s.participants[msg.sender].isActive, "EvaluationFacet: not active");
        _;
    }

    modifier notClosed() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(!s.isClosed, "EvaluationFacet: process closed");
        require(s.currentState != LibAppStorage.ProcessState.Cancelled, "EvaluationFacet: cancelled");
        _;
    }

    function configureEvaluation(
        uint256 _minEval, uint256 _maxEval, uint256 _deadline,
        uint256 _consensusThreshold, bool _requireUnanimity,
        bool _allowSelfEval, uint256 _conflictCooldown
    ) external onlyAdmin notClosed {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(_minEval > 0 && _minEval <= _maxEval, "Evaluation: invalid evaluator range");
        require(_maxEval <= 20, "Evaluation: max evaluators exceeded");
        require(_deadline > block.timestamp, "Evaluation: deadline must be future");
        require(_consensusThreshold > 0 && _consensusThreshold <= 100, "Evaluation: invalid threshold");

        s.evaluationConfig.minEvaluatorsPerDoc = _minEval;
        s.evaluationConfig.maxEvaluatorsPerDoc = _maxEval;
        s.evaluationConfig.evaluationDeadline = _deadline;
        s.evaluationConfig.consensusThreshold = _consensusThreshold;
        s.evaluationConfig.requireUnanimity = _requireUnanimity;
        s.evaluationConfig.allowSelfEvaluation = _allowSelfEval;
        s.evaluationConfig.conflictCooldownPeriod = _conflictCooldown;
    }

    function addEvaluationCriterion(
        string calldata _name, string calldata _description,
        uint256 _weight, uint256 _maxScore, uint256 _minPassingScore, bool _isMandatory
    ) external onlyAdmin notClosed returns (uint256) {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(bytes(_name).length > 0 && bytes(_name).length <= 128, "Evaluation: invalid criterion name");
        require(_weight > 0 && _weight <= 100, "Evaluation: invalid weight");
        require(_maxScore > 0 && _maxScore <= 1000, "Evaluation: invalid max score");
        require(_minPassingScore <= _maxScore, "Evaluation: min > max score");

        uint256 criterionId = s.evaluationCriteria.length;
        s.evaluationCriteria.push(LibAppStorage.EvaluationCriterion({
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
        uint256 _docId, uint256[] calldata _criterionScores,
        string calldata _comments, bool _hasConflict
    ) external onlyEvaluator notClosed returns (uint256) {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        _validateEvaluationInput(s, _docId, _criterionScores, _hasConflict);

        uint256 evalId = s.evaluationCount++;
        _populateEvaluationRecord(s, evalId, _docId, _comments, _hasConflict);
        uint256 weightedTotal = _scoreEvaluation(s, evalId, _criterionScores);

        s.hasEvaluated[msg.sender][_docId] = true;
        s.docEvaluations[_docId].push(evalId);

        emit EvaluationSubmitted(evalId, _docId, msg.sender, weightedTotal, block.timestamp);
        return evalId;
    }

    function _validateEvaluationInput(
        LibAppStorage.AppStorage storage s, uint256 _docId,
        uint256[] calldata _criterionScores, bool _hasConflict
    ) internal view {
        require(s.currentState == LibAppStorage.ProcessState.Evaluation, "Evaluation: not in evaluation phase");
        require(block.timestamp <= s.evaluationConfig.evaluationDeadline, "Evaluation: deadline passed");
        require(s.documents[_docId].submitter != address(0), "Evaluation: doc not found");
        require(!s.hasEvaluated[msg.sender][_docId], "Evaluation: already evaluated");
        require(_criterionScores.length == s.evaluationCriteria.length, "Evaluation: score count mismatch");
        require(!_hasConflict, "Evaluation: conflict of interest");
        if (!s.evaluationConfig.allowSelfEvaluation) {
            require(s.documents[_docId].submitter != msg.sender, "Evaluation: self-eval not allowed");
        }
    }

    function _populateEvaluationRecord(
        LibAppStorage.AppStorage storage s, uint256 _evalId,
        uint256 _docId, string calldata _comments, bool _hasConflict
    ) internal {
        LibAppStorage.EvaluationRecord storage eval_ = s.evaluations[_evalId];
        eval_.evaluationId = _evalId;
        eval_.docId = _docId;
        eval_.evaluator = msg.sender;
        eval_.evaluatedAt = block.timestamp;
        eval_.comments = _comments;
        eval_.hasConflictOfInterest = _hasConflict;
        eval_.isFinalized = false;
    }

    function _scoreEvaluation(
        LibAppStorage.AppStorage storage s, uint256 _evalId,
        uint256[] calldata _criterionScores
    ) internal returns (uint256) {
        LibAppStorage.EvaluationRecord storage eval_ = s.evaluations[_evalId];
        uint256 weightedTotal = 0;
        uint256 totalWeight = 0;

        for (uint256 i = 0; i < _criterionScores.length; i++) {
            require(_criterionScores[i] <= s.evaluationCriteria[i].maxScore, "Evaluation: score exceeds max");
            eval_.criterionScores[i] = _criterionScores[i];
            if (s.evaluationCriteria[i].isMandatory) {
                require(_criterionScores[i] >= s.evaluationCriteria[i].minPassingScore, "Evaluation: mandatory not met");
            }
            weightedTotal += _criterionScores[i] * s.evaluationCriteria[i].weight;
            totalWeight += s.evaluationCriteria[i].weight;
        }

        eval_.weightedTotal = weightedTotal;
        eval_.normalizedScore = totalWeight > 0 ? (weightedTotal * 100) / totalWeight : 0;
        eval_.overallGrade = _calculateGrade(eval_.normalizedScore);
        return weightedTotal;
    }

    function finalizeEvaluation(uint256 _evalId) external onlyAdmin notClosed {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        LibAppStorage.EvaluationRecord storage eval_ = s.evaluations[_evalId];
        require(!eval_.isFinalized, "Evaluation: already finalized");
        require(eval_.evaluator != address(0), "Evaluation: not found");
        eval_.isFinalized = true;
        emit EvaluationFinalized(_evalId, eval_.overallGrade, eval_.normalizedScore, block.timestamp);
    }

    function _calculateGrade(uint256 _score) internal pure returns (LibAppStorage.EvaluationGrade) {
        if (_score >= 90) return LibAppStorage.EvaluationGrade.Excellent;
        if (_score >= 75) return LibAppStorage.EvaluationGrade.VeryGood;
        if (_score >= 60) return LibAppStorage.EvaluationGrade.Good;
        if (_score >= 45) return LibAppStorage.EvaluationGrade.Satisfactory;
        if (_score >= 30) return LibAppStorage.EvaluationGrade.Insufficient;
        return LibAppStorage.EvaluationGrade.NotEvaluated;
    }

    function getDocEvaluationCount(uint256 _docId) external view returns (uint256) {
        return LibAppStorage.appStorage().docEvaluations[_docId].length;
    }

    function getEvaluationDetails(uint256 _evalId)
        external view returns (
            uint256 docId, address evaluator, uint256 weightedTotal,
            uint256 normalizedScore, LibAppStorage.EvaluationGrade grade, bool isFinalized
        )
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        LibAppStorage.EvaluationRecord storage e = s.evaluations[_evalId];
        return (e.docId, e.evaluator, e.weightedTotal, e.normalizedScore, e.overallGrade, e.isFinalized);
    }

    function getCriteriaCount() external view returns (uint256) {
        return LibAppStorage.appStorage().evaluationCriteria.length;
    }
}
