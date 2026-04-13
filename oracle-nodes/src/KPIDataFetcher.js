/**
 * KPIDataFetcher
 * Fetches KPI metric readings from the mock Governmental Systems API
 * (oracle-nodes/mock-gov-api/index.js) and passes them through the
 * ComplianceValidator (MDM / Compliance Engine layer) before returning.
 *
 * Endpoint: GET /gov/policy/:dataRequestId/reading
 * Returns: { dataRequestId, value, timestamp, source, metadata }
 */

const axios = require('axios');
const ComplianceValidator = require('./ComplianceValidator');

class KPIDataFetcher {
    /**
     * @param {string} baseUrl   Base URL of the mock-gov-api (e.g. http://localhost:3001)
     * @param {object} options
     * @param {string} options.nodeId   Oracle node ID (sent as X-Oracle-ID header)
     * @param {number} options.timeout  Request timeout in ms (default 5000)
     * @param {number} options.retries  Number of retry attempts (default 3)
     */
    constructor(baseUrl, options = {}) {
        this.baseUrl = baseUrl.replace(/\/$/, '');
        this.nodeId = options.nodeId || 'oracle-unknown';
        this.timeout = options.timeout || 5000;
        this.retries = options.retries || 3;
        this.validator = new ComplianceValidator();

        this.client = axios.create({
            baseURL: this.baseUrl,
            timeout: this.timeout,
            headers: { 'X-Oracle-ID': this.nodeId }
        });
    }

    /**
     * Fetch a KPI reading for the given dataRequestId and validate it.
     * @param {string} dataRequestId  e.g. "gov-kpi-0"
     * @returns {Promise<{ value: bigint }>}
     * @throws {Error} on network error, non-OK status, or compliance failure
     */
    async fetchReading(dataRequestId) {
        let lastError;

        for (let attempt = 1; attempt <= this.retries; attempt++) {
            try {
                const response = await this.client.get(`/gov/policy/${encodeURIComponent(dataRequestId)}/reading`);

                const rawEvent = response.data;

                // MDM / Compliance Engine validation
                const result = this.validator.validate(rawEvent);
                if (!result.valid) {
                    throw new Error(`Compliance rejection: ${result.rejectionReason}`);
                }

                return { value: result.value };

            } catch (err) {
                lastError = err;

                // Do not retry compliance failures or 404 (unknown dataRequestId)
                if (err.message.startsWith('Compliance rejection')) throw err;
                if (err.response && err.response.status === 404) {
                    throw new Error(`DataRequestId not found: ${dataRequestId}`);
                }

                if (attempt < this.retries) {
                    await new Promise(r => setTimeout(r, 1000 * attempt));
                }
            }
        }

        throw lastError;
    }
}

module.exports = KPIDataFetcher;
