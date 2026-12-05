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
  let mut depth = 0
  let mut close = -1
  let mut i = open
  while i < lower.length() {
    let ch = lower[i:i + 1]
    if ch == "(" {
      depth = depth + 1
    } else if ch == ")" {
      depth = depth - 1
      if depth == 0 {
        close = i
        break
      }
    }
    i = i + 1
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
  let plain = text.trim().to_owned()
  if plain == name {
    return true
  }
  let lower = plain.to_lower()
  if lower.has_prefix(name) {
    if plain.length() == name.length() {
      return true
    }
    let next = plain[name.length():name.length() + 1]
    if next == " " || next == "\t" || next == "\n" || next == "\r" {
      return suffix_is_plain(plain[name.length():])
    }
    return false
  }
  if lower.has_prefix("\"" + name + "\"") ||
    lower.has_prefix("`" + name + "`") ||
    lower.has_prefix("[" + name + "]") {
    return suffix_is_plain(plain[name.length() + 2:])
  }
  false
}

///|
/// 列名之后只允许 ASC 与 COLLATE <name>；出现 `+`、`IS`、`DESC` 等任何其他词都拒绝，
/// 避免把 `zoom_level + 1` 这类表达式索引当成普通列索引。
fn suffix_is_plain(suffix : StringView) -> Bool {
  let lower = suffix.trim().to_lower()
  let tokens : Array[String] = []
  for part in lower.split(" ") {
    let token = part.trim().to_owned()
    if token.length() > 0 {
      tokens.push(token)
    }
  }
  let mut i = 0
  let mut seen_asc = false
  let mut seen_collate = false
  let mut ok = true
  while i < tokens.length() && ok {
    let token = tokens[i]
    if token == "asc" {
      if seen_asc {
        ok = false
      } else {
        seen_asc = true
        i = i + 1
      }
    } else if token == "collate" {
      if seen_collate || i + 1 >= tokens.length() {
        ok = false
      } else {
        let next = tokens[i + 1]
        if next == "asc" || next == "desc" || next == "collate" {
          ok = false
        } else {
          seen_collate = true
          i = i + 2
        }
      }
    } else {
      ok = false
    }
  }
  ok
}
