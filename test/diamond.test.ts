import { expect } from "chai";
import { ethers } from "hardhat";
import { Contract, Signer } from "ethers";

/**
 * Diamond Architecture — Full integration test.
 * Deploys Diamond + all facets and verifies functionality across all 7 phases.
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

describe("Diamond Architecture — EIP-2535", function () {
  this.timeout(300000);

  let diamond: Contract;
  let deployer: Signer;
  let evaluator: Signer;
  let executor: Signer;
  let deployerAddr: string;
  let evaluatorAddr: string;
  let executorAddr: string;
  const futureTs = Math.floor(Date.now() / 1000) + 365 * 24 * 60 * 60;

  before(async function () {
    [deployer, evaluator, executor] = await ethers.getSigners();
    deployerAddr = await deployer.getAddress();
    evaluatorAddr = await evaluator.getAddress();
    executorAddr = await executor.getAddress();

    // 1. Deploy DiamondCutFacet
    const DiamondCutFacet = await ethers.getContractFactory("DiamondCutFacet");
    const diamondCutFacet = await DiamondCutFacet.deploy();
    await diamondCutFacet.waitForDeployment();

    // 2. Deploy Diamond
    const Diamond = await ethers.getContractFactory("Diamond");
    const diamondProxy = await Diamond.deploy(
      deployerAddr,
      await diamondCutFacet.getAddress()
    );
    await diamondProxy.waitForDeployment();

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
    for (const name of facetNames) {
      const Factory = await ethers.getContractFactory(name);
      const facet = await Factory.deploy();
      await facet.waitForDeployment();
      facetCuts.push({
        facetAddress: await facet.getAddress(),
        action: 0,
        functionSelectors: getSelectors(facet),
      });
    }

    // 4. Deploy DiamondInit
    const DiamondInit = await ethers.getContractFactory("DiamondInit");
    const diamondInit = await DiamondInit.deploy();
    await diamondInit.waitForDeployment();

    // 5. Execute diamondCut + init
    const diamondCut = await ethers.getContractAt(
      "IDiamondCut",
      await diamondProxy.getAddress()
    );
    const initCalldata = diamondInit.interface.encodeFunctionData("init", [
      1,
      "Scalability Test Process",
      "Diamond architecture test",
      100,
      futureTs,
    ]);

    await diamondCut.diamondCut(
      facetCuts,
      await diamondInit.getAddress(),
      initCalldata
    );

    diamond = diamondProxy;
  });

  describe("Deployment Verification", function () {
    it("should deploy successfully", async function () {
      const addr = await diamond.getAddress();
      expect(addr).to.not.equal(ethers.ZeroAddress);
      console.log(`      Diamond deployed at: ${addr}`);
    });

    it("should have correct number of facets via DiamondLoupe", async function () {
      const loupe = await ethers.getContractAt(
        "DiamondLoupeFacet",
        await diamond.getAddress()
      );
      const facets = await loupe.facets();
      // DiamondCut + 9 facets = 10
      console.log(`      Total facets registered: ${facets.length}`);
      expect(facets.length).to.equal(10);
    });
  });

  describe("Phase 1 — Registration", function () {
    it("should register participants", async function () {
      const reg = await ethers.getContractAt(
        "RegistrationFacet",
        await diamond.getAddress()
      );

      const credHash = ethers.keccak256(ethers.toUtf8Bytes("evaluator-cred"));
      await reg.registerParticipant(
        evaluatorAddr,
        2, // Evaluator
        "Evaluator User",
        "Test Org",
        "eval@test.com",
        credHash
      );

      const credHash2 = ethers.keccak256(ethers.toUtf8Bytes("executor-cred"));
      await reg.registerParticipant(
        executorAddr,
        3, // Executor
        "Executor User",
        "Test Org",
        "exec@test.com",
        credHash2
      );

      const count = await reg.getParticipantCount();
      expect(count).to.equal(3); // owner + evaluator + executor
      console.log(`      Participants registered: ${count}`);
    });
  });

  describe("Phase 2 — Submission", function () {
    it("should transition to Submission and submit documents", async function () {
      const stateMgmt = await ethers.getContractAt(
        "StateManagementFacet",
        await diamond.getAddress()
      );
      await stateMgmt.transitionState(2); // Submission

      const sub = await ethers.getContractAt(
        "SubmissionFacet",
        await diamond.getAddress()
      );
      await sub.configureSubmission(100, 1000000, futureTs, 10, false, 0);

      const contentHash = ethers.keccak256(ethers.toUtf8Bytes("doc-content-1"));
      await sub.submitDocument(
        "Research Paper",
        "A test document",
        contentHash,
        5000,
        ["blockchain", "scalability"]
      );

      const info = await sub.getDocumentInfo(0);
      expect(info.submitter).to.equal(deployerAddr);
      console.log(`      Document submitted: ${info.title}`);
    });
  });

  describe("Phase 3 — Evaluation", function () {
    it("should transition to Evaluation and submit evaluations", async function () {
      const stateMgmt = await ethers.getContractAt(
        "StateManagementFacet",
        await diamond.getAddress()
      );
      await stateMgmt.transitionState(3); // Evaluation

      const evalFacet = await ethers.getContractAt(
        "EvaluationFacet",
        await diamond.getAddress()
      );
      await evalFacet.configureEvaluation(1, 5, futureTs, 50, false, false, 0);
      await evalFacet.addEvaluationCriterion("Quality", "Overall quality", 50, 100, 30, true);
      await evalFacet.addEvaluationCriterion("Relevance", "Topic relevance", 50, 100, 20, false);

      // Evaluator submits evaluation
      const evalAsEvaluator = evalFacet.connect(evaluator);
      await evalAsEvaluator.submitEvaluation(0, [85, 90], "Good work", false);

      const count = await evalFacet.getDocEvaluationCount(0);
      expect(count).to.equal(1);
      console.log(`      Evaluations submitted for doc 0: ${count}`);
    });
  });

  describe("Phase 4 — Approval", function () {
    it("should transition to Approval and process votes", async function () {
      const stateMgmt = await ethers.getContractAt(
        "StateManagementFacet",
        await diamond.getAddress()
      );
      await stateMgmt.transitionState(4); // Approval

      const approval = await ethers.getContractAt(
        "ApprovalFacet",
        await diamond.getAddress()
      );
      await approval.configureApproval(3, 86400, 50, 50, false, false, 1);
      await approval.startApprovalRound(0, 1);

      // Vote
      const evidenceHash = ethers.keccak256(ethers.toUtf8Bytes("evidence"));
      await approval.castVote(0, 1, "Approved", 50, true, evidenceHash); // Approved

      await approval.finalizeApprovalRound(0);

      const roundInfo = await approval.getApprovalRoundInfo(0);
      expect(roundInfo.finalized).to.be.true;
      console.log(`      Approval round finalized. Decision: ${roundInfo.decision}`);
    });
  });

  describe("Phase 5 — Execution", function () {
    it("should transition to Execution and manage milestones", async function () {
      const stateMgmt = await ethers.getContractAt(
        "StateManagementFacet",
        await diamond.getAddress()
      );
      await stateMgmt.transitionState(5); // Execution

      const exec = await ethers.getContractAt(
        "ExecutionFacet",
        await diamond.getAddress()
      );
      const now = (await ethers.provider.getBlock("latest"))!.timestamp;
      await exec.configureExecution(10, now + 365 * 86400, 1000000, 86400, true, 30, 20);

      await exec.createMilestone(
        "Phase 1 Deliverable",
        "First milestone",
        now,
        now + 30 * 86400,
        deployerAddr,
        100000,
        []
      );

      const info = await exec.getMilestoneInfo(0);
      expect(info.name).to.equal("Phase 1 Deliverable");
      console.log(`      Milestone created: ${info.name}`);
    });
  });

  describe("Phase 6 — Monitoring", function () {
    it("should register KPIs and record snapshots via Monitoring phase", async function () {
      const stateMgmt = await ethers.getContractAt(
        "StateManagementFacet",
        await diamond.getAddress()
      );
      await stateMgmt.transitionState(6); // Monitoring

      const mon = await ethers.getContractAt(
        "MonitoringFacet",
        await diamond.getAddress()
      );
      await mon.configureMonitoring(1, 100, 86400 * 30, 24, true, 1);
      await mon.registerKPI("Completion Rate", "%", 100, 70, 50);

      const kpiInfo = await mon.getKPIInfo(0);
      expect(kpiInfo.name).to.equal("Completion Rate");
      console.log(`      KPI registered: ${kpiInfo.name} (target: ${kpiInfo.target})`);
    });
  });

  describe("Phase 7 — Closure", function () {
    it("should transition to Closure phase", async function () {
      const stateMgmt = await ethers.getContractAt(
        "StateManagementFacet",
        await diamond.getAddress()
      );
      await stateMgmt.transitionState(7); // Closure

      const state = await stateMgmt.getCurrentState();
      expect(state).to.equal(7); // Closure
      console.log(`      Process state: Closure (${state})`);
    });
  });

  describe("Global Process Verification", function () {
    it("should return correct process summary", async function () {
      const stateMgmt = await ethers.getContractAt(
        "StateManagementFacet",
        await diamond.getAddress()
      );
      const summary = await stateMgmt.getProcessSummary();
      console.log(`      Process ID: ${summary.id}`);
      console.log(`      Name: ${summary.name}`);
      console.log(`      Participants: ${summary.participantCount}`);
      console.log(`      Documents: ${summary.docCount}`);
      console.log(`      Evaluations: ${summary.evalCount}`);

      expect(summary.participantCount).to.equal(3);
      expect(summary.docCount).to.equal(1);
      expect(summary.evalCount).to.equal(1);
    });
  });
});
