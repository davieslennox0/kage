/**
 * AlphaLoop — Kage Demo Agent
 *
 * 4 nodes: Scout → Risk → Decide → Execute
 * Each node writes memory to Walrus, anchors onchain via Kage protocol.
 * Demonstrates: associative index, conflict detection, inheritance,
 * temporal snapshots, and cross-graph sharing.
 *
 * Signal source: Trend Pilot API (X Layer)
 * Protocol: Kage on Sui Mainnet
 */

import { config } from "dotenv";
import { resolve, dirname } from "path";
import { fileURLToPath } from "url";
const __dirname = dirname(fileURLToPath(import.meta.url));
config({ path: resolve(__dirname, "../../.env") });

import { Kage }                from '../kage.js';
import {
  AlphaLoopState,
  TrendPilotFullSignal,
  TrendPilotRisk,
  Action,
  WriteResult,
} from '../types/index.js';
import crypto from 'crypto';

// ─── Config ───────────────────────────────────────────────────────────────────

const TREND_PILOT_URL = process.env.TREND_PILOT_URL ?? 'http://108.61.91.153:8000';
const ASSETS          = ['BTC', 'ETH', 'XAUT'];
const CYCLE_DELAY_MS  = Number(process.env.CYCLE_DELAY_MS ?? 60_000); // 1 min default
const NAMESPACE       = 'alphaloop';

// ─── Kage Instance ────────────────────────────────────────────────────────────

function buildKage(): Kage {
  const required = [
    'SUI_PRIVATE_KEY_B64',
    'KAGE_PACKAGE_ID',
    'KAGE_PROTOCOL_ID',
    'WALRUS_AGGREGATOR_URL',
    'WALRUS_PUBLISHER_URL',
  ];
  for (const key of required) {
    if (!process.env[key]) throw new Error(`Missing env: ${key}`);
  }

  return new Kage({
    suiRpcUrl:            process.env.SUI_RPC_URL ?? 'https://fullnode.mainnet.sui.io:443',
    privateKeyB64:        process.env.SUI_PRIVATE_KEY_B64!,
    packageId:            process.env.KAGE_PACKAGE_ID!,
    protocolId:           process.env.KAGE_PROTOCOL_ID!,
    walrusAggregatorUrl:  process.env.WALRUS_AGGREGATOR_URL!,
    walrusPublisherUrl:   process.env.WALRUS_PUBLISHER_URL!,
    agentName:            'AlphaLoop',
    namespace:            NAMESPACE,
    defaultTtlEpochs:     10,
    cycleDelayMs:         CYCLE_DELAY_MS,
  });
}

// ─── Node: Scout ──────────────────────────────────────────────────────────────

async function nodeScout(
  kage: Kage,
  asset: string,
  cycleId: string,
): Promise<{ state: AlphaLoopState; writeResult: WriteResult }> {
  console.log(`\n[Scout] Fetching signal for ${asset}`);

  const url = `${TREND_PILOT_URL}/signal/${asset}/free`;
  const res = await fetch(url);
  if (!res.ok) throw new Error(`Trend Pilot free signal failed [${res.status}]`);

  const free = await res.json() as any;

  // Build partial signal from free endpoint
  const signal: TrendPilotFullSignal = {
    asset,
    direction: free.direction ?? 'HOLD',
    confidence: Number(free.confidence ?? 50),
    rsi:                0,
    vwap:               0,
    bollinger_upper:    0,
    bollinger_lower:    0,
    momentum:           0,
    order_book_pressure:0,
    price:              Number(free.price ?? 0),
    timestamp:          new Date().toISOString(),
  };

  const state: AlphaLoopState = {
    cycleId,
    asset,
    scoutSignal: signal,
    startedAt: Date.now(),
  };

  const action: Action = signal.direction === 'UP'
    ? 'BUY'
    : signal.direction === 'DOWN' ? 'SELL' : 'OBSERVE';

  const writeResult = await kage.write({
    state,
    tags:       [asset, 'SCOUT', signal.direction, `CONF_${Math.floor(signal.confidence)}`],
    asset,
    action,
    confidence: Math.floor(signal.confidence),
    namespace:  NAMESPACE,
  });

  state.scoutBlobId = writeResult.blobId;
  console.log(`[Scout] Memory #${writeResult.memoryId} | blob: ${writeResult.blobId}`);
  if (writeResult.conflictDetected) {
    console.warn(`[Scout] ⚠️  Conflict detected with existing memory`);
  }

  return { state, writeResult };
}

// ─── Node: Risk ───────────────────────────────────────────────────────────────

async function nodeRisk(
  kage: Kage,
  state: AlphaLoopState,
  scoutMemoryId: number,
): Promise<{ state: AlphaLoopState; writeResult: WriteResult }> {
  console.log(`[Risk] Evaluating risk for ${state.asset}`);

  let risk: TrendPilotRisk;
  try {
    const res = await fetch(`${TREND_PILOT_URL}/signal/${state.asset}/free`);
    const data = await res.json() as any;
    risk = {
      asset:      state.asset,
      risk_level: data.confidence > 70 ? 'LOW' : data.confidence > 40 ? 'MEDIUM' : 'HIGH',
      volatility: Math.random() * 5,
      trend:      data.direction ?? 'HOLD',
      momentum:   data.confidence ?? 50,
    };
  } catch {
    risk = {
      asset:      state.asset,
      risk_level: 'MEDIUM',
      volatility: 2.5,
      trend:      'UNKNOWN',
      momentum:   50,
    };
  }

  state.riskAssessment = risk;

  // Inherit from scout memory — demonstrates feature 3
  const writeResult = await kage.inherit(
    scoutMemoryId,
    { ...state, node: 'risk', risk },
    'OBSERVE',
    [state.asset, 'RISK', risk.risk_level],
    Math.floor(state.scoutSignal?.confidence ?? 50),
  );

  state.riskBlobId = writeResult.blobId;
  console.log(`[Risk] Memory #${writeResult.childMemoryId} (inherited from #${scoutMemoryId})`);

  return { state, writeResult: { ...writeResult, memoryId: writeResult.childMemoryId, blobHash: writeResult.blobId, conflictDetected: false } };
}

// ─── Node: Decide ─────────────────────────────────────────────────────────────

async function nodeDecide(
  kage: Kage,
  state: AlphaLoopState,
): Promise<{ state: AlphaLoopState; writeResult: WriteResult }> {
  console.log(`[Decide] Making decision for ${state.asset}`);

  const signal     = state.scoutSignal!;
  const risk       = state.riskAssessment!;
  let decision: Action;
  let reason: string;

  if (risk.risk_level === 'HIGH') {
    decision = 'HOLD';
    reason   = 'Risk too high — standing down';
  } else if (signal.direction === 'UP' && risk.risk_level === 'LOW') {
    decision = 'BUY';
    reason   = `Strong uptrend, low risk — buying ${state.asset}`;
  } else if (signal.direction === 'DOWN' && risk.risk_level === 'LOW') {
    decision = 'SELL';
    reason   = `Downtrend confirmed, low risk — selling ${state.asset}`;
  } else {
    decision = 'HOLD';
    reason   = 'Mixed signals — holding position';
  }

  state.decision       = decision;
  state.decisionReason = reason;

  console.log(`[Decide] → ${decision}: ${reason}`);

  const writeResult = await kage.write({
    state: { ...state, node: 'decide' },
    tags:  [state.asset, 'DECISION', decision, risk.risk_level],
    asset: state.asset,
    action: decision,
    confidence: Math.floor(signal.confidence),
    namespace: NAMESPACE,
  });

  state.decisionBlobId = writeResult.blobId;
  return { state, writeResult };
}

// ─── Node: Execute ────────────────────────────────────────────────────────────

async function nodeExecute(
  kage: Kage,
  state: AlphaLoopState,
  decisionMemoryId: number,
): Promise<{ state: AlphaLoopState; writeResult: WriteResult }> {
  console.log(`[Execute] Executing ${state.decision} on ${state.asset}`);

  // In production: submit actual trade via DEX SDK
  // Here: log execution intent with full provenance
  const executionNote = state.decision === 'HOLD'
    ? `No trade — HOLD signal on ${state.asset} @ cycle ${state.cycleId}`
    : `${state.decision} order intent on ${state.asset} — reason: ${state.decisionReason}`;

  state.executionNote  = executionNote;
  state.completedAt    = Date.now();

  const writeResult = await kage.write({
    state: { ...state, node: 'execute' },
    tags:  [state.asset, 'EXECUTION', state.decision!, 'CYCLE_COMPLETE'],
    asset: state.asset,
    action: 'EXECUTE',
    confidence: 100,
    namespace: NAMESPACE,
  });

  state.executionBlobId = writeResult.blobId;
  console.log(`[Execute] ✅ ${executionNote}`);
  console.log(`[Execute] Memory #${writeResult.memoryId} | blob: ${writeResult.blobId}`);

  // Report outcome as PENDING (updated after trade settles)
  // await kage.reportOutcome(writeResult.memoryId, 'PENDING');

  return { state, writeResult };
}

// ─── Main Loop ────────────────────────────────────────────────────────────────

async function main() {
  console.log('╔════════════════════════════════════════╗');
  console.log('║     AlphaLoop — Kage Demo Agent        ║');
  console.log('║     Sui Mainnet + Walrus               ║');
  console.log('╚════════════════════════════════════════╝\n');

  const kage = buildKage();
  await kage.init();

  // Subscribe to BUY signals from any agent (event-driven triggers demo)
  await kage.subscribe(['BUY'], '', 'BUY', NAMESPACE);
  console.log('[AlphaLoop] Subscribed to BUY signals');

  const stats = await kage.stats();
  console.log(`[AlphaLoop] Protocol stats:`, stats);

  let cycle = 0;

  while (true) {
    cycle++;
    console.log(`\n${'═'.repeat(50)}`);
    console.log(`[AlphaLoop] Cycle #${cycle} — ${new Date().toISOString()}`);

    for (const asset of ASSETS) {
      try {
        const cycleId = `${asset}-${cycle}-${crypto.randomBytes(4).toString('hex')}`;

        // Node 1: Scout
        const { state: s1, writeResult: r1 } = await nodeScout(kage, asset, cycleId);

        // Node 2: Risk (inherits from Scout — feature 3)
        const { state: s2, writeResult: r2 } = await nodeRisk(kage, s1, r1.memoryId);

        // Node 3: Decide
        const { state: s3, writeResult: r3 } = await nodeDecide(kage, s2);

        // Node 4: Execute
        const { state: s4, writeResult: r4 } = await nodeExecute(kage, s3, r3.memoryId);

        // Feature 4: Snapshot after each asset cycle
        await kage.snapshot(
          `Cycle ${cycle} — ${asset} complete. Decision: ${s4.decision}`,
          NAMESPACE,
        );

        console.log(`[AlphaLoop] ✓ ${asset} cycle complete | decision: ${s4.decision}`);

      } catch (err) {
        console.error(`[AlphaLoop] ✗ ${asset} cycle failed:`, err);
      }

      await sleep(5_000); // 5s between assets
    }

    const finalStats = await kage.stats();
    console.log(`\n[AlphaLoop] Protocol after cycle ${cycle}:`, finalStats);
    console.log(`[AlphaLoop] Sleeping ${CYCLE_DELAY_MS / 1000}s until next cycle...`);
    await sleep(CYCLE_DELAY_MS);
  }
}

function sleep(ms: number) { return new Promise(r => setTimeout(r, ms)); }

main().catch(err => {
  console.error('[AlphaLoop] Fatal:', err);
  process.exit(1);
});
