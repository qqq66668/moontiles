///|
/// 把 64 位无符号整数转成 Int，用于把文件内偏移换算成下标。
pub fn u64_to_int(value : UInt64) -> Int32 {
  value.to_int()
}

///|
/// 从整个文件中截取一段字节；越界时返回错误而不是 panic。
pub fn slice_bytes(
  data : Bytes,
  start : Int32,
  len : Int32,
) -> Result[Bytes, String] {
  if start < 0 || len < 0 || start + len > data.length() {
    return Err("pmtiles: section is out of range")
  }
  let buf = Buffer()
  let mut i = 0
  while i < len {
    buf.write_byte(data.unsafe_get(start + i))
    i = i + 1
  }
  Ok(buf.to_bytes())
}

///|
/// 已解析的 PMTiles 文件：保留字节来源、头部与根目录。
///
/// `data` 与 `read_range` 二选一：整文件入口填前者，流式入口填后者。
pub struct PmtilesFile {
  data : Bytes?
  read_range : ((Int32, Int32) -> Result[Bytes, String])?
  header : Header
  root : Array[Entry]
}

///|
/// 按当前来源读取一段字节。
fn read_source(
  data : Bytes?,
  read_range : ((Int32, Int32) -> Result[Bytes, String])?,
  start : Int32,
  len : Int32,
) -> Result[Bytes, String] {
  match data {
    Some(bytes) => slice_bytes(bytes, start, len)
    None =>
      match read_range {
        Some(read) => read(start, len)
        None => Err("pmtiles: file has no byte source")
      }
  }
}

///|
/// 读取并解压根目录。
fn load_root(
  data : Bytes?,
  read_range : ((Int32, Int32) -> Result[Bytes, String])?,
  header : Header,
) -> Result[Array[Entry], String] {
  let root_start = u64_to_int(header.root_dir_offset)
  let root_len = u64_to_int(header.root_dir_length)
  let raw = match read_source(data, read_range, root_start, root_len) {
    Ok(b) => b
    Err(msg) => return Err(msg)
  }
  let plain = match gunzip(raw) {
    Ok(b) => b
    Err(msg) => return Err(msg)
  }
  decode_entries(plain)
}

///|
/// 从完整文件字节构造；头部非法或根目录无法解压时返回错误说明。
pub fn PmtilesFile::from_bytes(data : Bytes) -> Result[PmtilesFile, String] {
  let header = match parse_header(data) {
    Ok(h) => h
    Err(msg) => return Err(msg)
  }
  let root = match load_root(Some(data), None, header) {
    Ok(r) => r
    Err(msg) => return Err(msg)
  }
  let file : PmtilesFile = { data: Some(data), read_range: None, header, root, }
  Ok(file)
}

///|
/// 从区间读取回调构造：只读取头部与根目录，叶目录和瓦片按需读取。
pub fn PmtilesFile::from_range_reader(
  read_range : (Int32, Int32) -> Result[Bytes, String],
) -> Result[PmtilesFile, String] {
  let head = match read_range(0, header_size()) {
    Ok(b) => b
    Err(msg) => return Err(msg)
  }
  let header = match parse_header(head) {
    Ok(h) => h
    Err(msg) => return Err(msg)
  }
  let root = match load_root(None, Some(read_range), header) {
    Ok(r) => r
    Err(msg) => return Err(msg)
  }
  let file : PmtilesFile = {
    data: None,
    read_range: Some(read_range),
    header,
    root,
  }
  Ok(file)
}

///|
/// 头部摘要。
pub fn PmtilesFile::header(self : PmtilesFile) -> Header {
  self.header
}

///|
/// 根目录条目数。
pub fn PmtilesFile::root_entry_count(self : PmtilesFile) -> Int32 {
  self.root.length()
}

///|
/// 读取一层叶目录：按 header.leaf_dir_offset 定位后解压并解码。
fn PmtilesFile::read_leaf(
  self : PmtilesFile,
  hit : FoundTile,
) -> Result[Array[Entry], String] {
  let base = u64_to_int(self.header.leaf_dir_offset)
  let start = base + u64_to_int(hit.offset)
  let raw = match
    read_source(self.data, self.read_range, start, u64_to_int(hit.length)) {
    Ok(b) => b
    Err(msg) => return Err(msg)
  }
  let plain = match gunzip(raw) {
    Ok(b) => b
    Err(msg) => return Err(msg)
  }
  decode_entries(plain)
}

///|
/// 按 header.tile_compression 还原瓦片字节：1 原样返回，2 解 gzip，
/// 3 / 4 返回明确的「不支持」错误，不把压缩字节静默交给调用方。
fn PmtilesFile::decode_tile(
  self : PmtilesFile,
  payload : Bytes,
) -> Result[Bytes, String] {
  match self.header.tile_compression {
    1 => Ok(payload)
    2 => gunzip(payload)
    value =>
      Err(
        "pmtiles: " +
        compression_name(value) +
        " tile compression is not supported",
      )
  }
}

///|
/// 按 z/x/y 取瓦片原始字节；文件内不存在该瓦片时返回 None。
pub fn PmtilesFile::tile(
  self : PmtilesFile,
  z : Int32,
  x : Int32,
  y : Int32,
) -> Result[Bytes?, String] {
  let id = @tilemath.tile_id(z, x, y)
  let mut dir = self.root
  let mut depth = 0
  while depth <= 4 {
    let hit = match find_entry(dir, id) {
      Some(found) => found
      None => return Ok(None)
    }
    if hit.is_leaf {
      dir = match self.read_leaf(hit) {
        Ok(entries) => entries
        Err(msg) => return Err(msg)
      }
      depth = depth + 1
    } else {
      let start = u64_to_int(self.header.tile_data_offset) +
        u64_to_int(hit.offset)
      let payload = match
        read_source(self.data, self.read_range, start, u64_to_int(hit.length)) {
        Ok(b) => b
        Err(msg) => return Err(msg)
      }
      let decoded = match self.decode_tile(payload) {
        Ok(b) => b
        Err(msg) => return Err(msg)
      }
      return Ok(Some(decoded))
    }
  }
  Err("pmtiles: directory depth exceeded")
}
