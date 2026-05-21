import crypto from 'crypto';
import { WalrusUploadResult } from './types/index.js';

export class WalrusClient {
  constructor(
    private aggregatorUrl: string,
    private publisherUrl: string,
  ) {
    this.aggregatorUrl = aggregatorUrl.replace(/\/$/, '');
    this.publisherUrl  = publisherUrl.replace(/\/$/, '');
  }

  async upload(state: Record<string, unknown>, epochs = 10): Promise<WalrusUploadResult> {
    const payload = JSON.stringify({
      ...state,
      _kage: { version: '0.1.0', ts: Date.now() },
    });
    const buf      = Buffer.from(payload, 'utf8');
    const blobHash = crypto.createHash('sha256').update(buf).digest('hex');

    const res = await fetch(`${this.publisherUrl}/v1/blobs?epochs=${epochs}`, {
      method: 'PUT',
      headers: {
        'Content-Type': 'application/octet-stream',
        'Content-Length': String(buf.length),
      },
      body: buf,
    });

    if (!res.ok) {
      const txt = await res.text();
      throw new Error(`Walrus upload [${res.status}]: ${txt}`);
    }

    const data = await res.json() as any;
    const info  = data.newlyCreated?.blobObject ?? data.alreadyCertified?.blobObject;
    if (!info?.blobId) throw new Error(`No blobId in response: ${JSON.stringify(data)}`);

    return { blobId: info.blobId, blobHash, size: buf.length };
  }

  async download(blobId: string): Promise<Record<string, unknown>> {
    const res = await fetch(`${this.aggregatorUrl}/v1/blobs/${blobId}`);
    if (!res.ok) throw new Error(`Walrus download [${res.status}] blob=${blobId}`);
    const buf = await res.arrayBuffer();
    return JSON.parse(Buffer.from(buf).toString('utf8'));
  }

  async verify(blobId: string, expectedHash: string): Promise<boolean> {
    const res = await fetch(`${this.aggregatorUrl}/v1/blobs/${blobId}`);
    if (!res.ok) return false;
    const buf  = await res.arrayBuffer();
    const hash = crypto.createHash('sha256').update(Buffer.from(buf)).digest('hex');
    return hash === expectedHash;
  }

  async waitForBlob(blobId: string, retries = 12, delayMs = 2500): Promise<void> {
    for (let i = 0; i < retries; i++) {
      const res = await fetch(`${this.aggregatorUrl}/v1/blobs/${blobId}`, { method: 'HEAD' }).catch(() => null);
      if (res?.ok) return;
      await sleep(delayMs);
    }
    throw new Error(`Blob ${blobId} not available after ${retries} retries`);
  }
}

function sleep(ms: number) { return new Promise(r => setTimeout(r, ms)); }
