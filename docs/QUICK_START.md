# Quick Start: 5IVE Difference Contract

Get the CFD contract running in minutes.

## Prerequisites

- Node.js 18+
- 5IVE CLI: `node ../five-cli/dist/index.js --help`
- Solana CLI (optional, for devnet testing)

## Installation & Setup

```bash
# Install dependencies
npm install

# Verify build tools
5ive --version
```

## Build the Contract

```bash
# Compile the contract to bytecode
npm run build

# Output: build/main.five (bytecode + ABI)
```

## Run Tests

```bash
# Test all arithmetic and PnL calculations
npm test

# Example output:
# ✓ test_add (100 + 200 = 300)
# ✓ test_fee_calculation (0.5% fee = 50 on 10000)
# ✓ test_long_pnl (Entry 100, Exit 110, PnL = 200)
# ✓ test_long_position_liquidation (Loss exceeds collateral = 0)
```

## Deploy & Run On-Chain

### Option 1: Local Development (No Validator)

For local math testing only:
```bash
# Just test the calculations
npm test
```

### Option 2: Devnet (Recommended for Learning)

```bash
# 1) Get devnet SOL
solana airdrop 2 --url devnet

# 2) Build the contract
npm run build

# 3) Run the client
npm run client:run

# Output:
# === Initializing Difference Contract ===
# Contract Account: <PUBKEY>
# ✓ Contract initialized
#
# === Opening Position ===
# Entry Price: 100
# Collateral: 1000 tokens
# Leverage: 3x
# Direction: LONG
# ✓ Position opened
#
# === Closing Position ===
# Exit Price: 105
# Expected PnL: 150
# ✓ Position closed
```

### Option 3: Manual CLI Execution

After compiling, use 5IVE CLI directly:

```bash
# Initialize contract
5ive execute build/main.five init_contract \
  --params '["<CONTRACT_PUBKEY>", "<AUTHORITY_PUBKEY>", "<TREASURY_PUBKEY>"]'

# Open a long position
5ive execute build/main.five open_position \
  --params '[
    "<CONTRACT_PUBKEY>",
    "<POSITION_PUBKEY>",
    "<USER_PUBKEY>",
    "<SOURCE_TOKEN_ACCOUNT>",
    "<TREASURY_TOKEN_ACCOUNT>",
    "<TOKEN_AUTHORITY>",
    100,     # entry_price
    1000,    # collateral_amount
    3,       # leverage
    true     # is_long
  ]'

# Close position
5ive execute build/main.five close_position \
  --params '[
    "<CONTRACT_PUBKEY>",
    "<POSITION_PUBKEY>",
    "<USER_PUBKEY>",
    "<TREASURY_TOKEN_ACCOUNT>",
    "<USER_TOKEN_ACCOUNT>",
    "<TREASURY_AUTHORITY>",
    105      # exit_price
  ]'
```

## Code Overview

### Contract Structure

**`src/main.v`** - The difference contract DSL code:
- `DifferenceContract` account - Main contract state
- `Position` account - Per-user position tracking
- `SPLToken` interface - SPL integration for transfers
- Core functions: `init_contract`, `open_position`, `close_position`
- Helpers: `calculate_unrealized_pnl`, `get_position`, `get_contract_state`

**`tests/main.test.v`** - Comprehensive test suite:
- PnL calculation tests (long/short, profit/loss)
- Fee calculation tests
- Leverage validation
- Settlement amount calculation

**`client/main.ts`** - TypeScript on-chain client:
- Contract initialization
- Position management
- Transaction signing and confirmation
- Compute unit reporting

## Key Concepts

### Position Lifecycle

```
1. User opens position with entry_price=100, collateral=1000, leverage=3x
   ↓
2. Position stored with is_active=true
   ↓
3. User can query unrealized PnL at current market price
   ↓
4. User closes position with exit_price=105
   ↓
5. PnL calculated: (105-100)*3000/100 = 150 profit
   ↓
6. User receives 1150 tokens (1000 collateral + 150 profit)
   ↓
7. Position marked inactive
```

### PnL Formula

**Long Position**:
```
PnL = (exit_price - entry_price) × (collateral × leverage) / entry_price
```

**Short Position**:
```
PnL = (entry_price - exit_price) × (collateral × leverage) / entry_price
```

**Settlement** (amount returned to user):
```
if PnL >= 0:
    return collateral + PnL
else:
    loss = -PnL
    if loss >= collateral:
        return 0  # Liquidated
    else:
        return collateral - loss
```

## Customization

### Change Fees

Edit `src/main.v`:
```v
pub init_contract(...) {
    // ...
    contract.fee_basis_points = 100;  // Change from 50 (0.5%) to 100 (1%)
}
```

### Change Max Leverage

```v
pub init_contract(...) {
    // ...
    contract.max_leverage = 5;  // Change from 10 to 5x
}
```

### Add More Position Types

Extend `Position` account with new fields:
```v
account Position {
    // ... existing fields ...
    stop_loss_price: u64;     // Add stop-loss
    take_profit_price: u64;   # Add take-profit
    oracle_id: pubkey;        # Link to price feed
}
```

## Testing Workflow

```bash
# 1) Edit tests/main.test.v
# 2) Add new test function with @test-params comments
# 3) Run tests
npm test

# 4) Filter specific tests
node ../five-cli/dist/index.js test --filter "test_long_position"

# 5) Watch mode for rapid iteration
node ../five-cli/dist/index.js test --watch

# 6) View test outputs
npm test -- --verbose
```

## Next Steps

1. **Understand the DSL** - Read [AGENTS.md](../AGENTS.md) for language features
2. **Review Documentation** - See [DIFFERENCE_CONTRACT.md](./DIFFERENCE_CONTRACT.md) for full API
3. **Modify Parameters** - Change fees, max leverage, maintenance margin
4. **Add Features** - Implement stop-loss, take-profit, or time-based expiry
5. **Integrate Price Feed** - Add Pyth or Switchboard oracle
6. **Deploy to Mainnet** - After thorough testing and audit

## Common Tasks

### View Compiled Contract

```bash
# See the ABI and function signatures
cat build/main.five | jq '.abi'

# List all functions
cat build/main.five | jq '.abi.functions[] | {name, parameters}'
```

### Check Account Sizes

```bash
# Contract state: ~256 bytes (configurable in @init)
# Position: ~512 bytes per position

# Adjust in src/main.v:
# @init(payer=authority, space=256)  ← contract
# @init(payer=user, space=512)       ← position
```

### Debug with Logs

In 5IVE DSL, add logging (if supported):
```v
pub debug_position(position: Position) {
    log("Position user: {}", position.user);
    log("Entry price: {}", position.entry_price);
}
```

## Troubleshooting

**Build fails with parser error**:
- Check for missing `;` on account fields
- Ensure all attributes in correct order: `@mut @init(...) @signer`

**Test fails with wrong result**:
- Verify `@test-params` comment has correct expected value (last param)
- Check integer division rounding (e.g., 5 / 2 = 2 in u64)

**Client can't find ABI**:
```bash
# Make sure you ran build first
npm run build

# Verify build/main.five exists
ls -la build/main.five
```

**Transaction fails on devnet**:
- Confirm you have SOL: `solana balance --url devnet`
- Verify token accounts exist
- Check account permissions (writable vs read-only)

## Resources

- **Full Contract Docs**: [DIFFERENCE_CONTRACT.md](./DIFFERENCE_CONTRACT.md)
- **DSL Reference**: [AGENTS.md](../AGENTS.md)
- **Development Guide**: [CLAUDE.md](../CLAUDE.md)
- **5IVE CLI Docs**: `5ive --help`

## Support

For issues or questions:
1. Check [AGENTS.md](../AGENTS.md) for 5IVE DSL specifics
2. Review [DIFFERENCE_CONTRACT.md](./DIFFERENCE_CONTRACT.md) for contract details
3. Run tests to validate: `npm test`
4. Enable verbose output: `node ../five-cli/dist/index.js test --verbose`
