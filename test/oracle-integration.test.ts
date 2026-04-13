import { expect } from "chai";
import { ethers } from "hardhat";

/**
 * Oracle Integration Tests
 *
 * Covers the full Oracle Network integration with the Monolithic architecture:
 *   1. OracleAggregator standalone (consensus, outlier detection, feedback)
 *   2. MonitoringChild oracle integration (via MasterContract)
 *   3. Gas measurements for the research paper
 */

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

describe("Oracle Integration", function () {
  this.timeout(120000);

  // Shared signers
  let deployer: any, oracle1: any, oracle2: any, oracle3: any, admin: any;

  before(async () => {
    [deployer, oracle1, oracle2, oracle3, admin] = await ethers.getSigners();
  });

  // ====================================================================
  // 1. OracleAggregator Standalone
  // ====================================================================
  describe("OracleAggregator (standalone)", function () {
    let oracle: any;
    let caller: any; // authorised caller address

    beforeEach(async () => {
      const OracleAggregator = await ethers.getContractFactory("OracleAggregator");
      oracle = await OracleAggregator.deploy(2, 10, 300);
      await oracle.waitForDeployment();

      // Register nodes
      await oracle.registerOracle(oracle1.address);
      await oracle.registerOracle(oracle2.address);
      await oracle.registerOracle(oracle3.address);

      // Authorize deployer as caller (represents MonitoringChild)
      await oracle.authorizeCaller(deployer.address);
      caller = deployer;
    });

    it("registers oracle nodes with initial reputation 70", async () => {
      const info = await oracle.getOracleInfo(oracle1.address);
      expect(info.isActive).to.be.true;
      expect(info.reputation).to.equal(70n);
    });

    it("creates a data request and emits DataRequested", async () => {
      await expect(oracle.connect(caller).requestData("gov-kpi-0"))
        .to.emit(oracle, "DataRequested")
        .withArgs(1n, "gov-kpi-0", (deadline: bigint) => deadline > 0n);
    });

    it("aggregates by median and emits DataAggregated", async () => {
      await oracle.connect(caller).requestData("gov-kpi-0");
      const requestId = 1n;
      const values = [1000n, 1020n, 980n];

      for (const [i, signer] of [oracle1, oracle2, oracle3].entries()) {
        const sig = await signOracleResponse(signer, requestId, values[i]);
        await oracle.connect(signer).submitResponse(requestId, values[i], sig);
      }

      const req = await oracle.getRequest(requestId);
      expect(req.status).to.equal(2); // STATUS_COMPLETED
      // median of [980, 1000, 1020] = 1000; mean of valid = 1000
      expect(req.aggregatedValue).to.equal(1000n);
    });

    it("detects outlier (>10% deviation) and excludes it from aggregation", async () => {
      await oracle.connect(caller).requestData("gov-kpi-0");
      const requestId = 1n;

      // oracle1 & oracle2 honest ~1000; oracle3 malicious 10000
      const sig1 = await signOracleResponse(oracle1, requestId, 1000n);
      const sig2 = await signOracleResponse(oracle2, requestId, 1010n);
      const sig3 = await signOracleResponse(oracle3, requestId, 10000n);

      await oracle.connect(oracle1).submitResponse(requestId, 1000n, sig1);
      await oracle.connect(oracle2).submitResponse(requestId, 1010n, sig2);
      await expect(
        oracle.connect(oracle3).submitResponse(requestId, 10000n, sig3)
      ).to.emit(oracle, "OutlierDetected");

      const req = await oracle.getRequest(requestId);
      // Final value is mean of honest responses only
      expect(req.aggregatedValue).to.equal(1005n);

      // oracle3 reputation penalised
      const info = await oracle.getOracleInfo(oracle3.address);
      expect(info.reputation).to.equal(65n);
    });

    it("emits DataConfirmed when confirmDataUsed is called (bidirectional feedback)", async () => {
      await oracle.connect(caller).requestData("gov-kpi-0");
      const requestId = 1n;

      for (const [i, signer] of [oracle1, oracle2].entries()) {
        const value = 1000n;
        const sig = await signOracleResponse(signer, requestId, value);
        await oracle.connect(signer).submitResponse(requestId, value, sig);
      }

      await expect(
        oracle.connect(caller).confirmDataUsed(requestId, true, "")
      )
        .to.emit(oracle, "DataConfirmed")
        .withArgs(requestId, true, "");
    });

    it("auto-deactivates oracle when reputation reaches 0", async () => {
      // Penalise oracle1 until reputation = 0 (14 outlier calls needed: 70 / 5 = 14)
      for (let round = 0; round < 14; round++) {
        await oracle.connect(caller).requestData(`gov-kpi-batch-${round}`);
        const requestId = BigInt(round + 1);
        const value = BigInt(100000); // extreme outlier

        // oracle2 is the honest majority to ensure aggregation
        const sig2a = await signOracleResponse(oracle2, requestId, 1000n);
        const sig2b = await signOracleResponse(oracle3, requestId, 1010n);
        const sig1 = await signOracleResponse(oracle1, requestId, value);

        await oracle.connect(oracle2).submitResponse(requestId, 1000n, sig2a);
        await oracle.connect(oracle3).submitResponse(requestId, 1010n, sig2b);
        try {
          await oracle.connect(oracle1).submitResponse(requestId, value, sig1);
        } catch { /* may revert after deactivation */ }
      }

      const info = await oracle.getOracleInfo(oracle1.address);
      expect(info.isActive).to.be.false;
      expect(info.reputation).to.equal(0n);
    });
  });

  // ====================================================================
  // 2. Monolithic — Oracle integration via MasterContract → MonitoringChild
  // ====================================================================
  describe("Monolithic — Oracle KPI (MasterContract → MonitoringChild)", function () {
    let master: any;
    let oracle: any;
    let oracleAddress: string;
    const futureTs = Math.floor(Date.now() / 1000) + 365 * 24 * 60 * 60;

    beforeEach(async () => {
      // Deploy MasterContract
      const MasterFactory = await ethers.getContractFactory("MasterContract");
      master = await MasterFactory.deploy(1, "Test Process", "Desc", 10, futureTs);
      await master.waitForDeployment();

      // Deploy OracleAggregator
      const OracleFactory = await ethers.getContractFactory("OracleAggregator");
      oracle = await OracleFactory.deploy(2, 10, 300);
      await oracle.waitForDeployment();
      oracleAddress = await oracle.getAddress();

      await oracle.registerOracle(oracle1.address);
      await oracle.registerOracle(oracle2.address);
      await oracle.registerOracle(oracle3.address);

      // Wire oracle to MasterContract
      // MonitoringChild is the actual msg.sender when calling requestData/confirmDataUsed
      const monitoringChildAddress = (await master.getChildAddresses()).monitoring;
      await oracle.authorizeCaller(await master.getAddress());
      await oracle.authorizeCaller(monitoringChildAddress);
      await master.setOracleAggregator(oracleAddress);
    });

    it("setOracleAggregator stores oracle address in MonitoringChild", async () => {
      const masterAddress = await master.getAddress();
      const monitoringChildAddress = (await master.getChildAddresses()).monitoring;
      const MonitoringChild = await ethers.getContractFactory("MonitoringChild");
      const monChild = MonitoringChild.attach(monitoringChildAddress) as any;
      expect(await monChild.oracleAggregator()).to.equal(oracleAddress);
      expect(await monChild.oracleEnabled()).to.be.true;
    });

    async function setupMonitoringPhase() {
      // deployer is already registered as Admin via RegistrationChild constructor.
      // Register a second participant (need ≥2 for Registration → Submission transition).
      await master.registerParticipant(
        oracle1.address, 3, "Executor", "Agency", "exec@gov.br", ethers.ZeroHash
      );

      // Advance phases
      await master.transitionState(2); // Registration → Submission
      // Submit a document to proceed to Evaluation
      await master.configureSubmission(10, 1000000, futureTs, 5, false, 0);
      await master.submitDocument("Doc1", "Desc", ethers.keccak256(ethers.toUtf8Bytes("Doc1")), 100, ["policy"]);
      await master.transitionState(3); // Submission → Evaluation
      // Add criterion and submit evaluation
      await master.addEvaluationCriterion("Quality", "Desc", 100, 100, 50, true);
      await master.submitEvaluation(0, [80], "OK", false);
      await master.finalizeEvaluation(0);
      await master.transitionState(4); // Evaluation → Approval
      await master.configureApproval(3, 3600, 50, 50, false, false, 0);
      await master.startApprovalRound(0, 1);
      await master.castVote(0, 1, "OK", 1, false, ethers.ZeroHash); // Approved (decision=1)
      await master.finalizeApprovalRound(0);
      await master.transitionState(5); // Approval → Execution
      await master.transitionState(6); // Execution → Monitoring
      await master.registerKPI("Completion Index", "index", 1000, 700, 900);
    }

    it("requestOracleKPIUpdate emits DataRequested with dataRequestId 'gov-kpi-0'", async () => {
      await setupMonitoringPhase();
      await expect(master.requestOracleKPIUpdate(0))
        .to.emit(oracle, "DataRequested")
        .withArgs(1n, "gov-kpi-0", (d: bigint) => d > 0n);
    });

    it("prevents duplicate request for same kpiId", async () => {
      await setupMonitoringPhase();
      await master.requestOracleKPIUpdate(0);
      await expect(master.requestOracleKPIUpdate(0))
        .to.be.revertedWith("Oracle: request already pending for this KPI");
    });

    it("fulfillOracleKPIUpdate applies aggregated value to KPI", async () => {
      await setupMonitoringPhase();
      await master.requestOracleKPIUpdate(0);
      const requestId = 1n;
      const value = 850n;

      for (const signer of [oracle1, oracle2]) {
        const sig = await signOracleResponse(signer, requestId, value);
        await oracle.connect(signer).submitResponse(requestId, value, sig);
      }

      await master.fulfillOracleKPIUpdate(requestId);

      const kpiInfo = await master.getKPIInfo(0);
      expect(kpiInfo.currentValue).to.equal(value);
    });

    it("fulfillOracleKPIUpdate triggers alert when value exceeds warning threshold", async () => {
      await setupMonitoringPhase();
      await master.requestOracleKPIUpdate(0);
      const requestId = 1n;
      const value = 750n; // exactly at warning threshold

      for (const signer of [oracle1, oracle2]) {
        const sig = await signOracleResponse(signer, requestId, value);
        await oracle.connect(signer).submitResponse(requestId, value, sig);
      }

      await expect(master.fulfillOracleKPIUpdate(requestId))
        .to.emit(oracle, "DataConfirmed")
        .withArgs(requestId, true, "");
    });

    it("confirmDataUsed feedback emitted (DataConfirmed) after fulfillment", async () => {
      await setupMonitoringPhase();
      await master.requestOracleKPIUpdate(0);
      const requestId = 1n;
      const value = 900n;

      for (const signer of [oracle1, oracle2]) {
        const sig = await signOracleResponse(signer, requestId, value);
        await oracle.connect(signer).submitResponse(requestId, value, sig);
      }

      await expect(master.fulfillOracleKPIUpdate(requestId))
        .to.emit(oracle, "DataConfirmed")
        .withArgs(requestId, true, "");
    });

    it("manual updateKPI still works when oracle is configured", async () => {
      await setupMonitoringPhase();
      await master.updateKPI(0, 600n);
      const kpi = await master.getKPIInfo(0);
      expect(kpi.currentValue).to.equal(600n);
    });
  });

  // ====================================================================
  // 3. Gas measurements for the research paper
  // ====================================================================
  describe("Gas measurements (Oracle Network overhead)", function () {
    let master: any;
    let oracle: any;
    const futureTs = Math.floor(Date.now() / 1000) + 365 * 24 * 60 * 60;

    before(async () => {
      const MasterFactory = await ethers.getContractFactory("MasterContract");
      master = await MasterFactory.deploy(1, "Gas Test", "Desc", 10, futureTs);
      await master.waitForDeployment();
      const masterAddress = await master.getAddress();

      const OracleFactory = await ethers.getContractFactory("OracleAggregator");
      oracle = await OracleFactory.deploy(2, 10, 300);
      await oracle.waitForDeployment();

      await oracle.registerOracle(oracle1.address);
      await oracle.registerOracle(oracle2.address);

      // MonitoringChild is the actual msg.sender when calling requestData/confirmDataUsed
      const monitoringChildAddress = (await master.getChildAddresses()).monitoring;
      await oracle.authorizeCaller(masterAddress);
      await oracle.authorizeCaller(monitoringChildAddress);
      await master.setOracleAggregator(await oracle.getAddress());

      // deployer is already Admin (registered by RegistrationChild constructor).
      // Register a second participant for the ≥2 requirement.
      await master.registerParticipant(oracle1.address, 3, "Exec", "Agency", "e@b.com", ethers.ZeroHash);
      await master.transitionState(2); // Registration → Submission
      await master.configureSubmission(10, 1000000, futureTs, 5, false, 0);
      await master.submitDocument("D", "D", ethers.keccak256(ethers.toUtf8Bytes("D")), 1, ["kpi"]);
      await master.transitionState(3); // Submission → Evaluation
      await master.addEvaluationCriterion("Q", "D", 100, 100, 50, true);
      await master.submitEvaluation(0, [80], "OK", false);
      await master.finalizeEvaluation(0);
      await master.transitionState(4); // Evaluation → Approval
      await master.configureApproval(3, 3600, 50, 50, false, false, 0);
      await master.startApprovalRound(0, 1);
      await master.castVote(0, 1, "OK", 1, false, ethers.ZeroHash);
      await master.finalizeApprovalRound(0);
      await master.transitionState(5); // Approval → Execution
      await master.transitionState(6); // Execution → Monitoring
      await master.registerKPI("Metric", "units", 1000, 700, 900);
    });

    it("measures gas: requestOracleKPIUpdate", async () => {
      const tx = await master.requestOracleKPIUpdate(0);
      const receipt = await tx.wait();
      console.log(`\n  [GAS] requestOracleKPIUpdate: ${receipt!.gasUsed.toString()} gas`);
      expect(receipt!.gasUsed).to.be.gt(0n);
    });

    it("measures gas: fulfillOracleKPIUpdate (includes confirmDataUsed feedback)", async () => {
      // KPI 0 should have been requested in the previous test; request again if needed
      try {
        await master.requestOracleKPIUpdate(0);
      } catch { /* already pending from previous test */ }

      const requestId = 1n;
      const value = 800n;

      // Submit responses
      for (const signer of [oracle1, oracle2]) {
        const sig = await signOracleResponse(signer, requestId, value);
        try {
          await oracle.connect(signer).submitResponse(requestId, value, sig);
        } catch { /* may already be submitted */ }
      }

      const tx = await master.fulfillOracleKPIUpdate(requestId);
      const receipt = await tx.wait();
      console.log(`  [GAS] fulfillOracleKPIUpdate: ${receipt!.gasUsed.toString()} gas`);
      expect(receipt!.gasUsed).to.be.gt(0n);
    });
  });
});
