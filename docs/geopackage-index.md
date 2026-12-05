# GeoPackage 索引路径验证补记

初版验证：2026-12-03　整改验证：2026-12-05
初版回退点：`43edf1839942e5a16ba116d59a997a5411099b75`

## 初版实现的问题

2026-12-03 的版本在 `geopackage/geopackage.mbt` 里做了两件事：`Geopackage` 增加
`index_root` 字段，`tile()` 在 `index_root >= 1` 时走索引。复现后发现两处问题：

1. **索引分支不可达**：`from_source` 只把 `kind == "table"` 的 schema 项收进
   `tables`，`kind == "index"` 的项从未进入候选集合，`index_root` 恒为 `0 - 1`。
   此前三个 GeoPackage 用例能通过，走的是全表扫描，不是索引。
2. **索引识别没有校验键布局**：初版按「索引名包含表名」识别索引，`tile_index`、
   `tiles_zxy`、`idx_tiles` 都会命中；列序不同、覆盖索引多一列、`DESC` 或
   `WHERE` 部分索引也会被当成 `(z, x, y)` 索引。`find_rowid_by_index` 在键布局
   不符时返回 `Ok(None)`，调用方直接当成「瓦片不存在」。

## 整改后的判据

- schema 里分别收集 `table` 与 `index`；索引必须同时满足：
  - `sqlite_master.tbl_name` 等于 `gpkg_contents` 里的瓦片表名；
  - `CREATE INDEX` 语句恰好声明 `(zoom_level, tile_column, tile_row)` 升序三列，
    没有额外列、没有 `DESC`、没有 `WHERE`（`sqlite/index_declares_columns`）。
- 不满足的索引不启用，`index_root` 保持 `0 - 1`，`tile()` 走
  `@sqlite.read_table_values_paged` 全表扫描。
- `find_rowid_by_index` 只接受「前三个整数 + 末列整数 rowid」的索引记录；
  编码或布局不符返回错误，`tile()` 捕获后回退全表。
- 索引命中后仍解码整行并核对 `zoom_level / tile_column / tile_row`，
  防止索引语义不符时取错行。
- 新增 `Geopackage::from_range(@sqlite.PageSource)`、`page_reads()`、
  `reset_page_reads()`；`from_bytes` 行为不变。

## 回归测试

| 用例 | fixture | 断言 |
| --- | --- | --- |
| 索引命中且页读少 | `geopackage_index_zxy`（300 行，显式三列索引） | `tile(10, 137, 0)` 字节一致，`page_reads() < 10` |
| 索引列序不同 | `geopackage_index_reordered`（60 行） | 不启用索引，回退全表后仍取到瓦片 |
| 覆盖索引多一列 | `geopackage_index_covering`（60 行） | 不启用索引，回退全表后仍取到瓦片 |
| 索引未命中 | `geopackage_index_zxy` | 索引未命中后回退全表；全表也没有才返回 `Ok(None)` |
| 索引漏条目 | `tiles_index_missing_entry`（MBTiles，30 行，叶页删一条指针） | 表内仍存在的瓦片经回退取到，不被判成 `None` |
| 分页入口对拍 | `geopackage_index_zxy` | `from_range` 与 `from_bytes` 取到同一张瓦片 |

fixture 由 `tools/fixtures.py` 的 `build_geopackage_index_zxy`、
`build_geopackage_index_reordered`、`build_geopackage_index_covering` 生成，
哈希见 `tools/fixtures.json` 与 `docs/fixtures.md`。

## 仍未解决

- `Geopackage` 的瓦片表列布局仍按「列数 >= 5 则第一列是 id」判断；要素表和非标准
  列序不在本次范围。
- 大表索引性能未做万行级实测；本次只保证正确性，不承诺性能。
