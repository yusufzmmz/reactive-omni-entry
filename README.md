# GoalJar — set a savings goal, then forget it

**Track: Set It and Forget It — Reactive Omni Buildathon**

GoalJar is a personal savings automation that runs entirely on-chain. You
deposit ETH toward a goal in the `GoalVault` contract. A reactive contract
(`GoalWatcher`) on Reactive Lasna watches every deposit. The moment your
savings reach the goal, the watcher fires a cross-chain callback and the
vault **automatically sweeps the money to your beneficiary address** — no
bot, no keeper service, no "remember to withdraw" step. Set it, and forget
it; the network does the last step for you.

## Why this exists

People are good at starting savings goals and bad at finishing the boring
last step: moving the money where it was supposed to go once the goal is
hit. Bots and keeper scripts solve this only while someone keeps them
running and funded. A reactive contract is the automation itself, living
on-chain: it observes the origin chain, decides on Reactive, and acts on
the destination chain, with every step verifiable in an explorer.

## How the loop works

```
 Base Sepolia (origin + destination)          Reactive Lasna (decision)
┌──────────────────────────────┐            ┌────────────────────────────┐
│ GoalVault                    │            │ GoalWatcher                │
│                              │  Deposited │                            │
│  deposit() ──► emits ────────┼──────────► │  react(): track total      │
│  Deposited(from, amt, total) │   event    │                            │
│                              │            │  total >= goal ?           │
│  sweep() ◄── callback ───────┼─────────── │  requestCallbackV_1_0()   │
│  sends totalSaved to         │  via Base  │                            │
│  beneficiary, emits GoalSwept│  Sepolia   │                            │
└──────────────────────────────┘  proxy     └────────────────────────────┘
```

1. **Origin event** — `GoalVault.deposit()` on Base Sepolia emits
   `Deposited(address indexed from, uint256 amount, uint256 totalAfter)`.
2. **Reactive execution** — `GoalWatcher` (Lasna, chain 5318007) is
   subscribed to that event via the system contract
   (`0x8888888888888888888888888888888888888888`). Its `react()` mirrors the
   running total and, on the deposit that crosses the goal, emits
   `GoalReached` and requests a callback — exactly once (a `goalTriggered`
   flag prevents repeat sweeps).
3. **Destination callback** — the Base Sepolia callback proxy
   (`0x476F44b11F5C942c58f4c8E3d0300E5710743585`) calls
   `GoalVault.sweep(address)`. The proxy injects the watcher's address as
   the first argument; the vault verifies both the proxy
   (`onlyServiceProvider`) and the watcher (`onlyCallbackSender`), then
   transfers the full saved amount to the beneficiary and emits
   `GoalSwept`.

Security notes: `sweep()` cannot be called directly by users — a forged
call reverts. The vault sweeps only the tracked savings; a small
operational float stays in the contract to pay the callback charges the
proxy bills to the recipient (see Reactive's `AbstractCallback` /
`AbstractPayer` in `lib/reactive`).

## Contracts

| Contract | Chain | Role |
| --- | --- | --- |
| `src/GoalWatcher.sol` | Reactive Lasna (5318007) | Reactive contract: subscribes to `Deposited`, tracks the total, requests the sweep callback at the goal |
| `src/GoalVault.sol` | Base Sepolia (84532) | Origin + destination: holds deposits, emits `Deposited`, receives the callback and sweeps to the beneficiary |
| `test/MockSystemContract.sol` | local | Test double etched over the system-contract address so `react()` can be unit-tested |

Built on the official Reactive Omni library (`lib/reactive`, from
Reactive-Network/reactive-lib-omni): `AbstractReactive`,
`AbstractCallback`, `ISystemContract.requestCallbackV_1_0`.

## Deployment (testnet demo)

> **Status:** contracts compile and all 9 unit tests pass. The live
> deployment below is executed by `script/deploy-and-run.sh`; the
> resulting addresses and full-loop transaction hashes are recorded in
> `deployments.json` and copied into this section before submission.

| Item | Value |
| --- | --- |
| GoalVault (Base Sepolia) | _see deployments.json_ |
| GoalWatcher (Lasna) | _see deployments.json_ |
| Deposit #1 tx (origin event) | _see deployments.json_ |
| Deposit #2 tx (goal-crossing event) | _see deployments.json_ |
| Reactive tx (`GoalReached`, Lasna) | _see deployments.json_ |
| Callback tx (`GoalSwept`, Base Sepolia) | _see deployments.json_ |

Demo parameters: goal **0.002 ETH**, deposits **0.001 + 0.0015 ETH**,
beneficiary = deployer address (testnet demo).

### Run it yourself

Prerequisites: Foundry (`forge`, `cast`), and a wallet funded with
≥ 0.125 Base Sepolia ETH (any public Base Sepolia faucet).

```bash
# 1. lREACT comes from the official Reactive faucet contract on
#    Base Sepolia (0.1 ETH -> 10 lREACT) — the deploy script does this.
# 2. Deploy + run the full loop + collect hashes:
script/deploy-and-run.sh
# 3. Verify the outcome:
cast call <VAULT> "swept()(bool)" --rpc-url https://sepolia.base.org
cast call <WATCHER> "goalTriggered()(bool)" --rpc-url https://lasna-rpc.rnk.dev
```

The script performs, in order: balance gate → faucet swap → deploy
watcher (funded with 5 lREACT) → deploy vault (0.01 ETH callback float) →
`configure()` (creates the subscription) → two deposits → polls until
`goalTriggered` and `swept` are true → writes `deployments.json` with all
addresses, tx hashes, and explorer links.

### Tests

```bash
forge test
```

9 tests cover: deposit accounting, sweep only via the proxy + authorized
watcher (forged senders revert), no deposits after the sweep, below-goal
deposits observed without triggering, goal crossing requesting **exactly
one** callback with the correct chain, recipient, and
`sweep(address)` payload, `react()` rejecting non-system callers, and
foreign-contract logs being ignored.

## Troubleshooting (from the Reactive docs)

- **Nothing arrives at the watcher** — a contract in debt receives
  nothing. Check `SYSTEM.debt(watcher)` and top the watcher up; call
  `coverDebt()` to settle.
- **`CallbackFailure` on the destination** — the callback was billed but
  reverted, usually a too-low `gasLimit` on the requester side
  (`CALLBACK_GAS_LIMIT` in `GoalWatcher`) or an unfunded vault float.
- **Reactive tx reverted** — reverting inside `react()` still bills gas;
  keep `react()` defensive (non-matching logs return silently, as here).

## Networks

| Network | Chain ID | RPC | Explorer |
| --- | --- | --- | --- |
| Reactive Lasna | 5318007 | https://lasna-rpc.rnk.dev | https://lasna.reactscan.net |
| Base Sepolia | 84532 | https://sepolia.base.org | https://sepolia.basescan.org |

## License

MIT — see `LICENSE`. The vendored Reactive library under `lib/reactive`
is the Reactive Network's own Omni library, included as a dependency.
