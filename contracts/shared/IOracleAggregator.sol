// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title IOracleAggregator
 * @notice Interface for the Oracle Network Aggregator used in the public policy lifecycle system.
 * @dev Adapted from the Energy-Aware Oracle Network (EAON) for the governmental domain.
 *      Implements median-based consensus with outlier detection and a bidirectional
 *      feedback mechanism so the Master Contract can confirm data usage on-chain.
 */
interface IOracleAggregator {

    // ============ Structs ============

    struct OracleNode {
        address nodeAddress;
        uint256 reputation;
        bool isActive;
        uint256 totalResponses;
        uint256 validResponses;
    }

    struct DataRequest {
        uint256 id;
        string dataRequestId;   // e.g. "gov-kpi-0"
        uint256 createdAt;
        uint256 deadline;
        uint8 status;           // 0: Pending, 1: Aggregating, 2: Completed, 3: Failed
        uint256 responseCount;
        uint256 aggregatedValue;
    }

    struct OracleResponse {
        address oracle;
        uint256 value;
        uint256 timestamp;
        bool isOutlier;
    }

    // ============ Events ============

    event OracleRegistered(address indexed oracle);
    event OracleRemoved(address indexed oracle);
    event DataRequested(uint256 indexed requestId, string dataRequestId, uint256 deadline);
    event ResponseSubmitted(uint256 indexed requestId, address indexed oracle, uint256 value);
    event DataAggregated(uint256 indexed requestId, uint256 aggregatedValue, uint256 responseCount);
    event OutlierDetected(uint256 indexed requestId, address indexed oracle, uint256 value);
    event ReputationUpdated(address indexed oracle, uint256 newReputation);

    /// @notice Emitted when a consuming contract confirms whether it accepted or rejected the data.
    ///         This closes the feedback loop: Oracle Network → Master Contract → Oracle Network.
    event DataConfirmed(uint256 indexed requestId, bool accepted, string reason);

    // ============ Functions ============

    function registerOracle(address oracle) external;
    function removeOracle(address oracle) external;

    function requestData(string calldata dataRequestId) external returns (uint256 requestId);
    function submitResponse(uint256 requestId, uint256 value, bytes calldata signature) external;

    /// @notice Called by the Master Contract after consuming the aggregated value.
    ///         Provides a bidirectional feedback channel from on-chain consumer to Oracle Network.
    function confirmDataUsed(uint256 requestId, bool accepted, string calldata reason) external;

    function getRequest(uint256 requestId) external view returns (DataRequest memory);
    function getOracleInfo(address oracle) external view returns (OracleNode memory);
    function getActiveOracleCount() external view returns (uint256 count);
    function getResponses(uint256 requestId) external view returns (OracleResponse[] memory);
}
