import { SuiClient }       from '@mysten/sui/client';
import { Ed25519Keypair }  from '@mysten/sui/keypairs/ed25519';
import { Transaction }     from '@mysten/sui/transactions';
import {
  WriteResult, InheritResult, SnapshotResult, QueryResult,
} from './types/index.js';

export class KageSuiClient {
  private client:    SuiClient;
  private keypair:   Ed25519Keypair;
  private packageId: string;

  constructor(rpcUrl: string, privateKey: string, packageId: string) {
    this.client    = new SuiClient({ url: rpcUrl });
    this.keypair   = Ed25519Keypair.fromSecretKey(privateKey);
    this.packageId = packageId;
  }

  get address(): string { return this.keypair.getPublicKey().toSuiAddress(); }

  async registerAgent(protocolId: string, name: string, namespace: string): Promise<string> {
    const tx = new Transaction();
    tx.moveCall({
      target: `${this.packageId}::kage::register_agent`,
      arguments: [
        tx.object(protocolId),
        tx.pure.vector('u8', enc(name)),
        tx.pure.vector('u8', enc(namespace)),
      ],
    });
    return this.exec(tx);
  }

  async writeMemory(
    protocolId: string,
    blobId: string,
    blobHash: string,
    tags: string[],
    asset: string,
    action: string,
    confidence: number,
    ttlEpochs: number,
    namespace: string,
  ): Promise<{ txDigest: string; memoryId: number }> {
    const tx = new Transaction();
    tx.moveCall({
      target: `${this.packageId}::kage::write_memory`,
      arguments: [
        tx.object(protocolId),
        tx.pure.vector('u8', enc(blobId)),
        tx.pure.vector('u8', hexToBytes(blobHash)),
        tx.pure.vector('vector<u8>', tags.map(enc)),
        tx.pure.vector('u8', enc(asset)),
        tx.pure.vector('u8', enc(action)),
        tx.pure.u64(confidence),
        tx.pure.u64(ttlEpochs),
        tx.pure.vector('u8', enc(namespace)),
      ],
    });
    const digest = await this.exec(tx);
    const state  = await this.getProtocolState(protocolId);
    return { txDigest: digest, memoryId: state.totalMemories - 1 };
  }

  async inheritMemory(
    protocolId: string,
    parentId: number,
    blobId: string,
    blobHash: string,
    tags: string[],
    action: string,
    confidence: number,
    ttlEpochs: number,
  ): Promise<{ txDigest: string; childId: number }> {
    const tx = new Transaction();
    tx.moveCall({
      target: `${this.packageId}::kage::inherit_memory`,
      arguments: [
        tx.object(protocolId),
        tx.pure.u64(parentId),
        tx.pure.vector('u8', enc(blobId)),
        tx.pure.vector('u8', hexToBytes(blobHash)),
        tx.pure.vector('vector<u8>', tags.map(enc)),
        tx.pure.vector('u8', enc(action)),
        tx.pure.u64(confidence),
        tx.pure.u64(ttlEpochs),
      ],
    });
    const digest = await this.exec(tx);
    const state  = await this.getProtocolState(protocolId);
    return { txDigest: digest, childId: state.totalMemories - 1 };
  }

  async takeSnapshot(protocolId: string, namespace: string, description: string): Promise<string> {
    const tx = new Transaction();
    tx.moveCall({
      target: `${this.packageId}::kage::take_snapshot`,
      arguments: [
        tx.object(protocolId),
        tx.pure.vector('u8', enc(namespace)),
        tx.pure.vector('u8', enc(description)),
      ],
    });
    return this.exec(tx);
  }

  async createBridge(protocolAId: string, protocolBId: string, sharedNamespace: string): Promise<string> {
    const tx = new Transaction();
    tx.moveCall({
      target: `${this.packageId}::kage::create_bridge`,
      arguments: [
        tx.object(protocolAId),
        tx.object(protocolBId),
        tx.pure.vector('u8', enc(sharedNamespace)),
      ],
    });
    return this.exec(tx);
  }

  async shareMemoryAcross(
    bridgeId: string,
    sourceProtocolId: string,
    targetProtocolId: string,
    memoryId: number,
  ): Promise<string> {
    const tx = new Transaction();
    tx.moveCall({
      target: `${this.packageId}::kage::share_memory_across`,
      arguments: [
        tx.object(bridgeId),
        tx.object(sourceProtocolId),
        tx.object(targetProtocolId),
        tx.pure.u64(memoryId),
      ],
    });
    return this.exec(tx);
  }

  async subscribe(
    protocolId: string,
    watchTags: string[],
    watchAsset: string,
    watchAction: string,
    watchNamespace: string,
  ): Promise<string> {
    const tx = new Transaction();
    tx.moveCall({
      target: `${this.packageId}::kage::subscribe`,
      arguments: [
        tx.object(protocolId),
        tx.pure.vector('vector<u8>', watchTags.map(enc)),
        tx.pure.vector('u8', enc(watchAsset)),
        tx.pure.vector('u8', enc(watchAction)),
        tx.pure.vector('u8', enc(watchNamespace)),
      ],
    });
    return this.exec(tx);
  }

  async recordOutcome(protocolId: string, memoryId: number, outcome: string): Promise<string> {
    const tx = new Transaction();
    tx.moveCall({
      target: `${this.packageId}::kage::record_outcome`,
      arguments: [
        tx.object(protocolId),
        tx.pure.u64(memoryId),
        tx.pure.vector('u8', enc(outcome)),
      ],
    });
    return this.exec(tx);
  }

  async getProtocolState(protocolId: string): Promise<{
    totalMemories: number;
    totalConflicts: number;
    totalSnapshots: number;
    totalSubscriptions: number;
  }> {
    const obj = await this.client.getObject({ id: protocolId, options: { showContent: true } });
    const f   = (obj.data?.content as any)?.fields ?? {};
    return {
      totalMemories:      Number(f.total_memories      ?? 0),
      totalConflicts:     Number(f.total_conflicts      ?? 0),
      totalSnapshots:     Number(f.total_snapshots      ?? 0),
      totalSubscriptions: Number(f.total_subscriptions ?? 0),
    };
  }

  async getBalance(): Promise<string> {
    const coins = await this.client.getCoins({ owner: this.address, coinType: '0x2::sui::SUI' });
    const total = coins.data.reduce((s, c) => s + BigInt(c.balance), 0n);
    return (Number(total) / 1e9).toFixed(4);
  }

  private async exec(tx: Transaction): Promise<string> {
    const result = await this.client.signAndExecuteTransaction({
      transaction: tx,
      signer: this.keypair,
      options: { showEffects: true, showEvents: true },
    });
    if (result.effects?.status?.status !== 'success') {
      throw new Error(`Sui tx failed: ${result.effects?.status?.error ?? 'unknown'}`);
    }
    return result.digest;
  }
}

function enc(s: string): number[] {
  return Array.from(Buffer.from(s, 'utf8'));
}

function hexToBytes(hex: string): number[] {
  return Array.from(Buffer.from(hex, 'hex'));
}
