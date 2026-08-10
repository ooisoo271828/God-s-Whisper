# Project agent instructions

## Current development stage

This project is in prototype construction and early content experimentation. Optimize for fast learning and reversible progress. Do not spend substantial effort freezing volatile details or exhaustively defending low-probability, low-impact cases.

Before planning or running tests, read `Docs/00_项目治理/原型阶段敏捷测试规范.md` and declare the selected test tier and approximate budget.

## Agile testing rules

- Default small changes to T0/T1: parse or launch smoke check, one happy path, and at most one critical rejection path.
- Prefer aggregated semantic checks over one assertion per row or field. Assertion count is not a quality target.
- Stop after the selected tier passes. Do not add broader regression “for safety” without naming a concrete risk and trigger.
- Run subsystem regression only at a completed sub-batch or when a shared subsystem contract changes.
- Run the full 42-suite regression only when runtime manifest/data enters the game, or when shared state, persistence, hashing, random streams, orchestration, or a Gate is affected.
- Run long simulations only for milestone tuning, Gate acceptance, or changes with plausible long-horizon effects.
- Always protect high-impact invariants: user-file safety, save integrity, deterministic IDs/hashes/random streams, reference closure, nonnegative/conserved assets, and termination of jobs/loops.
- Successful commands should return a concise pass/fail summary. Preserve full logs only on failure or at a Gate.

## Sol/Luna testing route

- Sol owns risk classification, test tier, budget, architecture, blocking decisions, and final acceptance.
- Give Luna the minimal tests, fixtures, deterministic comparisons, failure-log triage, and routine regression evidence for bounded work.
- When Luna implements a bounded feature, include its minimal focused tests in the same task card instead of opening a separate test-design task.
- Do not start a Luna worker only to wait for a trivial command. Run deterministic commands directly with compact output; delegate analysis to Luna only when results fail or require substantial triage.
- Luna must not broaden a requested test tier, create exhaustive low-value edge matrices, or run full/long regression unless the task card explicitly authorizes it.
- Treat Luna reports as evidence. Sol reviews material test changes and decides whether the selected tier is sufficient.

## Mandatory Luna transport

- In this repository, the only accepted production transport for Luna is `tools/run_luna_worker.ps1`, normally with `-Mode PatchOnly` and an explicit task file plus `-AllowedPath` scope.
- Never use the desktop application's sub-agent scheduler, `spawn_agent`, or a desktop `worker` / `worker_max` role to try to reach Luna. This desktop runtime has repeatedly rejected `gpt-5.6-luna`; retrying it is a known routing error, not a preflight step.
- In project documents, “Luna Worker”, `worker`, and `worker_max` describe responsibility/effort classes. They do not authorize desktop sub-agent dispatch. Map ordinary bounded work to CLI `-Effort High`, and unusually large or failure-sensitive bounded work to CLI `-Effort Max`.
- Before a real Luna call, confirm the local hybrid switch is enabled, create or reuse a bounded task card, and invoke the CLI wrapper. Prefer `PatchOnly`; Sol reviews and applies any proposed patch, then performs final validation.
- If the CLI wrapper or its preflight fails, do not fall back to the desktop scheduler and do not repeatedly probe other Luna routes. Report the CLI blocker. Sol may complete a small in-scope task directly when that is cheaper and honest, but must state that Luna was not used.
- The current transport authority is `Docs/00_项目治理/Codex_CLI_Worker通道正式验收记录.md`. Older desktop-worker experiments and Gate 0 records are historical evidence only wherever they conflict with this section.

## Workspace safety

- Preserve all pre-existing uncommitted files unless the user explicitly places them in scope.
- Do not edit existing uncommitted planning, handoff, index, or governance documents merely to record routine progress; prefer a new scoped record when documentation is required.

## Git 提交授权（2026-08-10 起生效，替代"禁止未经要求 Git 写操作"旧规）

- **本地 `git commit` 已授权 AI 自主执行**：在工程需要时（完成一个任务卡、修完一个 bug、清账/文档修订一轮后）自行安排提交，附清晰中文 commit message，无需每次请示。
- **网络提交（`git push` / 远程同步）必须先与用户沟通**：确认待推送内容与时机后再执行；未经沟通不得发起 push。push 需要开启外部网络代理时同样先沟通。
- 仍禁止破坏性操作：`git reset --hard`、`git clean -fd`、`git stash -u`（历史上 `stash -u` 曾损坏 .git 对象库）。确需时用 `git mv`/`git reset --hard HEAD` 等安全替代。
- 提交前无需等待用户逐次确认；但涉及"重冻基线 / 改数值 / 改共享契约"这类高风险动作，仍按项目铁律先出方案、经用户拍板后再动代码。
