# fixture 来源与复现

测试里的长字节串不是手写常量，而是由生成器产出后内嵌进来的。这份文档记录每条 fixture 的来源、字节数与哈希，配合 ```tools/fixture_check.py``` 形成闭环：任何一条改了却没有重新生成，CI 立刻失败。

## 复现方式

`````````bash
python tools/fixture_check.py            # 再生成 + 逐条比对哈希
python tools/fixture_check.py --bootstrap  # 改了 fixture 后更新清单
`````````

生成器在 ```tools/fixtures.py```，只用 Python 标准库 ```sqlite3```，页大小固定 512；本机 SQLite 版本 3.50.4。必须用 ```py -3.14``` 运行：默认 ```python``` 是 3.13 + SQLite 3.53.1，重新生成会让旧 fixture 的字节与清单记录的版本漂移，```--bootstrap``` 还会把旧条目的 ```generator``` 写成 null。

测试里的长字节串可以写成多段 ```b"..." + b"..."``` 拼接（MoonBit 单行字面量超过 65535 列会触发 ```text_segment_excceed``` 警告）；```fixture_check.py``` 会把相邻 ```+``` 连接的字节串合并成一条 fixture 再计哈希，```mbtiles/index_lookup_test.mbt``` 的 31744 字节条目就是 7 段拼接的结果。

## 清单

| 文件 | 序号 | 字节 | sha256（前 16 位） | 来源 |
| --- | --- | --- | --- | --- |
| cmd/moontiles/main.mbt | 0 | 218 | 32d4655acf2aa029 | 参考实现或规范手写，不可再生成 |
| cmd/moontiles/main.mbt | 1 | 1536 | 0ec2342d88513388 | tools/fixtures.py:build_cli_demo |
| geopackage/geopackage_test.mbt | 0 | 3584 | bafd476cbb381851 | tools/fixtures.py:build_geopackage_tiles |
| geopackage/index_fallback_test.mbt | 0 | 13312 | 61749ef6e7d7e972 | tools/fixtures.py:build_geopackage_index_zxy |
| geopackage/index_fallback_test.mbt | 1 | 6144 | 0b7225a29787a439 | tools/fixtures.py:build_geopackage_index_reordered |
| geopackage/index_fallback_test.mbt | 2 | 6144 | 77bb24fafd4b46f5 | tools/fixtures.py:build_geopackage_index_covering |
| mbtiles/index_fallback_test.mbt | 0 | 4096 | acd6f31338622c33 | tools/fixtures.py:build_tiles_index_reordered |
| mbtiles/index_fallback_test.mbt | 1 | 4096 | 4fdc22b836cd37cc | tools/fixtures.py:build_tiles_index_covering |
| mbtiles/index_lookup_test.mbt | 0 | 31744 | dfd293b132f1d9e9 | tools/fixtures.py:build_tiles_indexed |
| mbtiles/mbtiles_test.mbt | 0 | 1536 | 39ded3cb7c03c4c9 | tools/fixtures.py:build_metadata_and_tiles |
| mbtiles/tile_test.mbt | 0 | 1536 | 6423560abc01dddd | tools/fixtures.py:build_tiles |
| pmtiles/file_test.mbt | 0 | 218 | 32d4655acf2aa029 | 参考实现或规范手写，不可再生成 |
| pmtiles/pmtiles_test.mbt | 0 | 127 | c0bed106dd919171 | 参考实现或规范手写，不可再生成 |
| pmtiles/pmtiles_test.mbt | 1 | 127 | 75ee75d7cf800684 | 参考实现或规范手写，不可再生成 |
| pmtiles/pmtiles_test.mbt | 2 | 127 | 6b2f08febc59ab23 | 参考实现或规范手写，不可再生成 |
| pmtiles/pmtiles_test.mbt | 3 | 127 | 719bf9e0fe25fd12 | 参考实现或规范手写，不可再生成 |
| pmtiles/pmtiles_test.mbt | 4 | 127 | 76130c6f1fe82abc | 参考实现或规范手写，不可再生成 |
| sqlite/btree_test.mbt | 0 | 512 | d08591f836d498de | 参考实现或规范手写，不可再生成 |
| sqlite/real_overflow_test.mbt | 0 | 4096 | e6530110bfafb59f | tools/fixtures.py:build_real_overflow |
| sqlite/rows_test.mbt | 0 | 1024 | 37f4a08b6bf234b5 | tools/fixtures.py:build_metadata_only |
| sqlite/sqlite_test.mbt | 0 | 100 | 239237e08f897d2a | 参考实现或规范手写，不可再生成 |

共 21 条，其中可再生成 12 条。

## 两类来源的区别

- **可再生成**：SQLite / MBTiles / GeoPackage fixture 由 ```sqlite3``` 现场写库产出，哈希逐字节可复现；这类 fixture 的字节等价于一份可以被任何人重跑出来的证据。
- **不可再生成**：PMTiles fixture 由参考实现 ```pmtiles 3.8.1``` 写出（外部依赖不在仓库里），只做哈希防漂移；若要重生成，按测试文件注释里记录的参考版本重跑。

## 纪律

改 fixture 的顺序固定为：先改 ```tools/fixtures.py``` 的 builder → 生成 → 把新的十六进制粘回测试 → ```--bootstrap``` 更新清单 → 提交时把两个文件的 diff 一起看。反过来手改测试里的十六进制，```fixture_check.py``` 会报哈希漂移。

```fixture_check.py``` 始终把内嵌字节与清单哈希逐条比对；只有当前 ```sqlite3.sqlite_version``` 与清单记录的版本一致时，才额外比对“重新生成结果是否仍能匹配到原 builder”。CI 的 ```python3``` 版本与本地固定版本不同（GitHub 托管 runner 的 SQLite 不是 3.50.4），因此 CI 会打印版本不一致提示、跳过来源再生成比对，但仍会拦住任何未同步清单的字节改动。本地要完整校验来源，必须用 ```py -3.14```。
