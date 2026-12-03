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
/// 判断 haystack 是否包含 needle（按字节扫描，够用且不依赖额外库）。
fn contains_name(haystack : String, needle : String) -> Bool {
  let h = haystack.length()
  let n = needle.length()
  if n == 0 || h < n {
    return false
  }
  let mut i = 0
  while i + n <= h {
    if haystack[i:i + n] == needle {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// 从分页数据源构造：读取 schema、gpkg_contents 与 gpkg_tile_matrix_set。
fn Geopackage::from_source(
  source : @sqlite.PageSource,
) -> Result[Geopackage, String] {
  let schema = match @sqlite.read_table_values_paged(source, 1) {
    Ok(rows) => rows
    Err(msg) => return Err(msg)
  }
  let mut contents_root = 0 - 1
  let mut matrix_set_root = 0 - 1
  let tables : Array[(String, Int32)] = []
  let mut i = 0
  while i < schema.length() {
    let values = schema[i]
    if values.length() >= 4 {
      let kind = text_or_empty(values[0].bytes)
      let name = text_or_empty(values[1].bytes)
      if kind == "table" {
        let root = values[3].int_value.to_int()
        tables.push((name, root))
        if name == "gpkg_contents" {
          contents_root = root
        } else if name == "gpkg_tile_matrix_set" {
          matrix_set_root = root
        }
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
  // 索引名由建库方自定（如 tile_index、tiles_zxy、idx_tiles），
  // 这里按「名字包含表名」识别，取第一个命中的索引根页。
  let mut index_root = 0 - 1
  let mut ki = 0
  while ki < tables.length() {
    let (iname, iroot) = tables[ki]
    if iroot >= 1 && iname != table_name && contains_name(iname, table_name) {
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
/// 从完整 GeoPackage 字节构造。
pub fn Geopackage::from_bytes(data : Bytes) -> Result[Geopackage, String] {
  let source = match @sqlite.PageSource::from_bytes(data) {
    Ok(s) => s
    Err(msg) => return Err(msg)
  }
  Geopackage::from_source(source)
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
/// 按 z/x/y 取瓦片；GeoPackage 的 tile_row 与瓦片矩阵同向，不做 TMS 翻转。
///
/// 瓦片表带 `id` 列时列值为 id、zoom、column、row、data，否则为 zoom、column、
/// row、data；按行数判断布局。找不到返回 None。
pub fn Geopackage::tile(
  self : Geopackage,
  z : Int32,
  x : Int32,
  y : Int32,
) -> Result[Bytes?, String] {
  if self.index_root >= 1 {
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
      None => return Ok(None)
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
    return Ok(Some(values[base + 3].bytes))
  }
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
