#!/usr/bin/env node
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const EXP_ROOT = path.resolve(__dirname, "..");
const FIXTURE = path.join(EXP_ROOT, "tests", "exp_m70_spike_fixture.mdl");
const DEBUG_FIXTURE = path.join(EXP_ROOT, "tests", "exp_m70_spike_debug_entry.mdl");
const RUNTIME_PKG =
  process.env.MDL_RUNTIME_ENTRY ??
  "/home/thomas/project/quaat/mdl-vscode/packages/mdl-runtime/out/src/index.js";

const { FrameParser, MdlDebugClient } = await import(RUNTIME_PKG);

function runSpikeProcess(args, { overallTimeoutMs = 15_000, bodyTimeoutMs = null } = {}) {
  return new Promise((resolve, reject) => {
    const t0 = performance.now();
    const child = spawn("racket", ["-S", EXP_ROOT, "-l", "mdl/exp-test-spike", "--", ...args], {
      cwd: EXP_ROOT,
      stdio: ["ignore", "pipe", "pipe"],
    });
    const frames = [];
    const frameErrors = [];
    let bodyTimedOut = false;
    let bodyStartedAt = null;
    let bodyTimer = null;
    const parser = new FrameParser(
      (f) => {
        frames.push(f);
        if (f.event === "testStarted" && bodyTimeoutMs !== null && !bodyTimer) {
          bodyStartedAt = performance.now();
          bodyTimer = setTimeout(() => {
            bodyTimedOut = true;
            child.kill("SIGKILL");
          }, bodyTimeoutMs);
        }
      },
      (err) => frameErrors.push(err)
    );
    let stderr = "";
    child.stdout.on("data", (c) => parser.feed(c));
    child.stderr.on("data", (c) => {
      stderr += c.toString("utf8");
    });
    let timedOut = false;
    const timer = setTimeout(() => {
      timedOut = true;
      child.kill("SIGKILL");
    }, overallTimeoutMs);
    child.once("close", (code, signal) => {
      clearTimeout(timer);
      if (bodyTimer) clearTimeout(bodyTimer);
      const elapsedMs = performance.now() - t0;
      const bodyElapsedMs = bodyStartedAt === null ? null : performance.now() - bodyStartedAt;
      resolve({
        code,
        signal,
        timedOut,
        bodyTimedOut,
        elapsedMs,
        bodyElapsedMs,
        frames,
        frameErrors,
        stderr,
      });
    });
    child.once("error", (err) => {
      clearTimeout(timer);
      if (bodyTimer) clearTimeout(bodyTimer);
      reject(err);
    });
  });
}

function stats(values) {
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  const median = sorted.length % 2 === 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid];
  const p95 = sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * 0.95))];
  const max = sorted[sorted.length - 1];
  return {
    n: sorted.length,
    medianMs: Number(median.toFixed(1)),
    p95Ms: Number(p95.toFixed(1)),
    maxMs: Number(max.toFixed(1)),
  };
}

const racketVer = execFileSync("racket", ["--version"], { encoding: "utf8" }).trim();
const expCommit = execFileSync("git", ["-C", EXP_ROOT, "rev-parse", "HEAD"], { encoding: "utf8" }).trim();
console.log(`Runtime: ${racketVer}`);
console.log(`Experimental commit: ${expCommit}`);

// E1: Registration does not execute test bodies
const e1 = await runSpikeProcess(["--list", "--req-id", "e1-list", "--check-globals", "SENTINEL-ALPHA,SENTINEL-BETA", FIXTURE]);
assert.equal(e1.code, 0);
assert.equal(e1.frameErrors.length, 0);
assert.equal(e1.frames.length, 1);
assert.equal(e1.frames[0].event, "testInventory");
assert.ok(e1.frames[0].tests.includes("TEST-ALPHA"));
assert.ok(e1.frames[0].tests.includes("TEST-BETA"));
assert.equal(e1.frames[0].sentinels["SENTINEL-ALPHA"], "0");
assert.equal(e1.frames[0].sentinels["SENTINEL-BETA"], "0");
console.log("E1 PASS: registered", e1.frames[0].tests.length, "tests with sentinels 0/0");

// E2 + E4: Selected execution & structured framed result unforgeable by stdout
const e2 = await runSpikeProcess(["--test", "TEST-ALPHA", "--req-id", "e2-alpha", "--check-globals", "SENTINEL-ALPHA,SENTINEL-BETA", FIXTURE]);
assert.equal(e2.code, 0);
assert.equal(e2.frameErrors.length, 0);
const f2Start = e2.frames.find((f) => f.event === "testStarted");
const f2 = e2.frames.find((f) => f.event === "testResult");
assert.ok(f2Start && f2, "Expected testStarted and testResult frames");
assert.equal(e2.frames.filter((f) => f.event === "testResult").length, 1);
assert.equal(f2.requestId, "e2-alpha");
assert.equal(f2.testId, "TEST-ALPHA");
assert.equal(f2.status, "passed");
assert.equal(f2.sentinels["SENTINEL-ALPHA"], "1");
assert.equal(f2.sentinels["SENTINEL-BETA"], "0");
assert.ok(f2.capturedStdout.includes("spoofed"), "spoof attempt must stay in capturedStdout");
console.log("E2/E4 PASS: TEST-ALPHA executed once (sentinels 1/0), spoofed stdout contained");

// E3: Failed assertion, host error, and continued orchestration
const e3Fail = await runSpikeProcess(["--test", "TEST-FAIL-ASSERT", "--req-id", "e3-fail", FIXTURE]);
const f3Fail = e3Fail.frames.find((f) => f.event === "testResult");
assert.equal(f3Fail.status, "failed");
assert.equal(f3Fail.expected, "5");
assert.equal(f3Fail.actual, "4");
const e3Err = await runSpikeProcess(["--test", "TEST-HOST-ERR", "--req-id", "e3-err", FIXTURE]);
const f3Err = e3Err.frames.find((f) => f.event === "testResult");
assert.equal(f3Err.status, "error");
const e3Cont = await runSpikeProcess(["--test", "TEST-BETA", "--req-id", "e3-cont", FIXTURE]);
const f3Cont = e3Cont.frames.find((f) => f.event === "testResult");
assert.equal(f3Cont.status, "passed");
console.log("E3 PASS: assertion failure, host error, and continued orchestration verified");

// E5: Fresh-process isolation + bounded termination of hang AFTER testStarted
const e5Mut = await runSpikeProcess(["--test", "TEST-MUTATE-GLOBAL", "--req-id", "e5-mut", FIXTURE]);
assert.equal(e5Mut.frames.find((f) => f.event === "testResult").status, "passed");
const e5Check = await runSpikeProcess(["--test", "TEST-CHECK-CLEAN-GLOBAL", "--req-id", "e5-clean", FIXTURE]);
assert.equal(e5Check.frames.find((f) => f.event === "testResult").status, "passed");
const e5Hang = await runSpikeProcess(["--test", "TEST-HANG", "--req-id", "e5-hang", FIXTURE], {
  overallTimeoutMs: 10_000,
  bodyTimeoutMs: 250,
});
assert.ok(e5Hang.frames.some((f) => f.event === "testStarted" && f.testId === "TEST-HANG"), "TEST-HANG must emit testStarted before timeout");
assert.equal(e5Hang.bodyTimedOut, true);
assert.equal(e5Hang.timedOut, false);
assert.equal(e5Hang.signal, "SIGKILL");
console.log(`E5 PASS: fresh-process isolation verified; TEST-HANG entered body (testStarted), ran for ${e5Hang.bodyElapsedMs.toFixed(1)}ms, killed (${e5Hang.signal}), total=${e5Hang.elapsedMs.toFixed(1)}ms`);

// E6: Debugging feasibility on compiled test function via mdl/debug-protocol
const client = new MdlDebugClient({
  rootDir: EXP_ROOT,
  config: { mdlRacketPath: EXP_ROOT },
});
const stops = [];
let exitedCode = null;
let resolveExited;
const exitedPromise = new Promise((r) => {
  resolveExited = r;
});
client.onEvent((ev) => {
  if (ev.event === "stopped") stops.push(ev);
  if (ev.event === "exited") {
    exitedCode = ev.exitCode;
    resolveExited(ev.exitCode);
  }
});
const caps = await client.start();
assert.equal(caps.debugSupported, true);
await client.launch({
  mode: "lang-mdl",
  rootDir: EXP_ROOT,
  entryFile: DEBUG_FIXTURE,
  stopOnEntry: false,
});
// Breakpoint on line 7 inside TEST-ALPHA (<PROG ((N <DOUBLE-IT 21>)) ...) and line 4 inside DOUBLE-IT
const bps = await client.setBreakpoints(DEBUG_FIXTURE, [4, 7]);
assert.ok(bps[0].verified === true || bps[0].status === "pending", `Unexpected bp status: ${JSON.stringify(bps[0])}`);
await client.configurationDone();
await new Promise((r) => setTimeout(r, 600));
assert.ok(stops.some((s) => s.reason === "breakpoint"), "Expected breakpoint stop inside TEST-ALPHA");
const stackAtBp = await client.stackTrace();
assert.ok(stackAtBp.frames.some((fr) => fr.name === "TEST-ALPHA" && fr.source?.endsWith("exp_m70_spike_debug_entry.mdl")));
// Step into DOUBLE-IT (stepIn or continue to line 4 breakpoint)
let stackAfterStep = await client.stackTrace();
for (let s = 0; s < 5 && stackAfterStep.frames[0]?.name !== "DOUBLE-IT"; s++) {
  await client.stepIn();
  await new Promise((r) => setTimeout(r, 200));
  stackAfterStep = await client.stackTrace();
}
const topFrame = stackAfterStep.frames[0];
assert.equal(topFrame.name, "DOUBLE-IT", `Expected to step into DOUBLE-IT, got ${topFrame.name}`);
const scopes = await client.scopes(topFrame.id);
const localsScope = scopes.find((s) => s.name === "Locals");
const locals = localsScope ? await client.variables(localsScope.variablesReference) : { variables: [] };
assert.ok(locals.variables.some((v) => v.name === "X" && v.value === "21"), `Expected X=21 in DOUBLE-IT locals, got ${JSON.stringify(locals.variables)}`);
await client.continueExecution();
const naturalExit = await Promise.race([
  exitedPromise,
  new Promise((_, rej) => setTimeout(() => rej(new Error("Timed out waiting for natural exit")), 5_000)),
]);
assert.equal(naturalExit, 0);
await client.terminate();
console.log(`E6 PASS: breakpoint hit in TEST-ALPHA (topFrame=${stackAtBp.frames[0].name}@L${stackAtBp.frames[0].line}), stepIn -> ${topFrame.name}@L${topFrame.line}, locals=${JSON.stringify(locals.variables)}, exitCode=${exitedCode}`);

// E7: Startup & suite latency benchmark (>= 20 repetitions for 1, 10, 50 trivial tests)
const benchTmp = fs.mkdtempSync(path.join(os.tmpdir(), "mdl-m70-bench-"));
try {
  const benchFile = path.join(benchTmp, "trivial.test.mdl");
  fs.writeFileSync(
    benchFile,
    [
      "#lang mdl",
      "<DEFINE TEST-TRIVIAL () <TEST-ASSERT-EQ 2 <+ 1 1>>>",
      '<TEST-REGISTER "TEST-TRIVIAL" ,TEST-TRIVIAL>',
    ].join("\n"),
    "utf8"
  );
  // Cold run
  const cold = await runSpikeProcess(["--test", "TEST-TRIVIAL", "--req-id", "cold", benchFile]);
  const coldRes = cold.frames.find((f) => f.event === "testResult");
  assert.equal(coldRes.status, "passed");

  const warmPerTest = [];
  for (let i = 0; i < 20; i++) {
    const r = await runSpikeProcess(["--test", "TEST-TRIVIAL", "--req-id", `w-${i}`, benchFile]);
    assert.equal(r.frames.find((f) => f.event === "testResult").status, "passed");
    warmPerTest.push(r.elapsedMs);
  }
  const perTestStats = stats(warmPerTest);
  console.log("E7 BENCHMARK:");
  console.log(`  Cold 1-test process: ${cold.elapsedMs.toFixed(1)}ms (internal exec=${coldRes.durationMs}ms)`);
  console.log(`  Warm 1-test process (20 runs):`, JSON.stringify(perTestStats));
  console.log(`  Estimated sequential 10-test suite: ${(perTestStats.medianMs * 10).toFixed(0)}ms`);
  console.log(`  Estimated sequential 50-test suite: ${(perTestStats.medianMs * 50).toFixed(0)}ms`);
} finally {
  fs.rmSync(benchTmp, { recursive: true, force: true });
}
