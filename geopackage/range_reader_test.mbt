///|
/// 测试用的区间切片：越界返回错误，不 panic。
fn gp_slice(data : Bytes, start : Int32, len : Int32) -> Result[Bytes, String] {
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
test "reads a geopackage through a range reader" {
  let data = geopackage_fixture()
  let read : (Int32, Int32) -> Result[Bytes, String] = fn(offset, length) {
    gp_slice(data, offset, length)
  }
  let source = match @sqlite.PageSource::from_range(read) {
    Ok(s) => s
    Err(_) => {
      assert_true(false)
      return
    }
  }
  match @geopackage.Geopackage::from_range(source) {
    Err(_) => assert_true(false)
    Ok(file) =>
      match file.tile(0, 0, 0) {
        Err(_) => assert_true(false)
        Ok(found) =>
          match found {
            Some(bytes) => {
              assert_eq(bytes.length(), 4)
              assert_eq(bytes.unsafe_get(0).to_int(), 0x89)
              assert_eq(bytes.unsafe_get(3).to_int(), 0x47)
            }
            None => assert_true(false)
          }
      }
  }
}

///|
test "range reader and from_bytes return the same geopackage tile" {
  let data = zxy_index_fixture()
  let read : (Int32, Int32) -> Result[Bytes, String] = fn(offset, length) {
    gp_slice(data, offset, length)
  }
  let source = match @sqlite.PageSource::from_range(read) {
    Ok(s) => s
    Err(_) => {
      assert_true(false)
      return
    }
  }
  let streamed = match @geopackage.Geopackage::from_range(source) {
    Ok(f) => f
    Err(_) => {
      assert_true(false)
      return
    }
  }
  let loaded = match @geopackage.Geopackage::from_bytes(data) {
    Ok(f) => f
    Err(_) => {
      assert_true(false)
      return
    }
  }
  let a = match streamed.tile(10, 137, 0) {
    Ok(v) => v
    Err(_) => None
  }
  let b = match loaded.tile(10, 137, 0) {
    Ok(v) => v
    Err(_) => None
  }
  match (a, b) {
    (Some(x), Some(y)) => {
      assert_eq(x.length(), y.length())
      assert_eq(x.unsafe_get(0).to_int(), y.unsafe_get(0).to_int())
      assert_eq(x.unsafe_get(1).to_int(), y.unsafe_get(1).to_int())
    }
    _ => assert_true(false)
  }
}
