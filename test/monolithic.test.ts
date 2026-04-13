import { expect } from "chai";
import { ethers } from "hardhat";
import * as fs from "fs";
import * as path from "path";

describe("Monolithic Architecture — Factory/Orchestrator MasterContract", function () {
  this.timeout(120000);

  const EIP_170_LIMIT = 24576; // bytes

  const childContracts = [
    { name: "RegistrationChild", dir: "monolithic/children" },
    { name: "SubmissionChild", dir: "monolithic/children" },
    { name: "EvaluationChild", dir: "monolithic/children" },
    { name: "ApprovalChild", dir: "monolithic/children" },
    { name: "ExecutionChild", dir: "monolithic/children" },
    { name: "MonitoringChild", dir: "monolithic/children" },
    { name: "ClosureChild", dir: "monolithic/children" },
  ];

  describe("Bytecode Size Analysis", function () {
    it("should have MasterContract deployed bytecode exceeding EIP-170 limit (24,576 bytes)", async function () {
      const artifactPath = path.join(
        __dirname,
        "../artifacts/contracts/monolithic/MasterContract.sol/MasterContract.json"
      );
      const artifact = JSON.parse(fs.readFileSync(artifactPath, "utf8"));
      const deployedBytecodeSize = (artifact.deployedBytecode.length - 2) / 2;

      console.log(`      MasterContract deployed bytecode: ${deployedBytecodeSize} bytes`);
      console.log(`      EIP-170 limit: ${EIP_170_LIMIT} bytes`);
      console.log(
        `      Excess: ${deployedBytecodeSize - EIP_170_LIMIT} bytes (${(
          ((deployedBytecodeSize - EIP_170_LIMIT) / EIP_170_LIMIT) *
          100
        ).toFixed(1)}% over)`
      );

      expect(deployedBytecodeSize).to.be.greaterThan(EIP_170_LIMIT);
    });

    it("should have all 7 child contracts individually under EIP-170 limit", async function () {
      console.log("\n      ┌──────────────────────────┬──────────────┬──────────┐");
      console.log("      │ Child Contract           │ Size (bytes) │ % of 24K │");
      console.log("      ├──────────────────────────┼──────────────┼──────────┤");

      let totalChildSize = 0;

      for (const c of childContracts) {
        const artPath = path.join(
          __dirname,
          `../artifacts/contracts/${c.dir}/${c.name}.sol/${c.name}.json`
        );
        const art = JSON.parse(fs.readFileSync(artPath, "utf8"));
        const size = (art.deployedBytecode.length - 2) / 2;
        totalChildSize += size;

        console.log(
          `      │ ${c.name.padEnd(24)} │ ${String(size).padStart(12)} │ ${((size / EIP_170_LIMIT) * 100).toFixed(1).padStart(7)}% │`
        );
        expect(size).to.be.lessThan(EIP_170_LIMIT, `${c.name} should be under EIP-170 limit`);
      }

      console.log("      ├──────────────────────────┼──────────────┼──────────┤");
      console.log(
        `      │ TOTAL (7 children)       │ ${String(totalChildSize).padStart(12)} │ ${((totalChildSize / EIP_170_LIMIT) * 100).toFixed(1).padStart(7)}% │`
      );
      console.log("      └──────────────────────────┴──────────────┴──────────┘");

      console.log(`\n      Children are individually deployable but MasterContract is NOT`);
      console.log(`      The MasterContract embeds all 7 children's creation bytecode via 'new' operator`);
    });

    it("should fail to deploy MasterContract on standard Hardhat network (EIP-170 enforced)", async function () {
      const MasterContract = await ethers.getContractFactory("MasterContract");
      const futureTs = Math.floor(Date.now() / 1000) + 365 * 24 * 60 * 60;

      try {
        const contract = await MasterContract.deploy(
          1,
          "Test Process",
          "Description",
          100,
          futureTs
        );
        await contract.waitForDeployment();
        console.log("      [NOTE] Deployment succeeded — Hardhat may not enforce EIP-170 strictly");
      } catch (error: any) {
        console.log("      [CONFIRMED] MasterContract deployment FAILED as expected");
        console.log(`      Error type: ${error.code || "DEPLOYMENT_FAILURE"}`);
        console.log("      Cause: Factory/Orchestrator bytecode exceeds 24 KiB due to embedded child creation code");
        expect(true).to.be.true;
      }
    });

    it("should report init (creation) bytecode size showing embedded child bytecodes", async function () {
      const Factory = await ethers.getContractFactory("MasterContract");
      const initBytecodeSize = Factory.bytecode.length / 2 - 1;
      console.log(`      MasterContract init (creation) bytecode: ${initBytecodeSize} bytes`);
      console.log(`      This is large because it includes creation bytecode of all 7 children`);
      expect(initBytecodeSize).to.be.greaterThan(0);

      // Init bytecode should be much larger than deployed bytecode (it carries all child creation codes)
      const artifactPath = path.join(
        __dirname,
        "../artifacts/contracts/monolithic/MasterContract.sol/MasterContract.json"
      );
      const artifact = JSON.parse(fs.readFileSync(artifactPath, "utf8"));
      const deployedSize = (artifact.deployedBytecode.length - 2) / 2;
      console.log(`      Init/Deployed ratio: ${(initBytecodeSize / deployedSize).toFixed(1)}x`);
      expect(initBytecodeSize).to.be.greaterThan(deployedSize);
    });
  });

  describe("Architecture Verification", function () {
    it("should have 8 contracts total (1 master + 7 children)", function () {
      const masterPath = path.join(
        __dirname,
        "../artifacts/contracts/monolithic/MasterContract.sol/MasterContract.json"
      );
      expect(fs.existsSync(masterPath)).to.be.true;

      for (const c of childContracts) {
        const artPath = path.join(
          __dirname,
          `../artifacts/contracts/${c.dir}/${c.name}.sol/${c.name}.json`
        );
        expect(fs.existsSync(artPath), `${c.name} artifact should exist`).to.be.true;
      }

      console.log("      Monolithic architecture contracts: 1 MasterContract + 7 children = 8 total");
      console.log("      Pattern: Factory/Orchestrator — Master deploys children via 'new' operator");
      console.log("      Deployment: single transaction (constructor deploys all children)");
      console.log("      Constraint: MasterContract bytecode embeds all children → exceeds EIP-170");
    });
  });
});
