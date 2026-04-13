import { ethers } from "hardhat";

/**
 * Deploy script for the Monolithic MasterContract.
 * Demonstrates EIP-170 deployment failure when bytecode exceeds 24KB.
 */
async function main() {
  const [deployer] = await ethers.getSigners();
  console.log("Deploying MasterContract with account:", deployer.address);

  const MasterContract = await ethers.getContractFactory("MasterContract");

  // Get bytecode size before attempting deployment
  const bytecodeSize = MasterContract.bytecode.length / 2 - 1; // hex to bytes
  console.log(`\nMasterContract bytecode size: ${bytecodeSize} bytes`);
  console.log(`EIP-170 limit: 24576 bytes`);
  console.log(`Utilization: ${((bytecodeSize / 24576) * 100).toFixed(1)}%`);

  if (bytecodeSize > 24576) {
    console.log(`\n[EXPECTED] Bytecode exceeds EIP-170 limit by ${bytecodeSize - 24576} bytes`);
  }

  // Attempt deployment
  const futureTimestamp = Math.floor(Date.now() / 1000) + 365 * 24 * 60 * 60;
  try {
    console.log("\nAttempting deployment...");
    const contract = await MasterContract.deploy(
      1, // processId
      "Scalability Test Process",
      "Test process for EIP-170 analysis",
      100, // maxParticipants
      futureTimestamp // registration deadline (1 year from now)
    );
    await contract.waitForDeployment();
    const address = await contract.getAddress();
    console.log(`[UNEXPECTED] MasterContract deployed to: ${address}`);
  } catch (error: any) {
    console.log(`\n[CONFIRMED] Deployment FAILED as expected.`);
    console.log(`Error: ${error.message?.substring(0, 200)}`);
    console.log(
      "\nThis confirms the EIP-170 constraint: monolithic contracts exceeding 24KB cannot be deployed."
    );
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
