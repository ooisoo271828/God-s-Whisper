# _archive 归档目录说明

> 创建：2026-08-15（工程清理与目录管理阶段）
> 规则：**只归档，不删除**——所有历史脚本/探针/输出/缓存统一封存于此，防止误删与信息丢失。归档内容不参与构建、不进入运行路径、不更新数据表。

## 目录结构

| 目录 | 内容 | 说明 |
|---|---|---|
| `probes/` | 历史临时探针脚本（`tests/_t_*.gd`、`probe_*.gd`、`_probe_breakthrough.gd`、`_run_lifespan_pill*.gd` 等） | 一次性诊断探针，已完成使命；如需复跑可从此目录取回，或在 `tests/` 重建同名探针 |
| `scripts/` | 一次性数据生成/修补脚本（`tools/_*.py`、`tools/gen_*.py`、`.gd.uid` 残留） | 生成脚本已消费（产物已落 `data/tables/`）；gen 系列可复用但需自行核对 manifest sha256 |
| `run_outputs/` | 根目录历史运行输出（`*.txt`/`*.log`/`*.err`，109 个） | 历次测试/探针的控制台输出，仅作历史证据；`.gitignore` 已含 `*.log` 无需追踪 |
| `godot_cache/` | Godot 编辑器导入缓存（`*.translation`/`*.import`，57 个） | 编辑器打开 CSV 时自动再生；`.gitignore` 已补充规则防回潮 |
| `docs_backup_2026-08-09/` | 2026-08-09 文档清理前的历史文档备份（43 个） | 若新版文档误删可从此恢复 |

## 使用须知

1. **不要**把 `_archive/` 下的文件直接改回来作为运行依赖——它们是历史快照，非现行资产。
2. 需要"找回某个历史探针"时：从 `probes/` 复制到 `tests/`，确认与当前 `src/` API 兼容后再运行（历史探针可能引用已重构的旧函数）。
3. `gen_*.py` 若需重新生成数据：复制到 `tools/` 运行，**必须同步 `data/data_manifest.json` sha256**（config_service 启动校验）。
4. 本目录已纳入 git 追踪（除 run_outputs 因体积与噪声由 .gitignore 排除）。
