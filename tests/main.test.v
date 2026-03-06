// CFD Unit Tests
// Validates leveraged trading math: fees, PnL, liquidation, funding rate.
// Last @test-params value is expected result for non-void functions.

// Basic arithmetic sanity
// @test-params 100 200 300
pub test_add(a: u64, b: u64) -> u64 {
    return a + b;
}

// @test-params 50 5 10
pub test_divide(a: u64, b: u64) -> u64 {
    return a / b;
}

// Open fee: fee = (collateral * fee_bps) / 10000
// net_collateral = collateral - fee
// @test-params 1000000 50 995000
pub test_open_fee_net_collateral(collateral: u64, fee_bps: u64) -> u64 {
    let fee: u64 = (collateral * fee_bps) / 10000;
    return collateral - fee;
}

// Half of open fee seeds insurance fund
// @test-params 1000000 50 2500
pub test_insurance_fund_cut(collateral: u64, fee_bps: u64) -> u64 {
    let fee: u64 = (collateral * fee_bps) / 10000;
    return fee / 2;
}

// Position size (notional)
// @test-params 1000 5 5000
pub test_position_size(collateral: u64, leverage: u64) -> u64 {
    return collateral * leverage;
}

// Long PnL: pnl = ((exit - entry) * size) / entry (exit > entry for profit)
// entry=100, exit=110, collateral=1000, lev=2 -> size=2000, pnl = (10*2000)/100 = 200
// @test-params 100 110 1000 2 200
pub test_long_pnl(entry_price: u64, exit_price: u64, collateral: u64, leverage: u64) -> u64 {
    let price_diff: u64 = exit_price - entry_price;
    let size: u64 = collateral * leverage;
    return (price_diff * size) / entry_price;
}

// Short PnL: pnl = ((entry - exit) * size) / entry (exit < entry for profit)
// entry=100, exit=90, collateral=1000, lev=2 -> size=2000, pnl = (10*2000)/100 = 200
// @test-params 100 90 1000 2 200
pub test_short_pnl(entry_price: u64, exit_price: u64, collateral: u64, leverage: u64) -> u64 {
    let price_diff: u64 = entry_price - exit_price;
    let size: u64 = collateral * leverage;
    return (price_diff * size) / entry_price;
}

// Liquidation threshold = (collateral * maint_margin) / 10000
// @test-params 1000000 3000 300000
pub test_liq_threshold(collateral: u64, maint_margin: u64) -> u64 {
    return (collateral * maint_margin) / 10000;
}

// Loss exceeds liq_threshold -> liquidatable
// @test-params 350000 300000 true
pub test_is_liquidatable(loss: u64, liq_threshold: u64) -> bool {
    return loss >= liq_threshold;
}

// Loss below liq_threshold -> not liquidatable
// @test-params 200000 300000 false
pub test_not_liquidatable(loss: u64, liq_threshold: u64) -> bool {
    return loss >= liq_threshold;
}

// Funding rate: total_funding = (notional * rate_bps * hours) / 10000
// notional=5000, rate=1bps, hours=24 -> (5000*1*24)/10000 = 12
// @test-params 5000 1 24 12
pub test_funding_accrual(notional: u64, rate_bps: u64, hours: u64) -> u64 {
    return (notional * rate_bps * hours) / 10000;
}

// Settled amount with positive PnL: settled = collateral + pnl - close_fee
// @test-params 1000000 50 50000 1045000
pub test_settlement_profit(collateral: u64, fee_bps: u64, pnl: u64) -> u64 {
    let gross: u64 = collateral + pnl;
    let fee: u64 = (collateral * fee_bps) / 10000;
    return gross - fee;
}

// Settled amount with loss: clamp to zero if loss >= collateral
// @test-params 1000000 1200000 0
pub test_settlement_total_loss(collateral: u64, loss: u64) -> u64 {
    if (loss >= collateral) {
        return 0;
    }
    return collateral - loss;
}

// Leverage within max allowed
// @test-params 5 10 true
pub test_leverage_within_limit(leverage: u64, max_leverage: u64) -> bool {
    return leverage <= max_leverage;
}

// Leverage exceeds max
// @test-params 11 10 false
pub test_leverage_exceeds_limit(leverage: u64, max_leverage: u64) -> bool {
    return leverage <= max_leverage;
}
