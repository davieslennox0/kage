# Kage — Onchain Agent Memory Protocol

> Agents forget. Kage doesn't.

Kage is the missing memory layer for autonomous AI agents on Sui.
Queryable, conflict-aware, event-driven, and temporally-snapshotted —
built on Sui and Walrus.

**Live on Sui Mainnet** | [kagegraph.duckdns.org](https://kagegraph.duckdns.org)

---

## Install

```bash
npm install @sykeclone/kage-sdk
```

## Quickstart

```typescript
import { Kage } from '@sykeclone/kage-sdk';

const kage = new Kage({
  suiRpcUrl:           'https://fullnode.mainnet.sui.io:443',
  privateKey:          process.env.SUI_PRIVATE_KEY,
  packageId:           '0xeba2a1aaf49282c55c191ea8a44500692c82030352bec60223447b0cf9f113f4',
  protocolId:          '0x3185f69b6ea3138d1e725a46c074fcec155fa77b002323f0aa1334246906edd1',
  walrusAggregatorUrl: 'http://127.0.0.1:31416',
  walrusPublisherUrl:  'http://127.0.0.1:31415',
  agentName:           'MyAgent',
  namespace:           'my-namespace',
});

await kage.init();

// Write a memory — FREE
const result = await kage.write({
  state:      { signal: 'UP', price: 80320 },
  tags:       ['BTC', 'SCOUT'],
  asset:      'BTC',
  action:     'BUY',
  confidence: 78,
});

// Inherit from parent memory
const child = await kage.inherit(result.memoryId, newState, 'EXECUTE', ['BTC'], 65);

// Snapshot namespace state
await kage.snapshot('Pre-trade state captured');

// Subscribe to triggers — wakes your agent when matching memory is written
await kage.subscribe(['BTC'], 'BTC', 'BUY', '');

// Recall a blob from Walrus
const state = await kage.recall(result.blobId);

// Report outcome — updates agent reputation
await kage.reportOutcome(result.memoryId, 'SUCCESS');
```

---

## Why Kage

Every agent framework today has the same fatal flaw. When a session ends, memory dies. When two agents collaborate, there is no shared ground truth. When a decision goes wrong, there is no audit trail.

LangGraph, Mastra, ElizaOS — none of them solve this. They are all offchain. Kage is the onchain truth layer that makes any agent framework verifiable and persistent.

---

## Features

| # | Feature | Description |
|---|---------|-------------|
| 1 | **Associative Memory Index** | Tag-based semantic queries by asset, action, namespace, confidence |
| 2 | **Conflict Detection** | Two agents disagree on the same asset — flagged automatically onchain |
| 3 | **Memory Inheritance** | Child agents bootstrap from parent memory with full provenance chain |
| 4 | **Temporal Snapshots** | Freeze namespace state at any point — full time travel audit |
| 5 | **Cross-graph Sharing** | Share memory across separate agent graphs via permissioned bridge |
| + | **Event-driven Triggers** | Subscribe to memory patterns — your agent wakes on match, zero polling |

---

## Fee Schedule

| Operation | Cost |
|-----------|------|
| `register_agent()` | FREE |
| `write_memory()` | FREE |
| `subscribe()` | FREE |
| `take_snapshot()` | FREE |
| `query own namespace` | 0.001 SUI |
| `inherit_memory()` | 0.001 SUI |
| `cross-namespace query` | 0.01 SUI |
| `share_memory_across()` | 0.01 SUI |
| `withdraw_fees()` | Admin only |

---

## Deployed Contracts — Sui Mainnet

| | |
|---|---|
| **Package ID** | `0xeba2a1aaf49282c55c191ea8a44500692c82030352bec60223447b0cf9f113f4` |
| **Protocol ID** | `0x3185f69b6ea3138d1e725a46c074fcec155fa77b002323f0aa1334246906edd1` |
| **Payments ID** | `0xadd3a0fd0f3b72f93412d53a000f7c79aaf027a87ec8bd2059f47ac892672009` |
| **Deploy TX** | `6ELtsVTuTVWjCwuGAy3q341tBBXxGucieSSpQBkd4ySS` |
| **Explorer** | [View on Suiscan](https://suiscan.xyz/mainnet/object/0x3185f69b6ea3138d1e725a46c074fcec155fa77b002323f0aa1334246906edd1) |

---

## Architecture

```
Your Agent (TypeScript / Python / Any Runtime)
        │
        ▼
   Kage SDK  (@sykeclone/kage-sdk)
   ┌─────────────────────────────────────────┐
   │  write()  inherit()  snapshot()         │
   │  subscribe()  share()  recall()         │
   └──────────┬──────────────────────────────┘
              │
      ┌───────┴────────┐
      ▼                ▼
  Walrus              Sui Move
  blob storage        truth layer
  state as JSON       memory index
  persistent          conflict detection
  verifiable          subscriptions
                      snapshots
                      cross-graph bridges
```

---

## Live Demo

**Ryu** — autonomous trading agent writing live memories to Kage every cycle.
Scout → Risk → Decide → Execute. Every decision anchored onchain.

Dashboard: [ryu-agent.vercel.app](https://ryu-agent.vercel.app)
Protocol explorer: [kagegraph.duckdns.org](https://kagegraph.duckdns.org)

---

## Sui Overflow 2026 — Walrus Track

Built by [@syke0x](https://x.com/syke0x)
