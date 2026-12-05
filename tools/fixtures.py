"""确定性生成 moontiles 的 SQLite / MBTiles 测试 fixture。

约定：
- 页大小固定 512；
- 只用 Python 标准库 sqlite3，写入顺序固定；
- 同一 SQLite 版本下同一 builder 每次产出的字节完全一致，
  tools/fixture_check.py 依赖这一点证明测试里内嵌的字节串有可复现来源。
"""
import hashlib
import pathlib
import sqlite3

PAGE_SIZE = 512
# 3000 字节确定性图案，用来逼出 SQLite 溢出页链
PATTERN = bytes(((i * 7) % 256) for i in range(3000))

TILES_DDL = (
    "CREATE TABLE tiles (zoom_level integer, tile_column integer, "
    "tile_row integer, tile_data blob)"
)


def _open(path):
    target = pathlib.Path(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.exists():
        target.unlink()
    conn = sqlite3.connect(target)
    conn.execute("PRAGMA page_size=" + str(PAGE_SIZE))
    return conn


def build_real_overflow(path):
    """rr 表两行 REAL + big 表一行 3000 字节 BLOB（触发溢出页）。"""
    conn = _open(path)
    conn.execute("CREATE TABLE rr (v real)")
    conn.execute("INSERT INTO rr VALUES (1.5)")
    conn.execute("INSERT INTO rr VALUES (-3.25)")
    conn.execute("CREATE TABLE big (d blob)")
    conn.execute("INSERT INTO big VALUES (?)", (PATTERN,))
    conn.commit()
    conn.close()


def build_metadata_only(path):
    """只有 metadata 表两行，用于 SQLite 层 fixture。"""
    conn = _open(path)
    conn.execute("CREATE TABLE metadata (name text, value text)")
    for key, value in (("name", "demo"), ("format", "png")):
        conn.execute("INSERT INTO metadata VALUES (?, ?)", (key, value))
    conn.commit()
    conn.close()


def build_metadata_and_tiles(path):
    """metadata 两行 + 空 tiles 表，用于 MBTiles 元数据 fixture。"""
    conn = _open(path)
    conn.execute("CREATE TABLE metadata (name text, value text)")
    conn.execute(TILES_DDL)
    for key, value in (("name", "demo"), ("format", "png")):
        conn.execute("INSERT INTO metadata VALUES (?, ?)", (key, value))
    conn.commit()
    conn.close()


def build_tiles(path):
    """metadata 一行 + 两条瓦片行，用于 TMS 行号换算。"""
    conn = _open(path)
    conn.execute("CREATE TABLE metadata (name text, value text)")
    conn.execute(TILES_DDL)
    conn.execute("INSERT INTO metadata VALUES (?, ?)", ("format", "png"))
    conn.execute("INSERT INTO tiles VALUES (0, 0, 0, ?)", (bytes([0xDE, 0xAD]),))
    conn.execute("INSERT INTO tiles VALUES (1, 1, 0, ?)", (bytes([0xBE, 0xEF]),))
    conn.commit()
    conn.close()


def build_cli_demo(path):
    """命令行示例内嵌的 MBTiles：metadata 两行 + zoom 0 一张瓦片。"""
    conn = _open(path)
    conn.execute("CREATE TABLE metadata (name text, value text)")
    conn.execute(TILES_DDL)
    for key, value in (("name", "cli-demo"), ("format", "png")):
        conn.execute("INSERT INTO metadata VALUES (?, ?)", (key, value))
    conn.execute("INSERT INTO tiles VALUES (0, 0, 0, ?)", (bytes([0x89, 0x50, 0x4E, 0x47]),))
    conn.commit()
    conn.close()


def build_tiles_indexed(path):
    """1000 条瓦片行 + (zoom_level, tile_column, tile_row) 唯一索引。"""
    conn = _open(path)
    conn.execute("CREATE TABLE metadata (name text, value text)")
    conn.execute(TILES_DDL)
    conn.execute(
        "CREATE UNIQUE INDEX tile_index ON tiles "
        "(zoom_level, tile_column, tile_row)"
    )
    conn.execute("INSERT INTO metadata VALUES (?, ?)", ("format", "png"))
    rows = [(10, i, 0, bytes([i % 256, 0xAB])) for i in range(1000)]
    conn.executemany("INSERT INTO tiles VALUES (?, ?, ?, ?)", rows)
    conn.commit()
    conn.close()


def build_tiles_index_reordered(path):
    """60 条瓦片行 + 列序为 (tile_row, tile_column, zoom_level) 的唯一索引。"""
    conn = _open(path)
    conn.execute("CREATE TABLE metadata (name text, value text)")
    conn.execute(TILES_DDL)
    conn.execute(
        "CREATE UNIQUE INDEX tile_index ON tiles "
        "(tile_row, tile_column, zoom_level)"
    )
    conn.execute("INSERT INTO metadata VALUES (?, ?)", ("format", "png"))
    rows = [(10, i, 0, bytes([i % 256, 0xCD])) for i in range(60)]
    conn.executemany("INSERT INTO tiles VALUES (?, ?, ?, ?)", rows)
    conn.commit()
    conn.close()


def build_tiles_index_covering(path):
    """60 条瓦片行 + 四列覆盖索引，行号不在索引记录的第 4 列。"""
    conn = _open(path)
    conn.execute("CREATE TABLE metadata (name text, value text)")
    conn.execute(TILES_DDL)
    conn.execute(
        "CREATE INDEX tile_index ON tiles "
        "(zoom_level, tile_column, tile_row, tile_data)"
    )
    conn.execute("INSERT INTO metadata VALUES (?, ?)", ("format", "png"))
    rows = [(10, i, 0, bytes([i % 256, 0xCE])) for i in range(60)]
    conn.executemany("INSERT INTO tiles VALUES (?, ?, ?, ?)", rows)
    conn.commit()
    conn.close()


def build_geopackage_index_zxy(path):
    """300 条瓦片行 + (zoom_level, tile_column, tile_row) 唯一索引。"""
    conn = _open(path)
    conn.execute(
        "CREATE TABLE gpkg_contents (table_name text, data_type text, "
        "identifier text, description text, last_change text, min_x real, "
        "min_y real, max_x real, max_y real, srs_id integer)"
    )
    conn.execute(
        "CREATE TABLE gpkg_tile_matrix_set (table_name text, srs_id integer, "
        "min_x real, min_y real, max_x real, max_y real)"
    )
    conn.execute(
        "CREATE TABLE tiles (id integer primary key autoincrement, "
        "zoom_level integer, tile_column integer, tile_row integer, "
        "tile_data blob)"
    )
    conn.execute(
        "CREATE UNIQUE INDEX tile_index ON tiles "
        "(zoom_level, tile_column, tile_row)"
    )
    conn.execute(
        "INSERT INTO gpkg_contents VALUES ('tiles','tiles','demo-tiles',"
        "'demo layer','2026-01-01T00:00:00Z',-180.0,-85.0,180.0,85.0,4326)"
    )
    conn.execute(
        "INSERT INTO gpkg_tile_matrix_set VALUES ('tiles',4326,"
        "-180.0,-85.0,180.0,85.0)"
    )
    rows = [(10, i, 0, bytes([i % 256, 0xD1])) for i in range(300)]
    conn.executemany(
        "INSERT INTO tiles (zoom_level, tile_column, tile_row, tile_data) "
        "VALUES (?, ?, ?, ?)",
        rows,
    )
    conn.commit()
    conn.close()


def build_geopackage_index_reordered(path):
    """60 条瓦片行 + 列序为 (tile_row, tile_column, zoom_level) 的索引。"""
    conn = _open(path)
    conn.execute(
        "CREATE TABLE gpkg_contents (table_name text, data_type text, "
        "identifier text, description text, last_change text, min_x real, "
        "min_y real, max_x real, max_y real, srs_id integer)"
    )
    conn.execute(
        "CREATE TABLE gpkg_tile_matrix_set (table_name text, srs_id integer, "
        "min_x real, min_y real, max_x real, max_y real)"
    )
    conn.execute(
        "CREATE TABLE tiles (id integer primary key autoincrement, "
        "zoom_level integer, tile_column integer, tile_row integer, "
        "tile_data blob)"
    )
    conn.execute(
        "CREATE UNIQUE INDEX tile_index ON tiles "
        "(tile_row, tile_column, zoom_level)"
    )
    conn.execute(
        "INSERT INTO gpkg_contents VALUES ('tiles','tiles','demo-tiles',"
        "'demo layer','2026-01-01T00:00:00Z',-180.0,-85.0,180.0,85.0,4326)"
    )
    conn.execute(
        "INSERT INTO gpkg_tile_matrix_set VALUES ('tiles',4326,"
        "-180.0,-85.0,180.0,85.0)"
    )
    rows = [(10, i, 0, bytes([i % 256, 0xD2])) for i in range(60)]
    conn.executemany(
        "INSERT INTO tiles (zoom_level, tile_column, tile_row, tile_data) "
        "VALUES (?, ?, ?, ?)",
        rows,
    )
    conn.commit()
    conn.close()


def build_geopackage_index_covering(path):
    """60 条瓦片行 + 四列覆盖索引，行号不在索引记录的第 4 列。"""
    conn = _open(path)
    conn.execute(
        "CREATE TABLE gpkg_contents (table_name text, data_type text, "
        "identifier text, description text, last_change text, min_x real, "
        "min_y real, max_x real, max_y real, srs_id integer)"
    )
    conn.execute(
        "CREATE TABLE gpkg_tile_matrix_set (table_name text, srs_id integer, "
        "min_x real, min_y real, max_x real, max_y real)"
    )
    conn.execute(
        "CREATE TABLE tiles (id integer primary key autoincrement, "
        "zoom_level integer, tile_column integer, tile_row integer, "
        "tile_data blob)"
    )
    conn.execute(
        "CREATE INDEX tile_index ON tiles "
        "(zoom_level, tile_column, tile_row, tile_data)"
    )
    conn.execute(
        "INSERT INTO gpkg_contents VALUES ('tiles','tiles','demo-tiles',"
        "'demo layer','2026-01-01T00:00:00Z',-180.0,-85.0,180.0,85.0,4326)"
    )
    conn.execute(
        "INSERT INTO gpkg_tile_matrix_set VALUES ('tiles',4326,"
        "-180.0,-85.0,180.0,85.0)"
    )
    rows = [(10, i, 0, bytes([i % 256, 0xD3])) for i in range(60)]
    conn.executemany(
        "INSERT INTO tiles (zoom_level, tile_column, tile_row, tile_data) "
        "VALUES (?, ?, ?, ?)",
        rows,
    )
    conn.commit()
    conn.close()


def build_geopackage_tiles(path):
    """GeoPackage 1.4 最小瓦片库：gpkg_contents + gpkg_tile_matrix_set + tiles。"""
    conn = _open(path)
    conn.execute(
        "CREATE TABLE gpkg_contents (table_name text, data_type text, "
        "identifier text, description text, last_change text, min_x real, "
        "min_y real, max_x real, max_y real, srs_id integer)"
    )
    conn.execute(
        "CREATE TABLE gpkg_tile_matrix_set (table_name text, srs_id integer, "
        "min_x real, min_y real, max_x real, max_y real)"
    )
    conn.execute(
        "CREATE TABLE tiles (id integer primary key autoincrement, "
        "zoom_level integer, tile_column integer, tile_row integer, "
        "tile_data blob)"
    )
    conn.execute(
        "INSERT INTO gpkg_contents VALUES ('tiles','tiles','demo-tiles',"
        "'demo layer','2026-01-01T00:00:00Z',-180.0,-85.0,180.0,85.0,4326)"
    )
    conn.execute(
        "INSERT INTO gpkg_tile_matrix_set VALUES ('tiles',4326,"
        "-180.0,-85.0,180.0,85.0)"
    )
    conn.execute(
        "INSERT INTO tiles (zoom_level, tile_column, tile_row, tile_data) "
        "VALUES (0, 0, 0, ?)",
        (bytes([0x89, 0x50, 0x4E, 0x47]),),
    )
    conn.execute(
        "INSERT INTO tiles (zoom_level, tile_column, tile_row, tile_data) "
        "VALUES (1, 1, 0, ?)",
        (bytes([0x41, 0x42]),),
    )
    conn.commit()
    conn.close()


BUILDERS = {
    "real_overflow": build_real_overflow,
    "metadata_only": build_metadata_only,
    "metadata_and_tiles": build_metadata_and_tiles,
    "tiles": build_tiles,
    "cli_demo": build_cli_demo,
    "tiles_indexed": build_tiles_indexed,
    "tiles_index_reordered": build_tiles_index_reordered,
    "tiles_index_covering": build_tiles_index_covering,
    "geopackage_tiles": build_geopackage_tiles,
    "geopackage_index_zxy": build_geopackage_index_zxy,
    "geopackage_index_reordered": build_geopackage_index_reordered,
    "geopackage_index_covering": build_geopackage_index_covering,
}


def build_all(outdir):
    """把全部 fixture 生成到 outdir，返回 name -> 字节数与哈希。"""
    out = pathlib.Path(outdir)
    out.mkdir(parents=True, exist_ok=True)
    result = {}
    for name in sorted(BUILDERS):
        path = out / (name + ".mbtiles")
        BUILDERS[name](path)
        data = path.read_bytes()
        result[name] = {
            "path": str(path),
            "bytes": len(data),
            "sha256": hashlib.sha256(data).hexdigest(),
        }
    return result
