# CHANGELOG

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
