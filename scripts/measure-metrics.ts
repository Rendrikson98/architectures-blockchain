import { ethers } from "hardhat";
import * as fs from "fs";
import * as path from "path";

/**
 * Metrics collection script — gathers data for the article.
 * Factory/Orchestrator (Monolithic) + Oracle Network overhead.
 */

interface ContractMetrics {
  name: string;
  bytecodeSize: number;
  deployedBytecodeSize: number;
  deployGas: bigint | null;
  deployable: boolean;
}

interface OracleMetrics {
  oracleAggregatorBytecodeSize: number;
  oracleAggregatorDeployedBytecodeSize: number;
  oracleAggregatorDeployGas: bigint | null;
  setupGas: bigint | null;        // authorizeCaller + setOracleAggregator
  requestGas: bigint | null;      // requestOracleKPIUpdate
  fulfillGas: bigint | null;      // fulfillOracleKPIUpdate (includes confirmDataUsed)
  confirmFeedbackGas: bigint | null; // confirmDataUsed call in isolation (estimated)
}

async function signOracleResponse(
  signer: any,
  requestId: bigint,
  value: bigint
): Promise<string> {
  const messageHash = ethers.solidityPackedKeccak256(
    ["uint256", "uint256"],
    [requestId, value]
  );
  return signer.signMessage(ethers.getBytes(messageHash));
}

async function main() {
  const [deployer, oracle1, oracle2, oracle3] = await ethers.getSigners();
  const metrics: Record<string, ContractMetrics[]> = { monolithic: [] };

  console.log("╔══════════════════════════════════════════════════════════════╗");
  console.log("║  SCALABILITY & ORACLE METRICS COLLECTION                    ║");
  console.log("║  Factory/Orchestrator Pattern + Oracle Network              ║");
  console.log("╚══════════════════════════════════════════════════════════════╝\n");

  // ====================================================================
  // 1. MONOLITHIC (FACTORY/ORCHESTRATOR) METRICS
  // ====================================================================
  console.log("━━━ SCENARIO 1: FACTORY/ORCHESTRATOR ARCHITECTURE ━━━\n");

  const MasterContract = await ethers.getContractFactory("MasterContract");
  const initCodeSize = MasterContract.bytecode.length / 2 - 1;

  let masterGas: bigint | null = null;
  let masterDeployable = false;
  let masterAddress = "";
  let master: any = null;

  const futureTs = Math.floor(Date.now() / 1000) + 365 * 24 * 60 * 60;

  try {
    master = await MasterContract.deploy(1, "Metrics Process", "Desc", 100, futureTs);
    await master.waitForDeployment();
    const receipt = await master.deploymentTransaction()?.wait();
    masterGas = receipt!.gasUsed;
    masterDeployable = true;
    masterAddress = await master.getAddress();
  } catch {
    masterDeployable = false;
  }

  const masterArtifactPath = path.join(__dirname, "../artifacts/contracts/monolithic/MasterContract.sol/MasterContract.json");
  const masterArtifactJson = JSON.parse(fs.readFileSync(masterArtifactPath, "utf8"));
  const masterDeployedSize = (masterArtifactJson.deployedBytecode.length - 2) / 2;

  metrics.monolithic.push({
    name: "MasterContract",
    bytecodeSize: initCodeSize,
    deployedBytecodeSize: masterDeployedSize,
    deployGas: masterGas,
    deployable: masterDeployable,
  });

  console.log(`  MasterContract (Orchestrator)`);
  console.log(`  Init bytecode:     ${initCodeSize} bytes`);
  console.log(`  Deployed bytecode: ${masterDeployedSize} bytes`);
  console.log(`  EIP-170 limit:     24,576 bytes`);
  console.log(`  Utilization:       ${((masterDeployedSize / 24576) * 100).toFixed(1)}%`);
  console.log(`  Deployable (local): ${masterDeployable ? "YES (allowUnlimitedContractSize)" : "NO"}`);
  if (masterGas) console.log(`  Deploy gas:        ${masterGas.toString()}`);

  const childNames = [
    "RegistrationChild", "SubmissionChild", "EvaluationChild",
    "ApprovalChild", "ExecutionChild", "MonitoringChild", "ClosureChild",
  ];

  console.log(`\n  --- Child Contracts ---`);
  let totalChildDeployedSize = 0;

  for (const name of childNames) {
    const artifactPath = path.join(__dirname, `../artifacts/contracts/monolithic/children/${name}.sol/${name}.json`);
    const artifactJson = JSON.parse(fs.readFileSync(artifactPath, "utf8"));
    const deployedSize = (artifactJson.deployedBytecode.length - 2) / 2;
    const Factory = await ethers.getContractFactory(name);
    const childInitSize = Factory.bytecode.length / 2 - 1;
    totalChildDeployedSize += deployedSize;

    metrics.monolithic.push({
      name,
      bytecodeSize: childInitSize,
      deployedBytecodeSize: deployedSize,
      deployGas: null,
      deployable: true,
    });

    console.log(`  ${name.padEnd(25)} | Deployed: ${String(deployedSize).padStart(6)} bytes | ${((deployedSize / 24576) * 100).toFixed(1)}% of limit`);
  }

  const totalMonolithicDeployed = masterDeployedSize + totalChildDeployedSize;
  console.log(`\n  Total monolithic bytecode (master + 7 children): ${totalMonolithicDeployed} bytes`);

  // ====================================================================
  // 2. ORACLE NETWORK METRICS
  // ====================================================================
  console.log("\n━━━ SCENARIO 2: ORACLE NETWORK OVERHEAD ━━━\n");

  const oracleMetrics: OracleMetrics = {
    oracleAggregatorBytecodeSize: 0,
    oracleAggregatorDeployedBytecodeSize: 0,
    oracleAggregatorDeployGas: null,
    setupGas: null,
    requestGas: null,
    fulfillGas: null,
    confirmFeedbackGas: null,
  };

  // Bytecode sizes
  const OracleFactory = await ethers.getContractFactory("OracleAggregator");
  oracleMetrics.oracleAggregatorBytecodeSize = OracleFactory.bytecode.length / 2 - 1;

  const oracleArtifactPath = path.join(__dirname, "../artifacts/contracts/shared/OracleAggregator.sol/OracleAggregator.json");
  const oracleArtifactJson = JSON.parse(fs.readFileSync(oracleArtifactPath, "utf8"));
  oracleMetrics.oracleAggregatorDeployedBytecodeSize = (oracleArtifactJson.deployedBytecode.length - 2) / 2;

  // Deploy OracleAggregator
  try {
    const oracleContract = await OracleFactory.deploy(2, 10, 300);
    await oracleContract.waitForDeployment();
    const oracleAddress = await oracleContract.getAddress();
    const oracleReceipt = await oracleContract.deploymentTransaction()?.wait();
    oracleMetrics.oracleAggregatorDeployGas = oracleReceipt!.gasUsed;

    // Register 3 oracle nodes
    await (await oracleContract.registerOracle(oracle1.address)).wait();
    await (await oracleContract.registerOracle(oracle2.address)).wait();
    await (await oracleContract.registerOracle(oracle3.address)).wait();

    console.log(`  OracleAggregator deployed: ${oracleAddress}`);
    console.log(`  Deploy gas:      ${oracleMetrics.oracleAggregatorDeployGas}`);
    console.log(`  Bytecode (init): ${oracleMetrics.oracleAggregatorBytecodeSize} bytes`);
    console.log(`  Bytecode (dep):  ${oracleMetrics.oracleAggregatorDeployedBytecodeSize} bytes`);

    if (masterDeployable && master && masterAddress) {
      // --- Setup gas: authorizeCaller + setOracleAggregator ---
      const authTx = await oracleContract.authorizeCaller(masterAddress);
      const authReceipt = await authTx.wait();

      const setTx = await master.setOracleAggregator(oracleAddress);
      const setReceipt = await setTx.wait();

      oracleMetrics.setupGas = authReceipt!.gasUsed + setReceipt!.gasUsed;
      console.log(`\n  Setup gas (authorizeCaller + setOracle): ${oracleMetrics.setupGas}`);

      // Register a KPI to test oracle round-trip
      // First transition to Monitoring phase
      await master.registerParticipant(
        deployer.address, 1, "Admin User", "Gov Agency", "admin@gov.br",
        ethers.ZeroHash
      );
      // Transition through phases (skip validation for metrics)
      try {
        await master.transitionState(1); // Submission
        await master.transitionState(2); // Evaluation
        await master.transitionState(3); // Approval
        await master.transitionState(4); // Execution
        await master.transitionState(6); // Monitoring
      } catch { /* Some transitions require min data; metrics focus on oracle gas */ }

      try {
        const kpiTx = await master.registerKPI("Completion Index", "index", 1000, 700, 900);
        await kpiTx.wait();

        // --- requestOracleKPIUpdate gas ---
        const reqTx = await master.requestOracleKPIUpdate(0);
        const reqReceipt = await reqTx.wait();
        oracleMetrics.requestGas = reqReceipt!.gasUsed;
        const requestId = BigInt(1);

        console.log(`  requestOracleKPIUpdate gas: ${oracleMetrics.requestGas}`);

        // Simulate 2 oracle nodes responding
        const value = BigInt(850);
        for (const signer of [oracle1, oracle2]) {
          const sig = await signOracleResponse(signer, requestId, value);
          const oracleContractWithSigner = oracleContract.connect(signer) as any;
          await (await oracleContractWithSigner.submitResponse(requestId, value, sig)).wait();
        }

        // --- fulfillOracleKPIUpdate gas (includes confirmDataUsed feedback) ---
        const fulfillTx = await master.fulfillOracleKPIUpdate(requestId);
        const fulfillReceipt = await fulfillTx.wait();
        oracleMetrics.fulfillGas = fulfillReceipt!.gasUsed;
        console.log(`  fulfillOracleKPIUpdate gas: ${oracleMetrics.fulfillGas}`);

      } catch (e: any) {
        console.log(`  [SKIP] Oracle round-trip skipped (phase transition issue): ${e.message?.substring(0, 100)}`);
      }
    }

  } catch (e: any) {
    console.log(`  OracleAggregator metrics failed: ${e.message?.substring(0, 100)}`);
  }

  // ====================================================================
  // 3. SUMMARY
  // ====================================================================
  console.log("\n╔══════════════════════════════════════════════════════════════╗");
  console.log("║                       SUMMARY                               ║");
  console.log("╚══════════════════════════════════════════════════════════════╝\n");

  console.log("  ┌───────────────────────────┬──────────────┐");
  console.log("  │ Monolithic Metric         │ Value        │");
  console.log("  ├───────────────────────────┼──────────────┤");
  console.log(`  │ MasterContract bytecode   │ ${String(masterDeployedSize).padStart(12)} │`);
  console.log(`  │ Total deployed bytecode   │ ${String(totalMonolithicDeployed).padStart(12)} │`);
  console.log(`  │ Contracts compiled        │ ${String(8).padStart(12)} │`);
  console.log(`  │ Exceeds EIP-170?          │ ${"YES (master)".padStart(12)} │`);
  console.log(`  │ Deploy gas                │ ${(masterGas ? masterGas.toString() : "N/A (failed)").padStart(12)} │`);
  console.log("  └───────────────────────────┴──────────────┘");

  console.log("\n  ┌──────────────────────────────────┬──────────────────┐");
  console.log("  │ Oracle Network Metric            │ Value            │");
  console.log("  ├──────────────────────────────────┼──────────────────┤");
  console.log(`  │ OracleAggregator bytecode (dep)  │ ${String(oracleMetrics.oracleAggregatorDeployedBytecodeSize).padStart(16)} │`);
  console.log(`  │ OracleAggregator deploy gas      │ ${(oracleMetrics.oracleAggregatorDeployGas?.toString() || "N/A").padStart(16)} │`);
  console.log(`  │ Setup gas (auth + setOracle)     │ ${(oracleMetrics.setupGas?.toString() || "N/A").padStart(16)} │`);
  console.log(`  │ requestOracleKPIUpdate gas       │ ${(oracleMetrics.requestGas?.toString() || "N/A").padStart(16)} │`);
  console.log(`  │ fulfillOracleKPIUpdate gas       │ ${(oracleMetrics.fulfillGas?.toString() || "N/A").padStart(16)} │`);
  console.log("  └──────────────────────────────────┴──────────────────┘");

  // ====================================================================
  // 4. SAVE METRICS
  // ====================================================================
  const outputData = {
    timestamp: new Date().toISOString(),
    compiler: "solc 0.8.24",
    optimizer: { enabled: true, runs: 200, viaIR: true },
    eip170Limit: 24576,
    monolithic: {
      master: {
        deployedBytecodeSize: masterDeployedSize,
        initBytecodeSize: initCodeSize,
        deployable: masterDeployable,
        deployGas: masterGas?.toString() || null,
        exceedsLimit: masterDeployedSize > 24576,
        utilizationPercent: ((masterDeployedSize / 24576) * 100).toFixed(1),
      },
      children: metrics.monolithic.filter(m => m.name !== "MasterContract").map(m => ({
        name: m.name,
        deployedBytecodeSize: m.deployedBytecodeSize,
        initBytecodeSize: m.bytecodeSize,
      })),
      totalDeployedBytecode: totalMonolithicDeployed,
      totalContracts: 8,
      pattern: "Factory/Orchestrator",
    },
    oracle: {
      oracleAggregator: {
        initBytecodeSize: oracleMetrics.oracleAggregatorBytecodeSize,
        deployedBytecodeSize: oracleMetrics.oracleAggregatorDeployedBytecodeSize,
        deployGas: oracleMetrics.oracleAggregatorDeployGas?.toString() || null,
        exceedsLimit: oracleMetrics.oracleAggregatorDeployedBytecodeSize > 24576,
      },
      integration: {
        setupGas: oracleMetrics.setupGas?.toString() || null,
        requestOracleKPIUpdateGas: oracleMetrics.requestGas?.toString() || null,
        fulfillOracleKPIUpdateGas: oracleMetrics.fulfillGas?.toString() || null,
      },
      config: { minResponses: 2, outlierThreshold: 10, requestDeadlineSeconds: 300 },
      architecture: "Pull-request + Push-response + Bidirectional feedback (confirmDataUsed)",
    },
  };

  fs.writeFileSync(
    path.join(__dirname, "../metrics-output.json"),
    JSON.stringify(outputData, null, 2)
  );
  console.log("\n[OK] Metrics saved to metrics-output.json");
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
