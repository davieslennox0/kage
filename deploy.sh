#!/usr/bin/env bash
set -e

# ─── Kage Deploy Script ───────────────────────────────────────────────────────
# Publishes the Kage Move contract to Sui Mainnet
# then writes the package ID and protocol ID to .env
#
# Usage: ./deploy.sh [--testnet]

NETWORK="mainnet"
RPC_URL="https://fullnode.mainnet.sui.io:443"

if [[ "$1" == "--testnet" ]]; then
  NETWORK="testnet"
  RPC_URL="https://fullnode.testnet.sui.io:443"
fi

echo "╔════════════════════════════════════════╗"
echo "║        Kage Deploy — Sui $NETWORK"
echo "╚════════════════════════════════════════╝"
echo ""

# ─── Prereqs ──────────────────────────────────────────────────────────────────

command -v sui    >/dev/null 2>&1 || { echo "Error: sui CLI not found. Install from https://docs.sui.io/guides/developer/getting-started/sui-install"; exit 1; }
command -v jq     >/dev/null 2>&1 || { echo "Error: jq not found. Install with apt install jq"; exit 1; }

# ─── Switch network ───────────────────────────────────────────────────────────

echo "[deploy] Switching to $NETWORK..."
sui client switch --env $NETWORK 2>/dev/null || {
  sui client new-env --alias $NETWORK --rpc $RPC_URL
  sui client switch --env $NETWORK
}

# ─── Check balance ────────────────────────────────────────────────────────────

echo "[deploy] Checking wallet balance..."
BALANCE_RAW=$(sui client balance --json 2>/dev/null || echo "[]")
# Handle both old array format and new object format from sui CLI
BALANCE=$(echo "$BALANCE_RAW" | jq -r '
  if type == "array" then
    (.[0].totalBalance // .[0].total_balance // "0")
  elif type == "object" then
    (.totalBalance // .total_balance // "0")
  else "0"
  end
' 2>/dev/null || echo "unknown")
echo "[deploy] Balance: $BALANCE MIST"

if [[ "$BALANCE" == "0" || "$BALANCE" == "unknown" || -z "$BALANCE" ]]; then
  echo "Warning: Could not read balance or wallet is empty. Make sure you have SUI for gas."
  if [[ "$NETWORK" == "testnet" ]]; then
    echo "Requesting testnet tokens..."
    sui client faucet
    sleep 5
  fi
fi

# ─── Publish ──────────────────────────────────────────────────────────────────

MOVE_DIR="$(dirname "$0")/move"
echo "[deploy] Publishing from $MOVE_DIR..."

PUBLISH_OUTPUT=$(sui client publish \
  --gas-budget 200000000 \
  "$MOVE_DIR" \
  --json 2>&1)

if echo "$PUBLISH_OUTPUT" | grep -q '"status":"success"'; then
  echo "[deploy] ✅ Publish successful"
else
  echo "[deploy] ✗ Publish failed:"
  echo "$PUBLISH_OUTPUT"
  exit 1
fi

# ─── Extract IDs ──────────────────────────────────────────────────────────────

PACKAGE_ID=$(echo "$PUBLISH_OUTPUT" | jq -r '
  .objectChanges[]
  | select(.type == "published")
  | .packageId
' 2>/dev/null)

PROTOCOL_ID=$(echo "$PUBLISH_OUTPUT" | jq -r '
  .objectChanges[]
  | select(.type == "created")
  | select(.objectType | test("KageProtocol"))
  | .objectId
' 2>/dev/null)

ADMIN_CAP_ID=$(echo "$PUBLISH_OUTPUT" | jq -r '
  .objectChanges[]
  | select(.type == "created")
  | select(.objectType | test("KageAdminCap"))
  | .objectId
' 2>/dev/null)

TX_DIGEST=$(echo "$PUBLISH_OUTPUT" | jq -r '.digest' 2>/dev/null)

echo ""
echo "╔════════════════════════════════════════════════════════════════════╗"
echo "║  KAGE DEPLOYED"
echo "╠════════════════════════════════════════════════════════════════════╣"
echo "║  Package ID:    $PACKAGE_ID"
echo "║  Protocol ID:   $PROTOCOL_ID"
echo "║  Admin Cap:     $ADMIN_CAP_ID"
echo "║  TX Digest:     $TX_DIGEST"
echo "║  Network:       $NETWORK"
echo "╚════════════════════════════════════════════════════════════════════╝"
echo ""

# ─── Write to .env ────────────────────────────────────────────────────────────

ENV_FILE="$(dirname "$0")/.env"

if [[ -f "$ENV_FILE" ]]; then
  # Update existing values
  sed -i "s|^KAGE_PACKAGE_ID=.*|KAGE_PACKAGE_ID=$PACKAGE_ID|" "$ENV_FILE"
  sed -i "s|^KAGE_PROTOCOL_ID=.*|KAGE_PROTOCOL_ID=$PROTOCOL_ID|" "$ENV_FILE"
  sed -i "s|^KAGE_ADMIN_CAP_ID=.*|KAGE_ADMIN_CAP_ID=$ADMIN_CAP_ID|" "$ENV_FILE"
else
  # Create new .env from example
  if [[ -f "$(dirname "$0")/.env.example" ]]; then
    cp "$(dirname "$0")/.env.example" "$ENV_FILE"
    sed -i "s|^KAGE_PACKAGE_ID=.*|KAGE_PACKAGE_ID=$PACKAGE_ID|" "$ENV_FILE"
    sed -i "s|^KAGE_PROTOCOL_ID=.*|KAGE_PROTOCOL_ID=$PROTOCOL_ID|" "$ENV_FILE"
    sed -i "s|^KAGE_ADMIN_CAP_ID=.*|KAGE_ADMIN_CAP_ID=$ADMIN_CAP_ID|" "$ENV_FILE"
  fi
fi

echo "[deploy] IDs written to .env"
echo ""
echo "Next steps:"
echo "  1. Fill in SUI_PRIVATE_KEY_B64, WALRUS_AGGREGATOR_URL, WALRUS_PUBLISHER_URL in .env"
echo "  2. npm install"
echo "  3. npm run demo"
echo ""
echo "Sui explorer:"
echo "  https://suiexplorer.com/txblock/$TX_DIGEST?network=$NETWORK"
