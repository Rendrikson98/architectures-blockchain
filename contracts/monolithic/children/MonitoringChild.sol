// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../../shared/Types.sol";
import "../../shared/IPhaseContract.sol";
import "../../shared/IOracleAggregator.sol";

/**
 * @title MonitoringChild - Phase 6: KPI Monitoring & Alerts
 * @notice Standalone child contract with dense monitoring logic.
 */
contract MonitoringChild is IMonitoringChild {

    address public master;

    // Oracle Network integration
    address public oracleAggregator;
    bool public oracleEnabled;
    mapping(uint256 => uint256) public kpiToActiveRequestId;  // kpiId → active requestId (0 = none)
    mapping(uint256 => uint256) public requestIdToKpiId;       // requestId → kpiId

    // --- Storage ---
    mapping(uint256 => KPIIndicator) public kpis;
    uint256 public kpiCount;
    mapping(uint256 => MonitoringSnapshot) public snapshots;
    uint256 public snapshotCount;
    mapping(uint256 => AlertRecord) public alerts;
    uint256 public alertCount;
    MonitoringConfig public monitoringConfig;

    modifier onlyMaster() {
        require(msg.sender == master, "Only master can call");
        _;
    }

    constructor(address _master) {
        master = _master;
        // Default config
        monitoringConfig.snapshotFrequency = 1 days;
        monitoringConfig.maxAlerts = 100;
        monitoringConfig.alertRetentionPeriod = 90 days;
        monitoringConfig.escalationTimeoutHours = 24;
        monitoringConfig.autoEscalation = true;
        monitoringConfig.kpiUpdateFrequency = 1 hours;
    }

    function configureMonitoring(
        uint256 _snapshotFrequency,
        uint256 _maxAlerts,
        uint256 _alertRetentionPeriod,
        uint256 _escalationTimeoutHours,
        bool _autoEscalation,
        uint256 _kpiUpdateFrequency
    ) external override onlyMaster {
        require(_snapshotFrequency > 0, "Snapshot frequency must be positive");
        require(_maxAlerts > 0, "Max alerts must be positive");
        require(_escalationTimeoutHours > 0, "Escalation timeout must be positive");

        monitoringConfig.snapshotFrequency = _snapshotFrequency;
        monitoringConfig.maxAlerts = _maxAlerts;
        monitoringConfig.alertRetentionPeriod = _alertRetentionPeriod;
        monitoringConfig.escalationTimeoutHours = _escalationTimeoutHours;
        monitoringConfig.autoEscalation = _autoEscalation;
        monitoringConfig.kpiUpdateFrequency = _kpiUpdateFrequency;
    }

    function registerKPI(
        string calldata _name,
        string calldata _unit,
        uint256 _target,
        uint256 _warningThreshold,
        uint256 _criticalThreshold
    ) external override onlyMaster returns (uint256) {
        require(bytes(_name).length > 0 && bytes(_name).length <= 128, "Invalid name");
        require(bytes(_unit).length > 0 && bytes(_unit).length <= 32, "Invalid unit");
        require(_target > 0, "Target must be positive");
        require(_warningThreshold <= _criticalThreshold, "Warning must be <= critical");

        uint256 kpiId = kpiCount;
        KPIIndicator storage kpi = kpis[kpiId];
        kpi.kpiId = kpiId;
        kpi.name = _name;
        kpi.unit = _unit;
        kpi.targetValue = _target;
        kpi.currentValue = 0;
        kpi.warningThreshold = _warningThreshold;
        kpi.criticalThreshold = _criticalThreshold;
        kpi.lastUpdated = block.timestamp;
        kpi.currentSeverity = AlertSeverity.Info;
        kpi.isActive = true;

        kpiCount++;

        emit KPIRegistered(kpiId, _name, _target, _warningThreshold, _criticalThreshold, block.timestamp);
        return kpiId;
    }

    function updateKPI(uint256 _kpiId, uint256 _newValue) external override onlyMaster {
        require(_kpiId < kpiCount, "KPI does not exist");
        require(kpis[_kpiId].isActive, "KPI is not active");
        _applyKPIUpdate(_kpiId, _newValue);
    }

    // ================================================================
    //              ORACLE NETWORK INTEGRATION
    // ================================================================

    event OracleKPIUpdateRequested(uint256 indexed kpiId, uint256 requestId, uint256 timestamp);
    event OracleKPIUpdateFulfilled(uint256 indexed kpiId, uint256 requestId, uint256 aggregatedValue, uint256 timestamp);

    function setOracleAggregator(address _oracle) external override onlyMaster {
        require(_oracle != address(0), "Oracle: invalid address");
        oracleAggregator = _oracle;
        oracleEnabled = true;
    }

    function requestOracleKPIUpdate(uint256 _kpiId) external override onlyMaster returns (uint256) {
        require(oracleEnabled && oracleAggregator != address(0), "Oracle: not configured");
        require(_kpiId < kpiCount, "KPI does not exist");
        require(kpis[_kpiId].isActive, "KPI is not active");
        require(kpiToActiveRequestId[_kpiId] == 0, "Oracle: request already pending for this KPI");

        string memory dataRequestId = string(abi.encodePacked("gov-kpi-", _toString(_kpiId)));
        uint256 requestId = IOracleAggregator(oracleAggregator).requestData(dataRequestId);

        kpiToActiveRequestId[_kpiId] = requestId;
        requestIdToKpiId[requestId] = _kpiId;

        emit OracleKPIUpdateRequested(_kpiId, requestId, block.timestamp);
        return requestId;
    }

    function fulfillOracleKPIUpdate(uint256 _requestId) external override onlyMaster {
        uint256 kpiId = requestIdToKpiId[_requestId];
        require(kpiToActiveRequestId[kpiId] == _requestId, "Oracle: request ID mismatch");

        IOracleAggregator.DataRequest memory req =
            IOracleAggregator(oracleAggregator).getRequest(_requestId);
        require(req.status == 2, "Oracle: request not yet completed"); // STATUS_COMPLETED = 2

        // Clear pending state
        kpiToActiveRequestId[kpiId] = 0;

        // Apply the oracle-provided aggregated value
        _applyKPIUpdate(kpiId, req.aggregatedValue);

        // Bidirectional feedback: inform the Oracle Network that data was consumed
        IOracleAggregator(oracleAggregator).confirmDataUsed(_requestId, true, "");

        emit OracleKPIUpdateFulfilled(kpiId, _requestId, req.aggregatedValue, block.timestamp);
    }

    // ================================================================
    //                      INTERNAL HELPERS
    // ================================================================

    function _applyKPIUpdate(uint256 _kpiId, uint256 _newValue) internal {
        KPIIndicator storage kpi = kpis[_kpiId];
        uint256 oldValue = kpi.currentValue;
        kpi.currentValue = _newValue;
        kpi.lastUpdated = block.timestamp;

        AlertSeverity newSeverity = _calculateSeverity(_newValue, kpi.warningThreshold, kpi.criticalThreshold);
        AlertSeverity oldSeverity = kpi.currentSeverity;
        kpi.currentSeverity = newSeverity;

        // Trigger alert if severity increased
        if (newSeverity > oldSeverity && newSeverity >= AlertSeverity.Medium) {
            string memory alertMsg;
            if (newSeverity == AlertSeverity.Critical) {
                alertMsg = "Critical threshold breached";
            } else if (newSeverity == AlertSeverity.High) {
                alertMsg = "High threshold breached";
            } else {
                alertMsg = "Medium threshold breached";
            }
            _triggerAlert(_kpiId, newSeverity, alertMsg);
        }

        // Auto-escalation check
        if (monitoringConfig.autoEscalation && newSeverity >= AlertSeverity.High) {
            for (uint256 i = 0; i < alertCount; i++) {
                if (alerts[i].kpiId == _kpiId && !alerts[i].isResolved) {
                    uint256 elapsed = (block.timestamp - alerts[i].triggeredAt) / 1 hours;
                    if (elapsed >= monitoringConfig.escalationTimeoutHours) {
                        if (alerts[i].severity < AlertSeverity.Critical) {
                            alerts[i].severity = AlertSeverity(uint8(alerts[i].severity) + 1);
                        }
                    }
                }
            }
        }

        emit KPIUpdated(_kpiId, oldValue, _newValue, newSeverity, block.timestamp);
    }

    function _toString(uint256 value) internal pure returns (string memory) {
        if (value == 0) return "0";
        uint256 temp = value;
        uint256 digits;
        while (temp != 0) { digits++; temp /= 10; }
        bytes memory buffer = new bytes(digits);
        while (value != 0) {
            digits--;
            buffer[digits] = bytes1(uint8(48 + uint256(value % 10)));
            value /= 10;
        }
        return string(buffer);
    }

    function resolveAlert(uint256 _alertId, string calldata _notes, address _resolver) external override onlyMaster {
        require(_alertId < alertCount, "Alert does not exist");
        AlertRecord storage alert_ = alerts[_alertId];
        require(!alert_.isResolved, "Already resolved");
        require(bytes(_notes).length > 0 && bytes(_notes).length <= 512, "Invalid notes");

        alert_.isResolved = true;
        alert_.resolvedAt = block.timestamp;
        alert_.resolvedBy = _resolver;
        alert_.resolutionNotes = _notes;

        emit AlertResolved(_alertId, _resolver, _notes, block.timestamp);
    }

    function recordSnapshot(
        string calldata _summary,
        uint256 _overallProgress,
        uint256 _budgetUtilization
    ) external override onlyMaster returns (uint256) {
        require(bytes(_summary).length > 0 && bytes(_summary).length <= 1024, "Invalid summary");

        // Count active alerts
        uint256 activeAlerts = 0;
        uint256 resolvedAlerts = 0;
        for (uint256 i = 0; i < alertCount; i++) {
            if (alerts[i].isResolved) {
                resolvedAlerts++;
            } else {
                activeAlerts++;
            }
        }

        // Generate state hash
        bytes32 stateHash = keccak256(abi.encodePacked(
            block.timestamp, _overallProgress, _budgetUtilization, activeAlerts, kpiCount
        ));

        uint256 snapId = snapshotCount;
        MonitoringSnapshot storage snap = snapshots[snapId];
        snap.snapshotId = snapId;
        snap.timestamp = block.timestamp;
        snap.overallProgress = _overallProgress;
        snap.budgetUtilization = _budgetUtilization;
        snap.activeAlerts = activeAlerts;
        snap.resolvedAlerts = resolvedAlerts;
        snap.stateHash = stateHash;
        snap.recordedBy = tx.origin;
        snap.summary = _summary;

        snapshotCount++;

        emit SnapshotRecorded(snapId, _overallProgress, _budgetUtilization, activeAlerts, block.timestamp);
        return snapId;
    }

    function _calculateSeverity(
        uint256 _value,
        uint256 _warningThreshold,
        uint256 _criticalThreshold
    ) internal pure returns (AlertSeverity) {
        if (_value >= _criticalThreshold) return AlertSeverity.Critical;
        if (_value >= _warningThreshold) return AlertSeverity.High;
        if (_value >= (_warningThreshold * 80) / 100) return AlertSeverity.Medium;
        if (_value >= (_warningThreshold * 60) / 100) return AlertSeverity.Low;
        return AlertSeverity.Info;
    }

    function _triggerAlert(uint256 _kpiId, AlertSeverity _severity, string memory _message) internal {
        require(alertCount < monitoringConfig.maxAlerts, "Max alerts reached");

        uint256 alertId = alertCount;
        AlertRecord storage alert_ = alerts[alertId];
        alert_.alertId = alertId;
        alert_.kpiId = _kpiId;
        alert_.severity = _severity;
        alert_.message = _message;
        alert_.triggeredAt = block.timestamp;
        alert_.isResolved = false;

        alertCount++;

        emit AlertTriggered(alertId, _kpiId, _severity, _message, block.timestamp);
    }

    function getKPIInfo(uint256 _kpiId) external view override returns (
        string memory name, uint256 currentValue, uint256 targetValue,
        AlertSeverity severity, bool isActive
    ) {
        require(_kpiId < kpiCount, "KPI does not exist");
        KPIIndicator storage kpi = kpis[_kpiId];
        return (kpi.name, kpi.currentValue, kpi.targetValue, kpi.currentSeverity, kpi.isActive);
    }

    function getActiveAlertCount() external view override returns (uint256) {
        uint256 count = 0;
        for (uint256 i = 0; i < alertCount; i++) {
            if (!alerts[i].isResolved) count++;
        }
        return count;
    }

    function getKPICount() external view override returns (uint256) {
        return kpiCount;
    }

    function getSnapshotCount() external view override returns (uint256) {
        return snapshotCount;
    }
}
