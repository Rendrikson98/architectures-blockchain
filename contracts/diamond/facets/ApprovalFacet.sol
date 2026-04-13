// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {LibAppStorage} from "../libraries/LibAppStorage.sol";

/**
 * @title ApprovalFacet
 * @notice Diamond facet implementing Phase 4: Approval.
 */
contract ApprovalFacet {

    event ApprovalRoundStarted(uint256 indexed roundId, uint256 indexed docId, uint256 quorum, uint256 deadline, uint256 timestamp);
    event VoteCast(uint256 indexed roundId, address indexed voter, LibAppStorage.ApprovalDecision decision, uint256 timestamp);
    event ApprovalRoundFinalized(uint256 indexed roundId, LibAppStorage.ApprovalDecision decision, uint256 approvals, uint256 rejections, uint256 timestamp);

    modifier onlyAdmin() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.participants[msg.sender].role == LibAppStorage.ParticipantRole.Admin, "ApprovalFacet: not admin");
        require(s.participants[msg.sender].isActive, "ApprovalFacet: not active");
        _;
    }

    modifier onlyActive() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.participants[msg.sender].isActive, "ApprovalFacet: not active participant");
        _;
    }

    modifier notClosed() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(!s.isClosed, "ApprovalFacet: process closed");
        require(s.currentState != LibAppStorage.ProcessState.Cancelled, "ApprovalFacet: cancelled");
        _;
    }

    function configureApproval(
        uint256 _maxRounds, uint256 _votingPeriod, uint256 _quorumPercent,
        uint256 _approvalThresholdPercent, bool _allowDelegation,
        bool _requireJustification, uint256 _cooldown
    ) external onlyAdmin notClosed {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(_maxRounds > 0 && _maxRounds <= 10, "Approval: invalid max rounds");
        require(_votingPeriod > 0, "Approval: invalid voting period");
        require(_quorumPercent > 0 && _quorumPercent <= 100, "Approval: invalid quorum");
        require(_approvalThresholdPercent > 0 && _approvalThresholdPercent <= 100, "Approval: invalid threshold");

        s.approvalConfig.maxRounds = _maxRounds;
        s.approvalConfig.votingPeriod = _votingPeriod;
        s.approvalConfig.quorumPercent = _quorumPercent;
        s.approvalConfig.approvalThresholdPercent = _approvalThresholdPercent;
        s.approvalConfig.allowDelegation = _allowDelegation;
        s.approvalConfig.requireJustification = _requireJustification;
        s.approvalConfig.cooldownBetweenRounds = _cooldown;
    }

    function startApprovalRound(uint256 _docId, uint256 _quorumRequired)
        external onlyAdmin notClosed returns (uint256)
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.currentState == LibAppStorage.ProcessState.Approval, "Approval: not in approval phase");
        require(s.documents[_docId].submitter != address(0), "Approval: doc not found");
        require(s.docEvaluations[_docId].length >= s.evaluationConfig.minEvaluatorsPerDoc, "Approval: insufficient evals");

        uint256[] storage rounds = s.docApprovalRounds[_docId];
        if (rounds.length > 0) {
            uint256 lastId = rounds[rounds.length - 1];
            require(s.approvalRounds[lastId].isFinalized, "Approval: previous round not finalized");
        }
        require(rounds.length < s.approvalConfig.maxRounds, "Approval: max rounds reached");

        uint256 roundId = s.approvalRoundCount++;
        LibAppStorage.ApprovalRound storage round = s.approvalRounds[roundId];
        round.roundId = roundId;
        round.docId = _docId;
        round.startedAt = block.timestamp;
        round.deadline = block.timestamp + s.approvalConfig.votingPeriod;
        round.quorumRequired = _quorumRequired;
        round.approvalThreshold = s.approvalConfig.approvalThresholdPercent;
        round.finalDecision = LibAppStorage.ApprovalDecision.Pending;

        s.docApprovalRounds[_docId].push(roundId);

        emit ApprovalRoundStarted(roundId, _docId, _quorumRequired, round.deadline, block.timestamp);
        return roundId;
    }

    function castVote(
        uint256 _roundId, LibAppStorage.ApprovalDecision _decision,
        string calldata _justification, uint256 _weight, bool _isBinding, bytes32 _evidenceHash
    ) external onlyActive notClosed {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        LibAppStorage.ApprovalRound storage round = s.approvalRounds[_roundId];
        require(round.startedAt > 0, "Approval: round not found");
        require(!round.isFinalized, "Approval: round finalized");
        require(block.timestamp <= round.deadline, "Approval: voting ended");
        require(!round.hasVoted[msg.sender], "Approval: already voted");
        require(_decision != LibAppStorage.ApprovalDecision.Pending, "Approval: invalid decision");
        require(_weight > 0 && _weight <= 100, "Approval: invalid weight");

        if (s.approvalConfig.requireJustification) {
            require(bytes(_justification).length > 0, "Approval: justification required");
        }

        round.votes[msg.sender] = LibAppStorage.ApprovalVote({
            voter: msg.sender,
            decision: _decision,
            justification: _justification,
            votedAt: block.timestamp,
            weight: _weight,
            isBinding: _isBinding,
            evidenceHash: _evidenceHash
        });
        round.hasVoted[msg.sender] = true;
        round.totalVotes++;

        if (_decision == LibAppStorage.ApprovalDecision.Approved || _decision == LibAppStorage.ApprovalDecision.ConditionallyApproved) {
            round.approvalCount++;
        } else if (_decision == LibAppStorage.ApprovalDecision.Rejected) {
            round.rejectionCount++;
        } else if (_decision == LibAppStorage.ApprovalDecision.Deferred) {
            round.deferralCount++;
        }

        emit VoteCast(_roundId, msg.sender, _decision, block.timestamp);
    }

    function finalizeApprovalRound(uint256 _roundId) external onlyAdmin notClosed {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        LibAppStorage.ApprovalRound storage round = s.approvalRounds[_roundId];
        require(round.startedAt > 0, "Approval: round not found");
        require(!round.isFinalized, "Approval: already finalized");
        require(round.totalVotes >= round.quorumRequired, "Approval: quorum not reached");

        uint256 approvalPercent = (round.approvalCount * 100) / round.totalVotes;
        if (approvalPercent >= round.approvalThreshold) {
            round.finalDecision = LibAppStorage.ApprovalDecision.Approved;
        } else if (round.deferralCount > round.approvalCount) {
            round.finalDecision = LibAppStorage.ApprovalDecision.Deferred;
        } else {
            round.finalDecision = LibAppStorage.ApprovalDecision.Rejected;
        }
        round.isFinalized = true;

        emit ApprovalRoundFinalized(_roundId, round.finalDecision, round.approvalCount, round.rejectionCount, block.timestamp);
    }

    function getApprovalRoundInfo(uint256 _roundId)
        external view returns (
            uint256 docId, uint256 totalVotes, uint256 approvals,
            uint256 rejections, LibAppStorage.ApprovalDecision decision, bool finalized
        )
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        LibAppStorage.ApprovalRound storage r = s.approvalRounds[_roundId];
        return (r.docId, r.totalVotes, r.approvalCount, r.rejectionCount, r.finalDecision, r.isFinalized);
    }

    function getDocApprovalRoundCount(uint256 _docId) external view returns (uint256) {
        return LibAppStorage.appStorage().docApprovalRounds[_docId].length;
    }
}
