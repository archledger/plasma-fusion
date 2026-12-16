<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

## What & why

<!-- Briefly explain the problem, the change, and why this layer owns the fix. Link any issue (e.g. Fixes #123). -->

## Verification

### Verified
<!-- List the exact local commands run and their observed outputs (offline suites, linters, virtual sessions, VMs, or hardware). -->
-

### Not verified / out of scope
<!-- State explicitly what was not run here (for example live hardware, release VMs, or other distros). -->
-

## Checklist

- [ ] Every commit carries a single `Signed-off-by` DCO trailer (`git commit -s`), no other trailers, and no AI attribution
- [ ] New files carry explicit REUSE SPDX headers (or a `REUSE.toml` entry) and `reuse lint` passes
- [ ] Behavior changes and bug fixes include an automated test that fails without the change (or note the documented exception in `docs/parts/coverage.md`)
- [ ] The matching part page in `docs/parts/` is updated when behavior changes
- [ ] Verified and unverified checks are stated explicitly above
