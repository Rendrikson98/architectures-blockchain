/**
 * Mock Governmental Systems API
 * Simulates "Sistemas Governamentais de Políticas Públicas" from the article architecture.
 *
 * Endpoints:
 *   GET  /gov/policy/:dataRequestId/reading  — return a simulated KPI reading
 *   GET  /health
 *   POST /admin/malicious/:dataRequestId     — force this ID to return a 10x outlier
 *   POST /admin/honest/:dataRequestId        — reset to honest readings
 *
 * Default base values per KPI ID:
 *   gov-kpi-0 → 1000   (e.g. milestone completion index)
 *   gov-kpi-1 → 750    (e.g. budget utilisation %)
 *   gov-kpi-2 → 500    (e.g. beneficiaries reached)
 *   Others    → 800
 *
 * Normal readings have ±5% random variation.
 */

const express = require('express');
const app = express();
app.use(express.json());

const PORT = process.env.GOV_API_PORT || 3001;

const BASE_VALUES = {
    'gov-kpi-0': 1000,
    'gov-kpi-1': 750,
    'gov-kpi-2': 500,
};
const DEFAULT_BASE = 800;

const maliciousIds = new Set();          // dataRequestIds that return inflated readings
const MALICIOUS_MULTIPLIER = 10;
const VARIATION_PCT = 0.05;              // ±5%

function getBaseValue(dataRequestId) {
    return BASE_VALUES[dataRequestId] || DEFAULT_BASE;
}

function simulateReading(dataRequestId) {
    const base = getBaseValue(dataRequestId);
    const variation = base * VARIATION_PCT;
    const honest = Math.round(base + (Math.random() * 2 - 1) * variation);

    if (maliciousIds.has(dataRequestId)) {
        return honest * MALICIOUS_MULTIPLIER;
    }
    return honest;
}

// GET /gov/policy/:dataRequestId/reading
app.get('/gov/policy/:dataRequestId/reading', (req, res) => {
    const { dataRequestId } = req.params;
    const value = simulateReading(dataRequestId);

    res.json({
        dataRequestId,
        value,
        timestamp: new Date().toISOString(),
        source: 'GOV-MDM',
        metadata: {
            unit: 'index',
            system: 'Sistemas Governamentais de Políticas Públicas',
            malicious: maliciousIds.has(dataRequestId),
        },
    });
});

// GET /health
app.get('/health', (_req, res) => res.json({ status: 'ok', timestamp: new Date().toISOString() }));

// POST /admin/malicious/:dataRequestId
app.post('/admin/malicious/:dataRequestId', (req, res) => {
    maliciousIds.add(req.params.dataRequestId);
    res.json({ dataRequestId: req.params.dataRequestId, mode: 'malicious' });
});

// POST /admin/honest/:dataRequestId
app.post('/admin/honest/:dataRequestId', (req, res) => {
    maliciousIds.delete(req.params.dataRequestId);
    res.json({ dataRequestId: req.params.dataRequestId, mode: 'honest' });
});

// GET /admin/status
app.get('/admin/status', (_req, res) => {
    res.json({ maliciousIds: [...maliciousIds] });
});

app.listen(PORT, () => console.log(`Mock Gov API running on port ${PORT}`));
