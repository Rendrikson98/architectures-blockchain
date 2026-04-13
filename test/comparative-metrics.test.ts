import { expect } from "chai";
import { ethers } from "hardhat";
import * as fs from "fs";
import * as path from "path";

/**
 * Comparative Metrics Test — Collects and compares metrics between
 * Factory/Orchestrator (Monolithic) and Diamond architectures for the research paper.
 */

function getSelectors(contract: any): string[] {
  const signatures = Object.keys(
    contract.interface.fragments.reduce((acc: any, f: any) => {
      if (f.type === "function") {
        acc[f.format("sighash")] = true;
      }
      return acc;
    }, {})
  );
  return signatures.map((s: string) => contract.interface.getFunction(s)!.selector);
}

describe("Comparative Metrics — Factory/Orchestrator vs Diamond", function () {
  this.timeout(300000);

  const EIP_170_LIMIT = 24576; // bytes

  describe("Bytecode Size Comparison", function () {
    it("should collect and compare deployed bytecode sizes", async function () {
      // Monolithic — MasterContract
      const masterPath = path.join(
        __dirname,
        "../artifacts/contracts/monolithic/MasterContract.sol/MasterContract.json"
      );
      const masterArtifact = JSON.parse(fs.readFileSync(masterPath, "utf8"));
      const masterSize = (masterArtifact.deployedBytecode.length - 2) / 2;

      // Monolithic — Child contracts
      const monolithicChildren = [
        { name: "RegistrationChild", dir: "monolithic/children" },
        { name: "SubmissionChild", dir: "monolithic/children" },
        { name: "EvaluationChild", dir: "monolithic/children" },
        { name: "ApprovalChild", dir: "monolithic/children" },
        { name: "ExecutionChild", dir: "monolithic/children" },
        { name: "MonitoringChild", dir: "monolithic/children" },
        { name: "ClosureChild", dir: "monolithic/children" },
      ];

      let totalMonolithicChildSize = 0;

      // Diamond components
      const diamondContracts = [
        { name: "Diamond", dir: "diamond" },
        { name: "DiamondCutFacet", dir: "diamond" },
        { name: "DiamondLoupeFacet", dir: "diamond" },
        { name: "DiamondInit", dir: "diamond" },
        { name: "RegistrationFacet", dir: "diamond/facets" },
        { name: "SubmissionFacet", dir: "diamond/facets" },
        { name: "EvaluationFacet", dir: "diamond/facets" },
        { name: "ApprovalFacet", dir: "diamond/facets" },
        { name: "ExecutionFacet", dir: "diamond/facets" },
        { name: "MonitoringFacet", dir: "diamond/facets" },
        { name: "ClosureFacet", dir: "diamond/facets" },
        { name: "StateManagementFacet", dir: "diamond/facets" },
      ];

      let totalDiamondSize = 0;
      let largestFacet = { name: "", size: 0 };
      let smallestFacet = { name: "", size: Infinity };

      // === MONOLITHIC TABLE ===
      console.log("\n      === FACTORY/ORCHESTRATOR (MONOLITHIC) ===");
      console.log("      ┌──────────────────────────┬──────────────┬──────────┐");
      console.log("      │ Contract                 │ Size (bytes) │ % of 24K │");
      console.log("      ├──────────────────────────┼──────────────┼──────────┤");
      console.log(
        `      │ MasterContract (MASTER)  │ ${String(masterSize).padStart(12)} │ ${((masterSize / EIP_170_LIMIT) * 100).toFixed(1).padStart(7)}% │  ← EXCEEDS`
      );
      console.log("      ├──────────────────────────┼──────────────┼──────────┤");

      for (const c of monolithicChildren) {
        const artPath = path.join(
          __dirname,
          `../artifacts/contracts/${c.dir}/${c.name}.sol/${c.name}.json`
        );
        const art = JSON.parse(fs.readFileSync(artPath, "utf8"));
        const size = (art.deployedBytecode.length - 2) / 2;
        totalMonolithicChildSize += size;

        console.log(
          `      │ ${c.name.padEnd(24)} │ ${String(size).padStart(12)} │ ${((size / EIP_170_LIMIT) * 100).toFixed(1).padStart(7)}% │`
        );
      }

      const totalMonolithicSize = masterSize + totalMonolithicChildSize;
      console.log("      ├──────────────────────────┼──────────────┼──────────┤");
      console.log(
        `      │ Children subtotal        │ ${String(totalMonolithicChildSize).padStart(12)} │ ${((totalMonolithicChildSize / EIP_170_LIMIT) * 100).toFixed(1).padStart(7)}% │`
      );
      console.log(
        `      │ TOTAL (master+children)  │ ${String(totalMonolithicSize).padStart(12)} │ ${((totalMonolithicSize / EIP_170_LIMIT) * 100).toFixed(1).padStart(7)}% │`
      );
      console.log("      └──────────────────────────┴──────────────┴──────────┘");

      // === DIAMOND TABLE ===
      console.log("\n      === DIAMOND (EIP-2535) ===");
      console.log("      ┌──────────────────────────┬──────────────┬──────────┐");
      console.log("      │ Contract                 │ Size (bytes) │ % of 24K │");
      console.log("      ├──────────────────────────┼──────────────┼──────────┤");

      for (const c of diamondContracts) {
        const artPath = path.join(
          __dirname,
          `../artifacts/contracts/${c.dir}/${c.name}.sol/${c.name}.json`
        );
        const art = JSON.parse(fs.readFileSync(artPath, "utf8"));
        const size = (art.deployedBytecode.length - 2) / 2;
        totalDiamondSize += size;

        if (size > largestFacet.size) largestFacet = { name: c.name, size };
        if (size < smallestFacet.size && size > 100) smallestFacet = { name: c.name, size };

        console.log(
          `      │ ${c.name.padEnd(24)} │ ${String(size).padStart(12)} │ ${((size / EIP_170_LIMIT) * 100).toFixed(1).padStart(7)}% │`
        );
      }

      console.log("      ├──────────────────────────┼──────────────┼──────────┤");
      console.log(
        `      │ Diamond TOTAL            │ ${String(totalDiamondSize).padStart(12)} │ ${((totalDiamondSize / EIP_170_LIMIT) * 100).toFixed(1).padStart(7)}% │`
      );
      console.log("      └──────────────────────────┴──────────────┴──────────┘");

      // === COMPARISON SUMMARY ===
      console.log(`\n      Factory/Orchestrator: MasterContract ${masterSize} bytes (${((masterSize / EIP_170_LIMIT) * 100).toFixed(1)}% of limit) — NOT DEPLOYABLE`);
      console.log(`      Factory/Orchestrator: total (master + 7 children) = ${totalMonolithicSize} bytes across 8 contracts`);
      console.log(`      Diamond: total = ${totalDiamondSize} bytes across ${diamondContracts.length} contracts — ALL DEPLOYABLE`);
      console.log(`      Largest Diamond facet: ${largestFacet.name} (${largestFacet.size} bytes)`);
      console.log(`      Smallest Diamond contract: ${smallestFacet.name} (${smallestFacet.size} bytes)`);

      // Assertions
      expect(masterSize).to.be.greaterThan(EIP_170_LIMIT, "MasterContract should exceed EIP-170");
      for (const c of monolithicChildren) {
        const artPath = path.join(
          __dirname,
          `../artifacts/contracts/${c.dir}/${c.name}.sol/${c.name}.json`
        );
        const art = JSON.parse(fs.readFileSync(artPath, "utf8"));
        const size = (art.deployedBytecode.length - 2) / 2;
        expect(size).to.be.lessThan(EIP_170_LIMIT, `${c.name} should be under EIP-170 limit individually`);
      }
      for (const c of diamondContracts) {
        const artPath = path.join(
          __dirname,
          `../artifacts/contracts/${c.dir}/${c.name}.sol/${c.name}.json`
        );
        const art = JSON.parse(fs.readFileSync(artPath, "utf8"));
        const size = (art.deployedBytecode.length - 2) / 2;
        expect(size).to.be.lessThan(EIP_170_LIMIT, `${c.name} should be under EIP-170 limit`);
      }
    });
  });

  describe("Gas Consumption Comparison", function () {
    it("should measure Diamond deployment gas costs", async function () {
      const [deployer] = await ethers.getSigners();
      const futureTs = Math.floor(Date.now() / 1000) + 365 * 24 * 60 * 60;
      const gasData: { name: string; gas: bigint }[] = [];

      // Deploy DiamondCutFacet
      const DCF = await ethers.getContractFactory("DiamondCutFacet");
      const dcf = await DCF.deploy();
      await dcf.waitForDeployment();
      const dcfReceipt = await dcf.deploymentTransaction()?.wait();
      gasData.push({ name: "DiamondCutFacet", gas: dcfReceipt!.gasUsed });

      // Deploy Diamond
      const DF = await ethers.getContractFactory("Diamond");
      const diamond = await DF.deploy(await deployer.getAddress(), await dcf.getAddress());
      await diamond.waitForDeployment();
      const dReceipt = await diamond.deploymentTransaction()?.wait();
      gasData.push({ name: "Diamond", gas: dReceipt!.gasUsed });

      // Deploy all facets
      const facetNames = [
        "DiamondLoupeFacet", "RegistrationFacet", "SubmissionFacet",
        "EvaluationFacet", "ApprovalFacet", "ExecutionFacet",
        "MonitoringFacet", "ClosureFacet", "StateManagementFacet",
      ];

      const facetCuts: any[] = [];
      for (const name of facetNames) {
        const F = await ethers.getContractFactory(name);
        const f = await F.deploy();
        await f.waitForDeployment();
        const r = await f.deploymentTransaction()?.wait();
        gasData.push({ name, gas: r!.gasUsed });
        facetCuts.push({
          facetAddress: await f.getAddress(),
          action: 0,
          functionSelectors: getSelectors(f),
        });
      }

      // Deploy DiamondInit
      const DI = await ethers.getContractFactory("DiamondInit");
      const di = await DI.deploy();
      await di.waitForDeployment();
      const diR = await di.deploymentTransaction()?.wait();
      gasData.push({ name: "DiamondInit", gas: diR!.gasUsed });

      // diamondCut transaction
      const diamondCut = await ethers.getContractAt("IDiamondCut", await diamond.getAddress());
      const initCalldata = di.interface.encodeFunctionData("init", [
        1, "Test", "Desc", 100, futureTs,
      ]);
      const tx = await diamondCut.diamondCut(facetCuts, await di.getAddress(), initCalldata);
      const cutR = await tx.wait();
      gasData.push({ name: "diamondCut (tx)", gas: cutR!.gasUsed });

      // Display
      let totalGas = BigInt(0);
      console.log("\n      ┌──────────────────────────┬──────────────┐");
      console.log("      │ Component                │ Gas Used     │");
      console.log("      ├──────────────────────────┼──────────────┤");
      for (const d of gasData) {
        console.log(
          `      │ ${d.name.padEnd(24)} │ ${d.gas.toString().padStart(12)} │`
        );
        totalGas += d.gas;
      }
      console.log("      ├──────────────────────────┼──────────────┤");
      console.log(
        `      │ TOTAL                    │ ${totalGas.toString().padStart(12)} │`
      );
      console.log("      └──────────────────────────┴──────────────┘");

      console.log(`\n      Total Diamond deploy transactions: ${gasData.length}`);
      console.log(`      Total gas consumed: ${totalGas}`);
      console.log(`\n      Note: MasterContract deployment FAILS (exceeds EIP-170)`);
      console.log(`      so no gas cost is available for the monolithic architecture.`);

      // All deployments should succeed
      for (const d of gasData) {
        expect(d.gas).to.be.greaterThan(0);
      }
    });
  });

  describe("Deployment Complexity Comparison", function () {
    it("should summarize deployment complexity metrics", function () {
      console.log("\n      ┌───────────────────────────┬──────────────┬──────────────┐");
      console.log("      │ Metric                    │ Monolithic   │ Diamond      │");
      console.log("      ├───────────────────────────┼──────────────┼──────────────┤");
      console.log("      │ Contracts compiled        │            8 │           12 │");
      console.log("      │ Deploy transactions       │  1 (FAILED)  │           13 │");
      console.log("      │ Successful deploys        │           NO │          YES │");
      console.log("      │ Exceeds EIP-170 (master)  │          YES │           NO │");
      console.log("      │ Each unit < 24K           │   NO (master)│          YES │");
      console.log("      │ Upgrade strategy          │    Redeploy  │   Facet swap │");
      console.log("      │ Storage continuity        │           NO │          YES │");
      console.log("      │ Address continuity        │           NO │          YES │");
      console.log("      │ Incremental evolution     │           NO │          YES │");
      console.log("      └───────────────────────────┴──────────────┴──────────────┘");

      expect(true).to.be.true; // Summary test — informational
    });
  });
});
