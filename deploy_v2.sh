#!/usr/bin/env bash
set -e

NETWORK="mainnet"
RPC_URL="https://fullnode.mainnet.sui.io:443"

if [[ "$1" == "--testnet" ]]; then
  NETWORK="testnet"
  RPC_URL="https://fullnode.testnet.sui.io:443"
fi

echo "╔══════════════════════════════════════════╗"
echo "║    Kage v2 Deploy — Sui $NETWORK"
echo "║    kage.move + kage_payments.move"
echo "╚══════════════════════════════════════════╝"
echo ""

command -v sui >/dev/null 2>&1 || { echo "sui CLI not found"; exit 1; }
command -v jq  >/dev/null 2>&1 || { echo "jq not found. apt install jq"; exit 1; }

echo "[deploy] Switching to $NETWORK..."
sui client switch --env $NETWORK 2>/dev/null || {
  sui client new-env --alias $NETWORK --rpc $RPC_URL
  sui client switch --env $NETWORK
}

echo "[deploy] Publishing kage + kage_payments..."

MOVE_DIR="$(dirname "$0")/move"

OUTPUT=$(sui client publish \
  --gas-budget 35000000 \
  "$MOVE_DIR" \
  --json 2>&1)

if echo "$OUTPUT" | grep -q '"status":"success"'; then
  echo "[deploy] ✅ Publish successful"
else
  echo "[deploy] ✗ Publish failed:"
  echo "$OUTPUT" | tail -30
  exit 1
fi

echo "$OUTPUT" > publish_v2.json

# ─── Extract IDs ──────────────────────────────────────────────────────────────

PACKAGE_ID=$(echo "$OUTPUT" | jq -r '
  .objectChanges[]
  | select(.type == "published")
  | .packageId' 2>/dev/null)

PROTOCOL_ID=$(echo "$OUTPUT" | jq -r '
  .objectChanges[]
  | select(.type == "created")
  | select(.objectType | test("KageProtocol"))
  | .objectId' 2>/dev/null)

KAGE_ADMIN_CAP=$(echo "$OUTPUT" | jq -r '
  .objectChanges[]
  | select(.type == "created")
  | select(.objectType | test("KageAdminCap"))
  | .objectId' 2>/dev/null)

PAYMENTS_ID=$(echo "$OUTPUT" | jq -r '
  .objectChanges[]
  | select(.type == "created")
  | select(.objectType | test("KagePayments"))
  | .objectId' 2>/dev/null)

PAYMENTS_ADMIN_CAP=$(echo "$OUTPUT" | jq -r '
  .objectChanges[]
  | select(.type == "created")
  | select(.objectType | test("KagePaymentsAdminCap"))
  | .objectId' 2>/dev/null)

TX_DIGEST=$(echo "$OUTPUT" | jq -r '.digest' 2>/dev/null)

echo ""
echo "╔══════════════════════════════════════════════════════════════════════╗"
echo "║  KAGE v2 DEPLOYED"
echo "╠══════════════════════════════════════════════════════════════════════╣"
echo "║  Package ID:          $PACKAGE_ID"
echo "║  Protocol ID:         $PROTOCOL_ID"
echo "║  Kage Admin Cap:      $KAGE_ADMIN_CAP"
echo "║  Payments ID:         $PAYMENTS_ID"
echo "║  Payments Admin Cap:  $PAYMENTS_ADMIN_CAP"
echo "║  TX Digest:           $TX_DIGEST"
echo "║  Network:             $NETWORK"
echo "╚══════════════════════════════════════════════════════════════════════╝"
echo ""

# ─── Write .env ───────────────────────────────────────────────────────────────

ENV_FILE="$(dirname "$0")/.env"

update_or_append() {
  local key=$1 val=$2 file=$3
  if grep -q "^${key}=" "$file" 2>/dev/null; then
    sed -i "s|^${key}=.*|${key}=${val}|" "$file"
  else
    echo "${key}=${val}" >> "$file"
  fi
}

if [[ -f "$ENV_FILE" ]]; then
  update_or_append "KAGE_PACKAGE_ID"       "$PACKAGE_ID"       "$ENV_FILE"
  update_or_append "KAGE_PROTOCOL_ID"      "$PROTOCOL_ID"      "$ENV_FILE"
  update_or_append "KAGE_ADMIN_CAP_ID"     "$KAGE_ADMIN_CAP"   "$ENV_FILE"
  update_or_append "KAGE_PAYMENTS_ID"      "$PAYMENTS_ID"      "$ENV_FILE"
  update_or_append "KAGE_PAYMENTS_CAP_ID"  "$PAYMENTS_ADMIN_CAP" "$ENV_FILE"
  echo "[deploy] .env updated"
else
  echo "[deploy] No .env found — create one from .env.example and re-run"
fi

echo ""
echo "Next: set the protocol ID on the payments contract:"
echo "  sui client call \\"
echo "    --package $PACKAGE_ID \\"
echo "    --module kage_payments \\"
echo "    --function set_protocol_id \\"
echo "    --args $PAYMENTS_ID $PAYMENTS_ADMIN_CAP $PROTOCOL_ID \\"
echo "    --gas-budget 5000000"
echo ""
echo "Suiscan:"
echo "  https://suiexplorer.com/txblock/$TX_DIGEST?network=$NETWORK"
