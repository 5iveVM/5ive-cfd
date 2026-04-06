# 5IVE Difference Contract - Architecture Guide

## System Overview

```
┌─────────────────────────────────────────────────────────────────┐
│                     User Application                             │
│  (Web UI, CLI, Trading Bot, or Mobile App)                       │
└──────────────────────┬──────────────────────────────────────────┘
                       │
                       ├─── 1. Initialize Contract ────┐
                       │                               │
                       ├─── 2. Open Position ──────────┤
                       │                               │
                       ├─── 3. Close Position ─────────│
                       │                               │
                       └─── 4. Query Position ────────┤
                                                      │
                       ┌──────────────────────────────┘
                       │
                       ▼
        ┌──────────────────────────────────┐
        │  5IVE VM Program (on Solana)     │
        │  (5ive-cfd contract bytecode)    │
        └──────────────────────────────────┘
                       │
          ┌────────────┼────────────┐
          │            │            │
          ▼            ▼            ▼
     ┌─────────┐ ┌──────────┐ ┌──────────────┐
     │Contract │ │Position  │ │SPL Token CPI │
     │Account  │ │Account   │ │(Transfers)   │
     └─────────┘ └──────────┘ └──────────────┘
          │            │            │
          └────────────┼────────────┘
                       │
              ┌────────▼────────┐
              │  On-Chain State │
              │  (Solana Ledger)│
              └─────────────────┘
```

## Account Model

### 1. DifferenceContract Account

**Purpose**: Central configuration and state management

**Fields**:
```
╔════════════════════════════════════════════════════════════╗
║                    DifferenceContract                      ║
╠════════════════════════════════════════════════════════════╣
║ authority: pubkey          │ Admin who controls parameters ║
║ treasury: pubkey           │ Collects fees, pays settlements║
║ total_positions: u64       │ Counter of all positions ever  ║
║ fee_basis_points: u64      │ Trading fee (50 = 0.5%)       ║
║ max_leverage: u64          │ Maximum leverage allowed       ║
║ maintenance_margin: u64    │ Liquidation threshold          ║
╚════════════════════════════════════════════════════════════╝
```

**Initialization**:
```
Authority creates: DifferenceContract @init(space=256)
└─ Storage cost: ~256 bytes on Solana ledger
```

### 2. Position Account (Per User)

**Purpose**: Track individual leveraged positions

**Fields**:
```
╔════════════════════════════════════════════════════════════╗
║                       Position                             ║
╠════════════════════════════════════════════════════════════╣
║ user: pubkey              │ Position owner                  ║
║ entry_price: u64          │ Entry price (100 = $100)       ║
║ exit_price: u64           │ Exit price (0 if open)         ║
║ collateral_amount: u64    │ Collateral in tokens           ║
║ leverage: u64             │ Leverage multiplier (1-10x)    ║
║ is_long: bool             │ Long (true) or Short (false)   ║
║ is_active: bool           │ Open (true) or Closed (false)  ║
║ created_at: u64           │ Creation timestamp             ║
║ closed_at: u64            │ Closure timestamp              ║
║ pnl: i64                  │ Realized PnL (0 if open)       ║
║ treasury: pubkey          │ Reference to contract treasury ║
║ collateral_token_mint: pk │ Token mint (reserved)          ║
╚════════════════════════════════════════════════════════════╝
```

**Per-Position Storage**:
```
Each user creates: Position @init(space=512)
└─ Storage cost: ~512 bytes per position
```

### Account Hierarchy

```
┌─────────────────────────────────────┐
│     DifferenceContract (Singleton)   │
│  Owned by 5IVE VM Program           │
└──────────────┬──────────────────────┘
               │
      ┌────────┴──────────┐
      │                   │
      ▼                   ▼
  ┌─────────┐         ┌─────────┐
  │Position │         │Position │
  │ #1      │         │ #2      │
  │ User A  │         │ User B  │
  └─────────┘         └─────────┘
      │                   │
      ├─ Collateral ──┐   ├─ Collateral ──┐
      └─ PnL calc    │   └─ PnL calc    │
                     ▼                   ▼
               ┌──────────────────────────────┐
               │  SPL Token Accounts          │
               │  (User & Treasury)           │
               └──────────────────────────────┘
```

## Function Call Flow

### Initialize Contract

```
User Calls: init_contract()
    ↓
5IVE VM executes with parameters:
    ├─ contract: DifferenceContract @init ← New account created
    ├─ authority: account @signer ← Must sign
    └─ treasury: account ← Treasury address
    ↓
Contract State Set:
    ├─ authority = User's pubkey
    ├─ treasury = Treasury pubkey
    ├─ fee_basis_points = 50 (0.5%)
    ├─ max_leverage = 10
    └─ total_positions = 0
    ↓
Result: ✓ Contract ready to accept positions
```

### Open Position

```
User Calls: open_position()
    ↓
Parameters:
    ├─ entry_price = 100
    ├─ collateral = 1000 tokens
    ├─ leverage = 3x
    └─ is_long = true
    ↓
Validation:
    ├─ leverage (3) <= max_leverage (10) ✓
    ├─ collateral (1000) > 0 ✓
    └─ entry_price (100) > 0 ✓
    ↓
Fee Calculation:
    └─ fee = (1000 × 50) / 10000 = 5 tokens
    ↓
SPL Token Transfer:
    └─ User Account -1005 tokens→ Treasury Account
    ↓
Position Created:
    ├─ entry_price = 100
    ├─ collateral_amount = 1000
    ├─ leverage = 3
    ├─ position_size = 3000 (notional)
    └─ is_active = true
    ↓
State Updated:
    └─ total_positions = 1
    ↓
Result: ✓ Position #1 opened for User A
```

### Close Position

```
User Calls: close_position(exit_price = 105)
    ↓
Validation:
    ├─ position.user == signer ✓
    ├─ position.is_active == true ✓
    └─ exit_price (105) > 0 ✓
    ↓
PnL Calculation (Long):
    ├─ price_diff = 105 - 100 = 5
    ├─ position_size = 1000 × 3 = 3000
    └─ pnl = (5 × 3000) / 100 = 150
    ↓
Settlement Amount:
    ├─ pnl (150) >= 0 ✓
    └─ settlement = 1000 + 150 = 1150 tokens
    ↓
SPL Token Transfer:
    └─ Treasury Account -1150 tokens→ User Account
    ↓
Position Updated:
    ├─ exit_price = 105
    ├─ is_active = false
    ├─ pnl = 150
    └─ closed_at = current_timestamp
    ↓
Result: ✓ Position closed, 1150 tokens returned (150 profit realized)
```

## Data Flow Diagrams

### Opening a Position

```
┌──────────────────────────────────────────────────────┐
│ User initiates open_position(...)                    │
└──────────────┬───────────────────────────────────────┘
               │
               ▼ Parse parameters
        ┌─────────────────────────────────┐
        │ Entry Price: 100                │
        │ Collateral: 1000 tokens         │
        │ Leverage: 3x                    │
        │ Direction: Long                 │
        └────────┬────────────────────────┘
                 │
        ┌────────▼────────┐
        │ Validate inputs │
        ├─────────────────┤
        │ leverage OK?    │ ─── Yes ──────┐
        │ collateral > 0? │               │
        │ price > 0?      │               │
        └────────┬────────┘               │
                 │                        │
                 No (Fail)                │
                 │                        ▼
                 └─ Error thrown    ┌─────────────────┐
                                    │ Calculate fees  │
                                    │ 5 tokens (0.5%) │
                                    └────────┬────────┘
                                             │
                                    ┌────────▼──────────┐
                                    │ Transfer SPL      │
                                    │ User → Treasury   │
                                    │ 1005 tokens       │
                                    └────────┬──────────┘
                                             │
                                    ┌────────▼──────────────┐
                                    │ Create Position      │
                                    │ Store on-chain       │
                                    │ is_active = true     │
                                    └────────┬──────────────┘
                                             │
                                    ┌────────▼───────────┐
                                    │ Increment counter  │
                                    │ total_positions++  │
                                    └────────┬───────────┘
                                             │
                                             ▼
                                    ✓ Position opened
```

### Closing a Position & Settling

```
┌────────────────────────────────────────────────┐
│ User initiates close_position(exit_price=105) │
└──────────────┬─────────────────────────────────┘
               │
        ┌──────▼───────────┐
        │ Validate owner   │ ─── OK ──────┐
        │ position active? │              │
        │ price > 0?       │              │
        └──────┬───────────┘              │
               │                          ▼
        Fail ──┴─ Error      ┌─────────────────────────┐
                              │ Calculate PnL (Long):  │
                              │ (105 - 100) × 3000/100 │
                              │ = 150 tokens profit    │
                              └────────┬────────────────┘
                                       │
                              ┌────────▼─────────────┐
                              │ Determine settlement │
                              │ if PnL >= 0:         │
                              │   settlement = 1150  │
                              │ else:                │
                              │   if loss >= 1000:   │
                              │     settlement = 0   │
                              └────────┬─────────────┘
                                       │
                              ┌────────▼─────────────┐
                              │ Transfer SPL back    │
                              │ Treasury → User      │
                              │ 1150 tokens          │
                              └────────┬─────────────┘
                                       │
                              ┌────────▼─────────────────┐
                              │ Update position state   │
                              │ exit_price = 105        │
                              │ pnl = 150               │
                              │ is_active = false       │
                              └────────┬─────────────────┘
                                       │
                                       ▼
                              ✓ Position closed
                              ✓ 150 profit realized
```

## SPL Token Integration

### Transfer Flow

```
┌──────────────────────────────────────────────────────────┐
│                    SPL Token Program                      │
│          (55555SyrYLzydvDMBhAL8uo6h4WETHTm81z8btf6nAVJ) │
└───────────────────┬──────────────────────────────────────┘
                    │
        ┌───────────┼───────────┐
        │           │           │
        ▼           ▼           ▼
    ┌────────┐ ┌────────┐ ┌────────────┐
    │Transfer│ │ Burn   │ │Transfer    │
    │(Simple)│ │        │ │(Checked)   │
    └────────┘ └────────┘ └────────────┘
        │                       │
        │ Used for:             │ Used for:
        │ • Opening position    │ • Verified decimals
        │ • Closing position    │ • Safe multi-token
        │ • Settlement          │   transfers
        │                       │
        ▼                       ▼
    ┌─────────────────────────────────────┐
    │       Token Account Updates         │
    │                                     │
    │  User Account: 10000 → 9000        │
    │  (paid 1000 collateral + 5 fee)   │
    │                                     │
    │  Treasury Account: 0 → 1005         │
    │  (received collateral + fee)        │
    └─────────────────────────────────────┘
```

### Accounts Required for SPL Transfer

```
SPL Transfer Instruction needs:
    ├─ source: User's token account (writable)
    │   └─ Must have >= (collateral + fee) balance
    │
    ├─ destination: Treasury's token account (writable)
    │   └─ Will receive tokens
    │
    ├─ authority: Owner of source account (signer)
    │   └─ Must sign to authorize transfer
    │
    └─ amount: Number of tokens to transfer
        └─ Includes collateral + protocol fee
```

## Fee Flow

```
┌─────────────────────────────────────┐
│  Opening Position                   │
│  Collateral: 1000 tokens            │
├─────────────────────────────────────┤
│ Fee = 1000 × fee_basis_points / 10k │
│ Fee = 1000 × 50 / 10000             │
│ Fee = 5 tokens                      │
├─────────────────────────────────────┤
│ Total Transfer = 1000 + 5 = 1005    │
└─────────────────────────────────────┘
                │
        ┌───────▼────────┐
        │ User Balance   │ Treasury Balance
        │ 10000 → 8995   │ 0 → 1005
        └────────────────┘
                          ↓
                    Fee Distribution:
                    • Protocol: 1005
                    • User: Keeps position
                    • (No profit/loss yet)
```

## Liquidation Scenario

```
Opening Position:
    Entry: 100, Collateral: 1000, Leverage: 5x
    Position Size = 5000

Market Moves Downward:
    Exit Price: 50
    Price Diff = 50 - 100 = -50
    PnL = (-50 × 5000) / 100 = -2500

Settlement Calculation:
    pnl = -2500 (loss)
    loss = 2500
    loss (2500) >= collateral (1000)? YES
    ↓
    settlement = 0  ← LIQUIDATED
    ↓
    User receives 0 tokens
    Account wiped due to insufficient margin

Positions Liquidated When:
    |PnL| ≥ Collateral
```

## Permission Model

```
┌───────────────────────────────────┐
│   Who Can Do What                 │
├───────────────────────────────────┤
│                                   │
│ ANYONE:                          │
│  ├─ open_position()              │
│  ├─ close_position() [own only]  │
│  └─ query functions              │
│     (get_position, calc PnL)      │
│                                   │
│ CONTRACT AUTHORITY ONLY:         │
│  ├─ update_fees()                │
│  ├─ update_leverage_limits()     │
│  └─ (future: emergency pause)    │
│                                   │
│ SPL TOKEN AUTHORITY:             │
│  └─ approve transfers            │
│                                   │
└───────────────────────────────────┘
```

## State Transitions

### Contract Lifecycle

```
Uninitialized
    ↓
    [init_contract]
    ↓
Initialized (Ready)
    ├─ Accept positions
    ├─ Update fees (admin)
    └─ Update leverage (admin)
```

### Position Lifecycle

```
Non-existent
    ↓
    [open_position]
    ↓
Active (Open)
    ├─ User can query PnL
    ├─ Position earning/losing
    └─ Can be closed anytime
    ↓
    [close_position]
    ↓
Inactive (Closed)
    ├─ Final PnL recorded
    ├─ Settlement paid
    └─ Cannot reopen
```

## Compute Unit Estimation

Approximate on-chain compute costs:

```
Operation              │ Estimated CU
───────────────────────┼────────────────
init_contract()        │ ~5,000 CU
open_position()        │ ~15,000 CU (incl. SPL transfer)
close_position()       │ ~15,000 CU (incl. SPL transfer)
get_position()         │ ~1,000 CU
calculate_unrealized_pnl() │ ~2,000 CU
update_fees()          │ ~3,000 CU
───────────────────────┴────────────────

Typical user session:
    init_contract (1x):      ~5,000
    open_position (1x):      ~15,000
    close_position (1x):     ~15,000
    ─────────────────────────────────
    Total:                   ~35,000 CU

    At ~200 μLamports/CU = 7,000 Lamports ≈ 0.00007 SOL
```

## Error Handling

```
Validation Errors:
    ├─ Leverage > max_leverage
    │  └─ Error: "Leverage exceeds maximum"
    │
    ├─ Collateral <= 0
    │  └─ Error: "Collateral must be positive"
    │
    ├─ Entry price <= 0
    │  └─ Error: "Invalid entry price"
    │
    ├─ Position not owned by caller
    │  └─ Error: "Unauthorized position access"
    │
    └─ Position not active
       └─ Error: "Position already closed"

SPL Token Errors:
    ├─ Insufficient collateral balance
    │  └─ Error: "Insufficient token balance"
    │
    └─ Invalid token authority
       └─ Error: "Invalid signer for token operation"
```

## Next Steps

- Review [DIFFERENCE_CONTRACT.md](./DIFFERENCE_CONTRACT.md) for API details
- See [QUICK_START.md](./QUICK_START.md) for implementation guide
- Check [AGENTS.md](../AGENTS.md) for 5IVE DSL language reference
