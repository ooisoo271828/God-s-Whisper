## Objective

Perform a read-only acceptance review of the Luna CLI Worker infrastructure.

Review exactly:

- `tools/run_luna_worker.ps1`
- `tools/test_luna_worker_wrapper.ps1`
- `tools/luna_worker_task.template.md`
- `tools/manage_hybrid_model.ps1`
- `开启混合模型.cmd`
- `关闭混合模型.cmd`
- `查看混合模型状态.cmd`

## Constraints

- Do not edit any file. Run this task in `PatchOnly` mode.
- Do not inspect or discuss unrelated project code or existing uncommitted documents.
- Check Windows PowerShell 5.1 compatibility, CLI discovery, UTF-8 stdin, safe PATH handling, model/mode flags, evidence capture, Git-visible file fingerprinting, allowed-path semantics, stable exit codes, and non-destructive scope-failure behavior.
- Check that the human-facing switch fails closed, enabling runs no Luna model call, disabling blocks new calls before `exec`, status is read-only, failure cannot accidentally leave the channel enabled, and the three launchers map to the correct actions.
- You may run `C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File tools\test_luna_worker_wrapper.ps1`. It uses a disposable temp repository and a fake CLI and must not call a real model.

## Acceptance result

If no high-severity defect is found, include the exact marker `LUNA_CLI_WORKER_ACCEPTED` and state that the unified diff is empty.

If a defect is found, explain it precisely and provide a minimal unified diff limited to the reviewed files. Do not apply it.
