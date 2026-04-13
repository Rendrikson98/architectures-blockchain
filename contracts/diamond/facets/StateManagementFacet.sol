// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {LibAppStorage} from "../libraries/LibAppStorage.sol";

/**
 * @title StateManagementFacet
 * @notice Diamond facet for process state transitions and global views.
 */
contract StateManagementFacet {

    event StateTransition(LibAppStorage.ProcessState indexed from, LibAppStorage.ProcessState indexed to, uint256 timestamp, address triggeredBy);

    modifier onlyAdmin() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.participants[msg.sender].role == LibAppStorage.ParticipantRole.Admin, "StateMgmt: not admin");
        require(s.participants[msg.sender].isActive, "StateMgmt: not active");
        _;
    }

    modifier notClosed() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(!s.isClosed, "StateMgmt: process closed");
        require(s.currentState != LibAppStorage.ProcessState.Cancelled, "StateMgmt: cancelled");
        _;
    }

    function transitionState(LibAppStorage.ProcessState _newState) external onlyAdmin notClosed {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        LibAppStorage.ProcessState current = s.currentState;
        require(_newState != current, "StateMgmt: already in state");
        _validateTransition(s, current, _newState);
        s.currentState = _newState;
        emit StateTransition(current, _newState, block.timestamp, msg.sender);
    }

    function _validateTransition(
        LibAppStorage.AppStorage storage s,
        LibAppStorage.ProcessState _from,
        LibAppStorage.ProcessState _to
    ) internal view {
        if (_from == LibAppStorage.ProcessState.Registration) {
            require(
                _to == LibAppStorage.ProcessState.Submission || _to == LibAppStorage.ProcessState.Cancelled,
                "StateMgmt: invalid from Registration"
            );
            require(s.totalParticipants >= 2, "StateMgmt: need >= 2 participants");
        } else if (_from == LibAppStorage.ProcessState.Submission) {
            require(
                _to == LibAppStorage.ProcessState.Evaluation || _to == LibAppStorage.ProcessState.Cancelled,
                "StateMgmt: invalid from Submission"
            );
            require(s.documentCount > 0, "StateMgmt: no documents");
        } else if (_from == LibAppStorage.ProcessState.Evaluation) {
            require(
                _to == LibAppStorage.ProcessState.Approval || _to == LibAppStorage.ProcessState.Cancelled,
                "StateMgmt: invalid from Evaluation"
            );
            require(s.evaluationCount > 0, "StateMgmt: no evaluations");
        } else if (_from == LibAppStorage.ProcessState.Approval) {
            require(
                _to == LibAppStorage.ProcessState.Execution || _to == LibAppStorage.ProcessState.Cancelled,
                "StateMgmt: invalid from Approval"
            );
        } else if (_from == LibAppStorage.ProcessState.Execution) {
            require(
                _to == LibAppStorage.ProcessState.Monitoring || _to == LibAppStorage.ProcessState.Closure || _to == LibAppStorage.ProcessState.Cancelled,
                "StateMgmt: invalid from Execution"
            );
        } else if (_from == LibAppStorage.ProcessState.Monitoring) {
            require(
                _to == LibAppStorage.ProcessState.Closure || _to == LibAppStorage.ProcessState.Cancelled,
                "StateMgmt: invalid from Monitoring"
            );
        } else if (_from == LibAppStorage.ProcessState.Closure) {
            require(
                _to == LibAppStorage.ProcessState.Completed || _to == LibAppStorage.ProcessState.Cancelled,
                "StateMgmt: invalid from Closure"
            );
        } else {
            revert("StateMgmt: cannot transition");
        }
    }

    function cancelProcess(string calldata _reason) external {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(msg.sender == s.owner, "StateMgmt: not owner");
        require(
            s.currentState != LibAppStorage.ProcessState.Completed && s.currentState != LibAppStorage.ProcessState.Cancelled,
            "StateMgmt: cannot cancel"
        );
        require(bytes(_reason).length > 0, "StateMgmt: reason required");

        LibAppStorage.ProcessState prev = s.currentState;
        s.currentState = LibAppStorage.ProcessState.Cancelled;
        emit StateTransition(prev, LibAppStorage.ProcessState.Cancelled, block.timestamp, msg.sender);
    }

    function getCurrentState() external view returns (LibAppStorage.ProcessState) {
        return LibAppStorage.appStorage().currentState;
    }

    function getProcessSummary()
        external view returns (
            uint256 id, string memory name, LibAppStorage.ProcessState state,
            uint256 participantCount, uint256 docCount,
            uint256 evalCount, uint256 progress, bool closed
        )
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        return (s.processId, s.processName, s.currentState, s.totalParticipants,
                s.documentCount, s.evaluationCount, s.overallProgress, s.isClosed);
    }

    function getProcessTimeline()
        external view returns (uint256 created, uint256 elapsed, LibAppStorage.ProcessState state)
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        return (s.createdAt, block.timestamp - s.createdAt, s.currentState);
    }

    function getOwner() external view returns (address) {
        return LibAppStorage.appStorage().owner;
    }
}
