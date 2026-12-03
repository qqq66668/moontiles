# GeoPackage 索引路径验证补记

验证时间：2026-12-03
回退点：`43edf1839942e5a16ba116d59a997a5411099b75`

## 改动

`geopackage/geopackage.mbt`：

- `Geopackage` 结构体新增 `index_root : Int32` 字段。
- `Geopackage::from_source` 在定位 `tile_root` 之后，遍历 schema 里的表项，
  按「索引名包含瓦片表名」识别索引根页（覆盖 `tile_index`、`tiles_zxy`、`idx_tiles` 等命名），
  写入 `index_root`；没有索引时保持 `0 - 1`。
- `Geopackage::tile` 改为索引优先：`index_root >= 1` 时走
  `@sqlite.find_rowid_by_index` 定位行号，再 `@sqlite.find_table_payload` 取正文；
  无索引时才回退到 `@sqlite.read_table_values_paged` 全表扫描。
- 新增 `fn contains_name(haystack : String, needle : String) -> Bool` 做子串判断。

## 验证结果

| # | 命令 | 退出码 | 结果 |
| --- | --- | --- | --- |
| 1 | moon fmt | 0 | 通过 |
| 2 | moon fmt --check | 0 | 通过 |
| 3 | moon check --target wasm-gc --deny-warn | 0 | 通过 |
| 4 | moon build --target wasm-gc | 0 | 通过 |
| 5 | moon test --target wasm-gc | 0 | Total tests: 119, passed: 119, failed: 0 |
| 6 | moon test --target js | 0 | Total tests: 119, passed: 119, failed: 0 |
| 7 | python tools/fixture_check.py | 0 | PASS 全部 fixture 哈希与来源一致 |
| 8 | python tools/mutation_check.py | 0 | all 4 mutations were detected |
| 9 | moon run cmd/moontiles（6 条断言） | 0 | CLI_ASSERT=pass (6/6) |

## 中途失败与修复

首次实现按固定名字（`table_name + "_zxy"`、`"idx_" + table_name`）匹配索引，
fixture 里的索引名是 `tile_index`，未被识别，导致 `geopackage_test.mbt` 三个用例变红：

```
geopackage/geopackage_test.mbt:44 ("reads the zoom 0 tile") failed
geopackage/geopackage_test.mbt:59 ("reads the zoom 1 tile") failed
geopackage/geopackage_test.mbt:78 ("missing tile returns none") failed
Total tests: 119, passed: 116, failed: 3.
```

改为「索引名包含表名」的子串匹配后恢复 119/119。

## 仍未解决

- `find_rowid_by_index` 依赖索引 B 树里存的是 `(z, x, y)` 三列；GeoPackage 没有强制要求这种索引，
  因此仍保留无索引时的全表回退路径。
- 大表性能未实测（未构造万行级 fixture）。
