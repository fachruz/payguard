# PayGuard — a policy vault for AI agents that pay

**An owner-controlled vault that lets an AI agent pay on your behalf — inside hard limits you set, with a human approval queue for anything large, and a complete on-chain audit trail.**

Built for the **Aevum Builder Challenge #1** (QDay / Aevum Testnet) on DoraHacks.

## The problem

AI agents are starting to hold wallets and pay for services on their own (x402, agent
commerce, automated procurement). Handing an agent a raw private key means handing it
*all* the money, with no brakes: no per-payment cap, no daily budget, no list of who it
may pay, no way to stop it, and no record you can trust afterwards.

## The solution

`PayGuardVault` is a smart-contract vault that sits between the owner and the agent:

1. The **owner** deposits funds and opens a **session** for one agent key, with rules:
   a per-transaction cap, an approval threshold, a total session budget, an expiry,
   and an allowlist of payees.
2. The **agent** can pay instantly — but only inside those rules. Small payments
   (at or below the threshold) execute immediately.
3. Anything **above the threshold** does not fail and does not go through: it is
   **queued** for the owner, who approves or rejects it with one tap.
4. The owner can **revoke the session at any moment** (kill switch), and withdraw
   whatever is left.
5. **Every** action — payments, approvals, rejections, and even the agent's failed
   attempts — is recorded on-chain as transactions and events. The audit trail
   includes the attacks, not just the successes.

No backend, no custodian, no trust in the agent's software: the rules live in the
contract, and the agent's key is worthless outside them.

## Live on Aevum Testnet (chain 44005)

| | |
|---|---|
| Vault contract | `0x79805ba000d62bf5300ec55a3925d30d6c2469eb` |
| Explorer | https://explorer-test.qday.info/address/0x79805ba000d62bf5300ec55a3925d30d6c2469eb |
| Token | tUSD8 `0x456569838f1d43009A91ebA4263147Afd7233483` (6 decimals) |
| Owner console (live) | https://fachruz.github.io/payguard-deploy/console.html |
| One-tap deploy page | https://fachruz.github.io/payguard-deploy/ |

The contract's `owner` and `token` are immutable — the deployer is the owner forever,
and the deployed runtime bytecode matches this repository's build (verified
byte-for-byte outside the immutable slots).

## The demo run — every claim is a transaction (27 Nov 2026)

Session rules used: cap 0.50 tUSD8 · threshold 0.20 · budget 0.90 · payee allowlist of one.

| Step | Transaction | Result |
|---|---|---|
| Deposit 1.0 tUSD8 | [0x9ecc4a…6399](https://explorer-test.qday.info/tx/0x9ecc4a658106c5580139abfe7895ca8e4a32d5a63e516f70146cf7d41816d399) | Vault funded |
| Agent pays 0.10 | [0x8a682c…0a77](https://explorer-test.qday.info/tx/0x8a682c26f6d5c342e7a5eae4eb9c61ef0a80ba96027896dc4ccc61808a0c3a77) | **Executed instantly** |
| Agent pays 0.40 | [0x3d08b7…dff7](https://explorer-test.qday.info/tx/0x3d08b73332ded498a46b8283cd1ed0d083f59eca884618f3bf17b4c856addff7) | **Queued** for the owner |
| Owner approves | [0x363f1b…4421](https://explorer-test.qday.info/tx/0x363f1baed36822f1c56ef466b192686f3ebcc44c6d65fb6d054214c9029c4421) | Executed |
| Agent pays 0.30 | [0xbc0031…3bc5](https://explorer-test.qday.info/tx/0xbc0031236b83b45f1ab58944354bca21edb1cd1db1aa297f0c0843abcc3ffbc5) | Queued |
| Owner rejects | [0xe93a04…5a36](https://explorer-test.qday.info/tx/0xe93a04527edfe29b8e87dd8d80064d0c5daa0f3d913883f15d1ba9a42c605a36) | **Rejected** — no funds moved |
| Agent tries 0.45 | [0x1e46cc…3aa6](https://explorer-test.qday.info/tx/0x1e46ccc993ced4fa31e1ab51b97a538517578f1801d82329b9a85f55f62b3aa6) | **Reverted**: "amount exceeds session budget" |
| Agent tries a non-allowlisted payee | [0xcdce7a…4b95](https://explorer-test.qday.info/tx/0xcdce7afe5e54cf152ba5aa9b1563efe0adbef9ec1ad5046b2c9f7981cc84b95c) | **Reverted**: "recipient not allowlisted" |
| Owner revokes the session | [0x0e37cc…69e5](https://explorer-test.qday.info/tx/0x0e37cc017aa393e1aa20b63fb283ab5eef615384aa1af92654913a6ccb1d0695) | Kill switch |
| Agent tries 0.05 after revoke | [0x0c1608…3ea](https://explorer-test.qday.info/tx/0x0c16080d8976e69eed6276a5d75a60935674f357bf183a1ce2a05f1bbcb293ea) | **Reverted**: "session revoked" |
| Owner withdraws the rest | [0xcbfe24…96bc](https://explorer-test.qday.info/tx/0xcbfe246c09b3e11ad490b3f2ba14a32e28b1fe24bf1f83a4af461d88a02596bc) | 0.50 returned |

## How to verify in under five minutes

1. Open the vault on the explorer (link above) — read `owner`, `token`,
   `getSession(0)`, `getPayment(0..2)` and compare with the table.
2. Open the owner console — it reads the same state live from the chain, no backend.
3. Run the tests: `forge test` (8/8 passing).

## Tech

Solidity 0.8.24 (Shanghai EVM) · Foundry (build + tests) · vanilla-JS owner console
(no framework, no backend — the page talks to the chain through the owner's wallet).

## Layout

- `src/PayGuardVault.sol` — the vault
- `test/` — Foundry tests incl. `MockERC20`
- Owner console + deploy page: https://github.com/fachruz/payguard-deploy

## License

MIT © 2026 Fachruz
