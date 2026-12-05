///|
/// 判断一段 CREATE INDEX 语句是否恰好按给定顺序声明了这些列。
///
/// 只接受形如 `CREATE [UNIQUE] INDEX name ON table (col1, col2, col3)` 的简单语句：
/// 部分索引、降序索引、表达式索引、列数不符的索引都返回 false，调用方据此退回全表扫描。
/// 这样容器层不会把「名字像瓦片索引」的任意索引当成 (z, x, y) 索引使用。
pub fn index_declares_columns(sql : String, columns : Array[String]) -> Bool {
  let lower = sql.to_lower()
  let open = match lower.find("(") {
    Some(i) => i
    None => return false
  }
  let mut close = -1
  let mut i = lower.length() - 1
  while i > open {
    if lower[i:i + 1] == ")" {
      close = i
      break
    }
    i = i - 1
  }
  if close <= open {
    return false
  }
  // 列清单之后还有 WHERE 说明是部分索引，不能覆盖全部瓦片。
  if lower[close + 1:lower.length()].contains("where") {
    return false
  }
  let body = sql[open + 1:close]
  let mut index = 0
  for part in body.split(",") {
    if index >= columns.length() {
      return false
    }
    if !column_declared_as(part.trim(), columns[index]) {
      return false
    }
    index = index + 1
  }
  index == columns.length()
}

///|
/// 单个索引列声明是否就是 name；允许 ASC / COLLATE 后缀与常见引用符，拒绝 DESC。
fn column_declared_as(text : StringView, name : String) -> Bool {
  let plain = text.to_owned()
  if plain == name {
    return true
  }
  let lower = text.to_lower().to_owned()
  let matched = lower.has_prefix(name + " ") ||
    lower.has_prefix("\"" + name + "\"") ||
    lower.has_prefix("`" + name + "`") ||
    lower.has_prefix("[" + name + "]")
  if !matched {
    return false
  }
  !lower.contains(" desc")
}
