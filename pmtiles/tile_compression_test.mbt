///|
/// 把一段字节追加到 Buffer。
fn tc_append(buf : Buffer, data : Bytes) -> Unit {
  let mut i = 0
  while i < data.length() {
    buf.write_byte(data.unsafe_get(i))
    i = i + 1
  }
}

///|
/// 写一个小整数变长编码（测试里的值都小于 128 的多字节边界以内）。
fn tc_varint(buf : Buffer, value : Int32) -> Unit {
  let mut v = value
  while v >= 128 {
    buf.write_byte((v % 128 + 128).to_byte())
    v = v / 128
  }
  buf.write_byte(v.to_byte())
}

///|
/// 单条目根目录：count=1、tile_id 增量=0、run=1、length、offset=0。
fn tc_directory(tile_length : Int32) -> Bytes {
  let buf = Buffer()
  tc_varint(buf, 1)
  tc_varint(buf, 0)
  tc_varint(buf, 1)
  tc_varint(buf, tile_length)
  tc_varint(buf, 0)
  buf.to_bytes()
}

///|
/// 构造只含一张 z0 瓦片的 PMTiles v3 文件；compression 写入头部第 98 字节。
fn tc_container(tile_plain : Bytes, compression : Int32) -> Bytes {
  let stored = if compression == 2 {
    @gzip.compress(tile_plain.exact_view())
  } else {
    tile_plain
  }
  let dir_gz = @gzip.compress(tc_directory(stored.length()).exact_view())
  let header = Buffer()
  let magic : Bytes = b"\x50\x4d\x54\x69\x6c\x65\x73"
  tc_append(header, magic)
  header.write_byte((3).to_byte())
  let meta_offset = 127 + dir_gz.length()
  let fields : Array[Int32] = [
    127,
    dir_gz.length(),
    meta_offset,
    0,
    meta_offset,
    0,
    meta_offset,
    stored.length(),
    1,
    1,
    1,
  ]
  let mut i = 0
  while i < fields.length() {
    header.write_uint64_le(fields[i].to_uint64())
    i = i + 1
  }
  header.write_byte((1).to_byte())
  header.write_byte((2).to_byte())
  header.write_byte(compression.to_byte())
  header.write_byte((1).to_byte())
  header.write_byte((0).to_byte())
  header.write_byte((0).to_byte())
  header.write_int_le(-1800000000)
  header.write_int_le(-850511288)
  header.write_int_le(1800000000)
  header.write_int_le(850511288)
  header.write_byte((0).to_byte())
  header.write_int_le(0)
  header.write_int_le(0)
  let out = Buffer()
  tc_append(out, header.to_bytes())
  tc_append(out, dir_gz)
  tc_append(out, stored)
  out.to_bytes()
}

///|
/// 40 字节确定性期望载荷。
fn tc_payload() -> Bytes {
  let buf = Buffer()
  let mut i = 0
  while i < 40 {
    buf.write_byte((i * 7 % 256).to_byte())
    i = i + 1
  }
  buf.to_bytes()
}

///|
fn tc_bytes_eq(a : Bytes, b : Bytes) -> Bool {
  if a.length() != b.length() {
    return false
  }
  let mut i = 0
  while i < a.length() {
    if a.unsafe_get(i).to_int() != b.unsafe_get(i).to_int() {
      return false
    }
    i = i + 1
  }
  true
}

///|
test "decompresses a gzip tile to the original bytes" {
  let plain = tc_payload()
  let data = tc_container(plain, 2)
  match @pmtiles.PmtilesFile::from_bytes(data) {
    Ok(file) =>
      match file.tile(0, 0, 0) {
        Ok(value) =>
          match value {
            Some(bytes) => assert_true(tc_bytes_eq(bytes, plain))
            None => assert_true(false)
          }
        Err(_) => assert_true(false)
      }
    Err(_) => assert_true(false)
  }
}

///|
test "rejects brotli tiles with the algorithm name" {
  let data = tc_container(tc_payload(), 3)
  match @pmtiles.PmtilesFile::from_bytes(data) {
    Ok(file) =>
      match file.tile(0, 0, 0) {
        Ok(_) => assert_true(false)
        Err(msg) => assert_true(msg.contains("brotli"))
      }
    Err(_) => assert_true(false)
  }
}

///|
test "rejects zstd tiles with the algorithm name" {
  let data = tc_container(tc_payload(), 4)
  match @pmtiles.PmtilesFile::from_bytes(data) {
    Ok(file) =>
      match file.tile(0, 0, 0) {
        Ok(_) => assert_true(false)
        Err(msg) => assert_true(msg.contains("zstd"))
      }
    Err(_) => assert_true(false)
  }
}
