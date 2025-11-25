# Street-Vendor-Microloans

Street-Vendor-Microloans is a Clarinet-based smart contract project that focuses on small business loans for informal economy workers, such as street vendors. The system is designed around flexible group guarantee structures, where groups of borrowers share responsibility for overall repayment performance.

## System Overview

The project is composed of two core Clarity smart contracts:

- `loan-disburser` – Issues microloans with dynamic interest rates based on group performance and repayment history.
- `peer-guarantee-monitor` – Tracks group member payments, calculates collective liability, and manages defaults within borrower groups.

There are **no cross-contract calls** between these contracts. Each contract manages its own state and logic, while conceptually modeling different aspects of the same lending system.

### Loan Disburser

The `loan-disburser` contract is responsible for:

- Registering borrower groups and basic group performance metrics.
- Creating loan records with principal, interest rate, and due-block information.
- Adjusting interest rates based on group-level repayment performance.
- Recording repayments and reducing outstanding balances.
- Providing read-only views into loan and borrower status.

Dynamic interest rates are modeled using simple performance scores and default ratios per group. Poorer performance leads to higher future rates, while good performance can stabilize or reduce rates.

### Peer Guarantee Monitor

The `peer-guarantee-monitor` contract is responsible for:

- Registering peer guarantee groups and their members.
- Recording payments and defaults at the member level.
- Computing each member’s share of collective liability for unpaid amounts.
- Exposing group-level and member-level summary data for off-chain monitoring.

This contract does **not** directly interact with the `loan-disburser` contract on-chain. Instead, it stores independent tracking data that can be correlated off-chain by group identifiers and principals.

## Design Goals

- **Simplicity**: Use straightforward Clarity data structures and functions to model the core behavior without unnecessary complexity.
- **Transparency**: Keep all important loan and group state readable through public read-only functions.
- **Safety**: Avoid cross-contract calls and trait usage to keep each contract self-contained and easier to reason about.

## Project Structure

- `Clarinet.toml` – Clarinet configuration for the project.
- `package.json` – JavaScript tooling configuration used by Clarinet.
- `contracts/` – Contains the Clarity smart contracts (`loan-disburser.clar`, `peer-guarantee-monitor.clar`).
- `settings/` – Network configuration files for Devnet, Testnet, and Mainnet.
- `tests/` – Placeholder for Clarinet test suites.

## Development Workflow

1. **Contract creation**
   - Use `clarinet contract new loan-disburser`.
   - Use `clarinet contract new peer-guarantee-monitor`.

2. **Static checks**
   - Run `clarinet check` to validate Clarity syntax and type safety for all contracts.

3. **Testing (optional extension)**
   - Add tests under `tests/` and run them using the Clarinet-provided tooling.

## Branching Model

- **main**
  - Contains only the project initialization files and this `README.md`.
  - No contract code is committed directly to `main`.

- **development**
  - Contains the full implementation of the `loan-disburser` and `peer-guarantee-monitor` contracts.
  - Used for day-to-day development and for creating pull requests into `main`.

## Requirements & Constraints

- All contracts are written in Clarity and stored as `.clar` files.
- No traits or cross-contract calls are used.
- Contracts must remain logically coherent and syntactically valid under `clarinet check`.

## Getting Started

From the project root:

```bash
clarinet check
```

This command will parse and type-check all contracts in the `contracts/` directory, ensuring that the code compiles successfully.