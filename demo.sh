#!/usr/bin/env bash
# Runs the core TipJarV2 workflow on Sepolia: register -> tip ETH -> tip mUSDC -> withdraw both.
# Usage: source .env && ./demo.sh
# Needs in .env: SEPOLIA_RPC_URL, PRIVATE_KEY, JAR, USDC
# For a simple demo the same wallet is both creator and tipper.
set -euo pipefail

ME=$(cast wallet address --private-key "$PRIVATE_KEY")
TX="--rpc-url $SEPOLIA_RPC_URL --private-key $PRIVATE_KEY"

echo "== Wallet: $ME"

echo "== 1. Register as creator"
if [ "$(cast call "$JAR" "isCreator(address)(bool)" "$ME" --rpc-url "$SEPOLIA_RPC_URL")" = "false" ]; then
  cast send "$JAR" "registerCreator()" $TX
else
  echo "already registered"
fi

echo "== 2. Tip 0.001 ETH"
cast send "$JAR" "tipETH(address)" "$ME" --value 0.001ether $TX

echo "== 3. Mint 10 mUSDC, approve, and tip it"
cast send "$USDC" "mint(address,uint256)" "$ME" 10000000 $TX
cast send "$USDC" "approve(address,uint256)" "$JAR" 10000000 $TX
cast send "$JAR" "tipToken(address,address,uint256)" "$ME" "$USDC" 10000000 $TX

echo "== Balances in the jar before withdraw"
echo "ETH (wei):  $(cast call "$JAR" "balances(address,address)(uint256)" "$ME" 0x0000000000000000000000000000000000000000 --rpc-url "$SEPOLIA_RPC_URL")"
echo "mUSDC:      $(cast call "$JAR" "balances(address,address)(uint256)" "$ME" "$USDC" --rpc-url "$SEPOLIA_RPC_URL")"

echo "== 4. Withdraw ETH and mUSDC"
cast send "$JAR" "withdraw(address)" 0x0000000000000000000000000000000000000000 $TX
cast send "$JAR" "withdraw(address)" "$USDC" $TX

echo "== Balances in the jar after withdraw (should be 0)"
echo "ETH (wei):  $(cast call "$JAR" "balances(address,address)(uint256)" "$ME" 0x0000000000000000000000000000000000000000 --rpc-url "$SEPOLIA_RPC_URL")"
echo "mUSDC:      $(cast call "$JAR" "balances(address,address)(uint256)" "$ME" "$USDC" --rpc-url "$SEPOLIA_RPC_URL")"
echo "Done. Check the transactions at https://sepolia.etherscan.io/address/$JAR"