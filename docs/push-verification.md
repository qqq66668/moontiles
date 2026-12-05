# 推送前验证记录

验证时间：2026-12-03
验证环境：D:\线上比赛项目\moontiles（原工作目录，原地执行；不再使用 git archive 副本）
工具链：moon 0.1.20261104 (940aa18 2026-11-04)；fixture 生成/校验用 py -3.14（Python 3.14.6、SQLite 3.50.4）

## 前提变化

原工作目录里的残留目录 tmpabbo9z5r 已用 `rmdir /s /q` 删除（Test-Path 返回 False），
moon 不再因遍历该目录报 os error 5，因此所有门禁都可以直接在原目录执行。

CI 侧 gate 的失败原因不是本地工具链问题：新版 MoonBit 把 `Int64::from_int(...)`、
`Double::from_int(...)` 的弃用警告当成错误，`--deny-warn` 下报 23 个错误。
已按日志逐处改为 `.to_int64()` / `.to_double()`，本地与 CI 的 gate 均恢复通过。

原始失败记录：

- run：`47097223149`，headSha `59edef5b0822e9ae01a42000ac3b9968e0a44af8`
- gate 步骤「类型检查（警告即失败）」原文：`Failed with 0 warnings, 23 errors`
- `sqlite/record.mbt` 第 81、90、93、169、172、173、178、181、205、210、212 行：
  `Int64::from_int(...)` 改为 `.to_int64()`
- `tilemath/tilemath.mbt` 第 68、72、114、142、143、144、151、152、153、160、161、162 行：
  `Double::from_int(...)` 改为 `.to_double()`

## 本地门禁（原地实测）

| # | 命令 | 退出码 | 结果 |
| --- | --- | --- | --- |
| 1 | moon fmt | 0 | 通过 |
| 2 | moon fmt --check | 0 | 通过 |
| 3 | moon check --target wasm-gc --deny-warn | 0 | 通过，无输出 |
| 4 | moon build --target wasm-gc | 0 | 通过，产物 `_build/wasm-gc/debug/build/cmd/moontiles/moontiles.wasm` |
| 5 | moon test --target wasm-gc | 0 | Total tests: 119, passed: 119, failed: 0 |
| 6 | moon test --target js | 0 | Total tests: 119, passed: 119, failed: 0 |
| 7 | py -3.14 tools/fixture_check.py | 0 | PASS 全部 fixture 哈希与来源一致（16 条，可再生成 7 条） |
| 8 | python tools/mutation_check.py | 0 | all 4 mutations were detected，`_build/mutants` 无残留副本 |
| 9 | moon run cmd/moontiles --target wasm-gc | 0 | CLI_ASSERT=pass (6/6) |

补充说明：

- `moon test --target native` 本地未执行：Windows 本机缺 MSVC（`cl.exe` / `clang-cl.exe`），
  moon 直接报 native backend 需要 MSVC Build Tools 与 Windows SDK（退出码 -1）。
  native 目标由 CI 的 `test (native)` 作业覆盖，结果为 success。
- `python tools/fixture_check.py`（默认 Python 3.13 + SQLite 3.53.1）也能 PASS：
  版本与清单记录不一致时脚本会跳过“来源再生成”比对，只校验内嵌字节与清单哈希。
  完整来源校验必须用 `py -3.14`。

## CI 实测

- run：`47107233143`
- headSha：`27d318b5c365a1d7b5a8f8cc0c7660c1dba0940f`
- 页面：https://github.com/qqq66668/moontiles/actions/runs/47107233143
- 结论：`success`

该 run 验证的是除本文件最后一次引用更新之外的全部内容；之后若只改本文件的 run 编号，不改变代码与门禁结果。

| 作业 | 结论 |
| --- | --- |
| gate | success |
| test (wasm-gc) | success |
| test (js) | success |
| test (native) | success |
| formats | success |

该 run 的五个作业均无 annotation：`actions/checkout` 升到 `v5` 后，`Node.js 20 is deprecated` 警告不再出现。

## 本次落地范围

1. PMTiles 按 `tile_compression` 解压：1 原样返回、2 走 `gunzip`、3/4 返回带算法名的 `Err`。
2. README 边界声明对齐：只支持 1/2，3/4 明确报错；gzip 依赖改为 `moonbitlang/core/compress/gzip`。
3. SQLite 分页读取层 `PageSource`；MBTiles 有索引时按 `(zoom_level,tile_column,tile_row)` 定位 rowid，
   无索引才回退全表；`tile_row_count()` 只数叶子页单元。
4. PMTiles / MBTiles 新增 `from_range_reader` 流式入口，`from_bytes` 签名保持不变。
5. 新增 `geopackage` 包，读取 `gpkg_contents` 瓦片层、`gpkg_tile_matrix_set` 与瓦片表。
6. 待办 2-5、7 同步完成：弃用 API 修复、checkout v5、`sqlite/moon.pkg` 注释、fixture 清单更新、
   `mutation_check.py` 移除 `tmp*` 跳过规则。

## 回退点

- PRE_PUSH_HEAD = `505386a7233cd2779e85b10999287a2579c38d24`
- 本记录验证的代码提交 = `27d318b5c365a1d7b5a8f8cc0c7660c1dba0940f`
- 最新提交以 `git log -1` 为准；本文件自身的引用更新不改变门禁结果
- 如推送后发现问题：`git reset --hard 505386a`

## 索引未命中回退（2026-12-05）

本地验证全部通过后才推送。验证时间：2026-12-05；工具链同上。

### 门禁结果（本地，推送前）

| 门禁 | 退出码 | 结果 |
| --- | --- | --- |
| `moon fmt` | 0 | 无差异 |
| `moon fmt --check` | 0 | 无差异 |
| `moon check --target wasm-gc --deny-warn` | 0 | 通过 |
| `moon build --target wasm-gc` | 0 | 产出 `cmd/moontiles/moontiles.wasm` |
| `moon test --target wasm-gc` | 0 | 132 / 132 |
| `moon test --target js` | 0 | 132 / 132 |
| `python tools/fixture_check.py` | 0 | PASS，清单 22 条 |
| `python tools/mutation_check.py` | 0 | 5 / 5 全部检出 |

### 改动

1. `mbtiles/mbtiles.mbt` 与 `geopackage/geopackage.mbt` 的 `tile()`：索引返回 `Ok(None)` 不再直接返回 `None`，落到全表扫描分支；索引命中仍先核对三列。
2. 新增 fixture `tiles_index_missing_entry`（30 行，标准三列索引，叶页删掉 `(10,5,0)` 的单元指针，表内保留该瓦片）。
3. 回归用例 `index miss falls back to table scan`：`tile(10,5,1023)` 取到 `[0x05, 0xAB]`。
4. `CHANGELOG.md`、`docs/geopackage-index.md` 记录新语义与用例。

### 回退点

- PRE_PUSH_HEAD = `723a90c99bbf89375a5a0e591f5a20817d2a5d61`
- 本次推送代码提交 = `476d23856e327540cfe782b4958db426cdbcd2c9`（fix）、`b72bc513b7b6fab8dbd5139ec18a717acc062ef9`（docs）
- 如推送后发现问题：`git reset --hard 723a90c`

### CI

- run `47482340189`：gate、test (wasm-gc)、test (js)、test (native)、formats 均 success。

## 提交作者

- git config user.name = qqq66668
- git config user.email = qqq66668@users.noreply.github.com
