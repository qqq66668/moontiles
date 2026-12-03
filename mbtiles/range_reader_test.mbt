///|
/// 测试用的区间切片：越界返回错误，不 panic。
fn mb_slice(data : Bytes, start : Int32, len : Int32) -> Result[Bytes, String] {
  if start < 0 || len < 0 || start + len > data.length() {
    return Err("test: slice is out of range")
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
test "reads mbtiles through a range reader" {
  let data = tiles_fixture()
  let read : (Int32, Int32) -> Result[Bytes, String] = fn(offset, length) {
    mb_slice(data, offset, length)
  }
  match @mbtiles.Mbtiles::from_range_reader(read) {
    Err(_) => assert_true(false)
    Ok(file) => {
      match file.metadata("format") {
        Err(_) => assert_true(false)
        Ok(found) =>
          match found {
            Some(v) => assert_eq(v, "png")
            None => assert_true(false)
          }
      }
      match file.tile(0, 0, 0) {
        Err(_) => assert_true(false)
        Ok(found) =>
          match found {
            Some(bytes) => assert_eq(bytes.length(), 2)
            None => assert_true(false)
          }
      }
    }
  }
}

///|
test "range reader and from_bytes return the same tile" {
  let data = tiles_fixture()
  let read : (Int32, Int32) -> Result[Bytes, String] = fn(offset, length) {
    mb_slice(data, offset, length)
  }
  let streamed = match @mbtiles.Mbtiles::from_range_reader(read) {
    Ok(f) => f
    Err(_) => {
      assert_true(false)
      return
    }
  }
  let loaded = match @mbtiles.Mbtiles::from_bytes(data) {
    Ok(f) => f
    Err(_) => {
      assert_true(false)
      return
    }
  }
  let a = match streamed.tile(1, 1, 1) {
    Ok(v) => v
    Err(_) => None
  }
  let b = match loaded.tile(1, 1, 1) {
    Ok(v) => v
    Err(_) => None
  }
  match (a, b) {
    (Some(x), Some(y)) => {
      assert_eq(x.length(), y.length())
      assert_eq(x.unsafe_get(0).to_int(), y.unsafe_get(0).to_int())
    }
    _ => assert_true(false)
  }
}
