// ─── Memory Core ──────────────────────────────────────────────────────────────

export type Action   = 'BUY' | 'SELL' | 'HOLD' | 'OBSERVE' | 'EXECUTE';
export type Outcome  = 'PENDING' | 'SUCCESS' | 'FAILURE' | 'UNKNOWN';
export type RiskLevel = 'LOW' | 'MEDIUM' | 'HIGH';

export interface MemoryEntry {
  id: number;
  agent: string;
  blobId: string;
  blobHash: string;
  tags: string[];
  asset: string;
  action: Action;
  outcome: Outcome;
  confidence: number;     // 0–100
  ttlEpochs: number;
  writtenEpoch: number;
  writtenMs: number;
  conflictFlag: boolean;
  conflictWith?: number;
  weight: number;         // 0–200 reputation-adjusted
  namespace: string;
  inheritedFrom?: number;
  sharedFromGraph?: string;
}

export interface AgentRecord {
  agent: string;
  name: string;
  namespace: string;
  reputation: number;
  totalWrites: number;
  successfulOutcomes: number;
  failedOutcomes: number;
  registeredAtMs: number;
  active: boolean;
}

export interface Snapshot {
  snapshotId: number;
  takenAtSequence: number;
  takenAtMs: number;
  takenBy: string;
  description: string;
  memoryCount: number;
  namespace: string;
  latestBlobId: string;
}

export interface Subscription {
  id: number;
  subscriber: string;
  watchTags: string[];
  watchAsset: string;
  watchAction: string;
  watchNamespace: string;
  active: boolean;
  triggerCount: number;
}

export interface CrossGraphBridge {
  id: string;
  protocolA: string;
  protocolB: string;
  sharedNamespace: string;
  createdBy: string;
  active: boolean;
  totalShared: number;
}

// ─── Walrus ───────────────────────────────────────────────────────────────────

export interface WalrusUploadResult {
  blobId: string;
  blobHash: string;
  size: number;
}

// ─── Kage Runtime ─────────────────────────────────────────────────────────────

export interface KageConfig {
  // Sui
  suiRpcUrl: string;
  privateKeyB64: string;
  packageId: string;
  protocolId: string;
  // Walrus
  walrusAggregatorUrl: string;
  walrusPublisherUrl: string;
  // Agent identity
  agentName: string;
  namespace: string;
  // Runtime
  cycleDelayMs?: number;
  maxCycles?: number;
  defaultTtlEpochs?: number;
}

export interface WriteMemoryParams {
  state: Record<string, unknown>;
  tags: string[];
  asset: string;
  action: Action;
  confidence: number;
  ttlEpochs?: number;
  namespace?: string;
}

export interface QueryParams {
  asset?: string;
  action?: string;
  namespace?: string;
  tags?: string[];
  limit?: number;
  minConfidence?: number;
  excludeConflicted?: boolean;
  excludeExpired?: boolean;
}

export interface QueryResult {
  memoryIds: number[];
  count: number;
  latestBlobId?: string;
}

export interface WriteResult {
  memoryId: number;
  blobId: string;
  blobHash: string;
  txDigest: string;
  conflictDetected: boolean;
}

export interface InheritResult {
  childMemoryId: number;
  parentMemoryId: number;
  blobId: string;
  txDigest: string;
}

export interface SnapshotResult {
  snapshotId: number;
  takenAtSequence: number;
  txDigest: string;
}

// ─── AlphaLoop / TrendPilot ───────────────────────────────────────────────────

export interface TrendPilotFreeSignal {
  asset: string;
  price: number;
  confidence: number;
  timestamp: string;
}

export interface TrendPilotFullSignal {
  asset: string;
  direction: 'UP' | 'DOWN' | 'HOLD';
  confidence: number;
  rsi: number;
  vwap: number;
  bollinger_upper: number;
  bollinger_lower: number;
  momentum: number;
  order_book_pressure: number;
  price: number;
  timestamp: string;
}

export interface TrendPilotRisk {
  asset: string;
  risk_level: RiskLevel;
  volatility: number;
  trend: string;
  momentum: number;
}

export interface AlphaLoopState extends Record<string, unknown> {
  cycleId: string;
  asset: string;
  // Scout
  scoutSignal?: TrendPilotFullSignal;
  scoutBlobId?: string;
  // Risk
  riskAssessment?: TrendPilotRisk;
  riskBlobId?: string;
  // Decision
  decision?: Action;
  decisionReason?: string;
  decisionBlobId?: string;
  // Execution
  executionNote?: string;
  executionBlobId?: string;
  // Meta
  startedAt: number;
  completedAt?: number;
  error?: string;
}
