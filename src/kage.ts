import { WalrusClient }  from './walrus.js';
import { KageSuiClient } from './sui.js';
import {
  KageConfig, WriteMemoryParams, WriteResult,
  InheritResult, SnapshotResult, Action, Outcome,
} from './types/index.js';

export class Kage {
  private walrus: WalrusClient;
  private sui:    KageSuiClient;
  private config: KageConfig;
  private registered = false;

  constructor(config: KageConfig) {
    this.config = config;
    this.walrus = new WalrusClient(config.walrusAggregatorUrl, config.walrusPublisherUrl);
    this.sui    = new KageSuiClient(config.suiRpcUrl, config.privateKeyB64, config.packageId);
  }

  get address(): string { return this.sui.address; }

  // ─── Bootstrap ──────────────────────────────────────────────────────────────

  async init(): Promise<void> {
    if (this.registered) return;
    console.log(`[Kage] Registering agent ${this.config.agentName} in namespace ${this.config.namespace}`);
    await this.sui.registerAgent(this.config.protocolId, this.config.agentName, this.config.namespace);
    this.registered = true;
    console.log(`[Kage] Agent registered. Address: ${this.address}`);
  }

  // ─── 1. Write Memory ────────────────────────────────────────────────────────

  async write(params: WriteMemoryParams): Promise<WriteResult> {
    const namespace = params.namespace ?? this.config.namespace;
    const ttlEpochs = params.ttlEpochs ?? this.config.defaultTtlEpochs ?? 10;

    // 1. Upload state blob to Walrus
    console.log(`[Kage] Uploading state to Walrus — asset=${params.asset} action=${params.action}`);
    const { blobId, blobHash, size } = await this.walrus.upload(params.state, ttlEpochs);
    console.log(`[Kage] Blob uploaded: ${blobId} (${size}b)`);

    // 2. Wait for blob propagation
    await this.walrus.waitForBlob(blobId);

    // 3. Anchor to Sui with full semantic metadata
    const { txDigest, memoryId } = await this.sui.writeMemory(
      this.config.protocolId,
      blobId,
      blobHash,
      params.tags,
      params.asset,
      params.action,
      params.confidence,
      ttlEpochs,
      namespace,
    );

    console.log(`[Kage] Memory #${memoryId} anchored onchain — tx: ${txDigest}`);

    return {
      memoryId,
      blobId,
      blobHash,
      txDigest,
      conflictDetected: false, // resolved from event in advanced usage
    };
  }

  // ─── 3. Inherit Memory ──────────────────────────────────────────────────────

  async inherit(
    parentMemoryId: number,
    newState: Record<string, unknown>,
    action: Action,
    tags: string[],
    confidence: number,
    ttlEpochs?: number,
  ): Promise<InheritResult> {
    const epochs = ttlEpochs ?? this.config.defaultTtlEpochs ?? 10;

    const { blobId, blobHash } = await this.walrus.upload(newState, epochs);
    await this.walrus.waitForBlob(blobId);

    const { txDigest, childId } = await this.sui.inheritMemory(
      this.config.protocolId,
      parentMemoryId,
      blobId,
      blobHash,
      tags,
      action,
      confidence,
      epochs,
    );

    console.log(`[Kage] Memory #${childId} inherited from #${parentMemoryId} — tx: ${txDigest}`);
    return { childMemoryId: childId, parentMemoryId, blobId, txDigest };
  }

  // ─── 4. Snapshot ────────────────────────────────────────────────────────────

  async snapshot(description: string, namespace?: string): Promise<SnapshotResult> {
    const ns = namespace ?? this.config.namespace;
    const txDigest = await this.sui.takeSnapshot(this.config.protocolId, ns, description);
    const state    = await this.sui.getProtocolState(this.config.protocolId);
    console.log(`[Kage] Snapshot taken — tx: ${txDigest}`);
    return {
      snapshotId: state.totalSnapshots - 1,
      takenAtSequence: state.totalMemories,
      txDigest,
    };
  }

  // ─── 5. Cross-graph Bridge ──────────────────────────────────────────────────

  async createBridge(targetProtocolId: string, sharedNamespace: string): Promise<string> {
    const txDigest = await this.sui.createBridge(
      this.config.protocolId,
      targetProtocolId,
      sharedNamespace,
    );
    console.log(`[Kage] Bridge created to ${targetProtocolId} — namespace: ${sharedNamespace}`);
    return txDigest;
  }

  async shareMemory(bridgeId: string, targetProtocolId: string, memoryId: number): Promise<string> {
    const txDigest = await this.sui.shareMemoryAcross(
      bridgeId,
      this.config.protocolId,
      targetProtocolId,
      memoryId,
    );
    console.log(`[Kage] Memory #${memoryId} shared across bridge ${bridgeId}`);
    return txDigest;
  }

  // ─── Subscriptions ──────────────────────────────────────────────────────────

  async subscribe(
    watchTags: string[],
    watchAsset = '',
    watchAction = '',
    watchNamespace = '',
  ): Promise<string> {
    return this.sui.subscribe(
      this.config.protocolId,
      watchTags,
      watchAsset,
      watchAction,
      watchNamespace,
    );
  }

  // ─── Outcome Feedback ───────────────────────────────────────────────────────

  async reportOutcome(memoryId: number, outcome: Outcome): Promise<string> {
    return this.sui.recordOutcome(this.config.protocolId, memoryId, outcome);
  }

  // ─── Recall (Walrus fetch by blob_id) ───────────────────────────────────────

  async recall(blobId: string): Promise<Record<string, unknown>> {
    return this.walrus.download(blobId);
  }

  async verify(blobId: string, hash: string): Promise<boolean> {
    return this.walrus.verify(blobId, hash);
  }

  // ─── Protocol State ─────────────────────────────────────────────────────────

  async stats() {
    const [state, balance] = await Promise.all([
      this.sui.getProtocolState(this.config.protocolId),
      this.sui.getBalance(),
    ]);
    return { ...state, walletBalance: balance, address: this.address };
  }
}
