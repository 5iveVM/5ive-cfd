# 5IVE Difference Contract (CFD) Documentation

## Overview

A **Difference Contract** (also known as a **Contract for Difference** or **CFD**) is a derivative financial instrument that allows traders to profit or lose based on the price difference of an underlying asset between entry and exit points, without owning the asset itself.

This 5IVE implementation provides:
- **Leveraged trading** with configurable leverage (up to 10x default)
- **Long and short positions** for both uptrend and downtrend betting
- **SPL Token collateral** for on-chain settlement
- **Automated PnL calculation** with settlement
- **Admin controls** for fees and risk parameters

## Contract Architecture

### Core Accounts

#### 1. **DifferenceContract** (State)
Main contract configuration and counters.

```
authority: pubkey          # Admin authority (can update fees/leverage)
treasury: pubkey           # Revenue collection account
total_positions: u64       # Counter of all positions opened
fee_basis_points: u64      # Trading fee (50 = 0.5%)
max_leverage: u64          # Maximum allowed leverage (10x default)
maintenance_margin: u64    # Liquidation threshold (3000 = 30%)
```

#### 2. **Position** (Per-User)
Records individual leveraged positions.

```
user: pubkey               # Position owner
collateral_token_mint: pubkey    # Mint of collateral token (reserved)
entry_price: u64           # Entry price (e.g., 100 for $100)
exit_price: u64            # Exit price at closure
collateral_amount: u64     # Collateral deposited (in tokens)
leverage: u64              # Applied leverage multiplier (1-10x)
is_long: bool              # true = bet on price up, false = bet on price down
is_active: bool            # true while position is open
created_at: u64            # Block timestamp of creation
closed_at: u64             # Block timestamp of closure
pnl: i64                   # Realized P&L at closure
treasury: pubkey           # Reference to contract treasury
```

### SPL Token Interface

The contract integrates with SPL Token via three key operations:

```v
transfer(source, destination, authority, amount)
  → Transfers user collateral to treasury

transfer_checked(source, mint, destination, authority, amount, decimals)
  → Safely transfers with decimals validation

burn(account, mint, authority, amount)
  → Optional: burn losing collateral
```

## Trading Mechanics

### Opening a Position

When a trader opens a position with:
- **Entry Price**: 100
- **Collateral**: 1000 tokens
- **Leverage**: 3x
- **Direction**: Long

The contract:
1. **Calculates fees**: 1000 × 50bp / 10000 = 5 tokens
2. **Transfers**: 1005 tokens from user to treasury
3. **Stores position** with entry_price = 100, leverage = 3, is_long = true
4. **Creates PDA** for this specific position

**Position Size** (notional): 1000 × 3 = 3000 tokens worth of exposure

### Profit & Loss Calculation

**For LONG positions** (betting price goes UP):
```
PnL = (exit_price - entry_price) × position_size / entry_price
    = (exit_price - entry_price) × (collateral × leverage) / entry_price
```

**Example**: Entry 100, Exit 105, Collateral 1000, Leverage 3
```
Position Size = 1000 × 3 = 3000
Price Diff = 105 - 100 = 5
PnL = (5 × 3000) / 100 = 150 tokens profit
Settlement = 1000 + 150 = 1150 tokens returned
```

**For SHORT positions** (betting price goes DOWN):
```
PnL = -(exit_price - entry_price) × position_size / entry_price
    = (entry_price - exit_price) × (collateral × leverage) / entry_price
```

**Example**: Entry 100, Exit 95, Collateral 1000, Leverage 2
```
Position Size = 1000 × 2 = 2000
Price Diff = 95 - 100 = -5
PnL = -(-5 × 2000) / 100 = 100 tokens profit
Settlement = 1000 + 100 = 1100 tokens returned
```

### Liquidation

If losses exceed the collateral amount:

```
Loss = |PnL| = 150 tokens (on 1000 collateral = 15% loss)
Settlement = 1000 - 150 = 850 tokens

But if: Loss = 1200 tokens (on 1000 collateral)
Settlement = 0 (account fully liquidated)
```

The user loses their entire collateral deposit.

## Public Functions

### Admin Functions

#### `init_contract(contract, authority, treasury)`
Initialize the difference contract with admin and treasury accounts.

**Parameters**:
- `contract: DifferenceContract @mut @init` - The contract state account to initialize
- `authority: account @signer` - Admin keypair (must sign)
- `treasury: account` - Treasury account for collecting fees and settlement

**Returns**: None

**Example**:
```bash
5ive execute <SCRIPT_ACCOUNT> --function init_contract \
  --params '[<CONTRACT_PUBKEY>, <AUTHORITY_PUBKEY>, <TREASURY_PUBKEY>]'
```

---

#### `update_fees(contract, authority, new_fee_basis_points)`
Update trading fee (admin only).

**Parameters**:
- `contract: DifferenceContract @mut` - Contract state
- `authority: account @signer` - Must match contract authority
- `new_fee_basis_points: u64` - New fee in basis points (max 1000 = 10%)

**Example**:
```bash
# Set fee to 1% (100 basis points)
5ive execute <SCRIPT_ACCOUNT> --function update_fees \
  --params '[<CONTRACT_PUBKEY>, <AUTHORITY_KEYPAIR>, 100]'
```

---

#### `update_leverage_limits(contract, authority, new_max_leverage)`
Update maximum allowed leverage (admin only).

**Parameters**:
- `contract: DifferenceContract @mut` - Contract state
- `authority: account @signer` - Must match contract authority
- `new_max_leverage: u64` - New max leverage (1-100x)

**Example**:
```bash
# Set max leverage to 5x
5ive execute <SCRIPT_ACCOUNT> --function update_leverage_limits \
  --params '[<CONTRACT_PUBKEY>, <AUTHORITY_KEYPAIR>, 5]'
```

### Trading Functions

#### `open_position(contract, position, user, source_token, treasury_token, token_authority, entry_price, collateral_amount, leverage, is_long)`

Open a new leveraged position (long or short).

**Parameters**:
- `contract: DifferenceContract @mut` - Contract state
- `position: Position @mut @init` - New position account (will be created)
- `user: account @signer` - Position owner (must sign)
- `source_token: account @mut` - User's token account (collateral source)
- `treasury_token: account @mut` - Treasury's token account (collateral destination)
- `token_authority: account @signer` - SPL token authority (must sign)
- `entry_price: u64` - Entry price in basis points (e.g., 100 = $100)
- `collateral_amount: u64` - Collateral in smallest token units
- `leverage: u64` - Leverage multiplier (1-10x)
- `is_long: bool` - true for long, false for short

**Returns**: `u64` - Position index (counter)

**Validations**:
- Leverage ≤ max_leverage
- Collateral > 0
- Entry price > 0

**Side Effects**:
- Transfers collateral + fee to treasury
- Creates position account
- Increments total_positions counter

**Example** (TypeScript):
```typescript
const { positionPubkey } = await openPosition(
  connection,
  payer,
  contractPubkey,
  payer.publicKey.toBase58(),
  userTokenAccount,        // User's USDC account
  treasuryTokenAccount,    // Treasury's USDC account
  tokenAuthority,          // SPL Token program
  100,                     // Entry price: $100
  1000000000,              // Collateral: 1000 USDC (with decimals)
  3,                       // 3x leverage
  true,                    // Long position
  DEVNET_FIVE_VM_PROGRAM_ID,
  abi
);
```

---

#### `close_position(contract, position, user, treasury_token, user_token, treasury_authority, exit_price)`

Close an active position and settle PnL.

**Parameters**:
- `contract: DifferenceContract @mut` - Contract state
- `position: Position @mut` - The position to close
- `user: account @signer` - Position owner (must sign)
- `treasury_token: account @mut` - Treasury's token account (settlement source)
- `user_token: account @mut` - User's token account (settlement destination)
- `treasury_authority: account @signer` - SPL authority for transfer (must sign)
- `exit_price: u64` - Exit price in basis points

**Returns**: `i64` - Realized PnL

**Validations**:
- Position owner matches signer
- Position is active
- Exit price > 0

**Side Effects**:
- Calculates PnL based on entry/exit prices
- Marks position as inactive
- Transfers settlement amount back to user
- Updates position.pnl field

**Example** (TypeScript):
```typescript
const { pnl } = await closePosition(
  connection,
  payer,
  contractPubkey,
  positionPubkey,
  payer.publicKey.toBase58(),
  treasuryTokenAccount,
  userTokenAccount,
  treasuryAuthority,
  105,  // Exit price: $105 (5% gain for longs)
  DEVNET_FIVE_VM_PROGRAM_ID,
  abi
);
console.log(`Realized PnL: ${pnl}`);
```

### Query Functions

#### `get_position(position) -> (pubkey, u64, u64, u64, bool)`

Retrieve active position details.

**Returns**: Tuple of (user, entry_price, collateral_amount, leverage, is_active)

---

#### `calculate_unrealized_pnl(position, current_price) -> i64`

Calculate unrealized PnL for an active position at a given price.

**Parameters**:
- `position: Position` - Active position
- `current_price: u64` - Current market price

**Returns**: `i64` - Current unrealized PnL

**Example**:
```v
let unrealized = calculate_unrealized_pnl(my_position, 102);
// If long at 100, 2x leverage, 1000 collateral:
// unrealized = (102 - 100) * 2000 / 100 = 40 tokens
```

---

#### `get_contract_state(contract) -> (pubkey, u64, u64, u64)`

Retrieve contract configuration.

**Returns**: Tuple of (authority, total_positions, fee_basis_points, max_leverage)

---

#### `get_position(position) -> (pubkey, u64, u64, u64, bool)`

Retrieve position metadata.

**Returns**: Tuple of (user, entry_price, collateral_amount, leverage, is_active)

## Test Suite

The contract includes comprehensive tests in `tests/main.test.v`:

### Arithmetic Tests
- `test_add` - Basic addition
- `test_divide` - Integer division

### Fee Calculations
- `test_fee_calculation` - 0.5% fee on collateral
- `test_fee_basis_points` - Generic basis points calculation

### PnL Scenarios
- `test_long_pnl` - Long position profit formula
- `test_short_pnl_loss` - Short position loss scenario
- `test_long_position_profit` - Profitable long + settlement
- `test_long_position_liquidation` - Total loss scenario (account wiped)
- `test_short_position_profit` - Profitable short position

### Validation
- `test_leverage_within_limit` - Leverage validation
- `test_price_difference` - Price delta calculation
- `test_position_size` - Notional exposure calculation

**Running tests**:
```bash
npm test                           # Run all tests
node ../five-cli/dist/index.js test --filter "test_long"    # Run long-related tests
node ../five-cli/dist/index.js test --watch                 # Continuous testing
```

## Client Usage

### Compilation

```bash
# Build the contract
npm run build

# Build with optimizations
npm run build:release
```

This generates `build/main.five` with the compiled bytecode and ABI.

### On-Chain Execution

The TypeScript client (`client/main.ts`) demonstrates:

```bash
# Build and run client
npm run client:build
npm run client:run
```

### Client Workflow

1. **Initialize Contract**
   - Creates main contract state account
   - Sets authority and treasury
   - Saves state to `contract-state.json`

2. **Open Position**
   - Creates position account
   - Transfers collateral + fee
   - Returns position pubkey
   - Saves state to `position-state.json`

3. **Close Position**
   - Calculates realized PnL
   - Settles tokens back to user
   - Updates position status
   - Prints PnL result

### Configuration

Edit `client/main.ts` to customize:

```typescript
const DEVNET_RPC_URL = 'https://api.devnet.solana.com';
const DEVNET_FIVE_VM_PROGRAM_ID = '5ive5hbC3aRsvq37MP5m4sHtTSFxT4Cq1smS4ddyWJ6h';

// Override accounts for specific functions
const ACCOUNT_OVERRIDES = {
  init_contract: {
    contract: '<YOUR_CONTRACT_PUBKEY>',
    authority: '<YOUR_AUTHORITY>',
    treasury: '<YOUR_TREASURY>'
  }
};
```

## Example Scenarios

### Scenario 1: Profitable Long Trade

```
Entry Price: 1000
Exit Price: 1100
Collateral: 10 SOL
Leverage: 2x
Direction: Long

Position Size = 10 * 2 = 20 SOL notional
Price Change = 1100 - 1000 = 100
PnL = (100 * 20) / 1000 = 2 SOL profit
Settlement = 10 + 2 = 12 SOL returned
```

### Scenario 2: Loss on Short (Price Went Up)

```
Entry Price: 1000
Exit Price: 1200
Collateral: 10 SOL
Leverage: 3x
Direction: Short

Position Size = 10 * 3 = 30 SOL notional
Price Change = 1200 - 1000 = 200
PnL = -(200 * 30) / 1000 = -6 SOL loss
Settlement = 10 - 6 = 4 SOL returned
```

### Scenario 3: Liquidation

```
Entry Price: 1000
Exit Price: 500
Collateral: 10 SOL
Leverage: 5x
Direction: Long

Position Size = 10 * 5 = 50 SOL notional
Price Change = 500 - 1000 = -500
PnL = (-500 * 50) / 1000 = -25 SOL loss
Loss (25 SOL) > Collateral (10 SOL) → Settlement = 0 (liquidated)
```

## Risk Management

### Key Parameters

| Parameter | Default | Max | Purpose |
|-----------|---------|-----|---------|
| `max_leverage` | 10x | 100x | Limits position size |
| `fee_basis_points` | 50 (0.5%) | 1000 (10%) | Revenue collection |
| `maintenance_margin` | 30% | N/A | Liquidation threshold |

### Liquidation Logic

A position is fully liquidated when:
```
|PnL| >= Collateral
```

Partial liquidation is not implemented—losses either:
1. Reduce the settlement amount (if |PnL| < collateral)
2. Result in 0 settlement (if |PnL| >= collateral)

### Slippage & Price Feeds

**Note**: This contract does not include an oracle or price feed. Entry and exit prices are specified by the caller. In production, integrate:
- **Switchboard Protocol** for on-chain price data
- **Pyth Network** for low-latency price feeds
- **Custom oracle** with trusted price providers

## Security Considerations

### Current Implementation

✅ **Implemented**:
- Authority checks on admin functions
- Validation of leverage limits
- Position ownership verification
- SPL Token CPI for secure transfers

⚠️ **Not Implemented** (for production readiness):
- Price feed validation
- Liquidation automation
- Slippage protection
- Reentrancy guards
- Pause/freeze mechanisms

### Recommendations

1. **Add Price Oracle Integration**
   - Fetch prices from Pyth or Switchboard
   - Implement staleness checks

2. **Implement Liquidation Automation**
   - Allow liquidators to close underwater positions
   - Reward liquidators with portion of loss

3. **Add Slippage Protection**
   - Require price to stay within tolerance bands
   - Use time-weighted average price (TWAP)

4. **Emergency Controls**
   - Admin pause function for positions
   - Freeze new position opening

5. **Audit Before Mainnet**
   - Contract audited by professional security firm
   - Bug bounty program

## Troubleshooting

### Common Errors

**Error: "Leverage exceeds maximum"**
- Check `max_leverage` setting in contract state
- Reduce your leverage multiplier

**Error: "Position not found"**
- Ensure position account is initialized via `open_position`
- Verify position pubkey matches

**Error: "Insufficient collateral"**
- SPL token account doesn't have enough balance
- Request airdrop or transfer tokens

**Error: "Position already closed"**
- Position marked inactive
- Can only close active positions

### Testing Locally

```bash
# Test arithmetic and PnL calculations
npm test --filter "test_long"

# Watch mode for rapid iteration
node ../five-cli/dist/index.js test --watch

# Verbose output for debugging
node ../five-cli/dist/index.js test --verbose
```

## Future Enhancements

1. **Partial Position Closing** - Close fractional position amounts
2. **Position Modification** - Adjust leverage or add collateral
3. **Automated Market Making** - Pool-based counter-party model
4. **Options Integration** - Combine with options primitives
5. **Multi-Asset Support** - Trade price differences across token pairs

## References

- [AGENTS.md](../AGENTS.md) - 5IVE DSL comprehensive reference
- [CLAUDE.md](../CLAUDE.md) - Development workflow guide
- [SPL Token Documentation](https://docs.solana.com/developing/intro/transaction_fees#spl-token)
- [Solana Program Examples](https://github.com/solana-labs/solana-program-library/tree/master/token/program)
