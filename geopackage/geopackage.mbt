///|
/// gpkg_contents 中 data_type = 'tiles' 的一行。
pub struct Contents {
  table_name : String
  data_type : String
  identifier : String
  description : String
  srs_id : Int32
  min_x : Double
  min_y : Double
  max_x : Double
  max_y : Double
}

///|
/// gpkg_tile_matrix_set 中与瓦片表对应的一行。
pub struct TileMatrixSet {
  table_name : String
  srs_id : Int32
  min_x : Double
  min_y : Double
  max_x : Double
  max_y : Double
}

///|
/// 已打开的 GeoPackage 1.4 瓦片库。
pub struct Geopackage {
  source : @sqlite.PageSource
  contents : Contents
  matrix_set : TileMatrixSet
  tile_root : Int32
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
fn text_or_empty(bytes : Bytes) -> String {
  match text_of(bytes) {
    Some(t) => t
    None => ""
  }
}

///|
/// 读取 REAL 列：SQLite 会把整数值的 REAL 存成整数 serial type，这里统一还原。
fn real_at(values : Array[@sqlite.RecordValue], index : Int32) -> Double {
  if index >= values.length() {
    return 0.0
  }
  let value = values[index]
  if value.kind == 2 {
    value.real_value
  } else if value.kind == 1 {
    value.int_value.to_double()
  } else {
    0.0
  }
}

///|
/// 从完整 GeoPackage 字节构造。
pub fn Geopackage::from_bytes(data : Bytes) -> Result[Geopackage, String] {
  let source = match @sqlite.PageSource::from_bytes(data) {
    Ok(s) => s
    Err(msg) => return Err(msg)
  }
  Geopackage::from_range(source)
}

///|
/// 从已有的分页数据源构造：读取 schema、gpkg_contents 与 gpkg_tile_matrix_set。
pub fn Geopackage::from_range(
  source : @sqlite.PageSource,
) -> Result[Geopackage, String] {
  let schema = match @sqlite.read_table_values_paged(source, 1) {
    Ok(rows) => rows
    Err(msg) => return Err(msg)
  }
  let mut contents_root = 0 - 1
  let mut matrix_set_root = 0 - 1
  let tables : Array[(String, Int32)] = []
  let indexes : Array[(String, Int32, String)] = []
  let mut i = 0
  while i < schema.length() {
    let values = schema[i]
    if values.length() >= 4 {
      let kind = text_or_empty(values[0].bytes)
      let name = text_or_empty(values[1].bytes)
      let owner = text_or_empty(values[2].bytes)
      let root = values[3].int_value.to_int()
      if kind == "table" {
        tables.push((name, root))
        if name == "gpkg_contents" {
          contents_root = root
        } else if name == "gpkg_tile_matrix_set" {
          matrix_set_root = root
        }
      } else if kind == "index" {
        let sql = if values.length() > 4 {
          text_or_empty(values[4].bytes)
        } else {
          ""
        }
        indexes.push((owner, root, sql))
      }
    }
    i = i + 1
  }
  if contents_root < 1 {
    return Err("geopackage: gpkg_contents table is missing")
  }
  if matrix_set_root < 1 {
    return Err("geopackage: gpkg_tile_matrix_set table is missing")
  }
  let contents_rows = match
    @sqlite.read_table_values_paged(source, contents_root) {
    Ok(rows) => rows
    Err(msg) => return Err(msg)
  }
  let mut contents_row : Array[@sqlite.RecordValue]? = None
  let mut j = 0
  while j < contents_rows.length() {
    let values = contents_rows[j]
    if values.length() >= 2 && text_or_empty(values[1].bytes) == "tiles" {
      contents_row = Some(values)
      break
    }
    j = j + 1
  }
  let row = match contents_row {
    Some(r) => r
    None => return Err("geopackage: no tile layer in gpkg_contents")
  }
  if row.length() < 2 {
    return Err("geopackage: gpkg_contents row is too short")
  }
  let table_name = text_or_empty(row[0].bytes)
  let mut tile_root = 0 - 1
  let mut k = 0
  while k < tables.length() {
    let (name, root) = tables[k]
    if name == table_name {
      tile_root = root
      break
    }
    k = k + 1
  }
  // 只认属于该瓦片表、且声明恰好是 (zoom_level, tile_column, tile_row)
  // 升序三列的索引；名字像索引不算依据。
  let mut index_root = 0 - 1
  let mut ki = 0
  while ki < indexes.length() {
    let (owner, iroot, isql) = indexes[ki]
    if owner == table_name &&
      @sqlite.index_declares_columns(isql, [
        "zoom_level", "tile_column", "tile_row",
      ]) {
      index_root = iroot
      break
    }
    ki = ki + 1
  }
  if tile_root < 1 {
    return Err("geopackage: tile table is missing from schema")
  }
  let contents : Contents = {
    table_name,
    data_type: text_or_empty(row[1].bytes),
    identifier: if row.length() > 2 {
      text_or_empty(row[2].bytes)
    } else {
      ""
    },
    description: if row.length() > 3 {
      text_or_empty(row[3].bytes)
    } else {
      ""
    },
    srs_id: if row.length() > 9 {
      row[9].int_value.to_int()
    } else {
      0
    },
    min_x: real_at(row, 5),
    min_y: real_at(row, 6),
    max_x: real_at(row, 7),
    max_y: real_at(row, 8),
  }
  let matrix_rows = match
    @sqlite.read_table_values_paged(source, matrix_set_root) {
    Ok(rows) => rows
    Err(msg) => return Err(msg)
  }
  let mut matrix_row : Array[@sqlite.RecordValue]? = None
  let mut m = 0
  while m < matrix_rows.length() {
    let values = matrix_rows[m]
    if values.length() >= 2 && text_or_empty(values[0].bytes) == table_name {
      matrix_row = Some(values)
      break
    }
    m = m + 1
  }
  let matrix = match matrix_row {
    Some(r) => r
    None => return Err("geopackage: gpkg_tile_matrix_set row is missing")
  }
  let matrix_set : TileMatrixSet = {
    table_name: text_or_empty(matrix[0].bytes),
    srs_id: if matrix.length() > 1 {
      matrix[1].int_value.to_int()
    } else {
      0
    },
    min_x: real_at(matrix, 2),
    min_y: real_at(matrix, 3),
    max_x: real_at(matrix, 4),
    max_y: real_at(matrix, 5),
  }
  let file : Geopackage = {
    source,
    contents,
    matrix_set,
    tile_root,
    index_root,
  }
  Ok(file)
}

///|
/// gpkg_contents 中的瓦片层记录。
pub fn Geopackage::contents(self : Geopackage) -> Contents {
  self.contents
}

///|
/// gpkg_tile_matrix_set 中的对应记录。
pub fn Geopackage::tile_matrix_set(self : Geopackage) -> TileMatrixSet {
  self.matrix_set
}

///|
/// 已读取的页数，用于观察单次查询的页访问量。
pub fn Geopackage::page_reads(self : Geopackage) -> Int32 {
  self.source.page_reads()
}

///|
/// 把页读计数清零。
pub fn Geopackage::reset_page_reads(self : Geopackage) -> Unit {
  self.source.reset_page_reads()
}

///|
/// 按 z/x/y 取瓦片；GeoPackage 的 tile_row 与瓦片矩阵同向，不做 TMS 翻转。
///
/// 索引声明恰好是 (zoom_level, tile_column, tile_row) 升序三列时才走索引 B 树；
/// 索引未命中即返回 None，索引布局或键编码不符时回退全表遍历。
/// 瓦片表带 `id` 列时列值为 id、zoom、column、row、data，否则为 zoom、column、
/// row、data；按列数判断布局。找不到返回 None。
pub fn Geopackage::tile(
  self : Geopackage,
  z : Int32,
  x : Int32,
  y : Int32,
) -> Result[Bytes?, String] {
  if self.index_root >= 1 {
    match self.tile_from_index(z, x, y) {
      Ok(Some(bytes)) => return Ok(Some(bytes))
      Ok(None) => return Ok(None)
      Err(_) => ()
    }
  }
  self.tile_from_table(z, x, y)
}

///|
/// 走索引分支：索引只用于定位行号，取到正文后再核对三列，防止索引语义不符时取错行。
fn Geopackage::tile_from_index(
  self : Geopackage,
  z : Int32,
  x : Int32,
  y : Int32,
) -> Result[Bytes?, String] {
  let rowid = match
    @sqlite.find_rowid_by_index(self.source, self.index_root, z, x, y) {
    Ok(r) => r
    Err(msg) => return Err(msg)
  }
  let found = match rowid {
    None => return Ok(None)
    Some(id) => id
  }
  let payload = match
    @sqlite.find_table_payload(self.source, self.tile_root, found) {
    Ok(p) => p
    Err(msg) => return Err(msg)
  }
  let body = match payload {
    None => return Err("geopackage: index points to a missing tile row")
    Some(b) => b
  }
  let values = match @sqlite.decode_record(body) {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  let mut base = 0
  if values.length() >= 5 {
    base = 1
  }
  if values.length() < base + 4 {
    return Err("geopackage: tile row has fewer than 4 columns")
  }
  if values[base].kind != 1 ||
    values[base + 1].kind != 1 ||
    values[base + 2].kind != 1 {
    return Err("geopackage: tile row key columns are not integers")
  }
  if values[base].int_value.to_int() != z ||
    values[base + 1].int_value.to_int() != x ||
    values[base + 2].int_value.to_int() != y {
    return Err("geopackage: index row does not match the requested tile")
  }
  Ok(Some(values[base + 3].bytes))
}

///|
/// 全表遍历分支：索引缺失或不可用时按 (z, x, y) 线性查找。
fn Geopackage::tile_from_table(
  self : Geopackage,
  z : Int32,
  x : Int32,
  y : Int32,
) -> Result[Bytes?, String] {
  let rows = match
    @sqlite.read_table_values_paged(self.source, self.tile_root) {
    Ok(rows) => rows
    Err(msg) => return Err(msg)
  }
  let mut base = 0
  if rows.length() > 0 {
    let first = rows[0]
    if first.length() >= 5 {
      base = 1
    }
  }
  let mut i = 0
  while i < rows.length() {
    let values = rows[i]
    if values.length() >= base + 4 {
      let zz = values[base].int_value.to_int()
      let xx = values[base + 1].int_value.to_int()
      let yy = values[base + 2].int_value.to_int()
      if zz == z && xx == x && yy == y {
        return Ok(Some(values[base + 3].bytes))
      }
    }
    i = i + 1
  }
  Ok(None)
}
