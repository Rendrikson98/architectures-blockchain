// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";
import "./IOracleAggregator.sol";

/**
 * @title OracleAggregator
 * @notice Multi-oracle aggregator for the public policy lifecycle Oracle Network.
 * @dev Adapted from the Energy-Aware Oracle Network (EAON) for the governmental domain.
 *      Implements:
 *        - Median-based consensus with outlier detection (>outlierThreshold% deviation)
 *        - ECDSA signature verification for each oracle response
 *        - Reputation system: +REWARD_AMOUNT per valid response, -PENALTY_AMOUNT per outlier
 *        - Auto-deactivation when reputation reaches 0
 *        - Bidirectional feedback via confirmDataUsed() called by the Master Contract
 *
 *      The "bridge" role in the architecture:
 *        Sistemas Governamentais → MDM/Compliance Engine → Oracle Network → Master Contract
 *        Master Contract → Oracle Network (confirmDataUsed feedback)
 */
contract OracleAggregator is IOracleAggregator, Ownable {
    using ECDSA for bytes32;
    using MessageHashUtils for bytes32;

    // ============ Constants ============

    uint256 public constant INITIAL_REPUTATION = 70;
    uint256 public constant MAX_REPUTATION = 100;
    uint256 public constant REWARD_AMOUNT = 1;
    uint256 public constant PENALTY_AMOUNT = 5;

    uint8 public constant STATUS_PENDING = 0;
    uint8 public constant STATUS_AGGREGATING = 1;
    uint8 public constant STATUS_COMPLETED = 2;
    uint8 public constant STATUS_FAILED = 3;

    // ============ State Variables ============

    uint256 public minResponses;
    uint256 public outlierThreshold;
    uint256 public requestDeadline;
    uint256 public requestCounter;

    mapping(address => OracleNode) public oracles;
    address[] public oracleList;

    mapping(uint256 => DataRequest) public requests;
    mapping(uint256 => OracleResponse[]) public responses;
    mapping(uint256 => mapping(address => bool)) public hasResponded;
    mapping(uint256 => mapping(address => bool)) private reputationProcessed;

    /// @notice Contracts authorised to call requestData and confirmDataUsed
    mapping(address => bool) public authorizedCallers;

    // ============ Constructor ============

    constructor(
        uint256 _minResponses,
        uint256 _outlierThreshold,
        uint256 _requestDeadline
    ) Ownable(msg.sender) {
        require(_minResponses >= 2, "Min responses must be >= 2");
        require(_outlierThreshold > 0 && _outlierThreshold <= 100, "Invalid threshold");
        require(_requestDeadline > 0, "Invalid deadline");

        minResponses = _minResponses;
        outlierThreshold = _outlierThreshold;
        requestDeadline = _requestDeadline;
    }

    // ============ Modifiers ============

    modifier onlyActiveOracle() {
        require(oracles[msg.sender].isActive, "Not an active oracle");
        _;
    }

    modifier onlyAuthorized() {
        require(
            msg.sender == owner() || authorizedCallers[msg.sender],
            "Not authorized"
        );
        _;
    }

    // ============ Oracle Management ============

    function registerOracle(address oracle) external override onlyOwner {
        require(oracle != address(0), "Invalid address");
        require(!oracles[oracle].isActive, "Already registered");

        oracles[oracle] = OracleNode({
            nodeAddress: oracle,
            reputation: INITIAL_REPUTATION,
            isActive: true,
            totalResponses: 0,
            validResponses: 0
        });

        oracleList.push(oracle);
        emit OracleRegistered(oracle);
    }

    function removeOracle(address oracle) external override onlyOwner {
        require(oracles[oracle].isActive, "Oracle not active");
        oracles[oracle].isActive = false;
        emit OracleRemoved(oracle);
    }

    function authorizeCaller(address caller) external onlyOwner {
        authorizedCallers[caller] = true;
    }

    function revokeCaller(address caller) external onlyOwner {
        authorizedCallers[caller] = false;
    }

    // ============ Data Request Functions ============

    function requestData(string calldata dataRequestId) external override onlyAuthorized returns (uint256) {
        require(getActiveOracleCount() >= minResponses, "Not enough active oracles");

        requestCounter++;
        uint256 requestId = requestCounter;

        requests[requestId] = DataRequest({
            id: requestId,
            dataRequestId: dataRequestId,
            createdAt: block.timestamp,
            deadline: block.timestamp + requestDeadline,
            status: STATUS_PENDING,
            responseCount: 0,
            aggregatedValue: 0
        });

        emit DataRequested(requestId, dataRequestId, requests[requestId].deadline);
        return requestId;
    }

    function submitResponse(
        uint256 requestId,
        uint256 value,
        bytes calldata signature
    ) external override onlyActiveOracle {
        DataRequest storage request = requests[requestId];

        require(request.id != 0, "Request does not exist");
        require(request.status != STATUS_FAILED, "Request failed");
        require(block.timestamp <= request.deadline, "Deadline passed");
        require(!hasResponded[requestId][msg.sender], "Already responded");

        bool isLateResponse = (request.status == STATUS_COMPLETED);

        // Verify ECDSA signature: oracle must sign keccak256(requestId ∥ value)
        bytes32 messageHash = keccak256(abi.encodePacked(requestId, value));
        bytes32 ethSignedHash = messageHash.toEthSignedMessageHash();
        address signer = ethSignedHash.recover(signature);
        require(signer == msg.sender, "Invalid signature");

        hasResponded[requestId][msg.sender] = true;

        if (isLateResponse) {
            responses[requestId].push(OracleResponse({
                oracle: msg.sender,
                value: value,
                timestamp: block.timestamp,
                isOutlier: false
            }));
            request.responseCount++;
            emit ResponseSubmitted(requestId, msg.sender, value);
            _aggregate(requestId);
        } else {
            responses[requestId].push(OracleResponse({
                oracle: msg.sender,
                value: value,
                timestamp: block.timestamp,
                isOutlier: false
            }));
            request.responseCount++;
            request.status = STATUS_AGGREGATING;
            emit ResponseSubmitted(requestId, msg.sender, value);

            if (request.responseCount >= minResponses) {
                _aggregate(requestId);
            }
        }
    }

    // ============ Feedback (Bidirecional) ============

    /**
     * @notice Called by the Master Contract after consuming the aggregated value.
     *         Closes the feedback loop: Oracle Network → Master Contract → Oracle Network.
     * @param requestId  ID of the completed request
     * @param accepted   Whether the consuming contract accepted the data
     * @param reason     Optional reason (e.g. validation failure message)
     */
    function confirmDataUsed(
        uint256 requestId,
        bool accepted,
        string calldata reason
    ) external override onlyAuthorized {
        require(requests[requestId].status == STATUS_COMPLETED, "Request not completed");
        emit DataConfirmed(requestId, accepted, reason);
    }

    // ============ Aggregation ============

    function _aggregate(uint256 requestId) internal {
        DataRequest storage request = requests[requestId];
        OracleResponse[] storage resps = responses[requestId];

        uint256 count = resps.length;
        require(count >= minResponses, "Not enough responses");

        uint256[] memory values = new uint256[](count);
        for (uint256 i = 0; i < count; i++) {
            values[i] = resps[i].value;
        }
        _quickSort(values, 0, int256(count - 1));

        uint256 median;
        if (count % 2 == 0) {
            median = (values[count / 2 - 1] + values[count / 2]) / 2;
        } else {
            median = values[count / 2];
        }

        uint256 validSum = 0;
        uint256 validCount = 0;

        for (uint256 i = 0; i < count; i++) {
            uint256 deviation = _calculateDeviation(resps[i].value, median);

            if (deviation > outlierThreshold) {
                resps[i].isOutlier = true;
                emit OutlierDetected(requestId, resps[i].oracle, resps[i].value);

                if (!reputationProcessed[requestId][resps[i].oracle]) {
                    _penalizeOracle(resps[i].oracle);
                    reputationProcessed[requestId][resps[i].oracle] = true;
                }
            } else {
                validSum += resps[i].value;
                validCount++;

                if (!reputationProcessed[requestId][resps[i].oracle]) {
                    _rewardOracle(resps[i].oracle);
                    reputationProcessed[requestId][resps[i].oracle] = true;
                }
            }
        }

        uint256 aggregatedValue = validCount > 0 ? validSum / validCount : median;

        request.aggregatedValue = aggregatedValue;
        request.status = STATUS_COMPLETED;

        emit DataAggregated(requestId, aggregatedValue, validCount);
    }

    function _calculateDeviation(uint256 value, uint256 median) internal pure returns (uint256) {
        if (median == 0) return 0;
        if (value > median) {
            return ((value - median) * 100) / median;
        } else {
            return ((median - value) * 100) / median;
        }
    }

    function _quickSort(uint256[] memory arr, int256 left, int256 right) internal pure {
        int256 i = left;
        int256 j = right;
        if (i >= j) return;

        uint256 pivot = arr[uint256(left + (right - left) / 2)];
        while (i <= j) {
            while (arr[uint256(i)] < pivot) i++;
            while (pivot < arr[uint256(j)]) j--;
            if (i <= j) {
                (arr[uint256(i)], arr[uint256(j)]) = (arr[uint256(j)], arr[uint256(i)]);
                i++;
                j--;
            }
        }
        if (left < j) _quickSort(arr, left, j);
        if (i < right) _quickSort(arr, i, right);
    }

    // ============ Reputation ============

    function _rewardOracle(address oracle) internal {
        OracleNode storage node = oracles[oracle];
        node.totalResponses++;
        node.validResponses++;
        node.reputation = node.reputation + REWARD_AMOUNT <= MAX_REPUTATION
            ? node.reputation + REWARD_AMOUNT
            : MAX_REPUTATION;
        emit ReputationUpdated(oracle, node.reputation);
    }

    function _penalizeOracle(address oracle) internal {
        OracleNode storage node = oracles[oracle];
        node.totalResponses++;
        node.reputation = node.reputation >= PENALTY_AMOUNT
            ? node.reputation - PENALTY_AMOUNT
            : 0;

        if (node.reputation == 0) {
            node.isActive = false;
            emit OracleRemoved(oracle);
        }

        emit ReputationUpdated(oracle, node.reputation);
    }

    // ============ View Functions ============

    function getRequest(uint256 requestId) external view override returns (DataRequest memory) {
        return requests[requestId];
    }

    function getOracleInfo(address oracle) external view override returns (OracleNode memory) {
        return oracles[oracle];
    }

    function getActiveOracleCount() public view override returns (uint256 count) {
        for (uint256 i = 0; i < oracleList.length; i++) {
            if (oracles[oracleList[i]].isActive) {
                count++;
            }
        }
    }

    function getResponses(uint256 requestId) external view override returns (OracleResponse[] memory) {
        return responses[requestId];
    }

    function getAllOracles() external view returns (address[] memory) {
        return oracleList;
    }

    // ============ Admin ============

    function finalizeRequest(uint256 requestId) external {
        DataRequest storage request = requests[requestId];
        require(request.id != 0, "Request does not exist");
        require(block.timestamp > request.deadline, "Deadline not passed");
        require(
            request.status == STATUS_PENDING || request.status == STATUS_AGGREGATING,
            "Already finalized"
        );

        if (request.responseCount >= minResponses) {
            _aggregate(requestId);
        } else {
            request.status = STATUS_FAILED;
        }
    }

    function updateConfig(
        uint256 _minResponses,
        uint256 _outlierThreshold,
        uint256 _requestDeadline
    ) external onlyOwner {
        require(_minResponses >= 2, "Min responses must be >= 2");
        require(_outlierThreshold > 0 && _outlierThreshold <= 100, "Invalid threshold");
        require(_requestDeadline > 0, "Invalid deadline");

        minResponses = _minResponses;
        outlierThreshold = _outlierThreshold;
        requestDeadline = _requestDeadline;
    }
}
