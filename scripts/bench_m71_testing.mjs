#!/usr/bin/env node
/**
 * M7.1 Production Native Testing Benchmark
 * Measures fresh-process initialization, test execution, and total suite overhead
 * for 1, 10, and 50 tests using `racket -S <repoRoot> -l mdl/test-protocol`.
 */
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..');

function encodeFrame(obj) {
  const body = Buffer.from(JSON.stringify(obj), 'utf8');
  const header = Buffer.from(`Content-Length: ${body.length}\r\n\r\n`, 'utf8');
  return Buffer.concat([header, body]);
}

function runProtocol(reqObj) {
  return new Promise((resolve, reject) => {
    const start = performance.now();
    const child = spawn('racket', ['-S', repoRoot, '-l', 'mdl/test-protocol'], {
      stdio: ['pipe', 'pipe', 'pipe'],
    });
    let buf = Buffer.alloc(0);
    const frames = [];
    let stderr = '';
    child.stdout.on('data', (chunk) => {
      buf = Buffer.concat([buf, chunk]);
      while (true) {
        const sep = buf.indexOf('\r\n\r\n');
        if (sep === -1) break;
        const header = buf.slice(0, sep).toString('utf8');
        const m = /^Content-Length:\s*(\d+)\s*$/m.exec(header);
        if (!m) {
          reject(new Error(`Invalid header: ${header}`));
          return;
        }
        const len = Number(m[1]);
        const end = sep + 4 + len;
        if (buf.length < end) break;
        const body = buf.slice(sep + 4, end).toString('utf8');
        buf = buf.slice(end);
        frames.push(JSON.parse(body));
      }
    });
    child.stderr.on('data', (d) => {
      stderr += d.toString('utf8');
    });
    child.on('error', reject);
    child.on('close', (code) => {
      const totalMs = performance.now() - start;
      resolve({ code, frames, stderr, totalMs });
    });
    child.stdin.write(encodeFrame(reqObj));
    child.stdin.end();
  });
}

function stats(values) {
  const sorted = [...values].sort((a, b) => a - b);
  const n = sorted.length;
  const pick = (p) => sorted[Math.min(n - 1, Math.floor(p * n))];
  return {
    count: n,
    min: Number(sorted[0].toFixed(2)),
    median: Number(pick(0.5).toFixed(2)),
    p95: Number(pick(0.95).toFixed(2)),
    max: Number(sorted[n - 1].toFixed(2)),
  };
}

async function benchSuite(count) {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), `mdl-m71-bench-${count}-`));
  try {
    const entry = path.join(tmp, 'suite.mdl');
    const lines = ['#lang mdl'];
    for (let i = 0; i < count; i++) {
      lines.push(`<DEFINE T-${i} () <TEST-ASSERT-EQ ${i} ${i}>>`);
      lines.push(`<TEST-REGISTER "test-${i}" ,T-${i}>`);
    }
    fs.writeFileSync(entry, lines.join('\n') + '\n', 'utf8');

    const disc = await runProtocol({
      requestId: `disc-${count}`,
      op: 'listTests',
      rootDir: tmp,
      entryFile: entry,
    });
    const inv = disc.frames.find((f) => f.event === 'testInventory');
    if (!inv || !Array.isArray(inv.tests) || inv.tests.length !== count) {
      throw new Error(`Discovery mismatch for count=${count}: ${JSON.stringify(disc)}`);
    }

    const suiteStart = performance.now();
    const initDurations = [];
    const bodyDurations = [];
    const wallDurations = [];
    for (let i = 0; i < count; i++) {
      const res = await runProtocol({
        requestId: `run-${count}-${i}`,
        op: 'runTest',
        rootDir: tmp,
        entryFile: entry,
        testName: `test-${i}`,
      });
      const tr = res.frames.find((f) => f.event === 'testResult');
      if (!tr || tr.status !== 'passed') {
        throw new Error(`Test ${i} failed: ${JSON.stringify(res)}`);
      }
      initDurations.push(tr.initDurationMs);
      bodyDurations.push(tr.durationMs);
      wallDurations.push(res.totalMs);
    }
    const suiteWallMs = Number((performance.now() - suiteStart).toFixed(2));
    return {
      tests: count,
      discoverWallMs: Number(disc.totalMs.toFixed(2)),
      suiteWallMs,
      initDurationMs: stats(initDurations),
      bodyDurationMs: stats(bodyDurations),
      perTestWallMs: stats(wallDurations),
    };
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

const results = [];
for (const n of [1, 10, 50]) {
  results.push(await benchSuite(n));
}
console.log(JSON.stringify({ benchmark: 'm7.1-native-testing', results }, null, 2));
