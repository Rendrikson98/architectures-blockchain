import { ethers } from "hardhat";

/**
 * Deploy script for the Diamond architecture.
 * Deploys Diamond proxy + all facets + initializes via diamondCut.
 */

function getSelectors(contract: any): string[] {
  const signatures = Object.keys(contract.interface.fragments.reduce((acc: any, f: any) => {
    if (f.type === "function") {
      acc[f.format("sighash")] = true;
    }
    return acc;
  }, {}));

  return signatures.map((s: string) => contract.interface.getFunction(s)!.selector);
}

async function main() {
  const [deployer] = await ethers.getSigners();
  console.log("Deploying Diamond with account:", deployer.address);
  console.log("================================================\n");

  const gasUsed: Record<string, bigint> = {};

  // 1. Deploy DiamondCutFacet
  console.log("1. Deploying DiamondCutFacet...");
  const DiamondCutFacet = await ethers.getContractFactory("DiamondCutFacet");
  const diamondCutFacet = await DiamondCutFacet.deploy();
  await diamondCutFacet.waitForDeployment();
  const dcReceipt = await diamondCutFacet.deploymentTransaction()?.wait();
  gasUsed["DiamondCutFacet"] = dcReceipt!.gasUsed;
  console.log(`   Address: ${await diamondCutFacet.getAddress()}`);
  console.log(`   Gas: ${dcReceipt!.gasUsed.toString()}`);

  // 2. Deploy Diamond proxy
  console.log("2. Deploying Diamond proxy...");
  const Diamond = await ethers.getContractFactory("Diamond");
  const diamond = await Diamond.deploy(deployer.address, await diamondCutFacet.getAddress());
  await diamond.waitForDeployment();
  const dReceipt = await diamond.deploymentTransaction()?.wait();
  gasUsed["Diamond"] = dReceipt!.gasUsed;
  console.log(`   Address: ${await diamond.getAddress()}`);
  console.log(`   Gas: ${dReceipt!.gasUsed.toString()}`);

  // 3. Deploy all facets
  const facetNames = [
    "DiamondLoupeFacet",
    "RegistrationFacet",
    "SubmissionFacet",
    "EvaluationFacet",
    "ApprovalFacet",
    "ExecutionFacet",
    "MonitoringFacet",
    "ClosureFacet",
    "StateManagementFacet",
  ];

  const facetCuts: any[] = [];
  let step = 3;

  for (const name of facetNames) {
    console.log(`${step}. Deploying ${name}...`);
    const Factory = await ethers.getContractFactory(name);
    const facet = await Factory.deploy();
    await facet.waitForDeployment();
    const receipt = await facet.deploymentTransaction()?.wait();
    gasUsed[name] = receipt!.gasUsed;
    console.log(`   Address: ${await facet.getAddress()}`);
    console.log(`   Gas: ${receipt!.gasUsed.toString()}`);

    const selectors = getSelectors(facet);
    facetCuts.push({
      facetAddress: await facet.getAddress(),
      action: 0, // Add
      functionSelectors: selectors,
    });

    step++;
  }

  // 4. Deploy DiamondInit
  console.log(`${step}. Deploying DiamondInit...`);
  const DiamondInit = await ethers.getContractFactory("DiamondInit");
  const diamondInit = await DiamondInit.deploy();
  await diamondInit.waitForDeployment();
  const diReceipt = await diamondInit.deploymentTransaction()?.wait();
  gasUsed["DiamondInit"] = diReceipt!.gasUsed;
  console.log(`   Address: ${await diamondInit.getAddress()}`);
  console.log(`   Gas: ${diReceipt!.gasUsed.toString()}`);

  // 5. Execute diamondCut with initialization
  step++;
  console.log(`${step}. Executing diamondCut (adding all facets + init)...`);
  const diamondCut = await ethers.getContractAt("IDiamondCut", await diamond.getAddress());

  const futureTimestamp = Math.floor(Date.now() / 1000) + 365 * 24 * 60 * 60;
  const initCalldata = diamondInit.interface.encodeFunctionData("init", [
    1,
    "Scalability Test Process",
    "Test process for EIP-170 analysis",
    100,
    futureTimestamp,
  ]);

  const tx = await diamondCut.diamondCut(facetCuts, await diamondInit.getAddress(), initCalldata);
  const cutReceipt = await tx.wait();
  gasUsed["diamondCut"] = cutReceipt!.gasUsed;
  console.log(`   Gas: ${cutReceipt!.gasUsed.toString()}`);

  // Summary
  console.log("\n================================================");
  console.log("DEPLOYMENT SUMMARY");
  console.log("================================================");

  let totalGas = BigInt(0);
  for (const [name, gas] of Object.entries(gasUsed)) {
    console.log(`  ${name.padEnd(25)} ${gas.toString().padStart(12)} gas`);
    totalGas += gas;
  }
  console.log("  ─────────────────────────────────────────");
  console.log(`  ${"TOTAL".padEnd(25)} ${totalGas.toString().padStart(12)} gas`);
  console.log(`\n  Total deploy transactions: ${Object.keys(gasUsed).length}`);
  console.log(`  Diamond address: ${await diamond.getAddress()}`);
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
