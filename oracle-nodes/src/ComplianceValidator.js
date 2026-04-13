/**
 * ComplianceValidator — MDM / Compliance Engine Layer
 *
 * Validates raw JSON events from Sistemas Governamentais before the oracle
 * node signs and submits the value on-chain. This is the off-chain equivalent
 * of the "MDM / Compliance engine" box in the article architecture diagram.
 *
 * Rules enforced:
 *   1. Schema   — required fields present (value, timestamp, source)
 *   2. Range    — 0 < value ≤ Number.MAX_SAFE_INTEGER (uint256-safe)
 *   3. Freshness — event timestamp must be within the last MAX_AGE_SECONDS seconds
 *   4. Source   — originating system must be in the authorised sources list
 */

const MAX_AGE_SECONDS = 300; // 5 minutes
const AUTHORISED_SOURCES = ['GOV-MDM', 'SICONV', 'SIGA', 'TCU-API'];

class ComplianceValidator {
    /**
     * Validate a raw event from the Governmental Systems API.
     * @param {object} rawEvent  Response body from mock-gov-api
     * @returns {{ valid: boolean, value: bigint|null, rejectionReason: string|null }}
     */
    validate(rawEvent) {
        // 1. Schema check
        if (!rawEvent || typeof rawEvent !== 'object') {
            return { valid: false, value: null, rejectionReason: 'Invalid event: not an object' };
        }
        const { value, timestamp, source } = rawEvent;

        if (value === undefined || value === null) {
            return { valid: false, value: null, rejectionReason: 'Missing field: value' };
        }
        if (!timestamp) {
            return { valid: false, value: null, rejectionReason: 'Missing field: timestamp' };
        }
        if (!source) {
            return { valid: false, value: null, rejectionReason: 'Missing field: source' };
        }

        // 2. Range check
        const numValue = Number(value);
        if (!Number.isFinite(numValue) || numValue <= 0 || numValue > Number.MAX_SAFE_INTEGER) {
            return { valid: false, value: null, rejectionReason: `Value out of range: ${value}` };
        }

        // 3. Freshness check
        const eventTime = new Date(timestamp).getTime();
        if (isNaN(eventTime)) {
            return { valid: false, value: null, rejectionReason: `Invalid timestamp format: ${timestamp}` };
        }
        const ageSeconds = (Date.now() - eventTime) / 1000;
        if (ageSeconds > MAX_AGE_SECONDS) {
            return { valid: false, value: null, rejectionReason: `Event expired: age ${Math.round(ageSeconds)}s > ${MAX_AGE_SECONDS}s` };
        }

        // 4. Source check
        if (!AUTHORISED_SOURCES.includes(source)) {
            return { valid: false, value: null, rejectionReason: `Unauthorised source: ${source}` };
        }

        return { valid: true, value: BigInt(Math.round(numValue)), rejectionReason: null };
    }
}

module.exports = ComplianceValidator;
