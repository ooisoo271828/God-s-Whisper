# Batch 2A test simplification

## Objective

Refactor only `tools/test_batch2_books_generator.ps1` to follow `Docs/00_项目治理/原型阶段敏捷测试规范.md`. Return a complete unified diff; do not edit the workspace.

## Test tier and budget

- Tier: T1 focused behavior.
- Runtime budget: about 10 seconds on this repository, hard intent below 2 minutes.
- Must protect: candidate counts, legal/unique generated IDs, reference closure, 12 pools of 10 with 6+4 and indices 1..10, identical bytes across two runs, one corrupted input rejection, exact safe TEMP cleanup.
- Explicitly do not test: every successful row as a separate assertion, extra malformed CSV matrices, runtime manifest loading, Godot project regression, save/hash behavior, long simulation.
- Success summary: one concise `PASS checks=<small number>` line.
- Failure reporting: name the failed semantic group and at most five representative bad IDs/paths.
- Luna may modify only the one test script in the proposed patch.

## Required refactor

- Replace assertion-count theater (currently thousands of per-row successful assertions) with aggregated semantic checks.
- Aim for fewer than 40 meaningful checks; the exact number is not a target.
- Validate the first generated output set semantically. For the second output set, require the five files and compare their SHA-256 values; do not repeat all semantic checks.
- Aggregate legality, uniqueness, and reference failures into lists and fail once per rule with up to five samples.
- Aggregate pool structure validation across all pools and fail once per rule category.
- Preserve Windows PowerShell 5.1 compatibility, deterministic behavior, the corrupted-input child-process handling, and exact TEMP cleanup guard.
- Do not weaken the listed must-protect invariants.

## Validation

Inspect the script for PowerShell 5.1 compatibility. Do not run full project regression. If the read-only worker cannot execute the test because of policy, say so; Sol will run it after applying the reviewed patch.
