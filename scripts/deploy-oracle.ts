import { ethers } from "hardhat";
import * as fs from "fs";
import * as path from "path";

/**
 * Deploy OracleAggregator and register 3 oracle nodes.
 * Saves deployment artefact to deployments/oracle.json.
 *
 * Parameters:
 *   minResponses    = 2   (aggregation triggers after 2 responses)
 *   outlierThreshold = 10  (10% deviation marks a response as outlier)
 *   requestDeadline  = 300 (5-minute window for oracle responses)
 */
async function main() {
  const signers = await ethers.getSigners();
  const [deployer, oracle1, oracle2, oracle3] = signers;

  console.log("╔══════════════════════════════════════╗");
  console.log("║   ORACLE NETWORK DEPLOYMENT          ║");
  console.log("╚══════════════════════════════════════╝\n");

  console.log(`Deployer: ${deployer.address}`);

  // Deploy OracleAggregator
  const OracleAggregator = await ethers.getContractFactory("OracleAggregator");
  const oracle = await OracleAggregator.deploy(2, 10, 300);
  await oracle.waitForDeployment();
  const oracleAddress = await oracle.getAddress();

  const deployReceipt = await oracle.deploymentTransaction()?.wait();
  const deployGas = deployReceipt?.gasUsed ?? BigInt(0);

  console.log(`OracleAggregator deployed: ${oracleAddress}`);
  console.log(`Deploy gas: ${deployGas.toString()}`);

  // Register 3 oracle nodes
  await (await oracle.registerOracle(oracle1.address)).wait();
  await (await oracle.registerOracle(oracle2.address)).wait();
  await (await oracle.registerOracle(oracle3.address)).wait();

  console.log(`\nOracle nodes registered:`);
  console.log(`  [1] ${oracle1.address}`);
  console.log(`  [2] ${oracle2.address}`);
  console.log(`  [3] ${oracle3.address}`);

  // Save deployment artefact
  const deployments = {
    oracleAggregator: oracleAddress,
    oracles: [oracle1.address, oracle2.address, oracle3.address],
    deployedAt: new Date().toISOString(),
    deployGas: deployGas.toString(),
    config: { minResponses: 2, outlierThreshold: 10, requestDeadlineSeconds: 300 },
  };

  const deploymentsDir = path.join(__dirname, "../deployments");
  if (!fs.existsSync(deploymentsDir)) fs.mkdirSync(deploymentsDir, { recursive: true });

  fs.writeFileSync(
    path.join(deploymentsDir, "oracle.json"),
    JSON.stringify(deployments, null, 2)
  );

  console.log("\n[OK] Saved deployments/oracle.json");
}

main().catch(err => {
  console.error(err);
  process.exitCode = 1;
});
