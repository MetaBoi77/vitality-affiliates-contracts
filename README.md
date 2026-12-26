# Vitality Affiliates V2 — Base Mainnet USDC Escrow Contracts & MCP Docs

Vitality Affiliates is the settlement layer for Shopify affiliate commissions. Each merchant gets an isolated EIP-1167 `StoreEscrowV2` clone on Base Mainnet. Affiliates never deposit funds. Locked commissions stay in the clone until the return window ends, then anyone can call `release(orderHash)` and USDC pays out on Base.

## How it works

1. The factory deploys one `StoreEscrowV2` clone per merchant. Funds never pool across stores.
2. The merchant funds that clone with Base USDC.
3. After a paid order, the operator locks the affiliate commission, optional platform fee, and optional recruiter bonus. The reservation stores an immutable `unlockAt`.
4. The merchant cannot withdraw locked commissions. Instant withdrawals of unencumbered USDC must keep a **5× `maxOrderPayout` floor**. New locks are refused if they would land on or below the **3× closing floor**.
5. After the lock window (14 days on the launch store), `release(orderHash)` is permissionless. The platform also auto-releases with zero gas for the affiliate.

Lock windows are 14–30 days. Amounts use 6-decimal USDC atomic units.

## Base Mainnet addresses

Chain ID `8453`.

| Contract | Address |
| --- | --- |
| `StoreEscrowFactory` | [`0x0f89fad25d882110848df062884d217db79fe5a9`](https://basescan.org/address/0x0f89fad25d882110848df062884d217db79fe5a9#code) |
| `StoreEscrowV2` implementation | [`0x3F123871dF543FdB221a7835822D5B889b52d6Ec`](https://basescan.org/address/0x3F123871dF543FdB221a7835822D5B889b52d6Ec#code) |
| Use Mirella escrow clone | [`0xe28e121cfB09107e3A57b7272f7184CDfd96B825`](https://basescan.org/address/0xe28e121cfB09107e3A57b7272f7184CDfd96B825) |
| Base USDC | [`0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913`](https://basescan.org/token/0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913) |

## Repository layout

```
src/StoreEscrowFactory.sol   EIP-1167 factory
src/StoreEscrowV2.sol        Per-merchant USDC escrow clone
script/DeployFactory.s.sol   Base factory deploy script
docs/mcp-integration.md      MCP + REST guide for agents
foundry.toml                 Solc 0.8.31, optimizer on, 200 runs
```

## Build

```bash
forge install foundry-rs/forge-std --no-commit
forge install OpenZeppelin/openzeppelin-contracts --no-commit
forge build
```

Deploy the factory to Base with public addresses only. Never commit keys or `.env` files.

```bash
export OPERATOR=0xYourOperator
export PLATFORM_TREASURY=0xYourTreasury
export OWNER=0xYourOwner
forge script script/DeployFactory.s.sol:DeployFactory --rpc-url https://mainnet.base.org --broadcast
```

`USDC` defaults to Base USDC when unset.

## MCP and agents

- Site: [https://vitality-affiliates.com](https://vitality-affiliates.com)
- Partners: [https://vitality-affiliates.com/partners](https://vitality-affiliates.com/partners)
- MCP: [https://vitality-affiliates.com/mcp](https://vitality-affiliates.com/mcp)
- Machine-readable docs: [https://vitality-affiliates.com/llms.txt](https://vitality-affiliates.com/llms.txt)
- Integration guide: [`docs/mcp-integration.md`](docs/mcp-integration.md)
- Flagship store: [Use Mirella](https://vitality-affiliates.com/stores/use-mirella) — Vitality Green Mates, 20% base commission on net subtotal after a 5% buyer discount, 5% recruiter bonus, 0% platform fee, 14-day return hold
- Contact: [@MetaBoi91 on X](https://x.com/MetaBoi91)

Affiliates need only a Base `0x` wallet address to receive USDC. The discount code always wins attribution.

## Security and verification

- Factory and implementation sources are verified on Basescan.
- The contracts have been AI-reviewed.
- A formal third-party audit is still pending.
- The launch clone enforces a `$20` per-order on-chain `maxOrderPayout` cap (`20000000` USDC atomic units). The cap covers the combined payout for an order.
- Affiliates never deposit funds and never share signing keys. Payouts go to a public `0x` address.

Smart contracts, Base, and USDC still carry residual software and network risk. Read the verified source and live escrow balances before relying on a store.

## License

MIT. See [`LICENSE`](LICENSE).
