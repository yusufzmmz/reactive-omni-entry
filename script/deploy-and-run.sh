#!/usr/bin/env bash
# GoalJar — one-command deployment + full-loop run for the Reactive Omni Buildathon.
#
# Pipeline:
#   0. Balance gate (Base Sepolia ETH)
#   1. Swap 0.1 Base Sepolia ETH -> 10 lREACT via the official Reactive faucet contract
#   2. Deploy GoalWatcher on Reactive Lasna (funded with 5 lREACT)
#   3. Deploy GoalVault on Base Sepolia (0.01 ETH callback float)
#   4. Configure the watcher (subscribes to the vault's Deposited events)
#   5. Two deposits: 0.001 + 0.0015 ETH (goal = 0.002 ETH)
#   6. Wait for the reactive transaction and the sweep callback
#   7. Collect every address + tx hash into deployments.json
#
# The private key is read from ../credentials.json and never printed.
set -euo pipefail
export PATH="$HOME/.foundry/bin:$PATH"
cd "$(dirname "$0")/.."

CRED="../credentials.json"
[ -f "$CRED" ] || { echo "ERROR: $CRED not found"; exit 1; }
PK=$(python3 -c "import json;print(json.load(open('$CRED'))['privateKey'])")
ADDR=$(python3 -c "import json;print(json.load(open('$CRED'))['address'])")

LASNA_RPC="https://lasna-rpc.rnk.dev"
BASE_RPC="https://sepolia.base.org"
BASE_CHAIN_ID=84532
FAUCET_L1="0x2afaFD298b23b62760711756088F75B7409f5967"   # official Reactive faucet on Base Sepolia
CALLBACK_PROXY="0x476F44b11F5C942c58f4c8E3d0300E5710743585" # Base Sepolia callback proxy
GOAL_WEI="2000000000000000"        # 0.002 ETH savings goal
SWAP_ETH="0.1ether"                # -> 10 lREACT
WATCHER_FUND="5ether"              # lREACT endowment for the reactive contract
VAULT_FLOAT="0.01ether"            # ETH float that pays callback charges

echo "== Deployer: $ADDR"
BASE_BAL=$(cast balance "$ADDR" --rpc-url "$BASE_RPC")
echo "== Base Sepolia balance: $BASE_BAL wei"
if [ "$(python3 -c "print(1 if $BASE_BAL < 125000000000000000 else 0)")" = "1" ]; then
  echo "ERROR: need at least 0.125 Base Sepolia ETH (0.1 swap + deployments + deposits + gas)."
  echo "Fund $ADDR from any Base Sepolia faucet, then re-run this script."
  exit 2
fi

LASNA_BAL=$(cast balance "$ADDR" --rpc-url "$LASNA_RPC")
if [ "$(python3 -c "print(1 if $LASNA_BAL < 6000000000000000000 else 0)")" = "1" ]; then
  echo "== Step 1: requesting lREACT from the official faucet (0.1 ETH -> 10 lREACT)"
  cast send "$FAUCET_L1" "request(address)" "$ADDR" --value "$SWAP_ETH" \
    --rpc-url "$BASE_RPC" --private-key "$PK" --json | python3 -c "import json,sys;print('   faucet tx:', json.load(sys.stdin)['transactionHash'])"
  for i in $(seq 1 60); do
    sleep 5
    LASNA_BAL=$(cast balance "$ADDR" --rpc-url "$LASNA_RPC")
    if [ "$(python3 -c "print(1 if $LASNA_BAL >= 6000000000000000000 else 0)")" = "1" ]; then break; fi
    echo "   waiting for lREACT... ($i)"
  done
fi
echo "== Lasna balance: $LASNA_BAL wei lREACT"

echo "== Step 2: deploy GoalWatcher on Lasna"
WATCHER=$(forge create src/GoalWatcher.sol:GoalWatcher --rpc-url "$LASNA_RPC" \
  --private-key "$PK" --value "$WATCHER_FUND" --broadcast 2>/dev/null | awk '/Deployed to:/{print $3}')
echo "   GoalWatcher: $WATCHER"

echo "== Step 3: deploy GoalVault on Base Sepolia"
VAULT=$(forge create src/GoalVault.sol:GoalVault --rpc-url "$BASE_RPC" \
  --private-key "$PK" --value "$VAULT_FLOAT" --broadcast \
  --constructor-args "$CALLBACK_PROXY" "$WATCHER" "$ADDR" 2>/dev/null | awk '/Deployed to:/{print $3}')
echo "   GoalVault: $VAULT"

echo "== Step 4: configure watcher (creates the event subscription)"
cast send "$WATCHER" "configure(uint256,address,uint256)" "$BASE_CHAIN_ID" "$VAULT" "$GOAL_WEI" \
  --rpc-url "$LASNA_RPC" --private-key "$PK" --json | python3 -c "import json,sys;print('   configure tx:', json.load(sys.stdin)['transactionHash'])"

echo "== Step 5: deposits (0.001 + 0.0015 ETH, goal 0.002 ETH)"
DEP1=$(cast send "$VAULT" "deposit()" --value 0.001ether --rpc-url "$BASE_RPC" --private-key "$PK" --json | python3 -c "import json,sys;print(json.load(sys.stdin)['transactionHash'])")
echo "   deposit #1 tx: $DEP1"
sleep 10
DEP2=$(cast send "$VAULT" "deposit()" --value 0.0015ether --rpc-url "$BASE_RPC" --private-key "$PK" --json | python3 -c "import json,sys;print(json.load(sys.stdin)['transactionHash'])")
echo "   deposit #2 tx: $DEP2  <- this one crosses the goal"

echo "== Step 6: waiting for the reactive transaction + sweep callback"
TRIGGERED=false; SWEPT=false
for i in $(seq 1 60); do
  sleep 5
  T=$(cast call "$WATCHER" "goalTriggered()(bool)" --rpc-url "$LASNA_RPC" || echo false)
  S=$(cast call "$VAULT" "swept()(bool)" --rpc-url "$BASE_RPC" || echo false)
  echo "   [$i] goalTriggered=$T swept=$S"
  [ "$T" = "true" ] && TRIGGERED=true
  [ "$S" = "true" ] && { SWEPT=true; break; }
done
[ "$TRIGGERED" = "true" ] || { echo "ERROR: watcher never triggered — see README troubleshooting"; exit 3; }
[ "$SWEPT" = "true" ] || { echo "ERROR: callback never landed — see README troubleshooting"; exit 4; }

echo "== Step 7: collecting the full-loop tx hashes"
REACTIVE_TX=$(cast logs --rpc-url "$LASNA_RPC" --address "$WATCHER" "GoalReached(uint256,uint256)" --json | python3 -c "import json,sys;d=json.load(sys.stdin);print(d[-1]['transactionHash'] if d else 'NOTFOUND')")
CALLBACK_TX=$(cast logs --rpc-url "$BASE_RPC" --address "$VAULT" "GoalSwept(address,address,uint256)" --json | python3 -c "import json,sys;d=json.load(sys.stdin);print(d[-1]['transactionHash'] if d else 'NOTFOUND')")

python3 - <<PYEOF
import json
data = {
  "network": {"reactive": "Lasna testnet (5318007)", "originDestination": "Base Sepolia (84532)"},
  "deployer": "$ADDR",
  "goalVault": "$VAULT",
  "goalWatcher": "$WATCHER",
  "callbackProxyBaseSepolia": "$CALLBACK_PROXY",
  "goalWei": "$GOAL_WEI",
  "txHashes": {
    "deposit1_originEvent": "$DEP1",
    "deposit2_originEvent_goalCrossing": "$DEP2",
    "reactiveTx_goalReached": "$REACTIVE_TX",
    "callbackTx_goalSwept": "$CALLBACK_TX"
  },
  "explorers": {
    "vault": "https://sepolia.basescan.org/address/$VAULT",
    "watcher": "https://lasna.reactscan.net/address/$WATCHER",
    "reactiveTx": "https://lasna.reactscan.net/tx/$REACTIVE_TX",
    "callbackTx": "https://sepolia.basescan.org/tx/$CALLBACK_TX"
  }
}
json.dump(data, open("deployments.json", "w"), indent=2)
print(json.dumps(data, indent=2))
PYEOF
echo "== FULL LOOP CONFIRMED: deposit -> reactive tx -> sweep callback. See deployments.json"
