import { ethers } from "hardhat";
import * as fs from "fs";
import * as path from "path";

/**
 * Deploy script for the Monolithic MasterContract.
 *
 * With allowUnlimitedContractSize: true the deploy now succeeds, demonstrating
 * that the bytecode *would* exceed EIP-170 in production but can be tested locally.
 * After deploy, wires the OracleAggregator if deployments/oracle.json exists.
 */
async function main() {
  const [deployer] = await ethers.getSigners();
  console.log("Deploying MasterContract with account:", deployer.address);

  const MasterContract = await ethers.getContractFactory("MasterContract");

  const bytecodeSize = MasterContract.bytecode.length / 2 - 1;
  console.log(`\nMasterContract bytecode size: ${bytecodeSize} bytes`);
  console.log(`EIP-170 limit: 24576 bytes`);
  console.log(`Utilization: ${((bytecodeSize / 24576) * 100).toFixed(1)}%`);

  if (bytecodeSize > 24576) {
    console.log(`[NOTE] Bytecode exceeds EIP-170 by ${bytecodeSize - 24576} bytes`);
    console.log(`       Proceeding with allowUnlimitedContractSize=true (Hardhat local only)\n`);
  }

  const futureTimestamp = Math.floor(Date.now() / 1000) + 365 * 24 * 60 * 60;
  console.log("Deploying MasterContract…");
  const contract = await MasterContract.deploy(
    1,
    "Public Policy Process",
    "Lifecycle management process for governmental public policy analysis",
    100,
    futureTimestamp
  );
  await contract.waitForDeployment();
  const masterAddress = await contract.getAddress();
  const deployReceipt = await contract.deploymentTransaction()?.wait();
  const deployGas = deployReceipt?.gasUsed ?? BigInt(0);

  console.log(`MasterContract deployed: ${masterAddress}`);
  console.log(`Deploy gas: ${deployGas.toString()}`);

  // Wire OracleAggregator if already deployed
  const oraclePath = path.join(__dirname, "../deployments/oracle.json");
  if (fs.existsSync(oraclePath)) {
    const oracleDeploy = JSON.parse(fs.readFileSync(oraclePath, "utf8"));
    const oracleAggregator = await ethers.getContractAt("OracleAggregator", oracleDeploy.oracleAggregator);

    // Authorise MasterContract as a caller on OracleAggregator
    const authTx = await oracleAggregator.authorizeCaller(masterAddress);
    await authTx.wait();
    console.log(`\nAuthorized MasterContract as oracle caller`);

    // Set oracle address in MasterContract → MonitoringChild
    const setTx = await contract.setOracleAggregator(oracleDeploy.oracleAggregator);
    const setReceipt = await setTx.wait();
    const setupGas = setReceipt?.gasUsed ?? BigInt(0);
    console.log(`Oracle wired to MasterContract (gas: ${setupGas.toString()})`);

    // Save monolithic deployment info
    const deploymentsDir = path.join(__dirname, "../deployments");
    if (!fs.existsSync(deploymentsDir)) fs.mkdirSync(deploymentsDir, { recursive: true });
    fs.writeFileSync(
      path.join(deploymentsDir, "monolithic.json"),
      JSON.stringify({
        masterContract: masterAddress,
        oracleAggregator: oracleDeploy.oracleAggregator,
        deployedAt: new Date().toISOString(),
        deployGas: deployGas.toString(),
        oracleSetupGas: setupGas.toString(),
      }, null, 2)
    );
    console.log("[OK] Saved deployments/monolithic.json");
  } else {
    console.log("\n[SKIP] deployments/oracle.json not found — run deploy:oracle first to wire oracle.");
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
