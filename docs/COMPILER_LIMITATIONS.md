# 5IVE DSL Compiler Limitations & Investigation

## Overview

During development of the full-featured CFD contract, the 5IVE compiler rejected several syntactic constructs that appear valid according to AGENTS.md and the starter templates. This document catalogs each limitation with examples, potential workarounds, and investigation notes.

---

## Issue 1: SPL Token Interface with Long Program ID

### Status: ❌ BLOCKING COMPILATION

### Symptom
```
[ERROR] expected ``, found `'if'`
Location: line 4, column 50 (the `@program("...")` line)
```

### Failing Code
```v
interface SPLToken @program("55555SyrYLzydvDMBhAL8uo6h4WETHTm81z8btf6nAVJ") {
    transfer @discriminator(3) (
        source: Account,
        destination: Account,
        authority: Account,
        amount: u64
    );
}
```

### What Works (From AGENTS.md)
- AGENTS.md §4.9 shows interface definitions with `@program("...")`
- Example: `interface MyAnchorProgram @anchor @program("...") { ... }`
- Manual discriminator specification: `@discriminator(N)`

### Investigation Needed
1. **Is the program ID string too long?**
   - Base58 strings are ~43-44 characters
   - Try shortening to test if it's a length limit
   - Try other well-known program IDs

2. **Does the parser handle long string literals in attributes?**
   - Test with shorter constant strings
   - Test if the parser chokes on specific characters in Base58

3. **Alternative Syntax?**
   - Could we use a constant instead of inline string?
   - Could we split across multiple lines?

### Test Cases

**Test 1.1: Shorter Interface Name**
```v
interface Tok @program("55555SyrYLzydvDMBhAL8uo6h4WETHTm81z8btf6nAVJ") {
    transfer @discriminator(3) (
        source: Account,
        destination: Account,
        authority: Account,
        amount: u64
    );
}
```
Expected: If this fails identically, issue is with program ID string length/content, not interface name.

**Test 1.2: Stub Program ID**
```v
interface SPLToken @program("11111111111111111111111111111111") {
    transfer @discriminator(3) (
        source: Account,
        destination: Account,
        authority: Account,
        amount: u64
    );
}
```
Expected: If this compiles, program ID string is the issue (length or Base58 chars).

**Test 1.3: No Program ID (Just @anchor)**
```v
interface SPLToken @anchor {
    transfer @discriminator(3) (
        source: Account,
        destination: Account,
        authority: Account,
        amount: u64
    );
}
```
Expected: Should fail per AGENTS.md (requires @program), but might reveal if it's the `@program` attribute or the string.

**Test 1.4: Multi-line Attribute**
```v
interface SPLToken @program(
    "55555SyrYLzydvDMBhAL8uo6h4WETHTm81z8btf6nAVJ"
) {
    transfer @discriminator(3) (
        source: Account,
        destination: Account,
        authority: Account,
        amount: u64
    );
}
```
Expected: Might reveal if parser has issue with string literals spanning context.

---

## Issue 2: @init with payer Parameter Syntax

### Status: ❌ BLOCKING COMPILATION

### Symptom
```
[ERROR] expected ``, found `'if'`
Location: line 32, column 55 (pointing to `payer=auth` in `@init(payer=auth, space=256)`)
```

### Failing Code
```v
pub init_contract(
    contract: DifferenceContract @mut @init(payer=authority, space=256) @signer,
    authority: account @mut @signer,
    treasury: account
) {
    contract.authority = authority.key;
    // ...
}
```

### What Works (From AGENTS.md)
- AGENTS.md §4.4 mentions: `@init` can include config arguments like `payer=...` and `space=...`
- AGENTS.md §4.5 shows attribute stacking: `Type @mut @init(payer=name, space=bytes) @signer`
- Example in AGENTS.md: `mint_account: Mint @mut @init(payer=authority, space=256) @signer`

### What Compiles Successfully (From Templates)
Looking at `src/main.v` in the starter, this form works:
```v
position: Position @mut @init(payer=user, space=256) @signer
```

But when we write `@init(payer=authority, space=256)`, it fails.

### Investigation Needed
1. **Is it the parameter name "authority" causing conflict?**
   - The `@init` syntax uses `payer=X` where `X` should be a parameter name
   - What if the payer parameter name conflicts with a keyword or field name?

2. **Does the parser support named parameters in attributes?**
   - Try positional: `@init(authority, 256)`
   - Try different parameter names

3. **Is there a scope/binding issue?**
   - When `@init(payer=authority)` is parsed, is `authority` in scope yet?
   - Does it need to be a string literal instead?

### Test Cases

**Test 2.1: Different Payer Parameter Name**
```v
pub init_contract(
    contract: DifferenceContract @mut @init(payer=auth, space=256) @signer,
    auth: account @mut @signer,
    treasury: account
) {
    contract.authority = auth.key;
}
```
Expected: If this compiles, `authority` is a reserved word or conflicts with fields.

**Test 2.2: Positional Arguments (No Named Params)**
```v
pub init_contract(
    contract: DifferenceContract @mut @init(auth, 256) @signer,
    auth: account @mut @signer,
    treasury: account
) {
    contract.authority = auth.key;
}
```
Expected: If this works, attribute syntax doesn't support named parameters.

**Test 2.3: String Literal for Payer**
```v
pub init_contract(
    contract: DifferenceContract @mut @init(payer="authority", space=256) @signer,
    authority: account @mut @signer,
    treasury: account
) {
    contract.authority = authority.key;
}
```
Expected: Might reveal if payer needs to be a string identifier vs parameter reference.

**Test 2.4: Only Space Parameter**
```v
pub init_contract(
    contract: DifferenceContract @mut @init(space=256) @signer,
    authority: account @mut @signer,
    treasury: account
) {
    contract.authority = authority.key;
}
```
Expected: If this compiles, `payer=X` syntax is unsupported (not just `X` issue).

**Test 2.5: Minimal Attribute**
```v
pub init_contract(
    contract: DifferenceContract @mut @init @signer,
    authority: account @mut @signer,
    treasury: account
) {
    contract.authority = authority.key;
}
```
Expected: If this compiles, parameters in `@init()` are optional/unsupported.

---

## Issue 3: Field Name Conflicts with Keywords

### Status: ⚠️ PARTIALLY RESOLVED (but suspicious)

### Symptom
```
[ERROR] expected ``, found `'if'`
Location: line 32, column 22 (at start of problematic field name)
```

### Failing Code
```v
account DifferenceContract {
    authority: pubkey;
    treasury: pubkey;
    total_positions: u64;
    total_volume: u64;
    fee_basis_points: u64;
    max_leverage: u64;
    maintenance_margin: u64;
    initial_margin: u64;
    max_position_size: u64;
    is_paused: bool;        // This line is where error points
    min_collateral: u64;
    max_slippage_bps: u64;
    liquidation_incentive_bps: u64;
}
```

### Problem Fields Identified
- `is_paused` - renamed to `paused` ✅ Fixed
- `min_collateral` - renamed to `collateral_min` ✅ Fixed
- `min_*` prefix - possible reserved
- `max_slippage_bps` - renamed to `slip_max_bps` ✅ Fixed
- `liquidation_incentive_bps` - renamed to `reward_bps` ✅ Fixed

### Working Alternatives
```v
account CFDContract {
    active: bool;           // Instead of is_paused
    collateral_min: u64;    // Instead of min_collateral
    slip_max_bps: u64;      // Instead of max_slippage_bps
    reward_bps: u64;        // Instead of liquidation_incentive_bps
}
```

### Investigation Needed
1. **What field name patterns trigger this error?**
   - `is_*` → Might conflict with language (if)
   - `min_*` → Might be reserved (minimum?)
   - `max_*` → Might be reserved (maximum?)
   - `initial_*` → Might be reserved (init?)

2. **Is it pattern-matching or exact word matching?**
   - Does `is_something` fail but `something_is` work?
   - Does `minimum_*` fail but `min_*` work?

3. **Are these actual reserved words or parser artifacts?**

### Test Cases

**Test 3.1: Exact Prefix Tests**
```v
account Test {
    active: bool;           // Works
    is_active: bool;        // Test if 'is_' fails
    initial: u64;           // Test if 'initial' alone fails
    min: u64;               // Test if 'min' alone fails
    max: u64;               // Test if 'max' alone fails
}
```
Expected: Narrow down which prefixes/words are problematic.

**Test 3.2: Reversed Naming**
```v
account Test {
    active_is: bool;        // Instead of is_active
    value_min: u64;         // Instead of min_value
    value_max: u64;         // Instead of max_value
}
```
Expected: If these work, certain prefixes trigger the parser bug.

---

## Issue 4: Tuple Return Types

### Status: ❌ NOT SUPPORTED (or syntax unknown)

### Failing Code
```v
pub get_position(position: Position) -> (pubkey, u64, u64, u64, bool) {
    return (
        position.user,
        position.entry_price,
        position.collateral_amount,
        position.leverage,
        position.is_active
    );
}
```

### Error
```
[ERROR] invalid operation or method call
Category: type
```

### What AGENTS.md Says
- AGENTS.md §4.5 mentions "Tuples: `(T1, T2, ...)`" as a supported type
- But examples don't show tuple return types
- All example return types are single values

### Working Workaround
```v
pub get_position_user(position: Position) -> pubkey {
    return position.user;
}

pub get_position_entry(position: Position) -> u64 {
    return position.entry_price;
}

pub get_position_collateral(position: Position) -> u64 {
    return position.collateral_amount;
}
```

### Investigation Needed
1. **Does the parser support tuple returns?**
   - Tuples might be supported for function parameters but not returns
   - Might need different syntax

2. **What about tuple construction in return?**
   - Maybe `return (a, b, c)` isn't valid syntax
   - Try other tuple syntax variations

### Test Cases

**Test 4.1: Tuple in Parameter**
```v
pub test_tuple(data: (u64, u64, bool)) -> u64 {
    return data.0;
}
```
Expected: If this works, tuple parameters work but returns don't.

**Test 4.2: Simple Tuple Return**
```v
pub test_simple() -> (u64, bool) {
    return (100, true);
}
```
Expected: Minimal case to test if tuples work at all.

**Test 4.3: Array Instead of Tuple**
```v
pub test_array() -> [u64; 3] {
    let result: [u64; 3] = [1, 2, 3];
    return result;
}
```
Expected: Array returns work (workaround if tuples don't).

---

## Issue 5: Comments Containing Dashes or Special Parsing Contexts

### Status: ⚠️ PARSER QUIRK (unclear)

### Symptom
Errors like:
```
[ERROR] expected `parameter name identifier`, found `'account'`
Location: line 2 (pointing to a comment line)
```

### Failing Code
```v
// 5IVE Difference Contract - Full Featured CFD System
// Production-ready leveraged trading with comprehensive safety

interface SPLToken @program("...") {
    // ...
}
```

### Workaround
Remove comments before function/interface definitions:
```v
interface SPLToken @program("...") {
    transfer @discriminator(3) (
        source: Account,
        destination: Account,
        authority: Account,
        amount: u64
    );
}
```

### Investigation Needed
1. **Does the parser have issues with `//` in certain contexts?**
   - Comments with dashes: `// - Feature`
   - Comments before interfaces/accounts
   - Multi-line comment sequences

2. **Is it a line-ending or lookahead issue?**
   - Does `/*...*/` work better?
   - Does adding blank lines after comments help?

### Test Cases

**Test 5.1: Comment Before Account**
```v
// This is an account definition
account Test {
    value: u64;
}
```
Expected: If fails, comments before accounts fail.

**Test 5.2: Comment with Dash**
```v
// Account - definition
account Test {
    value: u64;
}
```
Expected: If fails, dashes in comments cause issues.

**Test 5.3: Block Comment**
```v
/*
 * Account Definition
 */
account Test {
    value: u64;
}
```
Expected: If this works, line comments are the issue.

**Test 5.4: Blank Line After Comment**
```v
// Account definition

account Test {
    value: u64;
}
```
Expected: Might reveal if it's a line-ending parser issue.

---

## Issue 6: Conditional Expressions (if-then-else) as Expressions

### Status: ✅ PARTIALLY WORKS (but with limitations)

### Working Code
```v
let settlement_amount: u64 = if (pnl >= 0) {
    position.collateral_amount + (pnl as u64)
} else {
    let loss: u64 = (-pnl) as u64;
    if (loss >= position.collateral_amount) {
        0
    } else {
        position.collateral_amount - loss
    }
};
```

### What We Learned
- Nested if-else expressions work
- Can use as RHS of assignment
- Can call functions within if/else blocks

### Investigation Needed
1. **Are there nesting limits?**
   - Deeply nested if-else might fail
   - Try 5+ levels of nesting

2. **Do all block types work?**
   - Function calls in conditions
   - Complex expressions

### Test Cases

**Test 6.1: Deep Nesting (5+ levels)**
```v
let result: u64 = if (a > 0) {
    if (b > 0) {
        if (c > 0) {
            if (d > 0) {
                if (e > 0) {
                    100
                } else { 90 }
            } else { 80 }
        } else { 70 }
    } else { 60 }
} else { 50 };
```
Expected: Might fail if there's nesting depth limit.

---

## Summary Table

| Issue | Feature | Status | Workaround | Priority |
|-------|---------|--------|-----------|----------|
| 1 | SPL Token CPI Interface | ❌ Broken | Use external wrapper | 🔴 HIGH |
| 2 | @init(payer=X) Syntax | ❌ Broken | Unknown | 🔴 HIGH |
| 3 | Field Name Prefixes | ⚠️ Quirk | Rename fields | 🟡 MEDIUM |
| 4 | Tuple Return Types | ❌ Missing | Multiple getters | 🟡 MEDIUM |
| 5 | Comments Before Items | ⚠️ Quirk | Add blank line | 🟢 LOW |
| 6 | Nested If-Else | ✅ Works | N/A | ✅ OK |

---

## Recommendations for Investigation

### Step 1: Test Lowest-Hanging Fruit
1. **Test 3.1** - Field name prefixes (likely quick win)
2. **Test 2.1** - Different payer parameter name
3. **Test 5.4** - Blank line after comments

### Step 2: Test Core Blockers
4. **Test 2.2** - Positional @init arguments
5. **Test 1.2** - Stub program ID
6. **Test 4.2** - Simple tuple return

### Step 3: Investigate Compiler Source
If tests suggest parser issues, check:
- `/path/to/compiler/src/parser/` for attribute parsing
- Look for hardcoded checks on field name patterns
- Check for string literal length limits
- Review generic/template attribute handling

### Step 4: Fallback Solutions
If features are truly missing:
1. **SPL CPI** - Use program wrapper or SDKs
2. **Tuples** - Implement struct wrappers
3. **@init(payer=)** - Use initialization helper functions
4. **Field names** - Document naming conventions

---

## Next Steps

1. **Run the test cases** listed above against the 5IVE compiler
2. **Document which tests pass/fail** with exact error messages
3. **File issues** with the 5IVE team with specific reproducers
4. **Implement workarounds** based on test results
5. **Update AGENTS.md** if features are documented but unsupported

---

## Resources

- **AGENTS.md** - Official 5IVE DSL specification (this repo)
- **Compiler** - `@5ive-tech/cli` (check GitHub for source)
- **Templates** - `five-templates/` directory (working examples)
- **Error Categories** - E0001 (syntax), E2005 (type), etc.

