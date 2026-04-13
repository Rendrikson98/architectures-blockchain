/**
 * Metrics Collector Service — identical to energy-oracle-network implementation.
 * Tracks latency, gas, and success/failure counts for each oracle node.
 */

class MetricsCollector {
    constructor(nodeId) {
        this.nodeId = nodeId;
        this.startTime = Date.now();
        this.successCount = 0;
        this.failureCount = 0;
        this.latencies = [];
        this.fetchLatencies = [];
        this.submitLatencies = [];
        this.gasUsages = [];
    }

    recordSuccess() { this.successCount++; }
    recordFailure() { this.failureCount++; }
    recordLatency(ms) { this.latencies.push(ms); }
    recordFetchLatency(ms) { this.fetchLatencies.push(ms); }
    recordSubmitLatency(ms) { this.submitLatencies.push(ms); }
    recordGas(gas) { this.gasUsages.push(Number(gas)); }

    _calculateStats(arr) {
        if (arr.length === 0) return { min: 0, max: 0, avg: 0, p50: 0, p90: 0, p95: 0, p99: 0, count: 0 };
        const sorted = [...arr].sort((a, b) => a - b);
        const sum = arr.reduce((a, b) => a + b, 0);
        const percentile = (p) => sorted[Math.max(0, Math.ceil(sorted.length * p / 100) - 1)];
        return { min: sorted[0], max: sorted[sorted.length - 1], avg: Math.round(sum / arr.length), p50: percentile(50), p90: percentile(90), p95: percentile(95), p99: percentile(99), count: arr.length };
    }

    getStats() {
        const totalRequests = this.successCount + this.failureCount;
        return {
            uptime: Math.floor((Date.now() - this.startTime) / 1000),
            requests: { total: totalRequests, successful: this.successCount, failed: this.failureCount, successRate: totalRequests > 0 ? this.successCount / totalRequests : 0 },
            latency: { total: this._calculateStats(this.latencies), fetch: this._calculateStats(this.fetchLatencies), submit: this._calculateStats(this.submitLatencies) },
            gas: this._calculateStats(this.gasUsages)
        };
    }
}

module.exports = MetricsCollector;
