# TipJar v2: Multi-Creator ETH and Stablecoin Tipping

Boiler Blockchain Fall 2026 Final Project (Technical track) by Benjamin Alejandro Lopez.

## Problem

My first version (`src/TipJar.sol`) was a single tip jar: anyone could tip ETH, but only the owner could withdraw, and they took the whole balance. That works for one person, but it doesn't let multiple creators receive tips, doesn't support stablecoins, and puts every dollar under one key.

**TipJar v2** (`src/TipJarV2.sol`) lets any address register as a creator. Supporters tip creators in ETH or an allowlisted ERC-20 stablecoin, and each creator withdraws **only their own** balance. The owner can manage settings but can never move creator funds.

## Deployment (Sepolia)

| Contract | Address |
|---|---|
| TipJarV2 | `0x9406F371f347c2F9a52fe776776Ef00d229029ce` ([Etherscan](https://sepolia.etherscan.io/address/0x9406F371f347c2F9a52fe776776Ef00d229029ce)) |
| MockUSDC | `0x4b4A6f90a316f6f8865a55C0D9Ab1cBE9CEf6BD9` ([Etherscan](https://sepolia.etherscan.io/address/0x4b4A6f90a316f6f8865a55C0D9Ab1cBE9CEf6BD9)) |

Demo transactions (all from `./demo.sh`):
- Register creator: [0xeb399c04…](https://sepolia.etherscan.io/tx/0xeb399c0425e75a885b8d09390f7e5a7d0ee09db20e292523ff1b1f3b12702551)
- Tip 0.001 ETH: [0xffb661da…](https://sepolia.etherscan.io/tx/0xffb661da873a52db8360d2a611149a99dbd445442d0cbcc891a919046df5c242)
- Tip 10 mUSDC: [0x6e2ad697…](https://sepolia.etherscan.io/tx/0x6e2ad69707ed8277c39604970fca2e8ea55ad332d6fe92ffc3f73eab2ea8c4e7)
- Withdraw ETH: [0xc0da09cf…](https://sepolia.etherscan.io/tx/0xc0da09cfbfd800a8b57ac5f4bc4687d9a1f46d791274aeff1a2e81b240676474)
- Withdraw mUSDC: [0xe2247d23…](https://sepolia.etherscan.io/tx/0xe2247d2393170eaaebf708e5849ecdfac71d0fe7c9b9c2fa2d0c1d55e6cfcca2)

## Architecture

**Contracts**
- `TipJarV2.sol`: the main contract (OpenZeppelin `Ownable`, `ReentrancyGuard`, `SafeERC20`)
- `MockUSDC.sol`: a 6-decimal test stablecoin that anyone can mint (testnet/demo only)
- `TipJar.sol`: the original v1, kept for comparison

**Data flow**
```
Creator ──registerCreator()──▶ isCreator[creator] = true

Tipper ──tipETH(creator) + ETH──────────────────▶ balances[creator][ETH]   += amount
Tipper ──approve(jar) ──▶ MockUSDC
Tipper ──tipToken(creator, token, amt)──▶ jar pulls tokens ──▶ balances[creator][token] += received

Creator ──withdraw(token)──▶ balance zeroed ──▶ ETH / tokens sent to creator

Owner ──setAllowedToken() / setMinTip()   (cannot touch balances)
```

**Storage**
- `balances[creator][token]`: withdrawable amount (`address(0)` = ETH)
- `totalTipped[tipper][token]`: lifetime tips per tipper
- `allowedToken[token]`, `isCreator[addr]`, `minTipWei`

**Design decisions**
- **Pull payments instead of push.** Tips are credited to a balance, and creators withdraw themselves. One failing recipient can't block everyone else, and the contract never sends funds to an address it didn't get a request from.
- **Credit what actually arrived.** `tipToken` measures the contract's token balance before and after the transfer, so it never credits more than it received.
- **Owner powers are kept small.** v1's owner controlled all the money; v2's owner only controls the token allowlist and the minimum tip.
- **Custom errors** instead of revert strings, for cheaper gas and exact matching in tests.

## Setup

Requirements: [Foundry](https://book.getfoundry.sh/getting-started/installation) and git.

```bash
git clone --recurse-submodules https://github.com/benlopez444/Tip-Jar-Challenge
cd Tip-Jar-Challenge
forge build
```
Dependencies (git submodules in `lib/`): `forge-std` v1.16.2, `openzeppelin-contracts` v5.0.2.

## Tests

```bash
forge test        # or: forge test -vvv for traces
```
17 tests in `test/TipJarV2.t.sol`:
- **Happy paths:** ETH tip → withdraw, mUSDC approve → tip → withdraw, separate balances per creator, event emission
- **Failure cases:** tip to an unregistered creator, tip below the minimum or of zero, token not on the allowlist, token tip without approval, zero token tip, withdraw with no balance, double withdraw, double registration, non-owner calling an admin function, owner trying to take creator funds
- **Security:** a reentrancy attack from a malicious creator contract
- **Fuzz:** any two valid tips add up exactly (256 random runs)

## Deploy and demo

```bash
cp .env.example .env        # fill in RPC URL, throwaway private key, Etherscan key
source .env
forge script script/Deploy.s.sol --rpc-url $SEPOLIA_RPC_URL --private-key $PRIVATE_KEY --broadcast --verify
# copy the printed TipJarV2 / MockUSDC addresses into .env as JAR and USDC
source .env
./demo.sh                   # register -> tip ETH -> tip mUSDC -> withdraw both
```
You'll need some Sepolia ETH from a faucet. **Never commit `.env`.** It's already in `.gitignore`.

## Security

**Risk 1: reentrancy on withdraw (impact: a malicious creator could drain other creators' funds).**
`withdraw` sends ETH with a low-level `call`, which gives control to the recipient. A malicious contract could call `withdraw` again before its balance is updated.
*Mitigation:* Checks-Effects-Interactions (the balance is set to 0 **before** sending) plus OpenZeppelin `nonReentrant`. `test_ReentrancyAttackFails` deploys an attacker contract that re-enters from `receive()`. The re-entry is blocked, the attacker only gets its own 1 ETH, and the honest creator's 5 ETH is untouched.

**Trust assumption: the owner controls the token allowlist.**
The owner key decides which ERC-20s are accepted. If that key is compromised, an attacker could allowlist a malicious or worthless token, and tippers could be tricked into sending it.
*Mitigation:* the owner **cannot** withdraw or move creator balances (see `test_OwnerCannotTakeCreatorFunds`), so a compromised owner can't steal funds already in the jar.
*Remaining limitation:* a single EOA owner. In production this should be a multisig or a timelock.

**Other limitations**
- Fee-on-transfer tokens are handled by crediting the amount actually received; rebasing tokens are not supported.
- `MockUSDC` can be minted by anyone. It's for the demo only and has no real value.
- Not audited. Testnet only.