// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../../shared/Types.sol";
import "../../shared/IPhaseContract.sol";

/**
 * @title ApprovalChild - Phase 4: Approval Voting
 * @notice Standalone child contract with dense approval/voting logic.
 */
contract ApprovalChild is IApprovalChild {

    address public master;

    // --- Storage ---
    struct ApprovalRound {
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
        mapping(address => ApprovalVote) votes;
        mapping(address => bool) hasVoted;
    }

    mapping(uint256 => ApprovalRound) internal approvalRounds;
    uint256 public approvalRoundCount;
    ApprovalConfig public approvalConfig;
    mapping(uint256 => uint256[]) public docApprovalRounds;

    modifier onlyMaster() {
        require(msg.sender == master, "Only master can call");
        _;
    }

    constructor(address _master) {
        master = _master;
        // Default config
        approvalConfig.maxRounds = 5;
        approvalConfig.votingPeriod = 7 days;
        approvalConfig.quorumPercent = 50;
        approvalConfig.approvalThresholdPercent = 60;
        approvalConfig.allowDelegation = false;
        approvalConfig.requireJustification = true;
        approvalConfig.cooldownBetweenRounds = 1 days;
    }

    function configureApproval(
        uint256 _maxRounds,
        uint256 _votingPeriod,
        uint256 _quorumPercent,
        uint256 _approvalThresholdPercent,
        bool _allowDelegation,
        bool _requireJustification,
        uint256 _cooldownBetweenRounds
    ) external override onlyMaster {
        require(_maxRounds > 0, "Max rounds must be positive");
        require(_votingPeriod > 0, "Voting period must be positive");
        require(_quorumPercent > 0 && _quorumPercent <= 100, "Invalid quorum");
        require(_approvalThresholdPercent > 0 && _approvalThresholdPercent <= 100, "Invalid threshold");

        approvalConfig.maxRounds = _maxRounds;
        approvalConfig.votingPeriod = _votingPeriod;
        approvalConfig.quorumPercent = _quorumPercent;
        approvalConfig.approvalThresholdPercent = _approvalThresholdPercent;
        approvalConfig.allowDelegation = _allowDelegation;
        approvalConfig.requireJustification = _requireJustification;
        approvalConfig.cooldownBetweenRounds = _cooldownBetweenRounds;
    }

    function startApprovalRound(uint256 _docId, uint256 _quorumRequired) external override onlyMaster returns (uint256) {
        require(docApprovalRounds[_docId].length < approvalConfig.maxRounds, "Max rounds reached");
        require(_quorumRequired > 0, "Quorum must be positive");

        // Check cooldown from last round
        uint256[] storage rounds = docApprovalRounds[_docId];
        if (rounds.length > 0) {
            uint256 lastRoundId = rounds[rounds.length - 1];
            ApprovalRound storage lastRound = approvalRounds[lastRoundId];
            require(lastRound.isFinalized, "Previous round not finalized");
            require(
                block.timestamp >= lastRound.deadline + approvalConfig.cooldownBetweenRounds,
                "Cooldown not elapsed"
            );
        }

        uint256 roundId = approvalRoundCount;
        ApprovalRound storage round = approvalRounds[roundId];
        round.roundId = roundId;
        round.docId = _docId;
        round.startedAt = block.timestamp;
        round.deadline = block.timestamp + approvalConfig.votingPeriod;
        round.quorumRequired = _quorumRequired;
        round.approvalThreshold = approvalConfig.approvalThresholdPercent;
        round.finalDecision = ApprovalDecision.Pending;
        round.isFinalized = false;

        docApprovalRounds[_docId].push(roundId);
        approvalRoundCount++;

        emit ApprovalRoundStarted(roundId, _docId, _quorumRequired, round.deadline, block.timestamp);
        return roundId;
    }

    function castVote(
        address _voter,
        uint256 _roundId,
        ApprovalDecision _decision,
        string calldata _justification,
        uint256 _weight,
        bool _isBinding,
        bytes32 _evidenceHash
    ) external override onlyMaster {
        require(_roundId < approvalRoundCount, "Round does not exist");
        ApprovalRound storage round = approvalRounds[_roundId];
        require(!round.isFinalized, "Round already finalized");
        require(block.timestamp <= round.deadline, "Voting period ended");
        require(!round.hasVoted[_voter], "Already voted");
        require(_decision != ApprovalDecision.Pending, "Cannot vote Pending");
        require(_weight > 0, "Weight must be positive");

        if (approvalConfig.requireJustification) {
            require(bytes(_justification).length > 0, "Justification required");
        }
        require(bytes(_justification).length <= 1024, "Justification too long");

        ApprovalVote storage vote = round.votes[_voter];
        vote.voter = _voter;
        vote.decision = _decision;
        vote.justification = _justification;
        vote.votedAt = block.timestamp;
        vote.weight = _weight;
        vote.isBinding = _isBinding;
        vote.evidenceHash = _evidenceHash;

        round.hasVoted[_voter] = true;
        round.totalVotes++;

        if (_decision == ApprovalDecision.Approved || _decision == ApprovalDecision.ConditionallyApproved) {
            round.approvalCount++;
        } else if (_decision == ApprovalDecision.Rejected) {
            round.rejectionCount++;
        } else if (_decision == ApprovalDecision.Deferred) {
            round.deferralCount++;
        }

        emit VoteCast(_roundId, _voter, _decision, block.timestamp);
    }

    function finalizeApprovalRound(uint256 _roundId) external override onlyMaster {
        require(_roundId < approvalRoundCount, "Round does not exist");
        ApprovalRound storage round = approvalRounds[_roundId];
        require(!round.isFinalized, "Already finalized");
        require(
            round.totalVotes >= round.quorumRequired || block.timestamp > round.deadline,
            "Quorum not met and deadline not passed"
        );

        // Determine decision
        if (round.totalVotes == 0) {
            round.finalDecision = ApprovalDecision.Deferred;
        } else {
            uint256 approvalPercent = (round.approvalCount * 100) / round.totalVotes;
            if (approvalPercent >= round.approvalThreshold) {
                round.finalDecision = ApprovalDecision.Approved;
            } else if (round.deferralCount > round.approvalCount && round.deferralCount > round.rejectionCount) {
                round.finalDecision = ApprovalDecision.Deferred;
            } else {
                round.finalDecision = ApprovalDecision.Rejected;
            }
        }

        round.isFinalized = true;

        emit ApprovalRoundFinalized(
            _roundId, round.finalDecision,
            round.approvalCount, round.rejectionCount,
            block.timestamp
        );
    }

    function getApprovalRoundInfo(uint256 _roundId) external view override returns (
        uint256 docId, uint256 totalVotes, uint256 approvalCount,
        uint256 rejectionCount, ApprovalDecision finalDecision, bool isFinalized
    ) {
        require(_roundId < approvalRoundCount, "Round does not exist");
        ApprovalRound storage round = approvalRounds[_roundId];
        return (round.docId, round.totalVotes, round.approvalCount, round.rejectionCount, round.finalDecision, round.isFinalized);
    }

    function getDocApprovalRoundCount(uint256 _docId) external view override returns (uint256) {
        return docApprovalRounds[_docId].length;
    }

    function getApprovalRoundCount() external view override returns (uint256) {
        return approvalRoundCount;
    }
}
