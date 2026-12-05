///|
/// 分页数据源：要么已持有完整字节，要么按 (offset, length) 回调读取。
///
/// 两种来源走同一套 B 树访问代码，因此 `from_bytes` 与流式入口的行为一致。
pub struct PageSource {
  data : Bytes?
  read_range : ((Int32, Int32) -> Result[Bytes, String])?
  db : DbHeader
  reads : Array[Int32]
}

///|
/// 从完整字节构造分页数据源。
pub fn PageSource::from_bytes(data : Bytes) -> Result[PageSource, String] {
  let db = match parse_db_header(data) {
    Ok(h) => h
    Err(msg) => return Err(msg)
  }
  let source : PageSource = {
    data: Some(data),
    read_range: None,
    db,
    reads: [0],
  }
  Ok(source)
}

///|
/// 从区间读取回调构造分页数据源；先读前 100 字节拿到页大小与页数。
pub fn PageSource::from_range(
  read_range : (Int32, Int32) -> Result[Bytes, String],
) -> Result[PageSource, String] {
  let head = match read_range(0, header_size()) {
    Ok(b) => b
    Err(msg) => return Err(msg)
  }
  let db = match parse_db_header(head) {
    Ok(h) => h
    Err(msg) => return Err(msg)
  }
  let source : PageSource = {
    data: None,
    read_range: Some(read_range),
    db,
    reads: [0],
  }
  Ok(source)
}

///|
/// 读取一页；两种来源都在这里做页号与截断检查。
pub fn PageSource::page(
  self : PageSource,
  page_no : Int32,
) -> Result[Bytes, String] {
  self.reads[0] = self.reads[0] + 1
  if page_no < 1 {
    return Err("sqlite: page number starts at 1")
  }
  if page_no > self.db.page_count {
    return Err("sqlite: page number is beyond page count")
  }
  let start = (page_no - 1) * self.db.page_size
  match self.data {
    Some(data) => read_page(data, self.db, page_no)
    None =>
      match self.read_range {
        Some(read) =>
          match read(start, self.db.page_size) {
            Err(msg) => Err(msg)
            Ok(bytes) =>
              if bytes.length() != self.db.page_size {
                Err("sqlite: page is truncated")
              } else {
                Ok(bytes)
              }
          }
        None => Err("sqlite: page source has no reader")
      }
  }
}

///|
/// 已读取的页数；用于观察一次查询是否随表大小线性增长。
pub fn PageSource::page_reads(self : PageSource) -> Int32 {
  self.reads[0]
}

///|
/// 把页读计数清零。
pub fn PageSource::reset_page_reads(self : PageSource) -> Unit {
  self.reads[0] = 0
}

///|
/// 分页视图里的页头偏移：第 1 页含 100 字节文件头，其余页从 0 开始。
fn page_view_header_start(page_no : Int32) -> Int32 {
  if page_no == 1 {
    header_size()
  } else {
    0
  }
}

///|
/// 读取大端四字节页号。
fn read_page_no(data : Bytes, off : Int32) -> Int32 {
  (byte_at(data, off) << 24) |
  (byte_at(data, off + 1) << 16) |
  (byte_at(data, off + 2) << 8) |
  byte_at(data, off + 3)
}

///|
/// 把页内单元的本地正文与溢出页拼成完整正文。
fn payload_from_page(
  source : PageSource,
  page : Bytes,
  cell : TableCell,
) -> Result[Bytes, String] {
  let buf = Buffer()
  let mut i = 0
  while i < cell.local_length {
    buf.write_byte(page.unsafe_get(cell.payload_offset + i))
    i = i + 1
  }
  let usable = source.db.page_size - source.db.reserved_bytes
  let mut next = cell.overflow_page
  let mut steps = 0
  while next != 0 && buf.length() < cell.payload_length {
    steps = steps + 1
    if steps > 4096 {
      return Err("sqlite: overflow chain is too long")
    }
    if next < 1 || next > source.db.page_count {
      return Err("sqlite: overflow page number is out of range")
    }
    let overflow = match source.page(next) {
      Ok(b) => b
      Err(msg) => return Err(msg)
    }
    let follow = read_page_no(overflow, 0)
    let mut left = usable - 4
    if left > cell.payload_length - buf.length() {
      left = cell.payload_length - buf.length()
    }
    let mut k = 0
    while k < left {
      buf.write_byte(overflow.unsafe_get(4 + k))
      k = k + 1
    }
    next = follow
  }
  if buf.length() != cell.payload_length {
    return Err("sqlite: overflow chain ends before the payload is complete")
  }
  Ok(buf.to_bytes())
}

///|
/// 解析索引页里的一个单元：内部页先有 4 字节子页号，之后是正文长度与正文。
fn parse_index_cell(
  page : Bytes,
  cell_offset : Int32,
  page_end : Int32,
  usable : Int32,
  has_child : Bool,
) -> Result[(Int32, TableCell), String] {
  let mut start = cell_offset
  if start < 0 || start >= page_end {
    return Err("sqlite: index cell offset is out of range")
  }
  let mut child = 0
  if has_child {
    if start + 4 > page_end {
      return Err("sqlite: index cell child pointer is out of range")
    }
    child = read_page_no(page, start)
    start = start + 4
  }
  let length_varint = match read_varint(page, start) {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  let payload_length = length_varint.value.to_int()
  let payload_offset = length_varint.next
  let mut local_length = payload_length
  let mut overflow_page = 0
  if payload_offset + payload_length > page_end {
    local_length = local_payload_size(payload_length, usable)
    if local_length < 0 || payload_offset + local_length + 4 > page_end {
      return Err("sqlite: index cell payload overflows the page")
    }
    overflow_page = read_page_no(page, payload_offset + local_length)
  }
  let cell : TableCell = {
    row_id: (0).to_int64(),
    payload_offset,
    payload_length,
    local_length,
    overflow_page,
  }
  Ok((child, cell))
}

///|
/// 比较索引记录的三个键与目标 (z, x, y)；-1 小于、0 相等、1 大于。
fn compare_index_key(
  kz : Int32,
  kx : Int32,
  ky : Int32,
  z : Int32,
  x : Int32,
  y : Int32,
) -> Int32 {
  if kz < z {
    return 0 - 1
  }
  if kz > z {
    return 1
  }
  if kx < x {
    return 0 - 1
  }
  if kx > x {
    return 1
  }
  if ky < y {
    return 0 - 1
  }
  if ky > y {
    return 1
  }
  return 0
}

///|
/// 把一条索引记录解成 (z, x, y, rowid)。
///
/// 索引键必须是前三个整数加末列整数 rowid；编码不符或没有 rowid 时返回错误，
/// 调用方据此退回全表扫描，不把「索引读不懂」当成「瓦片不存在」。
fn index_key_of(
  values : Array[RecordValue],
) -> Result[(Int32, Int32, Int32, Int64), String] {
  if values.length() < 4 {
    return Err("sqlite: index key has fewer than 4 columns")
  }
  let mut i = 0
  while i < 3 {
    if values[i].kind != 1 {
      return Err("sqlite: index key is not an integer (z, x, y) triple")
    }
    i = i + 1
  }
  let last = values[values.length() - 1]
  if last.kind != 1 {
    return Err("sqlite: index key has no integer rowid")
  }
  Ok(
    (
      values[0].int_value.to_int(),
      values[1].int_value.to_int(),
      values[2].int_value.to_int(),
      last.int_value,
    ),
  )
}

///|
/// 在索引 B 树上按 (z, x, y) 查找行号；索引不存在时由调用方回退。
///
/// 只信任「前三个整数是 z/x/y、末列整数是 rowid」的索引记录；
/// 其他布局返回错误而不是 Ok(None)，避免把索引结构不符误判成瓦片不存在。
pub fn find_rowid_by_index(
  source : PageSource,
  index_root : Int32,
  z : Int32,
  x : Int32,
  y : Int32,
) -> Result[Int64?, String] {
  let mut page_no = index_root
  let mut depth = 0
  while depth <= 32 {
    let page = match source.page(page_no) {
      Ok(p) => p
      Err(msg) => return Err(msg)
    }
    let header_offset = page_view_header_start(page_no)
    let header = match parse_page_header(page, header_offset) {
      Ok(h) => h
      Err(msg) => return Err(msg)
    }
    let pointers = match cell_pointers(page, header_offset, header) {
      Ok(p) => p
      Err(msg) => return Err(msg)
    }
    let page_end = source.db.page_size
    let usable = page_end - source.db.reserved_bytes
    if header.page_type == 10 {
      let mut i = 0
      while i < pointers.length() {
        let parsed = match
          parse_index_cell(page, pointers[i], page_end, usable, false) {
          Ok(pair) => pair
          Err(msg) => return Err(msg)
        }
        let (_, cell) = parsed
        let payload = match payload_from_page(source, page, cell) {
          Ok(b) => b
          Err(msg) => return Err(msg)
        }
        let values = match decode_record(payload) {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let key = match index_key_of(values) {
          Ok(k) => k
          Err(msg) => return Err(msg)
        }
        let (kz, kx, ky, rowid) = key
        let cmp = compare_index_key(kz, kx, ky, z, x, y)
        if cmp == 0 {
          return Ok(Some(rowid))
        }
        if cmp > 0 {
          return Ok(None)
        }
        i = i + 1
      }
      return Ok(None)
    } else if header.page_type == 2 {
      let right_most = read_page_no(page, header_offset + 8)
      let mut chosen = right_most
      let mut i = 0
      while i < pointers.length() {
        let parsed = match
          parse_index_cell(page, pointers[i], page_end, usable, true) {
          Ok(pair) => pair
          Err(msg) => return Err(msg)
        }
        let (child, cell) = parsed
        let payload = match payload_from_page(source, page, cell) {
          Ok(b) => b
          Err(msg) => return Err(msg)
        }
        let values = match decode_record(payload) {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let key = match index_key_of(values) {
          Ok(k) => k
          Err(msg) => return Err(msg)
        }
        let (kz, kx, ky, _) = key
        let cmp = compare_index_key(kz, kx, ky, z, x, y)
        if cmp >= 0 {
          chosen = child
          break
        }
        i = i + 1
      }
      page_no = chosen
    } else {
      return Err("sqlite: page is not an index b-tree page")
    }
    depth = depth + 1
  }
  Err("sqlite: index search is too deep")
}

///|
/// 在表 B 树上按 rowid 找一行的完整正文；找不到返回 None。
pub fn find_table_payload(
  source : PageSource,
  root_page : Int32,
  rowid : Int64,
) -> Result[Bytes?, String] {
  let mut page_no = root_page
  let mut depth = 0
  while depth <= 32 {
    let page = match source.page(page_no) {
      Ok(p) => p
      Err(msg) => return Err(msg)
    }
    let header_offset = page_view_header_start(page_no)
    let header = match parse_page_header(page, header_offset) {
      Ok(h) => h
      Err(msg) => return Err(msg)
    }
    let pointers = match cell_pointers(page, header_offset, header) {
      Ok(p) => p
      Err(msg) => return Err(msg)
    }
    let page_end = source.db.page_size
    let usable = page_end - source.db.reserved_bytes
    if header.page_type == 13 {
      let mut i = 0
      while i < pointers.length() {
        let cell = match
          parse_table_cell(page, 0, pointers[i], page_end, usable) {
          Ok(c) => c
          Err(msg) => return Err(msg)
        }
        if cell.row_id == rowid {
          let payload = match payload_from_page(source, page, cell) {
            Ok(b) => b
            Err(msg) => return Err(msg)
          }
          return Ok(Some(payload))
        }
        i = i + 1
      }
      return Ok(None)
    } else if header.page_type == 5 {
      let right_most = read_page_no(page, header_offset + 8)
      let mut chosen = right_most
      let mut i = 0
      while i < pointers.length() {
        let cell_start = pointers[i]
        if cell_start + 4 > page_end {
          return Err("sqlite: interior cell offset is out of range")
        }
        let child = read_page_no(page, cell_start)
        let key_varint = match read_varint(page, cell_start + 4) {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        if rowid <= key_varint.value {
          chosen = child
          break
        }
        i = i + 1
      }
      page_no = chosen
    } else {
      return Err(
        "sqlite: page is neither a table leaf nor a table interior page",
      )
    }
    depth = depth + 1
  }
  Err("sqlite: row search is too deep")
}

///|
/// 从根页遍历一张表并解析每行的列值；分页来源与整文件来源共用本实现。
pub fn read_table_values_paged(
  source : PageSource,
  root_page : Int32,
) -> Result[Array[Array[RecordValue]], String] {
  let out : Array[Array[RecordValue]] = []
  let stack : Array[Int32] = [root_page]
  let mut depth = 0
  while stack.length() > 0 {
    if depth > 32 {
      return Err("sqlite: table traversal is too deep")
    }
    let page_no = match stack.pop() {
      Some(p) => p
      None => break
    }
    let page = match source.page(page_no) {
      Ok(p) => p
      Err(msg) => return Err(msg)
    }
    let header_offset = page_view_header_start(page_no)
    let header = match parse_page_header(page, header_offset) {
      Ok(h) => h
      Err(msg) => return Err(msg)
    }
    let pointers = match cell_pointers(page, header_offset, header) {
      Ok(p) => p
      Err(msg) => return Err(msg)
    }
    let page_end = source.db.page_size
    let usable = page_end - source.db.reserved_bytes
    if header.page_type == 13 {
      let mut i = 0
      while i < pointers.length() {
        let cell = match
          parse_table_cell(page, 0, pointers[i], page_end, usable) {
          Ok(c) => c
          Err(msg) => return Err(msg)
        }
        let payload = match payload_from_page(source, page, cell) {
          Ok(b) => b
          Err(msg) => return Err(msg)
        }
        let values = match decode_record(payload) {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        out.push(values)
        i = i + 1
      }
    } else if header.page_type == 5 {
      let mut i = 0
      while i < pointers.length() {
        let cell_start = pointers[i]
        if cell_start + 4 > page_end {
          return Err("sqlite: interior cell offset is out of range")
        }
        stack.push(read_page_no(page, cell_start))
        i = i + 1
      }
      stack.push(read_page_no(page, header_offset + 8))
    } else {
      return Err(
        "sqlite: page is neither a table leaf nor a table interior page",
      )
    }
    depth = depth + 1
  }
  Ok(out)
}

///|
/// 只数单元个数、不读正文：遍历页头求和，避免为计数搬运整表数据。
pub fn count_table_rows_paged(
  source : PageSource,
  root_page : Int32,
) -> Result[Int32, String] {
  let stack : Array[Int32] = [root_page]
  let mut total = 0
  let mut depth = 0
  while stack.length() > 0 {
    if depth > 32 {
      return Err("sqlite: table traversal is too deep")
    }
    let page_no = match stack.pop() {
      Some(p) => p
      None => break
    }
    let page = match source.page(page_no) {
      Ok(p) => p
      Err(msg) => return Err(msg)
    }
    let header_offset = page_view_header_start(page_no)
    let header = match parse_page_header(page, header_offset) {
      Ok(h) => h
      Err(msg) => return Err(msg)
    }
    if header.page_type == 13 {
      total = total + header.cell_count
    } else if header.page_type == 5 {
      let pointers = match cell_pointers(page, header_offset, header) {
        Ok(p) => p
        Err(msg) => return Err(msg)
      }
      let page_end = source.db.page_size
      let mut i = 0
      while i < pointers.length() {
        if pointers[i] + 4 > page_end {
          return Err("sqlite: interior cell offset is out of range")
        }
        stack.push(read_page_no(page, pointers[i]))
        i = i + 1
      }
      stack.push(read_page_no(page, header_offset + 8))
    } else {
      return Err(
        "sqlite: page is neither a table leaf nor a table interior page",
      )
    }
    depth = depth + 1
  }
  Ok(total)
}
