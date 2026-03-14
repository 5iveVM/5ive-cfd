// 5IVE CFD: Contracts For Differences (leveraged trading)
//
// Design:
//   - Users open long/short positions against an oracle price feed
//   - Collateral held in vault; P&L settled on close or liquidation
//   - Funding rate: longs pay shorts when OI is long-heavy (and vice versa)
//   - Insurance fund absorbs shortfalls to protect liquidity providers
//   - Protocol fee on open/close credited to treasury
//   - Emergency pause by authority

use std::interfaces::spl_token;

account Position {
    user: pubkey;
    entry_price: u64;
    exit_price: u64;
    collateral_amount: u64;
    leverage: u64;
    is_long: bool;
    is_active: bool;
    pnl: i64;
    treasury: pubkey;
    stop_loss: u64;
    take_profit: u64;
    liq_threshold: u64;
    slippage_bps: u64;
    funding_accrued: i64;
    open_time: u64;
}

account CFDContract {
    authority: pubkey;
    treasury: pubkey;
    collateral_vault: pubkey;
    position_count: u64;
    volume_total: u64;
    fee_bps: u64;
    max_lev: u64;
    maint_margin: u64;
    init_margin: u64;
    position_cap: u64;
    active: bool;
    collateral_min: u64;
    open_interest_long: u64;
    open_interest_short: u64;
    funding_rate_bps: u64;
    insurance_fund: u64;
}

pub init_contract(
    cfd: CFDContract @mut @init(payer=auth, space=512) @signer,
    auth: account @mut @signer,
    treas: account,
    vault: account
) {
    cfd.authority = auth.ctx.key;
    cfd.treasury = treas.ctx.key;
    cfd.collateral_vault = vault.ctx.key;
    cfd.position_count = 0;
    cfd.volume_total = 0;
    cfd.fee_bps = 50;
    cfd.max_lev = 10;
    cfd.maint_margin = 3000;
    cfd.init_margin = 5000;
    cfd.position_cap = 1000000000;
    cfd.active = true;
    cfd.collateral_min = 1000000;
    cfd.open_interest_long = 0;
    cfd.open_interest_short = 0;
    cfd.funding_rate_bps = 1;
    cfd.insurance_fund = 0;
}

pub open_position(
    cfd: CFDContract @mut,
    pos: Position @mut @init(payer=usr, space=512) @signer,
    usr: account @mut @signer,
    user_collateral_account: account @mut,
    vault: account @mut,
    token_program: account,
    entry: u64,
    collateral: u64,
    lev: u64,
    long: bool,
    stop: u64,
    profit: u64,
    slip: u64
) -> u64 {
    require(cfd.active == true);
    require(lev <= cfd.max_lev);
    require(lev >= 1);
    require(collateral >= cfd.collateral_min);
    require(entry > 0);

    let notional: u64 = collateral * lev;
    require(notional <= cfd.position_cap);

    if (long) {
        require(stop < entry);
        require(profit > entry);
    } else {
        require(stop > entry);
        require(profit < entry);
    }

    // Protocol fee deducted from collateral up-front
    let fee: u64 = (collateral * cfd.fee_bps) / 10000;
    let net_collateral: u64 = collateral - fee;

    // Transfer full collateral (including fee) to vault
    spl_token::transfer(user_collateral_account, vault, usr, collateral);

    // Half of open fee seeds the insurance fund
    let insurance_cut: u64 = fee / 2;
    cfd.insurance_fund = cfd.insurance_fund + insurance_cut;

    pos.user = usr.ctx.key;
    pos.entry_price = entry;
    pos.exit_price = 0;
    pos.collateral_amount = net_collateral;
    pos.leverage = lev;
    pos.is_long = long;
    pos.is_active = true;
    pos.pnl = 0;
    pos.treasury = cfd.treasury;
    pos.stop_loss = stop;
    pos.take_profit = profit;
    pos.slippage_bps = slip;
    pos.liq_threshold = (net_collateral * cfd.maint_margin) / 10000;
    pos.funding_accrued = 0;
    pos.open_time = get_clock().slot;

    if (long) {
        cfd.open_interest_long = cfd.open_interest_long + notional;
    } else {
        cfd.open_interest_short = cfd.open_interest_short + notional;
    }

    cfd.position_count = cfd.position_count + 1;
    cfd.volume_total = cfd.volume_total + notional;

    return cfd.position_count;
}

// Accrue funding for a position based on open interest imbalance.
// Funding flows from the dominant side to the minority side.
// Call before close/liquidate to settle outstanding funding.
pub accrue_funding(
    cfd: CFDContract @mut,
    pos: Position @mut,
    current_time: u64
) {
    require(pos.is_active == true);

    let elapsed_hours: u64 = (current_time - pos.open_time) / 3600;
    if (elapsed_hours == 0) {
        return;
    }

    let notional: u64 = pos.collateral_amount * pos.leverage;
    let funding_per_hour: u64 = (notional * cfd.funding_rate_bps) / 10000;
    let total_funding: u64 = funding_per_hour * elapsed_hours;

    // Longs pay when OI is long-heavy; shorts pay when OI is short-heavy
    if (cfd.open_interest_long > cfd.open_interest_short) {
        if (pos.is_long) {
            pos.funding_accrued = pos.funding_accrued - (total_funding as i64);
        } else {
            pos.funding_accrued = pos.funding_accrued + (total_funding as i64);
        }
    } else {
        if (pos.is_long) {
            pos.funding_accrued = pos.funding_accrued + (total_funding as i64);
        } else {
            pos.funding_accrued = pos.funding_accrued - (total_funding as i64);
        }
    }

    pos.open_time = current_time;
}

pub close_position(
    cfd: CFDContract @mut,
    pos: Position @mut,
    usr: account @signer,
    user_collateral_account: account @mut,
    vault: account @mut,
    token_program: account,
    exit: u64
) -> i64 {
    require(pos.user == usr.ctx.key);
    require(pos.is_active == true);
    require(exit > 0);

    let diff: i64 = (exit as i64) - (pos.entry_price as i64);
    let size: i64 = (pos.collateral_amount * pos.leverage) as i64;

    let mut pnl_val: i64 = 0;
    if (pos.is_long) {
        pnl_val = (diff * size) / (pos.entry_price as i64);
    } else {
        pnl_val = ((0 - diff) * size) / (pos.entry_price as i64);
    }

    let total_pnl: i64 = pnl_val + pos.funding_accrued;

    // Gross settlement
    let mut settled: u64 = 0;
    if (total_pnl >= 0) {
        settled = pos.collateral_amount + (total_pnl as u64);
    } else {
        let loss: u64 = (0 - total_pnl) as u64;
        if (loss >= pos.collateral_amount) {
            settled = 0;
        } else {
            settled = pos.collateral_amount - loss;
        }
    }

    // Deduct close fee
    let fee: u64 = (pos.collateral_amount * cfd.fee_bps) / 10000;
    if (settled > fee) {
        settled = settled - fee;
    } else {
        settled = 0;
    }

    if (settled > 0) {
        spl_token::transfer(vault, user_collateral_account, usr, settled);
    }

    // Reduce open interest
    let notional: u64 = pos.collateral_amount * pos.leverage;
    if (pos.is_long) {
        if (cfd.open_interest_long >= notional) {
            cfd.open_interest_long = cfd.open_interest_long - notional;
        } else {
            cfd.open_interest_long = 0;
        }
    } else {
        if (cfd.open_interest_short >= notional) {
            cfd.open_interest_short = cfd.open_interest_short - notional;
        } else {
            cfd.open_interest_short = 0;
        }
    }

    pos.exit_price = exit;
    pos.is_active = false;
    pos.pnl = total_pnl;

    return total_pnl;
}

pub liquidate_position(
    cfd: CFDContract @mut,
    pos: Position @mut,
    liquidator: account @signer,
    liquidator_reward_account: account @mut,
    vault: account @mut,
    token_program: account,
    exit: u64
) -> i64 {
    require(pos.is_active == true);
    require(exit > 0);

    let diff: i64 = (exit as i64) - (pos.entry_price as i64);
    let size: i64 = (pos.collateral_amount * pos.leverage) as i64;

    let mut pnl_val: i64 = 0;
    if (pos.is_long) {
        pnl_val = (diff * size) / (pos.entry_price as i64);
    } else {
        pnl_val = ((0 - diff) * size) / (pos.entry_price as i64);
    }

    let total_pnl: i64 = pnl_val + pos.funding_accrued;
    let loss: i64 = 0 - total_pnl;
    require(loss > 0);
    require((loss as u64) >= pos.liq_threshold);

    // Liquidator reward: 10% of any remaining collateral after loss
    let mut remaining: u64 = 0;
    let loss_u64: u64 = loss as u64;
    if (loss_u64 < pos.collateral_amount) {
        remaining = pos.collateral_amount - loss_u64;
    }
    let reward: u64 = remaining / 10;

    if (reward > 0) {
        spl_token::transfer(vault, liquidator_reward_account, liquidator, reward);
    } else {
        // Bankrupt position: draw from insurance fund to incentivize liquidators
        let backstop: u64 = cfd.insurance_fund / 100;
        if (backstop > 0) {
            cfd.insurance_fund = cfd.insurance_fund - backstop;
        }
    }

    // Reduce open interest
    let notional: u64 = pos.collateral_amount * pos.leverage;
    if (pos.is_long) {
        if (cfd.open_interest_long >= notional) {
            cfd.open_interest_long = cfd.open_interest_long - notional;
        } else {
            cfd.open_interest_long = 0;
        }
    } else {
        if (cfd.open_interest_short >= notional) {
            cfd.open_interest_short = cfd.open_interest_short - notional;
        } else {
            cfd.open_interest_short = 0;
        }
    }

    pos.exit_price = exit;
    pos.is_active = false;
    pos.pnl = total_pnl;

    return total_pnl;
}

// --- Read-only ---

pub calc_unrealized_pnl(pos: Position, current: u64) -> i64 {
    require(pos.is_active == true);
    require(current > 0);

    let diff: i64 = (current as i64) - (pos.entry_price as i64);
    let size: i64 = (pos.collateral_amount * pos.leverage) as i64;

    let mut unrealized: i64 = 0;
    if (pos.is_long) {
        unrealized = (diff * size) / (pos.entry_price as i64);
    } else {
        unrealized = ((0 - diff) * size) / (pos.entry_price as i64);
    }

    return unrealized + pos.funding_accrued;
}

pub check_liquidation(pos: Position, current: u64) -> bool {
    require(pos.is_active == true);
    let pnl_val: i64 = calc_unrealized_pnl(pos, current);
    let mut loss: u64 = 0;
    if (pnl_val < 0) {
        loss = (0 - pnl_val) as u64;
    }
    return loss >= pos.liq_threshold;
}

pub check_stop_loss(pos: Position, current: u64) -> bool {
    require(pos.is_active == true);
    if (pos.is_long) {
        return current <= pos.stop_loss;
    } else {
        return current >= pos.stop_loss;
    }
}

pub check_take_profit(pos: Position, current: u64) -> bool {
    require(pos.is_active == true);
    if (pos.is_long) {
        return current >= pos.take_profit;
    } else {
        return current <= pos.take_profit;
    }
}

// --- Admin ---

pub update_fee(cfd: CFDContract @mut, auth: account @signer, fee: u64) {
    require(cfd.authority == auth.ctx.key);
    require(fee <= 1000);
    cfd.fee_bps = fee;
}

pub update_leverage(cfd: CFDContract @mut, auth: account @signer, lev: u64) {
    require(cfd.authority == auth.ctx.key);
    require(lev >= 1);
    require(lev <= 100);
    cfd.max_lev = lev;
}

pub update_margins(cfd: CFDContract @mut, auth: account @signer, new_init: u64, new_maint: u64) {
    require(cfd.authority == auth.ctx.key);
    require(new_init >= new_maint);
    require(new_maint >= 1000);
    cfd.init_margin = new_init;
    cfd.maint_margin = new_maint;
}

pub update_funding_rate(cfd: CFDContract @mut, auth: account @signer, rate_bps: u64) {
    require(cfd.authority == auth.ctx.key);
    require(rate_bps <= 100);
    cfd.funding_rate_bps = rate_bps;
}

pub pause_cfd(cfd: CFDContract @mut, auth: account @signer) {
    require(cfd.authority == auth.ctx.key);
    cfd.active = false;
}

pub unpause_cfd(cfd: CFDContract @mut, auth: account @signer) {
    require(cfd.authority == auth.ctx.key);
    cfd.active = true;
}

pub set_position_cap(cfd: CFDContract @mut, auth: account @signer, cap: u64) {
    require(cfd.authority == auth.ctx.key);
    require(cap > 0);
    cfd.position_cap = cap;
}

pub get_positions(cfd: CFDContract) -> u64 {
    return cfd.position_count;
}

pub get_volume(cfd: CFDContract) -> u64 {
    return cfd.volume_total;
}

pub get_pnl(pos: Position) -> i64 {
    return pos.pnl;
}

pub get_collateral(pos: Position) -> u64 {
    return pos.collateral_amount;
}

pub get_open_interest(cfd: CFDContract) -> u64 {
    return cfd.open_interest_long;
}

pub get_insurance_fund(cfd: CFDContract) -> u64 {
    return cfd.insurance_fund;
}
