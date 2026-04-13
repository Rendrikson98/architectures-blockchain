/**
 * OracleNode — Off-chain oracle node for the public policy lifecycle system.
 *
 * Adapted from energy-oracle-network/oracle-nodes/src/OracleNode.js.
 * Key differences:
 *   - Uses KPIDataFetcher (gov-api domain) instead of DataFetcher (HEMS)
 *   - ComplianceValidator (MDM layer) is embedded in KPIDataFetcher
 *   - ABI updated for OracleAggregator with dataRequestId field
 *   - Event parameter name: dataRequestId (was meterId)
 */

const { ethers } = require('ethers');
const KPIDataFetcher = require('./KPIDataFetcher');
const ResponseSigner = require('./ResponseSigner');
const MetricsCollector = require('./MetricsCollector');

const ORACLE_AGGREGATOR_ABI = [
    "event DataRequested(uint256 indexed requestId, string dataRequestId, uint256 deadline)",
    "event DataAggregated(uint256 indexed requestId, uint256 aggregatedValue, uint256 responseCount)",
    "event ResponseSubmitted(uint256 indexed requestId, address indexed oracle, uint256 value)",
    "function submitResponse(uint256 requestId, uint256 value, bytes signature) external",
    "function getRequest(uint256 requestId) view returns (tuple(uint256 id, string dataRequestId, uint256 createdAt, uint256 deadline, uint8 status, uint256 responseCount, uint256 aggregatedValue))",
    "function getOracleInfo(address oracle) view returns (tuple(address nodeAddress, uint256 reputation, bool isActive, uint256 totalResponses, uint256 validResponses))",
    "function hasResponded(uint256, address) view returns (bool)"
];

class OracleNode {
    constructor(config) {
        this.nodeId = config.nodeId;
        this.rpcUrl = config.rpcUrl;
        this.govApiUrl = config.govApiUrl;
        this.privateKey = config.privateKey;
        this.contractAddress = config.contractAddress;

        this.provider = null;
        this.wallet = null;
        this.contract = null;
        this.dataFetcher = new KPIDataFetcher(config.govApiUrl, { nodeId: config.nodeId });
        this.responseSigner = null;
        this.metricsCollector = new MetricsCollector(config.nodeId);

        this.isRunning = false;
        this.isConnected = false;
        this.processedRequests = new Set();

        this.requestQueue = [];
        this.isProcessingQueue = false;
    }

    async start() {
        console.log(`[${this.nodeId}] Starting oracle node`);

        this.provider = new ethers.JsonRpcProvider(this.rpcUrl);
        this.wallet = new ethers.Wallet(this.privateKey, this.provider);
        this.responseSigner = new ResponseSigner(this.wallet);

        console.log(`[${this.nodeId}] Wallet: ${this.wallet.address}`);

        const code = await this.provider.getCode(this.contractAddress);
        if (code === '0x' || code === '0x0') {
            throw new Error(`No contract at ${this.contractAddress}. Run deploy:oracle first.`);
        }

        this.contract = new ethers.Contract(this.contractAddress, ORACLE_AGGREGATOR_ABI, this.wallet);

        const oracleInfo = await this.contract.getOracleInfo(this.wallet.address);
        const nodeAddress = oracleInfo.nodeAddress || oracleInfo[0];
        const isActive = oracleInfo.isActive !== undefined ? oracleInfo.isActive : oracleInfo[2];

        if (!nodeAddress || nodeAddress === ethers.ZeroAddress || nodeAddress.toLowerCase() !== this.wallet.address.toLowerCase()) {
            throw new Error(`Oracle ${this.wallet.address} is not registered. Run deploy:oracle.`);
        }
        if (!isActive) {
            throw new Error(`Oracle ${this.wallet.address} is registered but not active.`);
        }

        const reputation = oracleInfo.reputation !== undefined ? oracleInfo.reputation : oracleInfo[1];
        console.log(`[${this.nodeId}] Registered with reputation: ${reputation}`);

        this._setupEventListener();
        this.isRunning = true;
        this.isConnected = true;
        console.log(`[${this.nodeId}] Listening for DataRequested events…`);
    }

    async stop() {
        if (this.contract) this.contract.removeAllListeners();
        this.isRunning = false;
        this.isConnected = false;
        console.log(`[${this.nodeId}] Stopped`);
    }

    _setupEventListener() {
        this.contract.on('DataRequested', async (requestId, dataRequestId, deadline) => {
            console.log(`[${this.nodeId}] DataRequested: id=${requestId} dataRequestId=${dataRequestId}`);
            this.requestQueue.push({ requestId, dataRequestId, deadline });
            this._processQueue();
        });

        this.contract.on('DataAggregated', (requestId, aggregatedValue, responseCount) => {
            console.log(`[${this.nodeId}] DataAggregated: id=${requestId} value=${aggregatedValue} responses=${responseCount}`);
        });
    }

    async _processQueue() {
        if (this.isProcessingQueue || this.requestQueue.length === 0) return;
        this.isProcessingQueue = true;

        try {
            while (this.requestQueue.length > 0) {
                const { requestId, dataRequestId, deadline } = this.requestQueue.shift();
                let nonce;
                try {
                    nonce = await this.provider.getTransactionCount(this.wallet.address, 'pending');
                } catch (err) {
                    console.error(`[${this.nodeId}] Failed to get nonce: ${err.message}`);
                    this.metricsCollector.recordFailure();
                    continue;
                }

                try {
                    await this._processRequestWithRetry(requestId, dataRequestId, deadline, nonce);
                } catch (err) {
                    this.metricsCollector.recordFailure();
                }

                await new Promise(r => setTimeout(r, 100));
            }
        } finally {
            this.isProcessingQueue = false;
        }
    }

    async _processRequestWithRetry(requestId, dataRequestId, deadline, nonce, retryCount = 0) {
        const MAX_RETRIES = 3;
        try {
            let freshNonce = retryCount > 0
                ? await this.provider.getTransactionCount(this.wallet.address, 'pending')
                : nonce;
            await this.processRequest(requestId, dataRequestId, deadline, freshNonce);
        } catch (err) {
            const isNonceError = err.code === 'NONCE_EXPIRED' || err.message.toLowerCase().includes('nonce');
            if (isNonceError && retryCount < MAX_RETRIES) {
                const backoff = 1000 * Math.pow(2, retryCount);
                console.warn(`[${this.nodeId}] Nonce error, retrying in ${backoff}ms (attempt ${retryCount + 1})`);
                await new Promise(r => setTimeout(r, backoff));
                const freshNonce = await this.provider.getTransactionCount(this.wallet.address, 'pending');
                return this._processRequestWithRetry(requestId, dataRequestId, deadline, freshNonce, retryCount + 1);
            }
            throw err;
        }
    }

    async processRequest(requestId, dataRequestId, deadline, nonce = null) {
        const idStr = requestId.toString();

        if (this.processedRequests.has(idStr)) return;

        const hasResponded = await this.contract.hasResponded(requestId, this.wallet.address);
        if (hasResponded) { this.processedRequests.add(idStr); return; }

        if (Math.floor(Date.now() / 1000) > Number(deadline)) {
            console.warn(`[${this.nodeId}] Request ${idStr} deadline passed, skipping`);
            return;
        }

        console.log(`[${this.nodeId}] Processing request ${idStr} (${dataRequestId})`);
        const startTime = Date.now();

        try {
            // Fetch from Governmental Systems API + MDM/Compliance validation
            const fetchStart = Date.now();
            const reading = await this.dataFetcher.fetchReading(dataRequestId);
            this.metricsCollector.recordFetchLatency(Date.now() - fetchStart);

            const value = reading.value;
            console.log(`[${this.nodeId}] Fetched value: ${value}`);

            const signature = await this.responseSigner.signResponse(requestId, value);

            const submitStart = Date.now();
            const txOptions = { gasLimit: 500000, ...(nonce !== null ? { nonce } : {}) };
            const tx = await this.contract.submitResponse(requestId, value, signature, txOptions);
            const receipt = await tx.wait();

            if (receipt.status !== 1) throw new Error(`Transaction failed (status=${receipt.status})`);

            this.metricsCollector.recordSubmitLatency(Date.now() - submitStart);
            this.metricsCollector.recordLatency(Date.now() - startTime);
            this.metricsCollector.recordSuccess();
            this.metricsCollector.recordGas(receipt.gasUsed);
            this.processedRequests.add(idStr);

            console.log(`[${this.nodeId}] Submitted response for ${idStr}: value=${value} gas=${receipt.gasUsed}`);

        } catch (err) {
            this.metricsCollector.recordFailure();
            if (err.message.includes('Already responded') || err.message.includes('Deadline passed')) {
                this.processedRequests.add(idStr);
            } else {
                throw err;
            }
        }
    }

    getMetrics() {
        return {
            nodeId: this.nodeId,
            isRunning: this.isRunning,
            walletAddress: this.wallet?.address,
            ...this.metricsCollector.getStats()
        };
    }
}

module.exports = OracleNode;
