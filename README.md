# moontiles

纯 MoonBit 的地图瓦片容器读取库：打开 PMTiles v3 单文件包、MBTiles 1.3 与 GeoPackage 1.4 数据库，取出瓦片与元数据。零 FFI，wasm-gc / js / native 同一套代码，Apache-2.0。

## 能读什么

| 容器 | 版本 | 读到什么 | 入口 |
| --- | --- | --- | --- |
| PMTiles | v3 | 头部全字段、列式目录与叶目录、run-length 展开、gzip 元数据、按 z/x/y 取瓦片（按 ```tile_compression``` 解压） | ```@pmtiles.PmtilesFile``` |
| MBTiles | 1.3 | ```metadata``` 键值对、```tiles``` 表按 z/x/y 取瓦片（TMS 行号自动换算；索引声明与查询键一致时走索引 B 树，未命中或布局不符时回退全表） | ```@mbtiles.Mbtiles``` |
| GeoPackage | 1.4 | ```gpkg_contents``` 瓦片层记录、```gpkg_tile_matrix_set```、瓦片表按 z/x/y 取瓦片（索引声明与查询键一致时走索引 B 树，否则回退全表） | ```@geopackage.Geopackage``` |
| SQLite | 3 | 文件头、B 树页头与单元指针、记录头与列值（整数/浮点/文本/二进制）、溢出页链、整表遍历 | ```@sqlite``` |

包之间只向下依赖：```pmtiles``` 与 ```mbtiles``` 各自只用 ```sqlite``` 和 ```tilemath```；```geopackage``` 只用 ```sqlite```；```sqlite``` 可以单独拿去读任何 SQLite 文件。

## 格式速查

### PMTiles v3 头部（定长 127 字节，小端）

| 偏移 | 长度 | 字段 |
| --- | --- | --- |
| 0 | 7 | 魔数 ```PMTiles``` |
| 7 | 1 | 规范版本，v3 为 3 |
| 8 / 16 | 8 / 8 | 根目录偏移 / 长度 |
| 24 / 32 | 8 / 8 | 元数据偏移 / 长度 |
| 40 / 48 | 8 / 8 | 叶目录偏移 / 长度 |
| 56 / 64 | 8 / 8 | 瓦片数据偏移 / 长度 |
| 72 / 80 / 88 | 8 / 8 / 8 | 三个计数：瓦片项、目录项、内容块 |
| 96 | 1 | 瓦片数据是否聚簇 |
| 97 | 1 | 内部压缩（1 无、2 gzip） |
| 98 / 99 | 1 / 1 | 瓦片压缩 / 瓦片类型 |
| 100 / 101 | 1 / 1 | 最小 / 最大缩放级别 |
| 102 | 16 | 包围盒：西、南、东、北四个 int32，单位 1e-7 度 |
| 118 | 9 | 中心点：zoom 加两个 int32 |

### SQLite 记录里的 serial type

| serial type | 含义 | 字节数 |
| --- | --- | --- |
| 0 | NULL | 0 |
| 1–4 | 整数 | 1–4 |
| 5 / 6 | 整数 | 6 / 8 |
| 7 | IEEE754 双精度 | 8 |
| 8 / 9 | 常量 0 / 1 | 0 |
| 10 / 11 | 保留值（规范禁止，遇到必须报错） | — |
| 12 起偶数 | 二进制 | (n−12)/2 |
| 13 起奇数 | 文本 | (n−13)/2 |

## 四个只在容器层才会踩到的坑

1. **目录 offset 列不是增量累加**。值为 0 表示与上一项数据紧邻（上一项 offset 加 length），非 0 表示绝对偏移加一。按增量累加，4 项样例会解出 −1 / 99 / 16383 / 199。
2. **tile_id 是 Hilbert 编号加层级前缀和**：```(4^z − 1) / 3 + hilbert(x, y)```。按行优先编号查目录，z=12 时偏差数百万条，表现为「瓦片明明存在却查不到」。
3. **记录正文超过一页时要折回本地长度**：```M = ((U−12)·32/255)−23```，```U``` 为可用页大小；剩余部分沿 4 字节链指针读溢出页。直接拒绝会把合法数据库判成非法文件。
4. **索引名像瓦片索引，不代表键就是 (z, x, y)**。只有建库语句恰好声明 ```(zoom_level, tile_column, tile_row)``` 升序三列时才启用索引；列序不同、覆盖索引多一列、```DESC``` 或部分索引一律回退全表。把任意索引当 (z, x, y) 用，会把实际存在的瓦片判成不存在。

## 安装

`````````bash
moon add qqq66668/moontiles
`````````

依赖声明写在 ```moon.pkg```（MoonBit 的 import 不在 ```.mbt``` 里）：

`````````text
import {
  "qqq66668/moontiles/pmtiles",
  "qqq66668/moontiles/mbtiles",
  "qqq66668/moontiles/geopackage",
  "qqq66668/moontiles/tilemath",
  "qqq66668/moontiles/sqlite",
}
`````````

## 最小样例

PMTiles —— 交给它一段完整文件字节，取头部、元数据与一张瓦片：

`````````moonbit
let file = @pmtiles.PmtilesFile::from_bytes(bytes)
let header = file.header()
let json = file.metadata_text()
let tile = file.tile(0, 0, 0)
`````````

MBTiles —— 同样的字节入口，取元数据与 TMS 换算后的瓦片：

`````````moonbit
let db = @mbtiles.Mbtiles::from_bytes(bytes)
let format = db.metadata("format")
let tile = db.tile(0, 0, 0)
`````````

GeoPackage —— 读取瓦片层记录与瓦片：

`````````moonbit
let gpkg = @geopackage.Geopackage::from_bytes(bytes)
let contents = gpkg.contents()
let matrix = gpkg.tile_matrix_set()
let tile = gpkg.tile(0, 0, 0)
`````````

大于内存的文件用区间读取入口，不改变 ```from_bytes``` 的用法：

`````````moonbit
let file = @pmtiles.PmtilesFile::from_range_reader(read_range)
let db = @mbtiles.Mbtiles::from_range_reader(read_range)
let source = @sqlite.PageSource::from_range(read_range)
let gpkg = @geopackage.Geopackage::from_range(source)
`````````

## 命令行

内置一份 PMTiles 与一份 MBTiles 样例，直接打印解析结果：

`````````bash
moon run cmd/moontiles --target wasm-gc
`````````

`````````text
moontiles demo
spec version3
min zoom0
max zoom1
root entries1
tile data length8
tile length2
tile length2
tile length2
tile length2
tile not found
moontiles mbtiles demo
metadata pairs2
format=png
tile rows1
tile length4
`````````

## 测试与门禁

130 个用例，```--target wasm-gc``` 与 ```--target js``` 各 130 passed；变异脚本把五处关键判断改错，五处都会让测试变红（5/5）。

`````````bash
moon fmt --check
moon check --target wasm-gc --deny-warn
moon test --target wasm-gc
moon test --target js
python tools/fixture_check.py
python tools/mutation_check.py
`````````

CI 分三个作业：```gate```（格式 / 类型 / 构建）、```test```（wasm-gc、js、native 矩阵）、```formats```（命令行端到端断言 + fixture 溯源校验 + 变异验证）。

## fixture 与参考实现

测试里内嵌的字节串不是手写数据：SQLite / MBTiles / GeoPackage 的 fixture 由 ```tools/fixtures.py``` 用 Python 标准库 ```sqlite3``` 生成（页大小固定 512），```tools/fixture_check.py``` 每次重新生成并与内嵌字节逐条比哈希；多段拼接的 fixture 按拼接后的完整字节计一条。每条 fixture 的来源、字节数与哈希见 [docs/fixtures.md](docs/fixtures.md) 与清单 ```tools/fixtures.json```。

PMTiles 侧用参考实现 ```pmtiles``` 3.8.1 生成 fixture 并对拍：97 组 (z, x, y) 的 tile_id 逐项一致，目录的 tile_id / offset / length / run_length 四列逐项一致。参考实现只用于生成 fixture 与对拍，不进运行时依赖。

## 边界

只读，不写入任何容器；不做瓦片渲染、投影变换与大地线计算；矢量瓦片内容原样透传、不解码。索引只用于加速，取到行后仍核对三列，结果以瓦片表为准；声明不符的索引不走，直接全表扫描。瓦片解压只支持 ```1```（none）与 ```2```（gzip）两个取值；```3```（brotli）与 ```4```（zstd）返回明确错误，不静默返回压缩字节。GeoPackage 只读瓦片层（```gpkg_contents``` 里 ```data_type = 'tiles'``` 的表），不读要素表，也不解析 ```gpkg_tile_matrix``` 的分级参数。

## 许可与参考

Apache-2.0。规范依据 [PMTiles v3 spec](https://github.com/protomaps/PMTiles/blob/main/spec/v3/spec.md)、[MBTiles 1.3 spec](https://github.com/mapbox/mbtiles-spec/blob/master/1.3/spec.md)、[SQLite 文件格式](https://www.sqlite.org/fileformat2.html)。gzip 解压依赖 ```moonbitlang/core/compress/gzip```（实验性包，已在 ```pmtiles/moon.pkg``` 的 ```options("allow-experimental-packages": ["moonbitlang/core/compress/gzip"])``` 中声明，未复制代码）。

## 开发回顾

**结构**：按容器层级拆包，每层只依赖下一层；SQLite 层不假设调用方在读瓦片，因此可以单独用于任何 SQLite 文件。

**取舍**：gzip 不自己实现，复用核心库的 ```moonbitlang/core/compress/gzip```，把范围收敛到容器解析本身；记录正文跨页时走溢出页链而不是直接拒绝，避免把合法文件判成非法。

**验证**：测试素材由独立来源产生 —— PMTiles 用参考实现生成并对拍，SQLite / MBTiles 用 Python 标准库真实写库；另有变异脚本证明判据有判别力。

**AI 参与**：实现与测试在 AI 辅助下完成；规范条款、字段偏移与参考实现行为均以实际运行结果核对，不采信记忆；对外数字都用仓库内命令复测。
