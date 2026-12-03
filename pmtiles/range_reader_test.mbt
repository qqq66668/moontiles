///|
/// 只暴露 read_range(offset, length) 的假数据源：按需读取，不持有整文件。
test "reads header and tile through a range reader" {
  let data = file_fixture()
  let calls : Array[Int32] = []
  let read : (Int32, Int32) -> Result[Bytes, String] = fn(offset, length) {
    calls.push(offset)
    @pmtiles.slice_bytes(data, offset, length)
  }
  match @pmtiles.PmtilesFile::from_range_reader(read) {
    Err(_) => assert_true(false)
    Ok(file) => {
      let header = file.header()
      assert_eq(header.spec_version, 3)
      assert_eq(header.min_zoom, 0)
      assert_eq(header.max_zoom, 1)
      match file.tile(1, 1, 0) {
        Ok(value) =>
          match value {
            Some(bytes) => assert_eq(bytes.length(), 2)
            None => assert_true(false)
          }
        Err(_) => assert_true(false)
      }
      assert_true(calls.length() > 0)
    }
  }
}

///|
test "range reader returns the same bytes as from_bytes" {
  let data = file_fixture()
  let read : (Int32, Int32) -> Result[Bytes, String] = fn(offset, length) {
    @pmtiles.slice_bytes(data, offset, length)
  }
  let streamed = match @pmtiles.PmtilesFile::from_range_reader(read) {
    Ok(f) => f
    Err(_) => {
      assert_true(false)
      return
    }
  }
  let loaded = match @pmtiles.PmtilesFile::from_bytes(data) {
    Ok(f) => f
    Err(_) => {
      assert_true(false)
      return
    }
  }
  let a = match streamed.tile(1, 0, 1) {
    Ok(v) => v
    Err(_) => None
  }
  let b = match loaded.tile(1, 0, 1) {
    Ok(v) => v
    Err(_) => None
  }
  match (a, b) {
    (Some(x), Some(y)) => {
      assert_eq(x.length(), y.length())
      let mut i = 0
      while i < x.length() {
        assert_eq(x.unsafe_get(i).to_int(), y.unsafe_get(i).to_int())
        i = i + 1
      }
    }
    _ => assert_true(false)
  }
}

///|
test "range reader rejects an out of range section" {
  let data = file_fixture()
  let truncated = match @pmtiles.slice_bytes(data, 0, 20) {
    Ok(b) => b
    Err(_) => b""
  }
  let tiny : (Int32, Int32) -> Result[Bytes, String] = fn(offset, length) {
    @pmtiles.slice_bytes(truncated, offset, length)
  }
  match @pmtiles.PmtilesFile::from_range_reader(tiny) {
    Ok(_) => assert_true(false)
    Err(_) => assert_true(true)
  }
}
