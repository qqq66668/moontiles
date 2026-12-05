///|
/// MBTiles 容器：分页数据源、schema 中两张表与瓦片索引的根页号。
pub struct Mbtiles {
  source : @sqlite.PageSource
  metadata_root : Int32
  tiles_root : Int32
  index_root : Int32
}

///|
/// 把一段字节解码为 UTF-8 文本，失败返回 None。
fn text_of(bytes : Bytes) -> String? {
  Some(@utf8.decode(bytes.exact_view())) catch {
    _ => None
  }
}

///|
/// 读取 schema 表（根页 1），找出 metadata 与 tiles 的根页号，
/// 以及覆盖 (zoom_level, tile_column, tile_row) 的索引根页号。
fn Mbtiles::from_source(source : @sqlite.PageSource) -> Result[Mbtiles, String] {
  let schema = match @sqlite.read_table_values_paged(source, 1) {
    Ok(rows) => rows
    Err(msg) => return Err(msg)
  }
  let mut metadata_root = 0 - 1
  let mut tiles_root = 0 - 1
  let mut index_root = 0 - 1
  let mut i = 0
  while i < schema.length() {
    let values = schema[i]
    if values.length() >= 4 {
      let kind = match text_of(values[0].bytes) {
        Some(t) => t
        None => ""
      }
      let name = match text_of(values[1].bytes) {
        Some(t) => t
        None => ""
      }
      let table = match text_of(values[2].bytes) {
        Some(t) => t
        None => ""
      }
      if name == "metadata" {
        metadata_root = values[3].int_value.to_int()
      } else if name == "tiles" {
        tiles_root = values[3].int_value.to_int()
      } else if kind == "index" && table == "tiles" && values.length() >= 5 {
        let sql = match text_of(values[4].bytes) {
          Some(t) => t
          None => ""
        }
        if @sqlite.index_declares_columns(sql, [
            "zoom_level", "tile_column", "tile_row",
          ]) {
          index_root = values[3].int_value.to_int()
        }
      }
    }
    i = i + 1
  }
  if metadata_root < 1 {
    return Err("mbtiles: metadata table is missing")
  }
  if tiles_root < 1 {
    return Err("mbtiles: tiles table is missing")
  }
  let file : Mbtiles = { source, metadata_root, tiles_root, index_root, }
  Ok(file)
}

///|
/// 从完整数据库字节构造。
pub fn Mbtiles::from_bytes(data : Bytes) -> Result[Mbtiles, String] {
  let source = match @sqlite.PageSource::from_bytes(data) {
    Ok(s) => s
    Err(msg) => return Err(msg)
  }
  Mbtiles::from_source(source)
}

///|
/// 从区间读取回调构造：只在需要时按页读取，文件可以大于内存。
pub fn Mbtiles::from_range_reader(
  read_range : (Int32, Int32) -> Result[Bytes, String],
) -> Result[Mbtiles, String] {
  let source = match @sqlite.PageSource::from_range(read_range) {
    Ok(s) => s
    Err(msg) => return Err(msg)
  }
  Mbtiles::from_source(source)
}

///|
/// 元数据表根页号。
pub fn Mbtiles::metadata_root(self : Mbtiles) -> Int32 {
  self.metadata_root
}

///|
/// 瓦片表根页号。
pub fn Mbtiles::tiles_root(self : Mbtiles) -> Int32 {
  self.tiles_root
}

///|
/// 已读取的页数，用于观察单次查询的页访问量。
pub fn Mbtiles::page_reads(self : Mbtiles) -> Int32 {
  self.source.page_reads()
}

///|
/// 把页读计数清零。
pub fn Mbtiles::reset_page_reads(self : Mbtiles) -> Unit {
  self.source.reset_page_reads()
}

///|
/// 读出元数据表的全部键值对；无法解码的文本列跳过。
pub fn Mbtiles::metadata_pairs(
  self : Mbtiles,
) -> Result[Array[(String, String)], String] {
  let rows = match
    @sqlite.read_table_values_paged(self.source, self.metadata_root) {
    Ok(r) => r
    Err(msg) => return Err(msg)
  }
  let pairs : Array[(String, String)] = []
  let mut i = 0
  while i < rows.length() {
    let values = rows[i]
    if values.length() >= 2 {
      let key = text_of(values[0].bytes)
      let value = text_of(values[1].bytes)
      match (key, value) {
        (Some(k), Some(v)) => pairs.push((k, v))
        _ => ()
      }
    }
    i = i + 1
  }
  Ok(pairs)
}

///|
/// 按键取元数据值。
pub fn Mbtiles::metadata(
  self : Mbtiles,
  key : String,
) -> Result[String?, String] {
  let pairs = match self.metadata_pairs() {
    Ok(p) => p
    Err(msg) => return Err(msg)
  }
  let mut i = 0
  while i < pairs.length() {
    let (k, v) = pairs[i]
    if k == key {
      return Ok(Some(v))
    }
    i = i + 1
  }
  Ok(None)
}

///|
/// 按 z/x/y 取瓦片；MBTiles 的行号是 TMS 约定，需要用 2^z - 1 - y 换算。
///
/// 索引声明恰好是 (zoom_level, tile_column, tile_row) 升序三列时才走索引 B 树；
/// 索引未命中即返回 None，索引布局或键编码不符时回退全表遍历。
/// 找不到对应瓦片时返回 None，表结构不符时返回错误说明。
pub fn Mbtiles::tile(
  self : Mbtiles,
  z : Int32,
  x : Int32,
  y : Int32,
) -> Result[Bytes?, String] {
  let n = 1 << z
  let tms_row = n - 1 - y
  if self.index_root >= 1 {
    match self.tile_from_index(z, x, tms_row) {
      Ok(Some(bytes)) => return Ok(Some(bytes))
      Ok(None) => return Ok(None)
      Err(_) => ()
    }
  }
  self.tile_from_table(z, x, tms_row)
}

///|
/// 走索引分支：索引只用于定位行号，取到正文后再核对三列，防止索引语义不符时取错行。
fn Mbtiles::tile_from_index(
  self : Mbtiles,
  z : Int32,
  x : Int32,
  tms_row : Int32,
) -> Result[Bytes?, String] {
  let rowid = match
    @sqlite.find_rowid_by_index(self.source, self.index_root, z, x, tms_row) {
    Ok(r) => r
    Err(msg) => return Err(msg)
  }
  let found = match rowid {
    None => return Ok(None)
    Some(id) => id
  }
  let payload = match
    @sqlite.find_table_payload(self.source, self.tiles_root, found) {
    Ok(p) => p
    Err(msg) => return Err(msg)
  }
  let body = match payload {
    None => return Err("mbtiles: index points to a missing tile row")
    Some(b) => b
  }
  let values = match @sqlite.decode_record(body) {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  if values.length() < 4 {
    return Err("mbtiles: tile row has fewer than 4 columns")
  }
  if values[0].kind != 1 || values[1].kind != 1 || values[2].kind != 1 {
    return Err("mbtiles: tile row key columns are not integers")
  }
  if values[0].int_value.to_int() != z ||
    values[1].int_value.to_int() != x ||
    values[2].int_value.to_int() != tms_row {
    return Err("mbtiles: index row does not match the requested tile")
  }
  Ok(Some(values[3].bytes))
}

///|
/// 全表遍历分支：索引缺失或不可用时按 (z, x, tms_row) 线性查找。
fn Mbtiles::tile_from_table(
  self : Mbtiles,
  z : Int32,
  x : Int32,
  tms_row : Int32,
) -> Result[Bytes?, String] {
  let rows = match
    @sqlite.read_table_values_paged(self.source, self.tiles_root) {
    Ok(r) => r
    Err(msg) => return Err(msg)
  }
  let mut i = 0
  while i < rows.length() {
    let values = rows[i]
    if values.length() >= 4 {
      let zz = values[0].int_value.to_int()
      let xx = values[1].int_value.to_int()
      let yy = values[2].int_value.to_int()
      if zz == z && xx == x && yy == tms_row {
        return Ok(Some(values[3].bytes))
      }
    }
    i = i + 1
  }
  Ok(None)
}

///|
/// 瓦片表中的行数；只数页头单元个数，不搬运正文。
pub fn Mbtiles::tile_row_count(self : Mbtiles) -> Result[Int32, String] {
  @sqlite.count_table_rows_paged(self.source, self.tiles_root)
}
