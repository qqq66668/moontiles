# 驳回整改验证记录

整改时间：2026-12-05
对应输入：`moontiles-驳回整改思路.md`
整改前回退点：`8cb478e1de6a236bb34a13d0482587b6a4d23685`
工具链：moon 0.1.20261104 (940aa18 2026-11-04)；fixture 生成/校验用 `py -3.14`（Python 3.14.6、SQLite 3.50.4）

## 1. 阶段 A：先复现

### 1.1 MBTiles 索引误判

新增两个 fixture（`tools/fixtures.py`）：

- `build_tiles_index_reordered`：60 条瓦片行，`CREATE UNIQUE INDEX tile_index ON tiles (tile_row, tile_column, zoom_level)`。
- `build_tiles_index_covering`：60 条瓦片行，`CREATE INDEX tile_index ON tiles (zoom_level, tile_column, tile_row, tile_data)`。

修复前执行 `moon test mbtiles --target wasm-gc`，退出码 2：

```text
[qqq66668/moontiles] test mbtiles/index_fallback_test.mbt:14 ("finds a tile through a reordered index") failed
[qqq66668/moontiles] test mbtiles/index_fallback_test.mbt:50 ("finds a tile through a covering index") failed
Total tests: 20, passed: 18, failed: 2.
```

两条失败都发生在 `tile(10, 37, 1023)`：fixture 里该瓦片实际存在，但返回了 `None`。
`build_tiles_index_reordered` 的索引根页是 4，`build_tiles_index_covering` 的索引根页也是 4
（`select name, rootpage, sql from sqlite_master where type='index'` 实测）。

### 1.2 GeoPackage 分页构造入口缺失

修复前新增一个调用 `@geopackage.Geopackage::from_range(source)` 的测试，执行
`moon test geopackage --target wasm-gc`，退出码 1：

```text
Error: [4015]
  ╭─[ geopackage/from_range_repro_test.mbt:11:9 ]
  │   match @geopackage.Geopackage::from_range(source) {
  │         ─────────────────┬────────────────
  │                          ╰────────────────── Type ...Geopackage has no method from_range.
```

### 1.3 补充发现：GeoPackage 索引分支不可达

`Geopackage::from_source` 只把 `kind == "table"` 的 schema 项收进 `tables`，
`kind == "index"` 的项从未进入候选集合，`index_root` 恒为 `0 - 1`。
修复前三个 GeoPackage 用例能通过，走的是全表扫描，不是索引。
这不是「tile() 返回 None」的直接复现，但说明「GeoPackage 索引优先」的声明同样超出实现；
驳回意见二的同源问题在 GeoPackage 侧还多一层「入口缺失」。

### 1.4 补充发现：表达式索引会被误当成普通列索引

首轮整改后复核 `index_declares_columns`，发现列名后缀只排除了 `DESC`：
`zoom_level + 1` 以 `zoom_level ` 开头、且不含 ` desc`，会被当成普通列 `zoom_level`。
新增 `sqlite/schema_test.mbt` 先复现，修复前执行 `moon test sqlite --target wasm-gc`，退出码 2：

```text
[qqq66668/moontiles] test sqlite/schema_test.mbt:4 ("index declaration parser accepts only plain three-column indexes") failed: sqlite/schema_test.mbt:48:3-53:4@qqq66668/moontiles FAILED: `false` is not true
Total tests: 47, passed: 46, failed: 1.
```

修复方式：列名之后只接受 `ASC` 与 `COLLATE <name>` 两种后缀，出现 `+`、`IS`、
`coalesce(...)` 等其他词一律拒绝；同时把索引列清单的右括号改为按括号深度配对，
避免 `WHERE` 中的括号干扰列清单截取。修复后 `sqlite/schema_test.mbt` 47/47 通过。

## 2. 阶段 B/C：修改内容

| 文件 | 修改 | 对应要求 |
| --- | --- | --- |
| `sqlite/schema.mbt` | 新增 `index_declares_columns`：只接受恰好按顺序声明三列、无 `DESC`、无 `WHERE` 的索引语句；列名后缀只允许 `ASC` / `COLLATE`，表达式索引（如 `zoom_level + 1`）返回 false | 阶段 B：不把任意索引当 (z, x, y) 索引 |
| `sqlite/schema_test.mbt` | 新增判据单元测试：引用符、`ASC`、`COLLATE` 接受；列序不同、额外列、`DESC`、`WHERE`、`+`、`IS NULL`、`coalesce` 拒绝 | 阶段 B：新判据有负例 |
| `sqlite/paged.mbt` | `compare_index_values` 改为 `compare_index_key`；新增 `index_key_of`，只接受前三个整数加末列整数 rowid，否则返回错误 | 阶段 B：索引函数校验键布局，不匹配时返回错误供调用方回退 |
| `mbtiles/mbtiles.mbt` | 索引识别改用 `index_declares_columns`；`tile()` 拆成索引分支与全表分支；命中后核对三列；索引错误回退全表 | 阶段 B：修索引误判 |
| `geopackage/geopackage.mbt` | schema 分别收集 `table` 与 `index`；索引必须属于瓦片表且声明三列；`from_source` 改为公开 `from_range(PageSource)`；新增 `page_reads` / `reset_page_reads`；`tile()` 同样拆分并核对三列 | 阶段 B、阶段 C |
| `geopackage/pkg.generated.mbti`、`sqlite/pkg.generated.mbti` | `moon info` 重新生成，导出 `from_range`、`page_reads`、`reset_page_reads`、`index_declares_columns` | 阶段 C：导出 API 与能力一致 |
| `mbtiles/index_fallback_test.mbt` | 2 个 fixture、5 个用例：列序不同与覆盖索引都能取到瓦片、确实缺失仍返回 `None`、标准索引页读少于全表 | 阶段 B：负例与回归 |
| `geopackage/index_fallback_test.mbt` | 3 个 fixture、4 个用例：三列索引命中且页读少、列序不同与覆盖索引回退、未命中返回 `None` | 阶段 B：GeoPackage 侧负例 |
| `geopackage/range_reader_test.mbt` | 2 个用例：`PageSource::from_range` 构造 `Geopackage`；与 `from_bytes` 取到同一张瓦片 | 阶段 C：外部可编译、行为不变 |
| `tools/fixtures.py` | 新增 5 个 builder：MBTiles 列序/覆盖，GeoPackage 三列/列序/覆盖 | 阶段 A/D：fixture 来源 |
| `tools/mutation_check.py` | 新增第 5 处变异：索引布局判据改成恒真 | 阶段 D：新判据有判别力 |

## 3. 阶段 D：文档与声明

- `README.md`：「有索引时走索引 B 树」改为「索引声明与查询键一致时走索引 B 树，未命中或布局不符时回退全表」；
  新增第 4 个容器层坑；流式示例补 `Geopackage::from_range`；用例数 119 → 131，变异 4/4 → 5/5。
- `CHANGELOG.md`：新增「未发布」段，记录索引误判、GeoPackage 索引分支不可达、`from_range` 与测试变化。
- `docs/geopackage-index.md`：改写为整改后的判据、回归测试表与仍未解决项；不再保留「按索引名识别」的旧说法。
- `docs/fixtures.md`：新增 5 条 fixture 的来源、字节数与哈希；总数 16 → 21。
- `moontiles-申报书.md`：「均索引优先」改为「索引声明匹配才启用，未命中或布局不符回退全表」；
  「三种容器均可分页构造」补明 `from_range_reader` / `from_range(PageSource)`；用例数与变异数同步。

## 4. 阶段 E：本地门禁

| # | 命令 | 退出码 | 结果 |
| --- | --- | --- | --- |
| 1 | `moon fmt` | 0 | 通过 |
| 2 | `moon fmt --check` | 0 | 通过 |
| 3 | `moon check --target wasm-gc --deny-warn` | 0 | 通过，无输出 |
| 4 | `moon build --target wasm-gc` | 0 | 产物 `_build/wasm-gc/debug/build/cmd/moontiles/moontiles.wasm` |
| 5 | `moon test --target wasm-gc` | 0 | Total tests: 131, passed: 131, failed: 0 |
| 6 | `moon test --target js` | 0 | Total tests: 131, passed: 131, failed: 0 |
| 7 | `py -3.14 tools/fixture_check.py` | 0 | PASS 全部 fixture 哈希与来源一致；21 条，可再生成 12 条 |
| 8 | `py tools/mutation_check.py` | 0 | all 5 mutations were detected |
| 9 | `moon run cmd/moontiles --target wasm-gc` | 0 | CLI_ASSERT=pass (6/6) |

`moon test --target native` 本地未执行成功：Windows 本机缺 MSVC（`cl.exe` / `clang-cl.exe`），
退出码 -1，报 `Windows native backend requires MSVC Build Tools with C++ tools and Windows SDK`。
native 由 CI 的 `test (native)` 作业覆盖；第 7 节的 run `47478693974` 中该作业为 success。

## 5. 新增回归用例（12 个）

| 文件 | 用例 | 断言 |
| --- | --- | --- |
| `sqlite/schema_test.mbt` | index declaration parser accepts only plain three-column indexes | 引用符、`ASC`、`COLLATE` 接受；列序不同、额外列、`DESC`、`WHERE`、`+`、`IS NULL`、`coalesce` 拒绝 |
| `mbtiles/index_fallback_test.mbt` | finds a tile through a reordered index | 列序不同仍取到，字节为 `[37, 0xcd]` |
| 同上 | reordered index still reports a missing tile | 确实不存在返回 `None` |
| 同上 | finds a tile through a covering index | 覆盖索引多一列仍取到，字节为 `[37, 0xce]` |
| 同上 | covering index still reports a missing tile | 确实不存在返回 `None` |
| 同上 | standard index lookup reads fewer pages than a full scan | 1000 行 fixture，索引查询页读 `< 10` |
| `geopackage/index_fallback_test.mbt` | finds a tile through a zxy index and reads few pages | 300 行 fixture，字节一致且页读 `< 10` |
| 同上 | zxy index file still reports a missing tile | 返回 `None` |
| 同上 | finds a tile through a reordered GeoPackage index | 列序不同回退全表后取到 |
| 同上 | finds a tile through a covering GeoPackage index | 覆盖索引回退全表后取到 |
| `geopackage/range_reader_test.mbt` | reads a geopackage through a range reader | `PageSource::from_range` → `from_range` → 取到 z0 瓦片 |
| 同上 | range reader and from_bytes return the same geopackage tile | 两个入口字节一致 |

总数 119 + 12 = 131。

## 6. 回退点与提交作者

- `PRE_REMEDIATION_HEAD = 8cb478e1de6a236bb34a13d0482587b6a4d23685`
- 第一轮代码提交 = `b5acbaae367701ad0d52b232d882c6f03c93a390`（索引回退与 GeoPackage `from_range`）
- 本记录验证的代码提交 = `85485401ca8f9d74404a3cb2d5baf8c2c902ce39`（收紧索引声明判据，拒绝表达式索引）
- 如推送后发现问题：`git reset --hard 8cb478e1de6a236bb34a13d0482587b6a4d23685`
- `git config user.name = qqq66668`
- `git config user.email = qqq66668@users.noreply.github.com`

## 7. CI 实测

- run：`47478693974`
- headSha：`85485401ca8f9d74404a3cb2d5baf8c2c902ce39`
- 页面：https://github.com/qqq66668/moontiles/actions/runs/47478693974
- 结论：`success`

| 作业 | 结论 |
| --- | --- |
| gate | success |
| formats | success |
| test (wasm-gc) | success |
| test (js) | success |
| test (native) | success |

该 run 验证的是代码提交 `8548540`（含第一轮 `b5acbaa` 的索引回退与 `from_range`，以及本次表达式索引判据收紧）；
本文件第 6、7 节的引用更新不改变代码与门禁结果。

## 8. 仍未确认

- 驳回方具体用了哪个容器、哪条索引布局触发误判：未拿到审核原始日志；本次用构造 fixture
  复现了「索引绑定不上导致 `tile()` 返回 None」这一同类失败，但没有还原审核现场的字节。
- CI 的严格 fixture 来源复现已按仓库既有约定降级：CI 的 SQLite 版本与清单记录的 3.50.4
  不一致时，只校验内嵌字节与清单哈希，不比对重新生成结果。
- GeoPackage 大表索引性能未实测；本次只保证正确性，不承诺性能。
