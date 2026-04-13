/**
 * Oracle Nodes Entry Point
 * Starts 3 oracle nodes using Hardhat test accounts (accounts 1, 2, 3).
 * Reads the contract address from deployments/oracle.json.
 */

const OracleNode = require('./OracleNode');
const fs = require('fs');
const path = require('path');

const DEPLOYMENT_FILE = path.join(__dirname, '../../deployments/oracle.json');
const CONFIG_FILE = path.join(__dirname, '../config/default.json');

function loadConfig() {
    const config = JSON.parse(fs.readFileSync(CONFIG_FILE, 'utf8'));
    const deployment = JSON.parse(fs.readFileSync(DEPLOYMENT_FILE, 'utf8'));
    return { config, deployment };
}

async function main() {
    const { config, deployment } = loadConfig();

    // Hardhat default private keys for accounts 1, 2, 3
    const privateKeys = [
        '0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d', // account[1]
        '0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a', // account[2]
        '0x7c852118294e51e653712a81e05800f419141751be58f605c371e15141b007a6', // account[3]
    ];

    const nodes = privateKeys.map((pk, i) => new OracleNode({
        nodeId: `oracle-node-${i + 1}`,
        rpcUrl: config.rpcUrl,
        govApiUrl: config.govApiUrl,
        privateKey: pk,
        contractAddress: deployment.oracleAggregator,
    }));

    // Graceful shutdown
    process.on('SIGINT', async () => {
        console.log('\nShutting down oracle nodes…');
        await Promise.all(nodes.map(n => n.stop()));
        process.exit(0);
    });

    // Start all nodes
    await Promise.all(nodes.map(n => n.start()));
    console.log(`\n${nodes.length} oracle nodes running. Press Ctrl+C to stop.`);
}

main().catch(err => {
    console.error('Fatal error:', err.message);
    process.exit(1);
});
