# moontiles 仓库说明

写给在这个仓库里改代码的人（含自动化代理）。只描述本仓库的事实与纪律。

## 结构

| 包 | 职责 | 不做什么 |
| --- | --- | --- |
| ```tilemath``` | 瓦片金字塔、经纬度与 z/x/y 互转、Hilbert tile_id | 不做投影与大地线 |
| ```pmtiles``` | PMTiles v3 头部、列式目录、叶目录、取瓦片、gzip 元数据 | 不写文件 |
| ```sqlite``` | SQLite 只读层：文件头、页、B 树、记录与列值、溢出页、表遍历 | 不解析 SQL、不写库 |
| ```mbtiles``` | MBTiles 1.3 元数据与瓦片 | 不写库 |
| ```geopackage``` | GeoPackage 1.4 瓦片层：```gpkg_contents```、```gpkg_tile_matrix_set```、按 z/x/y 取瓦片 | 不读要素表、不写库 |
| ```cmd/moontiles``` | 内置样例的命令行演示 | 不做真实文件 IO |

## 门禁顺序

1. ```moon fmt```，再 ```moon fmt --check```
2. ```moon check --target wasm-gc --deny-warn```
3. ```moon build --target wasm-gc```
4. ```moon test --target wasm-gc``` 与 ```--target js```
5. ```python tools/fixture_check.py```（动了测试里的 fixture 字节就必须跑）
6. ```python tools/mutation_check.py```（动了判据就必须跑）

## fixture 纪律

测试里的长字节串是 fixture，不是手写常量。改动顺序固定：改 ```tools/fixtures.py``` 的 builder → 生成 → 把十六进制粘回测试 → ```python tools/fixture_check.py --bootstrap``` 更新清单 → 两个文件的 diff 一起提交。手改测试里的十六进制会让校验报哈希漂移。

页大小固定 512；写 fixture 的 Python 只用标准库 ```sqlite3```。终端是 GBK，脚本开头要 ```sys.stdout.reconfigure(encoding="utf-8")```。

## 格式坑（改代码前先看）

- PMTiles 目录 offset 列：0 表示紧邻上一项，非 0 表示绝对偏移加一。
- 瓦片编号是 ```(4^z−1)/3 + hilbert```，不是行优先。
- SQLite serial type 10 与 11 是保留值，必须报错，不要当空值处理。
- 记录正文溢出：先算本地长度，再沿 4 字节链读续页；只看页边界会把合法库判成非法。

## 发布

版本在 ```moon.mod```。发布不可逆；```moon publish --dry-run``` 的退出码不可信（服务端返回 202 时进程也可能非零），要看 ```Server status``` 行。发布后独立验证两件事：读注册表索引里的版本号，以及在全新工程里 ```moon add``` 后跑通 README 示例。
