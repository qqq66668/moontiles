# CHANGELOG

## 未发布

修复索引误判与 GeoPackage 分页入口缺失（驳回整改）。

- MBTiles / GeoPackage：只有建库语句恰好声明 `(zoom_level, tile_column, tile_row)` 升序三列时才启用索引；列序不同、覆盖索引、`DESC`、部分索引一律回退全表，不再把实际存在的瓦片判成 `None`。
- 索引命中但返回 `Ok(None)`（索引缺条目、页损坏等）时同样回退全表扫描，只有全表也查不到才返回 `None`；代价是索引用作加速而不再作为存在性判据。
- `find_rowid_by_index` 只接受前三个整数加末列整数 rowid 的索引记录；布局或编码不符返回错误，调用方回退全表。
- GeoPackage：修正索引识别只遍历 `table` 项、从不收集 `index` 项的问题（此前 `index_root` 恒为 -1，索引分支不可达）。
- GeoPackage 新增 `Geopackage::from_range(@sqlite.PageSource)` 与 `page_reads()` / `reset_page_reads()`；`from_bytes` 行为不变。
- 测试：新增 12 个用例（索引列序、覆盖索引、GeoPackage 索引命中与回退、分页入口对拍、索引声明判据单元测试），总数 119 → 131；变异检查新增索引布局判据，4 → 5。
- 文档：README、docs/geopackage-index.md 改为「索引命中时加速；未命中或布局不符时回退全表」。

## 0.2.0

新增 PMTiles 瓦片解压、MBTiles 索引查询、流式读取入口与 GeoPackage 1.4 瓦片层。

- PMTiles：`tile()` 按 header 的 `tile_compression` 解压，1（none）原样返回、2（gzip）调用 `gunzip`、3（brotli）与 4（zstd）返回错误。
- MBTiles：`tile()` 有 `(zoom_level, tile_column, tile_row)` 索引时走索引 B 树定位行号，再按行号在表 B 树上二分；无索引才回退全表遍历。
- GeoPackage 1.4：新增 `geopackage` 包，读 `gpkg_contents`、`gpkg_tile_matrix_set` 与瓦片表；`tile()` 同样索引优先。
- 流式入口：`PageSource::from_range` 接受 `(offset, length)` 回调，`PmtilesFile`、`Mbtiles`、`Geopackage` 均可从分页来源构造，不必整文件进内存。
- gzip 依赖从 `moonbit-community/flate`（已弃用）改为 `moonbitlang/core/compress/gzip`，并在 `pmtiles/moon.pkg` 声明 `allow-experimental-packages`。

## 0.1.0

首个版本，只读。

- PMTiles v3：127 字节头部解析与校验、列式目录解码与 run-length 展开、二分查找与叶目录、按 z/x/y 取瓦片、gzip 元数据读取。
- 瓦片编号：Hilbert tile_id，97 组与参考实现 pmtiles 3.8.1 逐项一致。
- 瓦片坐标：经纬度与 z/x/y 互转、瓦片四角与中心。
- SQLite 只读层：文件头、按页读取、B 树页头与单元指针、记录头与列值（含浮点）、溢出页、表遍历。
- MBTiles 1.3：元数据键值对、按 z/x/y 取瓦片（自动处理 TMS 行号）。
- 命令行示例：`moon run cmd/moontiles` 解析内置样例并打印摘要。
- 工具：`tools/mutation_check.py` 对四处关键判据做变异验证。

未实现：写入能力；GeoPackage 要素表与 `gpkg_tile_matrix` 分级参数。
