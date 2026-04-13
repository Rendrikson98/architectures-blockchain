// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {LibAppStorage} from "../libraries/LibAppStorage.sol";

/**
 * @title MonitoringFacet
 * @notice Diamond facet implementing Phase 6: Monitoring.
 */
contract MonitoringFacet {

    event KPIRegistered(uint256 indexed kpiId, string name, uint256 target, uint256 warning, uint256 critical, uint256 timestamp);
    event KPIUpdated(uint256 indexed kpiId, uint256 oldValue, uint256 newValue, LibAppStorage.AlertSeverity severity, uint256 timestamp);
    event AlertTriggered(uint256 indexed alertId, uint256 indexed kpiId, LibAppStorage.AlertSeverity severity, string message, uint256 timestamp);
    event AlertResolved(uint256 indexed alertId, address resolvedBy, string notes, uint256 timestamp);
    event SnapshotRecorded(uint256 indexed snapshotId, uint256 progress, uint256 budget, uint256 activeAlerts, uint256 timestamp);

    modifier onlyAdmin() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.participants[msg.sender].role == LibAppStorage.ParticipantRole.Admin, "MonitoringFacet: not admin");
        require(s.participants[msg.sender].isActive, "MonitoringFacet: not active");
        _;
    }

    modifier onlyActive() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.participants[msg.sender].isActive, "MonitoringFacet: not active participant");
        _;
    }

    modifier notClosed() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(!s.isClosed, "MonitoringFacet: process closed");
        require(s.currentState != LibAppStorage.ProcessState.Cancelled, "MonitoringFacet: cancelled");
        _;
    }

    function configureMonitoring(
        uint256 _snapshotFreq, uint256 _maxAlerts, uint256 _alertRetention,
        uint256 _escalationTimeout, bool _autoEscalation, uint256 _kpiUpdateFreq
    ) external onlyAdmin notClosed {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(_snapshotFreq > 0, "Monitoring: invalid snapshot freq");
        require(_maxAlerts > 0 && _maxAlerts <= 1000, "Monitoring: invalid max alerts");

        s.monitoringConfig.snapshotFrequency = _snapshotFreq;
        s.monitoringConfig.maxAlerts = _maxAlerts;
        s.monitoringConfig.alertRetentionPeriod = _alertRetention;
        s.monitoringConfig.escalationTimeoutHours = _escalationTimeout;
        s.monitoringConfig.autoEscalation = _autoEscalation;
        s.monitoringConfig.kpiUpdateFrequency = _kpiUpdateFreq;
    }

    function registerKPI(
        string calldata _name, string calldata _unit,
        uint256 _target, uint256 _warning, uint256 _critical
    ) external onlyAdmin notClosed returns (uint256) {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(bytes(_name).length > 0 && bytes(_name).length <= 128, "Monitoring: invalid name");
        require(bytes(_unit).length > 0 && bytes(_unit).length <= 32, "Monitoring: invalid unit");
        require(_target > 0, "Monitoring: invalid target");
        require(_warning <= _target, "Monitoring: warning > target");
        require(_critical <= _warning, "Monitoring: critical > warning");

        uint256 kpiId = s.kpiCount++;
        s.kpis[kpiId] = LibAppStorage.KPIIndicator({
            kpiId: kpiId,
            name: _name,
            unit: _unit,
            targetValue: _target,
            currentValue: 0,
            warningThreshold: _warning,
            criticalThreshold: _critical,
            lastUpdated: block.timestamp,
            currentSeverity: LibAppStorage.AlertSeverity.Info,
            isActive: true
        });

        emit KPIRegistered(kpiId, _name, _target, _warning, _critical, block.timestamp);
        return kpiId;
    }

    function updateKPI(uint256 _kpiId, uint256 _newValue) external onlyActive notClosed {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(
            s.currentState == LibAppStorage.ProcessState.Monitoring || s.currentState == LibAppStorage.ProcessState.Execution,
            "Monitoring: invalid phase"
        );
        LibAppStorage.KPIIndicator storage kpi = s.kpis[_kpiId];
        require(kpi.isActive, "Monitoring: KPI not active");

        uint256 oldValue = kpi.currentValue;
        kpi.currentValue = _newValue;
        kpi.lastUpdated = block.timestamp;

        LibAppStorage.AlertSeverity newSev = _calculateSeverity(_newValue, kpi.warningThreshold, kpi.criticalThreshold);
        kpi.currentSeverity = newSev;

        if (newSev >= LibAppStorage.AlertSeverity.Medium) {
            _triggerAlert(s, _kpiId, newSev, string(abi.encodePacked("KPI ", kpi.name, " threshold breached")));
        }

        emit KPIUpdated(_kpiId, oldValue, _newValue, newSev, block.timestamp);
    }

    function _calculateSeverity(uint256 _value, uint256 _warning, uint256 _critical)
        internal pure returns (LibAppStorage.AlertSeverity)
    {
        if (_value <= _critical) return LibAppStorage.AlertSeverity.Critical;
        if (_value <= _warning) return LibAppStorage.AlertSeverity.High;
        if (_value <= _warning + ((_warning * 20) / 100)) return LibAppStorage.AlertSeverity.Medium;
        if (_value <= _warning + ((_warning * 40) / 100)) return LibAppStorage.AlertSeverity.Low;
        return LibAppStorage.AlertSeverity.Info;
    }

    function _triggerAlert(LibAppStorage.AppStorage storage s, uint256 _kpiId, LibAppStorage.AlertSeverity _severity, string memory _message) internal {
        require(s.alertCount < s.monitoringConfig.maxAlerts, "Monitoring: max alerts");
        uint256 alertId = s.alertCount++;
        s.alerts[alertId] = LibAppStorage.AlertRecord({
            alertId: alertId,
            kpiId: _kpiId,
            severity: _severity,
            message: _message,
            triggeredAt: block.timestamp,
            resolvedAt: 0,
            resolvedBy: address(0),
            isResolved: false,
            resolutionNotes: ""
        });
        emit AlertTriggered(alertId, _kpiId, _severity, _message, block.timestamp);
    }

    function resolveAlert(uint256 _alertId, string calldata _notes) external onlyActive notClosed {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        LibAppStorage.AlertRecord storage alert = s.alerts[_alertId];
        require(!alert.isResolved, "Monitoring: already resolved");
        require(bytes(_notes).length > 0, "Monitoring: notes required");

        alert.isResolved = true;
        alert.resolvedAt = block.timestamp;
        alert.resolvedBy = msg.sender;
        alert.resolutionNotes = _notes;
        emit AlertResolved(_alertId, msg.sender, _notes, block.timestamp);
    }

    function recordSnapshot(string calldata _summary) external onlyAdmin notClosed returns (uint256) {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(
            s.currentState == LibAppStorage.ProcessState.Monitoring || s.currentState == LibAppStorage.ProcessState.Execution,
            "Monitoring: invalid phase"
        );
        require(bytes(_summary).length > 0 && bytes(_summary).length <= 4096, "Monitoring: invalid summary");

        uint256 activeCount = 0;
        uint256 resolvedCount = 0;
        for (uint256 i = 0; i < s.alertCount; i++) {
            if (s.alerts[i].isResolved) resolvedCount++;
            else activeCount++;
        }

        uint256 budgetUtil = s.executionConfig.maxBudget > 0
            ? (s.totalBudgetSpent * 100) / s.executionConfig.maxBudget : 0;

        bytes32 stateHash = keccak256(abi.encodePacked(s.overallProgress, budgetUtil, activeCount, block.timestamp));

        uint256 snapId = s.snapshotCount++;
        s.snapshots[snapId] = LibAppStorage.MonitoringSnapshot({
            snapshotId: snapId,
            timestamp: block.timestamp,
            overallProgress: s.overallProgress,
            budgetUtilization: budgetUtil,
            activeAlerts: activeCount,
            resolvedAlerts: resolvedCount,
            stateHash: stateHash,
            recordedBy: msg.sender,
            summary: _summary
        });

        emit SnapshotRecorded(snapId, s.overallProgress, budgetUtil, activeCount, block.timestamp);
        return snapId;
    }

    function getKPIInfo(uint256 _kpiId)
        external view returns (string memory name, uint256 target, uint256 current, LibAppStorage.AlertSeverity severity, bool isActive)
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        LibAppStorage.KPIIndicator storage k = s.kpis[_kpiId];
        return (k.name, k.targetValue, k.currentValue, k.currentSeverity, k.isActive);
    }

    function getActiveAlertCount() external view returns (uint256) {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        uint256 count = 0;
        for (uint256 i = 0; i < s.alertCount; i++) {
            if (!s.alerts[i].isResolved) count++;
        }
        return count;
    }
}
