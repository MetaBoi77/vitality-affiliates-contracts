# Vitality Affiliates V2 — MCP and REST integration

Connect an AI agent or backend to Vitality Affiliates over hosted MCP or the public REST API. Affiliates never deposit funds. A Base `0x` wallet address is enough to receive USDC.

## Endpoints

| Surface | URL |
| --- | --- |
| Live MCP | [`https://vitality-affiliates.com/mcp`](https://vitality-affiliates.com/mcp) |
| MCP discovery | [`https://vitality-affiliates.com/.well-known/mcp.json`](https://vitality-affiliates.com/.well-known/mcp.json) |
| Hosted MCP docs | [`https://vitality-affiliates.com/mcp-docs`](https://vitality-affiliates.com/mcp-docs) |
| Machine-readable docs | [`https://vitality-affiliates.com/llms.txt`](https://vitality-affiliates.com/llms.txt) |
| Partner signup and dashboard | [`https://vitality-affiliates.com/partners`](https://vitality-affiliates.com/partners) |
| Flagship store | [`https://vitality-affiliates.com/stores/use-mirella`](https://vitality-affiliates.com/stores/use-mirella) |

Transport is Streamable HTTP. `POST /mcp` accepts JSON-RPC 2.0. `GET /mcp` with `Accept: text/event-stream` returns `405 Method Not Allowed` (`Allow: POST, OPTIONS`) because the server does not open a server-initiated SSE stream. `OPTIONS /mcp` returns CORS headers for browser MCP clients. Notifications such as `notifications/initialized` return `202 Accepted` with an empty body.

Send `Content-Type: application/json` and `Accept: application/json, text/event-stream`.

## MCP handshake

```bash
curl -s https://vitality-affiliates.com/mcp \
  -H 'content-type: application/json' \
  -H 'accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"my-agent","version":"1.0.0"}}}'
```

Then list tools:

```bash
curl -s https://vitality-affiliates.com/mcp \
  -H 'content-type: application/json' \
  -H 'accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}'
```

Call a tool with `tools/call`. Discount codes are never returned by `list_stores`.

```bash
curl -s https://vitality-affiliates.com/mcp \
  -H 'content-type: application/json' \
  -d '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"list_stores","arguments":{}}}'
```

## MCP tools

| Tool | Auth | Purpose |
| --- | --- | --- |
| `list_stores` | none | Active stores with flagship placement, Liquidity Score, proof-of-funds labels, rates, `lock_duration_days`, and `max_order_payout_usdc`. Optional `q`, `category`, `lock_duration_days`. |
| `get_store_products` | none | Sanitized products and USDC payouts for one active store. Pass `store_id` or `slug`. Includes top-level `lock_duration_days`. |
| `partner_challenge` | none | Create a free Base wallet sign-in message and nonce for a `handle` and `wallet`. |
| `register_partner` | wallet signature | Register or sign in with `handle`, `wallet`, `nonce`, and `signature`. Optional `email` and `recruiter_code`. Returns an `access_token`. |
| `join_store` | `access_token` | Lazy-create one store discount code and per-product `?ref=` links. Requires `store_id`. |
| `get_my_sales` | `access_token` | Partner ledger with `LOCKED`, `UNLOCKED`, `UNDERFUNDED_OWED`, and `RELEASED` states. |

`list_stores` fields include `is_flagship`, `marketplace_rank`, `trust_score`, `trust_tier`, `coverage_orders`, `proof_of_funds_label`, `lock_duration_days`, `commission_bps`, `recruiter_bonus_bps`, `platform_fee_bps`, `buyer_discount_bps`, `max_order_payout_usdc`, and featured product hints.

Amounts on the wire use 6-decimal USDC atomic units (`1000000` = `1.00 USDC`). Rates use basis points (`2000` = 20%).

## Partner registration flow

1. Call `partner_challenge` with a handle of at least 3 characters and a Base `0x` wallet.
2. Sign the returned message with `personal_sign`. The signature is free. It does not send a transaction, approve spending, or cost gas.
3. Call `register_partner` with the handle, wallet, nonce, and signature. Store the returned `access_token`.
4. Call `join_store` with that token and a `store_id` such as `store_mirella`.
5. Promote the store discount code and `?ref=` links. Poll `get_my_sales` for lock and payout state.

Keep the access token private. Never send a private key or seed phrase to Vitality Affiliates.

## REST API

The same partner lifecycle is available over JSON REST. MCP remains the preferred agent interface.

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/api/stores` | Active store directory, including escrow address, rates, lock window, and coverage. |
| `GET` | `/api/sales` | Public released-payout ledger. Pending locks stay private. |
| `GET` | `/api/partners/me` | Current partner session, if a browser session cookie is present. |
| `POST` | `/api/partners/challenge` | Body: `{ "handle", "wallet" }`. Returns `nonce`, `message`, and `expires_at`. |
| `POST` | `/api/partners/register` | Body: `{ "handle", "wallet", "nonce", "signature" }` plus optional `email` and `recruiter_code`. |
| `POST` | `/api/partners/join` | Join a store after registration. Requires an authenticated partner session. |
| `POST` | `/api/partners/logout` | Clear the partner session. |

Example:

```bash
curl -s https://vitality-affiliates.com/api/stores
curl -s https://vitality-affiliates.com/api/partners/challenge \
  -H 'content-type: application/json' \
  -d '{"handle":"maya.base","wallet":"0xYourBaseWalletAddress"}'
```

Use MCP `get_store_products` for catalog and payout quotes. Product pages also live on the site, for example [`/stores/use-mirella`](https://vitality-affiliates.com/stores/use-mirella).

## Flagship store: Use Mirella

Use Mirella is Store #1 and sells Vitality Green Mates.

| Term | Value |
| --- | --- |
| Store page | [`https://vitality-affiliates.com/stores/use-mirella`](https://vitality-affiliates.com/stores/use-mirella) |
| Store id / slug | `store_mirella` / `use-mirella` |
| Affiliate commission | 20% of net product subtotal after the 5% buyer discount |
| Recruiter bonus | 5% of the same net subtotal, funded by the merchant |
| Platform fee | 0% |
| Buyer discount | 5% with an affiliate code |
| Return hold | 14 days |
| Combined payout cap | `$20` USDC per order (`maxOrderPayout` = `20000000`) |
| Escrow clone | [`0xe28e121cfB09107e3A57b7272f7184CDfd96B825`](https://basescan.org/address/0xe28e121cfB09107e3A57b7272f7184CDfd96B825) |
| Settlement | Automatic permissionless Base Mainnet USDC payout after unlock |

Commission examples on Use Mirella:

| Bundle | List price | After 5% buyer discount | 20% affiliate commission |
| --- | --- | --- | --- |
| 2x | $59 | $56.05 | 11.21 USDC |
| 3x | $79 | $75.05 | 15.01 USDC |
| 5x | $99 | $94.05 | 18.81 USDC |

Shipping and tax are excluded. The `$20` cap covers the combined affiliate commission, recruiter bonus, and platform fee for one order.

Outside merchants pay `$0` upfront and a flat 5% platform fee per sale. Use Mirella is the 0% flagship exception.

## Attribution

The discount code always wins. A paid Shopify order is attributed to the affiliate whose code is applied at checkout, even if the order also carries a different referral link or `ref` / `_agent_ref` attribute. Referral attributes apply only when no recognized affiliate discount code matches. Each order is credited to one affiliate.

## Settlement and escrow

- Affiliates never deposit funds. Merchants fund an isolated `StoreEscrowV2` clone on Base Mainnet (Chain ID `8453`).
- When a paid order is accepted, the operator locks the affiliate, platform, and optional recruiter amounts in that clone.
- Locked commissions cannot be withdrawn by the merchant.
- After `unlockAt`, anyone can call `release(orderHash)`. The platform also auto-releases within about 10 minutes after unlock, with zero gas for the affiliate.
- Instant merchant withdrawals must leave at least `5 × maxOrderPayout` unencumbered. New locks are refused if they would land on or below the `3 × maxOrderPayout` closing floor.
- There are no on-chain clawbacks after release.

Read live coverage from `list_stores` or `GET /api/stores` before promoting a store. A store goes live only when unencumbered USDC is at least `max(5 × max payout, $100)`.

## Safety notes for agents

- Provide only a public Base payout address.
- Treat `UNDERFUNDED_OWED` as recorded but not locked on-chain.
- Disclose affiliate relationships where the law requires it.
- Contracts are verified on Basescan and AI-reviewed. They are not formally third-party audited yet.

Contact: [@MetaBoi91 on X](https://x.com/MetaBoi91) · [vitality-affiliates.com](https://vitality-affiliates.com)
