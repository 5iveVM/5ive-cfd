# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

**5IVE CFD** is a 5IVE VM project—a smart contract development environment compiled to bytecode for Solana execution.

5IVE is a DSL (Domain-Specific Language) and toolchain that compiles `.v` source files to `.five` artifacts (compact bytecode + ABI). The project includes:
- **5IVE DSL source** (`.v` files) in `src/`
- **Tests** (`.v` files with `pub test_*` functions) in `tests/`
- **Node.js TypeScript client** for on-chain execution in `client/`
- **Project configuration** (`five.toml`)

## Essential Commands

### Building

```bash
# Compile all source files
npm run build

# Compile with release optimizations
npm run build:release

# Compile with debug information
npm run build:debug

# Watch mode (auto-recompile on changes)
npm run watch
```

All compiled artifacts are output to the `build/` directory as `.five` files (bytecode + ABI).

### Testing

```bash
# Run all tests (discovers test_* functions from tests/*.v)
npm test

# Run specific tests by name filter
node ../five-cli/dist/index.js test --filter "test_add"

# Run with watch mode for continuous testing
node ../five-cli/dist/index.js test --watch

# Run with verbose output
node ../five-cli/dist/index.js test --verbose

# Run tests on-chain (requires localnet/devnet setup)
node ../five-cli/dist/index.js test --on-chain --target local
node ../five-cli/dist/index.js test --on-chain --target devnet
```

**Writing tests:**
- Test functions follow the naming convention `pub test_*`
- Use `@test-params` comments to specify inputs and expected outputs
- The last value in `@test-params` is treated as the expected result for non-void functions

Example:
```v
// @test-params 10 20 30
pub test_add(a: u64, b: u64) -> u64 {
    return a + b;
}
```

### Deployment & Execution

```bash
# Deploy to devnet (requires 5IVE CLI configured with keypair)
npm run deploy

# Build and run Node.js client (local/devnet execution)
npm run client:build
npm run client:run
```

The Node client (`client/main.ts`) demonstrates instruction building, on-chain execution, and signature confirmation. It prints the transaction signature, error status, and compute units.

## Project Structure

```
5ive-cfd/
├── src/                    # 5IVE DSL source files (.v)
│   └── main.v             # Entry point contract
├── tests/                  # Test suite
│   ├── main.test.v        # Test functions (pub test_*)
│   └── main.test.json     # Test fixtures (optional, for stateful tests)
├── client/                 # Node.js TypeScript client starter
│   ├── main.ts            # On-chain client code (instruction building, execution)
│   ├── package.json       # Client dependencies
│   └── tsconfig.json      # TypeScript configuration
├── build/                  # Compiled artifacts (.five files)
├── docs/                   # Documentation
├── five.toml              # Project configuration (metadata, build settings, deploy target)
├── package.json           # Root project metadata and npm scripts
└── AGENTS.md              # Comprehensive 5IVE DSL language specification
```

## Key Configuration

### five.toml

The `five.toml` file controls:
- **Project metadata**: name, version, description
- **Directory paths**: `source_dir` (default: `src`), `build_dir` (default: `build`)
- **Optimizations**: `enable_compression`, `enable_constraint_optimization`, `optimization_level`
- **Build constraints**: `max_bytecode_size` (default: 1MB), `target_compute_units`
- **Deployment**: `network` (localnet/devnet/mainnet), `program_id`

Example structure:
```toml
[project]
name = "5ive-cfd"
source_dir = "src"
build_dir = "build"

[optimizations]
enable_compression = true
optimization_level = "production"

[build]
target_compute_units = 200000

[deploy]
network = "devnet"
```

## 5IVE DSL Core Rules

### Non-Negotiable Authoring Rules

1. **All account fields must end with semicolons** — missing `;` causes parser failure
2. **Use `account` type for account parameters, not `pubkey`** — this preserves the `.key` accessor
3. **Use `.key` on `account`-typed parameters** to extract public keys for comparisons: `account.key`
4. **Use `-> ReturnType` for functions with return values** — e.g., `-> u64`, `-> pubkey`, `-> bool`
5. **Immutable locals by default**: `let x = value;` creates immutable binding
   - Use `let mut x = value;` only if the variable will be reassigned
   - Attempting to reassign an immutable local causes a compiler error
6. **`pubkey(0)` and `0` are valid** for zero-initializing pubkey fields (disabling authorities)
7. **All comparison operators work in `require()`**: `==`, `!=`, `<`, `<=`, `>`, `>=`, `!`

### Account Definition

```v
account Counter {
    value: u64;
    authority: pubkey;
}
```

All fields must be terminated with `;` and use valid types (u8-u128, i8-i64, bool, pubkey, string<N>).

### Function Definition

```v
// Public function (on-chain callable)
pub increment(
    counter: Counter @mut,
    authority: account @signer
) -> u64 {
    require(counter.authority == authority.key);
    counter.value = counter.value + 1;
    return counter.value;
}

// Internal function (local only)
fn helper(x: u64) -> u64 {
    return x * 2;
}
```

**Parameter attributes:**
- `@mut` — account is writable
- `@signer` — account must sign the transaction
- `@init(payer=X, space=N)` — initialize new account (requires payer and space in bytes)

Attribute stacking order: `Type @mut @init(...) @signer`

### Return Types

Functions can declare and return values:
```v
pub get_value(counter: Counter) -> u64 {
    return counter.value;
}
```

Confirmed return types: `u8`, `u16`, `u32`, `u64`, `u128`, `i8`–`i64`, `bool`, `pubkey`.

### Authority Management

```v
// Ownership check using .key
require(state.authority == caller.key);

// Record authority
state.authority = caller.key;

// Revoke authority (irreversible)
state.authority = 0;  // or pubkey(0)
```

### Types

Supported types include:
- **Primitives**: `u8`–`u128`, `i8`–`i64`, `bool`, `pubkey`
- **Fixed-size strings**: `string<N>` (production-safe)
- **Account type**: use `account` for on-chain account parameters
- **Arrays**: `[T; N]` (Rust style), `T[N]` (TypeScript style), `T[]` (dynamic)
- **Tuples**: `(T1, T2, ...)`
- **Generics**: `Option<T>`, `Result<T, E>`

## Interfaces & CPI (Cross-Program Invocation)

### Interface Definition

```v
// SPL Token (bincode, manual discriminator)
interface SPLToken @program("55555SyrYLzydvDMBhAL8uo6h4WETHTm81z8btf6nAVJ") {
    transfer @discriminator(3) (
        source: Account,
        destination: Account,
        authority: Account,
        amount: u64
    );
}

// Anchor program (borsh, auto-generated discriminators)
interface MyAnchorProgram @anchor @program("...") {
    initialize(
        state: Account,
        authority: Account,
        value: u64
    );
}
```

**Hard rules:**
1. **Always use `@program("...")`** with correct program ID (the `@` prefix is required)
2. **For Anchor programs**: use `@anchor` marker; discriminators are auto-generated from method names
3. **For non-Anchor programs**: use `@discriminator(N)` as single u8 on each method; omit `@serializer`
4. **Use `Account` for on-chain account params**, scalar types for data params
5. **Call with dot notation**: `InterfaceName.method(...)`, not `::`
6. **Pass account params directly**: don't use `.key` for accounts passed to CPI

### Calling CPI Methods

```v
pub call_external(
    external_account: account @mut,
    authority: account @signer,
    value: u64
) {
    MyAnchorProgram.initialize(external_account, authority, value);
}
```

## Built-In Functions

Core built-ins available in all contracts:

```v
// PDA derivation (with optional bump return)
let (pda, bump) = derive_pda("seed_prefix", [key1, key2], program_id);

// Clock access
let clock = get_clock();  // Returns clock data

// Get account public key from account parameter
let key: pubkey = account.key;
```

## Client Usage (TypeScript/Node.js)

The generated `client/main.ts` uses `FiveProgram` and `FiveSDK` to:
1. Load the compiled `.five` ABI
2. Generate execution instructions
3. Send transactions and confirm on-chain

**Key patterns:**
```typescript
// Load ABI from compiled artifact
const fiveFile = JSON.parse(readFileSync('build/main.five', 'utf-8'));
const abi = fiveFile.abi;

// Generate execution instruction
const instruction = await FiveSDK.generateExecuteInstruction(
  scriptAccountPubkey,
  functionIndex,
  mergedParams,        // All parameters in correct order (accounts + data)
  accountPubkeys,      // List of all accounts
  connection,
  { scriptMetadata: abi }  // IMPORTANT: Pass ABI for parameter mapping
);

// Send and confirm transaction
const signature = await sendAndConfirmTransaction(connection, tx, [payer]);
```

**Important**: Always pass `scriptMetadata: abi` in the options object for proper parameter encoding.

## Troubleshooting

### Common Compilation Errors

- **Parser failure**: Check for missing semicolons on account fields
- **Type mismatch**: Ensure function parameters match expected types (e.g., `account` vs `pubkey`)
- **Immutable variable reassignment**: Use `let mut` if you need to reassign a variable
- **Account attribute order**: Follow the order `@mut @init(...) @signer`

### Local Testing

```bash
# Run local WASM tests (no on-chain required)
npm test

# Watch mode for rapid iteration
node ../five-cli/dist/index.js test --watch

# Verbose output to debug test failures
node ../five-cli/dist/index.js test --verbose
```

### On-Chain Testing

Ensure you have:
1. Solana keypair configured (typically `~/.config/solana/id.json`)
2. Local validator or devnet connection
3. Sufficient SOL balance for transaction fees

## AGENTS.md Reference

The `AGENTS.md` file provides comprehensive, machine-readable documentation of:
- DSL syntax and feature inventory (§4)
- Feature maturity matrix for safety guidance (§5)
- CLI canonical usage patterns (§6)
- Compilation pipeline and deployment workflows

Consult it for deep-dive details on specific language features, especially CPI, interfaces, and advanced patterns.

## Development Workflow

1. **Inspect `five.toml`** before code changes to understand project configuration
2. **Write 5IVE DSL code** in `src/main.v` (or additional `.v` modules)
3. **Compile to bytecode**: `npm run build`
4. **Run local tests**: `npm test`
5. **Deploy**: `npm run deploy` (after configuring `five.toml` and Solana keypair)
6. **Execute**: Use `npm run client:build && npm run client:run` or direct CLI
7. **Verify**: Check transaction signature, error status, and compute units

## Current Status

The project is a starter template with:
- ✅ Basic counter contract in `src/main.v`
- ✅ Test suite in `tests/main.test.v`
- ✅ Node.js client starter in `client/`
- ✅ All core DSL features (accounts, functions, CPI interfaces)
- ✅ Local and on-chain test support

See the README.md for additional setup instructions and examples.
